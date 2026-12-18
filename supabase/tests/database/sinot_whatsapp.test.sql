begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(15);

create or replace function pg_temp.como_sinot(p_empresa uuid, p_rol text, p_email text)
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object(
      'sub', (select id from auth.users where email = p_email),
      'role', 'authenticated',
      'empresa_id', p_empresa,
      'role_app', p_rol
    )::text,
    true
  );
  perform set_config('request.jwt.claim.empresa_id', p_empresa::text, true);
  perform set_config('request.jwt.claim.role_app', p_rol, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

insert into public.empresas (nombre, ruc)
values ('SINOT WhatsApp 0009', '20988888881');

create temporary table t_ctx on commit drop as
select
  (select id from public.empresas where nombre = 'SINOT WhatsApp 0009') as empresa,
  (select id from auth.users where email = 'coordinador@rptech.test') as coord_uid;

insert into public.sinot_configuracion (empresa_id, modo_envio, proveedor_whatsapp, whatsapp_modo_prueba, whatsapp_destinos_prueba)
select empresa, 'revision', 'api_meta', true, array['51987654321'] from t_ctx;

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla, plantilla_meta_nombre, plantilla_meta_idioma, plantilla_meta_variables)
select empresa, 'aviso',
  'Aviso {{nombre}} {{fecha}} {{hora}} {{minutos}} {{tramo}} {{vez}} {{periodo}}',
  'sinot_aviso_tardanza', 'es_PE',
  array['nombre','fecha','hora','minutos','tramo','vez','periodo']
from t_ctx;

insert into public.asistencia_personas
  (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento)
select empresa, 'Persona WA', 'Persona WA', 'WA-0009-01', 'activa', true from t_ctx;

create temporary table t_persona on commit drop as
select id from public.asistencia_personas where codigo_huellero = 'WA-0009-01';

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select (select id from t_persona), empresa, '+51987654321' from t_ctx;

insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor, parametros_meta)
select empresa, (select id from t_persona), 'aviso', 'Hola prueba', '+51987654321', 'por_aprobar', 'api_meta',
  '{"nombre":"Persona WA","fecha":"2026-12-18","hora":"08:10","minutos":"10","tramo":"leve","vez":"1","periodo":"del mes"}'::jsonb
from t_ctx;
insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor, parametros_meta)
select empresa, (select id from t_persona), 'aviso', 'Hola no autorizado', '+51911111111', 'por_enviar', 'api_meta',
  '{"nombre":"Persona WA","fecha":"2026-12-18","hora":"08:10","minutos":"10","tramo":"leve","vez":"1","periodo":"del mes"}'::jsonb
from t_ctx;
insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor, parametros_meta)
select empresa, (select id from t_persona), 'aviso', 'Hola invalido', '123', 'por_enviar', 'api_meta',
  '{"nombre":"Persona WA","fecha":"2026-12-18","hora":"08:10","minutos":"10","tramo":"leve","vez":"1","periodo":"del mes"}'::jsonb
from t_ctx;
insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor, parametros_meta)
select empresa, (select id from t_persona), 'aviso', 'Hola incierto', '+51987654321', 'por_enviar', 'api_meta',
  '{"nombre":"Persona WA","fecha":"2026-12-18","hora":"08:10","minutos":"10","tramo":"leve","vez":"1","periodo":"del mes"}'::jsonb
from t_ctx;

create temporary table t_msg on commit drop as
select id, texto, estado from public.sinot_mensajes where empresa_id = (select empresa from t_ctx);
grant select on t_ctx, t_persona, t_msg to authenticated;

-- 1) RLS: anon no puede leer
select set_config('role', 'anon', true);
select is((select count(*)::int from public.sinot_mensajes), 0, 'anon no lee sinot_mensajes (RLS)');

-- 2) coordinador aprueba
select pg_temp.como_sinot((select empresa from t_ctx), 'coordinador', 'coordinador@rptech.test');
select is(
  public.sinot_mensaje_aprobar((select id from t_msg where texto = 'Hola prueba')) ->> 'estado',
  'por_enviar',
  'Coordinacion aprueba mensaje por_aprobar'
);

-- 3) coordinador NO puede update directo
select throws_ok(
  $$update public.sinot_mensajes set estado='enviado' where texto='Hola prueba'$$,
  '42501',
  null,
  'Coordinacion no puede UPDATE directo en sinot_mensajes (solo RPC)'
);

-- 4) tecnico no puede aprobar
select pg_temp.como_sinot((select empresa from t_ctx), 'tecnico', 'tecnico@rptech.test');
select throws_ok(
  format($$select public.sinot_mensaje_aprobar(%L::uuid)$$, (select id from t_msg where texto = 'Hola prueba')),
  '42501',
  null,
  'Tecnico no puede aprobar mensajes SINOT'
);

