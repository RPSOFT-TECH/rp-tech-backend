-- =========================================================
-- SINOT-S1-T09: mensajes de WhatsApp.
-- Se corre con: npx supabase test db
--
-- Comprueba:
--   - Aprobar un mensaje por_aprobar lo pasa a por_enviar.
--   - Aprobar dos veces es un error de estado (no idempotente).
--   - Marcar enviado dos veces no cambia enviado_en ni enviado_por;
--     la segunda devuelve ok:false, motivo:'ya_enviado'.
--   - Un mensaje enviado no se puede anular.
--   - Un mensaje sin teléfono queda en la bandeja con sin_telefono
--     en true y telefono nulo.
--   - El técnico no aprueba mensajes.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(17);

insert into public.empresas (nombre, ruc)
values ('Empresa WhatsApp SINOT', '20999999913');
create temp table e on commit drop as
  select id from public.empresas where nombre = 'Empresa WhatsApp SINOT';
grant select on e to authenticated;

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object(
      'sub', (select id from auth.users where email = p_email),
      'role', 'authenticated'
    )::text,
    true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create or replace function pg_temp.usuario(p_email text, p_rol text) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', p_email,
          extensions.crypt('x', extensions.gen_salt('bf')), now(),
          jsonb_build_object('provider', 'email', 'empresa_id', (select id from e)),
          jsonb_build_object('nombre_completo', 'Usuario ' || p_rol), now(), now(), '', '', '', '');
  insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
  values ((select id from e), v_id, (select id from public.roles where codigo = p_rol),
          (now() at time zone 'America/Lima')::date - 1);
  return v_id;
end;
$$;

select pg_temp.usuario('gerente-wa@sinot.test', 'gerente');
select pg_temp.usuario('tec-wa@sinot.test', 'tecnico');

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
from e;

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento
)
select id, 'Persona WA Uno', 'WA1', 'W01', 'activa', true from e;

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento
)
select id, 'Persona WA Dos', 'WA2', 'W02', 'activa', true from e;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, p.empresa_id, '+51900001001'
from public.asistencia_personas p
where p.empresa_id = (select id from e) and p.codigo_huellero = 'W01';

create temp table m on commit drop as
select
  gen_random_uuid() as msg_aprobar,
  gen_random_uuid() as msg_doble,
  gen_random_uuid() as msg_marcar,
  gen_random_uuid() as msg_anular,
  gen_random_uuid() as msg_fallido,
  gen_random_uuid() as msg_sin_tel,
  (select p.id from public.asistencia_personas p
    where p.empresa_id = (select id from e) and p.codigo_huellero = 'W01') as persona_con_tel,
  (select p.id from public.asistencia_personas p
    where p.empresa_id = (select id from e) and p.codigo_huellero = 'W02') as persona_sin_tel;
grant select on m to authenticated;

insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select msg_aprobar, (select id from e), persona_con_tel, 'aviso',
       'Hola WA1, aviso aprobado.', '+51900001001', 'por_aprobar', 'manual'
from m;

insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select msg_doble, (select id from e), persona_con_tel, 'aviso',
       'Hola WA1, aviso doble.', '+51900001001', 'por_aprobar', 'manual'
from m;

insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select msg_marcar, (select id from e), persona_con_tel, 'aviso',
       'Hola WA1, aviso enviado.', '+51900001001', 'por_enviar', 'manual'
from m;

insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select msg_anular, (select id from e), persona_con_tel, 'aviso',
       'Hola WA1, aviso por anular.', '+51900001001', 'por_enviar', 'manual'
from m;

insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select msg_fallido, (select id from e), persona_con_tel, 'aviso',
       'Hola WA1, aviso con fallo.', '+51900001001', 'por_enviar', 'manual'
from m;

-- Mensaje sin teléfono: la bandeja debe mostrar el aviso.
insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select msg_sin_tel, (select id from e), persona_sin_tel, 'aviso',
       'Hola WA2, sin teléfono.', null, 'por_aprobar', 'manual'
from m;

insert into public.sinot_mensajes (
  id, empresa_id, persona_id, tipo, texto, telefono, estado, proveedor
)
select gen_random_uuid(), (select id from e), persona_con_tel, 'aviso',
       'Hola WA1, mensaje para el técnico.', '+51900001001', 'por_aprobar', 'manual'
from m;

-- ---------------------------------------------------------
-- 1. Aprobar
-- ---------------------------------------------------------
select pg_temp.como('gerente-wa@sinot.test');

select is(
  public.sinot_mensaje_aprobar((select msg_aprobar from m)) ->> 'ok',
  'true',
  'Aprobar un mensaje por_aprobar devuelve ok'
);

