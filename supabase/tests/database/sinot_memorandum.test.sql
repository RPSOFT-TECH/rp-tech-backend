-- =========================================================
-- SINOT-S1-T10: memorándum en PDF y estados.
-- Se corre con: npx supabase test db
--
-- Comprueba:
--   - La plantilla lee trabajador, cargo, área, periodo, tardanzas,
--     avisos enviados y memorándum acumulado.
--   - Solo el Gerente Técnico genera el PDF y valida (art. 29.6).
--   - El SHA-256 y la ruta quedan guardados; el evento se registra.
--   - La entrega (coordinación) y el resultado (gerencia) avanzan el
--     estado y dejan su evento.
--   - La anulación recalcula el conteo y anula la tardanza.
--   - Técnico y coordinador no generan ni validan el PDF.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(29);

insert into public.empresas (nombre, ruc)
values ('Empresa Memorándum SINOT', '20999999911');
create temp table e on commit drop as
  select id from public.empresas where nombre = 'Empresa Memorándum SINOT';
grant select on e to authenticated;

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text,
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

select pg_temp.usuario('gerente-memo@sinot.test', 'gerente');
select pg_temp.usuario('coord-memo@sinot.test', 'coordinador');
select pg_temp.usuario('tec-memo@sinot.test', 'tecnico');

create temp table t_users on commit drop as
  select id, email from auth.users where email like '%@sinot.test';
grant select on t_users to authenticated;

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}' from e;

insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento)
select id, 'tardanza', v.vez, v.accion, 0
from e cross join (values (1, 'aviso'), (2, 'advertencia'), (3, 'memorandum'), (4, 'memorandum')) as v(vez, accion);

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
select id, 'memorandum',
       'Hola {{nombre}}, registraste tu {{vez}}. tardanza {{periodo}} el {{fecha}} a las {{hora}}. Se emitió el memorándum {{numero}}.'
from e;

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
select id, 'aviso', 'Hola {{nombre}}, aviso de tardanza {{fecha}}.' from e;

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, area, cargo, estado, aplica_reglamento
)
select id, 'Persona Memorandum', 'Memo', 'M01', 'soporte_tecnico', 'Técnico de campo', 'activa', true
from e;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, p.empresa_id, '+51900000901'
from public.asistencia_personas p
where p.empresa_id = (select id from e) and p.codigo_huellero = 'M01';

create temp table m on commit drop as
select gen_random_uuid() as memo_id, gen_random_uuid() as memo2_id, gen_random_uuid() as memo3_id,
       (select id from public.asistencia_personas
         where empresa_id = (select id from e) and codigo_huellero = 'M01') as persona_id;
grant select on m to authenticated;

-- Tardanza que origin? el memor?ndum (tercera del periodo).
insert into public.sinot_tardanzas (
  empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo, en_cliente, periodo, vez, accion, estado
)
select (select id from e), persona_id, date '2030-04-03', time '08:55:00', 10, 'leve',
       false, '2030-04', 3, 'memorandum', 'vigente'
from m;

-- Memor?ndum que se valida en esta prueba (debe existir antes del detalle por FK).
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select memo_id, (select id from e), 'MEM-2030-0003', m.persona_id, '2030-04', 3, 'por_validar',
       now() - interval '1 hour'
from m;

insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
select (select id from e), memo_id, t.id
from m
join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-03';

-- Dos memorándums previos: uno firme (cuenta) y uno sin efecto (no cuenta).
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select m.memo2_id, (select id from e), 'MEM-2030-0001', m.persona_id, '2030-04', 3, 'firme',
       now() - interval '1 day'
from m;

insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select gen_random_uuid(), (select id from e), 'MEM-2030-0002', m.persona_id, '2030-04', 3, 'sin_efecto',
       now() - interval '2 days'
from m;


-- Memorándum extra para anular.
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select memo3_id, (select id from e), 'MEM-2030-0004', m.persona_id, '2030-04', 4, 'por_validar',
       now() - interval '30 minutes'