-- 5) normalizacion telefono
select is(public.sinot_normalizar_telefono('987654321'), '51987654321', 'Normaliza 9 digitos Peru a 51987654321');
select is(public.sinot_normalizar_telefono('123'), null, 'Telefono invalido normaliza a null');

-- 6) lista blanca max 5 (constraint config)
select throws_ok(
  $sql$
    insert into public.sinot_configuracion (empresa_id, whatsapp_destinos_prueba)
    values ('00000000-0000-0000-0000-000000000000', array['51900000001','51900000002','51900000003','51900000004','51900000005','51900000006'])
  $sql$,
  '23514',
  null,
  'Lista blanca de destinos de prueba rechaza mas de 5'
);

select set_config('role', 'postgres', true);

-- 7) destino no autorizado (lista blanca fail-closed)
select throws_ok(
  format($$select public.sinot_mensaje_reclamar_envio(%L::uuid, %L::uuid, %L::uuid, 'k-noauth')$$,
    (select empresa from t_ctx), (select id from t_msg where texto = 'Hola no autorizado'), (select coord_uid from t_ctx)),
  '42501',
  null,
  'Destino fuera de lista blanca falla (fail-closed)'
);

-- 8) telefono invalido
select throws_ok(
  format($$select public.sinot_mensaje_reclamar_envio(%L::uuid, %L::uuid, %L::uuid, 'k-bad')$$,
    (select empresa from t_ctx), (select id from t_msg where texto = 'Hola invalido'), (select coord_uid from t_ctx)),
  '22023',
  null,
  'Telefono invalido es rechazado al reclamar'
);

-- 9) reclamo valido -> enviando
select is(
  (public.sinot_mensaje_reclamar_envio(
    (select empresa from t_ctx),
    (select id from t_msg where texto = 'Hola prueba'),
    (select coord_uid from t_ctx),
    'k-ok-1'
  ) ->> 'estado'),
  'enviando',
  'Reclamo valido pasa a enviando (api_meta)'
);

-- 10) segundo reclamo concurrente bloqueado
select throws_ok(
  format($$select public.sinot_mensaje_reclamar_envio(%L::uuid, %L::uuid, %L::uuid, 'k-ok-2')$$,
    (select empresa from t_ctx), (select id from t_msg where texto = 'Hola prueba'), (select coord_uid from t_ctx)),
  'P0001',
  null,
  'Segundo reclamo concurrente bloqueado (enviando)'
);

-- 11) finalizar enviado guarda id_externo
select is(
  (public.sinot_mensaje_finalizar_envio(
    (select empresa from t_ctx),
    (select id from t_msg where texto = 'Hola prueba'),
    'k-ok-1',
    'enviado',
    'wamid.TEST.123',
    null
  ) ->> 'estado'),
  'enviado',
  'Finalizar envio marca enviado con id_externo'
);

-- 12) no reenviar si ya tiene id_externo
select throws_ok(
  format($$select public.sinot_mensaje_reclamar_envio(%L::uuid, %L::uuid, %L::uuid, 'k-ok-3')$$,
    (select empresa from t_ctx), (select id from t_msg where texto = 'Hola prueba'), (select coord_uid from t_ctx)),
  'P0001',
  null,
  'No se reenvia: ya tiene id_externo / ya enviado'
);

-- 13) misma clave idempotencia -> ya_procesado
select is(
  (public.sinot_mensaje_reclamar_envio(
    (select empresa from t_ctx),
    (select id from t_msg where texto = 'Hola prueba'),
    (select coord_uid from t_ctx),
    'k-ok-1'
  ) ->> 'ya_procesado')::boolean,
  true,
  'Misma clave idempotencia devuelve ya_procesado'
);

-- 14) finalizar como incierto (timeout/red) marca estado incierto
select is(
  (public.sinot_mensaje_finalizar_envio(
    (select empresa from t_ctx),
    (select id from (select public.sinot_mensaje_reclamar_envio(
      (select empresa from t_ctx),
      (select id from t_msg where texto = 'Hola incierto'),
      (select coord_uid from t_ctx),
      'k-inc-1'
    ) as r) s, public.sinot_mensajes m where m.texto='Hola incierto' limit 1),
    'k-inc-1',
    'incierto',
    null,
    'timeout_contactando_meta'
  ) ->> 'estado'),
  'incierto',
  'Finalizar incierto marca estado incierto (requiere verificacion)'
);

-- 15) mensaje incierto no se puede reclamar de nuevo (debe reconciliarse)
select throws_ok(
  format($$select public.sinot_mensaje_reclamar_envio(%L::uuid, %L::uuid, %L::uuid, 'k-inc-2')$$,
    (select empresa from t_ctx), (select id from t_msg where texto = 'Hola incierto'), (select coord_uid from t_ctx)),
  'P0001',
  null,
  'Mensaje incierto no se reclama automaticamente (requiere conciliacion)'
);

select * from finish();
rollback;
