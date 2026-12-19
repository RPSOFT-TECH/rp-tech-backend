-- ============================================================================
-- SINOT-WA-T04: pruebas pgTAP de sinot_whatsapp_webhook_eventos,
-- RLS cerrado, idempotencia, orden de estados y reconciliación de huérfanos.
-- Ejecutar con: npx supabase test db
-- ============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(17);

-- Fixture aislado con datos 100% ficticios
insert into public.empresas (nombre, ruc)
values ('Empresa Webhook SINOT', '20999999931');

create temp table t_emp on commit drop as
  select id from public.empresas where nombre = 'Empresa Webhook SINOT';

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, area, cargo, estado, aplica_reglamento
)
select id, 'Persona Webhook Ficticia', 'Persona', 'WH001', 'soporte_tecnico', 'Técnico', 'activa', true
  from t_emp;

create temp table t_per on commit drop as
  select id from public.asistencia_personas where codigo_huellero = 'WH001';

-- ----------------------------------------------------------------------------
-- 1. Seguridad RLS: tabla y RPCs cerradas para anon y authenticated
-- ----------------------------------------------------------------------------
select is(
  (select c.relrowsecurity from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relname = 'sinot_whatsapp_webhook_eventos'),
  true,
  'sinot_whatsapp_webhook_eventos tiene RLS habilitado'
);

select is(
  (select count(*)::int from pg_policies
    where schemaname = 'public' and tablename = 'sinot_whatsapp_webhook_eventos'),
  0,
  'sinot_whatsapp_webhook_eventos no expone políticas a anon ni authenticated'
);

set local role authenticated;
select throws_ok(
  $$select * from public.sinot_whatsapp_webhook_eventos$$,
  '42501',
  null,
  'authenticated no puede leer sinot_whatsapp_webhook_eventos'
);
select throws_ok(
  $$select public.sinot_whatsapp_webhook_registrar('k-auth', 'wamid.auth', 'entregado', now(), null)$$,
  '42501',
  null,
  'authenticated no puede invocar sinot_whatsapp_webhook_registrar'
);
select throws_ok(
  $$select public.sinot_whatsapp_reconciliar_pendientes('wamid.auth')$$,
  '42501',
  null,
  'authenticated no puede invocar sinot_whatsapp_reconciliar_pendientes'
);

reset role;
set local role anon;
select throws_ok(
  $$select * from public.sinot_whatsapp_webhook_eventos$$,
  '42501',
  null,
  'anon no puede leer sinot_whatsapp_webhook_eventos'
);
reset role;

-- ----------------------------------------------------------------------------
-- 2. Evento huérfano (llega antes de guardar id_externo) + reconciliación automática
-- ----------------------------------------------------------------------------
select is(
  (public.sinot_whatsapp_webhook_registrar(
    'hash-huerfano-1', 'wamid.huerfano.001', 'entregado', '2026-12-18T15:00:00Z'::timestamptz, null
  ) ->> 'estado_proceso'),
  'pendiente',
  'Evento recibido antes de id_externo se persiste en cola como pendiente'
);

select is(
  (select count(*)::int from public.sinot_whatsapp_webhook_eventos
    where id_externo = 'wamid.huerfano.001' and estado_proceso = 'pendiente'),
  1,
  'Existe 1 fila pendiente en sinot_whatsapp_webhook_eventos para el wamid huérfano'
);

-- Crear mensaje inicialmente sin id_externo y luego guardar id_externo (dispara trigger)
create temp table t_msg (id uuid) on commit drop;
with ins as (
  insert into public.sinot_mensajes (empresa_id, persona_id, tipo, texto, estado, proveedor, estado_meta)
  values ((select id from t_emp), (select id from t_per), 'aviso', 'Aviso prueba', 'enviado', 'api_meta', 'aceptado')
  returning id
)
insert into t_msg select id from ins;

update public.sinot_mensajes
   set id_externo = 'wamid.huerfano.001'
 where id = (select id from t_msg);

select is(
  (select estado_meta from public.sinot_mensajes where id = (select id from t_msg)),
  'entregado',
  'Al guardar id_externo el trigger reconcilia automáticamente el evento pendiente'
);

select is(
  (select estado_proceso from public.sinot_whatsapp_webhook_eventos where clave_evento = 'hash-huerfano-1'),
  'aplicado',
  'Evento huérfano reconciliado pasa a estado_proceso = aplicado'
);

-- ----------------------------------------------------------------------------
-- 3. Idempotencia: evento repetido no duplica ni altera estado
-- ----------------------------------------------------------------------------
select is(
  (public.sinot_whatsapp_webhook_registrar(
    'hash-huerfano-1', 'wamid.huerfano.001', 'entregado', '2026-12-18T15:00:00Z'::timestamptz, null
  ) ->> 'duplicado')::boolean,
  true,
  'Reenviar la misma clave_evento se detecta como duplicado'
);

select is(
  (select count(*)::int from public.sinot_whatsapp_webhook_eventos where clave_evento = 'hash-huerfano-1'),
  1,
  'Evento repetido no duplica filas en sinot_whatsapp_webhook_eventos'
);

-- ----------------------------------------------------------------------------
-- 4. Orden de estados: entregado -> leido avanza; leido -> entregado y leido -> fallido NO retroceden
-- ----------------------------------------------------------------------------
select is(
  (public.sinot_whatsapp_webhook_registrar(
    'hash-leido-1', 'wamid.huerfano.001', 'leido', '2026-12-18T15:05:00Z'::timestamptz, null
  ) ->> 'estado_meta'),
  'leido',
  'Transición válida entregado -> leido actualiza sinot_mensajes'
);

select is(
  (public.sinot_whatsapp_webhook_registrar(
    'hash-entregado-tardio', 'wamid.huerfano.001', 'entregado', '2026-12-18T15:01:00Z'::timestamptz, null
  ) ->> 'estado_proceso'),
  'ignorado',
  'Evento fuera de orden (leido -> entregado) se marca ignorado'
);

select is(
  (select estado_meta from public.sinot_mensajes where id = (select id from t_msg)),
  'leido',
  'Un entregado atrasado NO sobrescribe leido en sinot_mensajes'
);

select is(
  (public.sinot_whatsapp_webhook_registrar(
    'hash-fallido-tardio', 'wamid.huerfano.001', 'fallido', '2026-12-18T15:06:00Z'::timestamptz, 'meta_131047'
  ) ->> 'estado_proceso'),
  'ignorado',
  'Un fallido tardío sobre un mensaje ya leido se marca ignorado'
);

select is(
  (select estado_meta from public.sinot_mensajes where id = (select id from t_msg)),
  'leido',
  'Un fallido tardío NO sobrescribe leido en sinot_mensajes'
);

select * from finish();
rollback;