from m;

-- Tardanza que originó el memorándum a anular (cuarta del periodo).
insert into public.sinot_tardanzas (
  empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo, en_cliente, periodo, vez, accion, estado
)
select (select id from e), persona_id, date '2030-04-10', time '09:20:00', 35, 'grave',
       false, '2030-04', 4, 'memorandum', 'vigente'
from m;

insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
select (select id from e), memo3_id, t.id
from m
join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-10';

-- Avisos ya enviados en el periodo (dos) y uno sin enviar (no debe salir).
insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor, enviado_en)
select (select id from e), m.persona_id, t.id, 'aviso', 'Aviso uno', '+51900000901', 'enviado', 'manual',
       now() - interval '3 days'
from m join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-03';

insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor, enviado_en)
select (select id from e), m.persona_id, t.id, 'advertencia', 'Advertencia dos', '+51900000901', 'enviado', 'manual',
       now() - interval '2 days'
from m join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-03';

insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor)
select (select id from e), m.persona_id, t.id, 'aviso', 'Aviso sin enviar', '+51900000901', 'por_aprobar', 'manual'
from m join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-03';

-- ---------------------------------------------------------
-- Gerente: datos de la plantilla
-- ---------------------------------------------------------
select pg_temp.como('gerente-memo@sinot.test');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'numero'),
  'MEM-2030-0003', 'La plantilla recibe el número del memorándum');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'total_tardanzas')::int,
  1, 'La tabla de tardanzas trae la tardanza del detalle');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'total_avisos')::int,
  2, 'La tabla de avisos trae solo los avisos enviados del periodo');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'numero_acumulado')::int,
  2, 'El acumulado cuenta firmes y el actual; no los sin efecto');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'vez_periodo')::int,
  3, 'La plantilla recibe la vez de la tardanza en el periodo');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) #>> '{persona,nombre}'),
  'Persona Memorandum', 'La plantilla recibe el nombre del trabajador');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) #>> '{persona,area}'),
  'soporte_tecnico', 'La plantilla recibe el área del trabajador');

-- El PDF ya se subió con la clave de servicio; aquí lo simula la
-- política de Storage del Gerente para comprobar ruta y rol.
select lives_ok(
  $$ insert into storage.objects (bucket_id, name)
     select 'sinot-documentos', (select id from e) || '/MEM-2030-0003.pdf' $$,
  'El Gerente sube el PDF a la carpeta de su empresa');

select public.sinot_memorandum_por_imprimir(
  (select memo_id from m),
  (select id from e) || '/MEM-2030-0003.pdf',
  repeat('a', 64)
);

select is(
  (select estado from public.sinot_memorandums where id = (select memo_id from m)),
  'por_imprimir', 'Validar deja el memorándum Por imprimir');

select is(
  (select validado_por from public.sinot_memorandums where id = (select memo_id from m)),
  (select id from t_users where email = 'gerente-memo@sinot.test'),
  'La validación guarda al Gerente Técnico');

select is(
  (select pdf_sha256 from public.sinot_memorandums where id = (select memo_id from m)),
  repeat('a', 64), 'La validación guarda el SHA-256 del PDF');

select ok(
  exists (
    select 1 from public.sinot_eventos
     where registro_id = (select memo_id from m)
       and accion = 'memorandum_por_imprimir'
       and usuario_id = (select id from t_users where email = 'gerente-memo@sinot.test')
  ), 'El cambio a Por imprimir queda en sinot_eventos con su usuario');

select ok(
  exists (
    select 1 from public.sinot_mensajes
     where memorandum_id = (select memo_id from m)
       and tipo = 'memorandum' and estado = 'por_aprobar'
       and telefono = '+51900000901'
       and position('{{' in texto) = 0
  ), 'Se prepara el mensaje de memorándum con teléfono y plantilla resuelta');