select is(
  (select estado from public.sinot_mensajes where id = (select msg_aprobar from m)),
  'por_enviar',
  'Aprobar deja el mensaje en por_enviar'
);

-- ---------------------------------------------------------
-- 2. Aprobar dos veces: error de estado
-- ---------------------------------------------------------
select public.sinot_mensaje_aprobar((select msg_doble from m));

select throws_ok(
  $$ select public.sinot_mensaje_aprobar((select msg_doble from m)) $$,
  'P0001', null,
  'Aprobar dos veces el mismo mensaje da error de estado'
);

-- ---------------------------------------------------------
-- 3. Marcar enviado: la segunda vez no cambia la marca
-- ---------------------------------------------------------
select is(
  public.sinot_mensaje_marcar(
    (select msg_marcar from m), 'enviado', 'wamid-1', null
  ) ->> 'ok',
  'true',
  'Marcar enviado por primera vez devuelve ok'
);

select pg_temp.vuelve_a_postgres();
create temp table snap on commit drop as
  select enviado_en, enviado_por
    from public.sinot_mensajes
   where id = (select msg_marcar from m);
grant select on snap to authenticated;

select pg_temp.como('gerente-wa@sinot.test');

select is(
  public.sinot_mensaje_marcar(
    (select msg_marcar from m), 'enviado', 'wamid-2', null
  ) ->> 'motivo',
  'ya_enviado',
  'Marcar enviado dos veces devuelve motivo ya_enviado'
);

select is(
  (select enviado_en::text from public.sinot_mensajes where id = (select msg_marcar from m)),
  (select enviado_en::text from snap),
  'La segunda marca no cambia enviado_en'
);

select is(
  (select enviado_por::text from public.sinot_mensajes where id = (select msg_marcar from m)),
  (select enviado_por::text from snap),
  'La segunda marca no cambia enviado_por'
);

-- ---------------------------------------------------------
-- 4. Un mensaje enviado no se anula
-- ---------------------------------------------------------
select throws_ok(
  $$ select public.sinot_mensaje_anular((select msg_marcar from m), 'Intento sobre enviado') $$,
  'P0001', null,
  'Un mensaje enviado no se puede anular'
);

select is(
  public.sinot_mensaje_anular((select msg_anular from m), 'Solicitud del gerente') ->> 'ok',
  'true',
  'Un mensaje por_enviar se puede anular'
);

select is(
  (select error from public.sinot_mensajes where id = (select msg_anular from m)),
  'Solicitud del gerente',
  'La anulación guarda el motivo en error'
);

-- ---------------------------------------------------------
-- 5. Bandeja: mensaje sin teléfono
-- ---------------------------------------------------------
select is(
  (select elem ->> 'sin_telefono'
     from jsonb_array_elements(public.sinot_mensajes_bandeja(null)) elem
    where elem ->> 'id' = (select msg_sin_tel from m)::text),
  'true',
  'El mensaje sin teléfono aparece en la bandeja con sin_telefono'
);

select ok(
  (select (elem ->> 'telefono') is null
     from jsonb_array_elements(public.sinot_mensajes_bandeja(null)) elem
    where elem ->> 'id' = (select msg_sin_tel from m)::text),
  'El mensaje sin teléfono aparece en la bandeja con telefono nulo'
);

select ok(
  not exists (
    select 1
      from jsonb_array_elements(public.sinot_mensajes_bandeja(null)) elem
     where elem ->> 'id' = (select msg_marcar from m)::text
  ),
  'La bandeja ya no lista el mensaje enviado'
);

select is(
  public.sinot_mensaje_texto((select msg_sin_tel from m)),
  'Hola WA2, sin teléfono.',
  'El texto del mensaje se devuelve resuelto para el enlace manual'
);

-- ---------------------------------------------------------
-- 6. Fallo del proveedor
-- ---------------------------------------------------------
select is(
  public.sinot_mensaje_marcar(
    (select msg_fallido from m), 'fallido', null, 'Sin red'
  ) ->> 'error',
  'Sin red',
  'Marcar fallido guarda el detalle en error'
);

select is(
  (select estado from public.sinot_mensajes where id = (select msg_fallido from m)),
  'fallido',
  'Marcar fallido deja el mensaje en fallido'
);

-- ---------------------------------------------------------
-- 7. El técnico no aprueba
-- ---------------------------------------------------------
select pg_temp.como('tec-wa@sinot.test');

select throws_ok(
  $$ select public.sinot_mensaje_aprobar(
       (select id from public.sinot_mensajes
         where texto = 'Hola WA1, mensaje para el técnico.')) $$,
  '42501', null,
  'El técnico no puede aprobar mensajes'
);

select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