select throws_ok(
  $$ select public.sinot_memorandum_por_imprimir(
       (select memo_id from m),
       (select id from e) || '/MEM-2030-0003.pdf',
       repeat('a', 64)) $$,
  'P0001', null, 'Un memorándum validado no se vuelve a validar');

-- ---------------------------------------------------------
-- Coordinador y técnico no generan ni validan
-- ---------------------------------------------------------
select pg_temp.como('coord-memo@sinot.test');

select throws_ok(
  $$ select public.sinot_memorandum_datos((select memo_id from m)) $$,
  '42501', null, 'El Coordinador no genera el PDF del memorándum');

select throws_ok(
  $$ select public.sinot_memorandum_por_imprimir(
       (select memo_id from m),
       (select id from e) || '/MEM-2030-0003.pdf',
       repeat('a', 64)) $$,
  '42501', null, 'El Coordinador no valida el memorándum');

select pg_temp.como('tec-memo@sinot.test');

select is(
  (select count(*)::int from public.sinot_memorandums),
  0, 'El Técnico no lee ningún memorándum (RLS por rol)');

-- ---------------------------------------------------------
-- Entrega y resultado
-- ---------------------------------------------------------
select pg_temp.vuelve_a_postgres();
update public.sinot_memorandums set estado = 'impreso' where id = (select memo_id from m);
select pg_temp.como('coord-memo@sinot.test');

select lives_ok(
  $$ select public.sinot_memorandum_entregar((select memo_id from m), null, 'Testigo de recepción') $$,
  'Coordinación registra la entrega con testigo');

select is(
  (select estado from public.sinot_memorandums where id = (select memo_id from m)),
  'entregado', 'La entrega deja el memorándum Entregado');

select ok(
  (select entregado_en is not null from public.sinot_memorandums where id = (select memo_id from m)),
  'La entrega guarda la fecha y hora de recepción');

select throws_ok(
  $$ select public.sinot_memorandum_resultado((select memo_id from m), 'firme', 'Explicación') $$,
  '42501', null, 'El Coordinador no registra el resultado');

select pg_temp.como('gerente-memo@sinot.test');

select lives_ok(
  $$ select public.sinot_memorandum_resultado(
       (select memo_id from m), 'firme', 'Explicación presentada por escrito') $$,
  'El Gerente registra el resultado Firme');

select is(
  (select estado from public.sinot_memorandums where id = (select memo_id from m)),
  'firme', 'El resultado deja el memorándum Firme');

-- ---------------------------------------------------------
-- Anulación: anula la tardanza, recalcula el conteo y deja evento
-- ---------------------------------------------------------
select lives_ok(
  $$ select public.sinot_memorandum_anular((select memo3_id from m), 'Error del registro de asistencia') $$,
  'El Gerente anula un memorándum antes de imprimir');

select is(
  (select estado from public.sinot_memorandums where id = (select memo3_id from m)),
  'anulado', 'La anulación deja el memorándum Anulado');

select is(
  (select estado from public.sinot_tardanzas where persona_id = (select persona_id from m)
     and fecha = date '2030-04-10'),
  'anulada', 'La anulación anula la tardanza que originó el memorándum');

select ok(
  (select vez is null and accion = 'ninguna' from public.sinot_tardanzas
     where persona_id = (select persona_id from m) and fecha = date '2030-04-10'),
  'La anulación limpia la vez y la acción de la tardanza');

select is(
  (select count(*)::int from public.sinot_eventos where registro_id = (select memo3_id from m)
     and accion = 'memorandum_anulado'),
  1, 'La anulación queda en sinot_eventos');

select is(
  (select count(*)::int from public.sinot_eventos
     where registro_id = (select memo_id from m)
       and accion in ('memorandum_por_imprimir', 'memorandum_entregado', 'memorandum_firme')),
  3, 'Cada cambio de estado del memorándum tiene su evento');

select * from finish();
rollback;
