-- =========================================================
-- Corrección de un reporte histórico desde RP-TECH (editar_historico).
-- El Gerente, el Coordinador y el superadmin de la empresa corrigen lo
-- que se leyó del papel; cada cambio queda en "ediciones" con quién,
-- cuándo, el valor anterior y el nuevo. Lo que envió SIREP sigue en
-- datos_originales y una reimportación no pisa lo corregido.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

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

create or replace function pg_temp.como_servidor() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
end;
$$;

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create temp table emp on commit drop as select nombre, id from public.empresas;
create temp table res (clave text primary key, valor jsonb) on commit drop;
grant select on emp, res to authenticated, service_role;
grant insert, select on res to service_role;

create temp table envio on commit drop as select jsonb_build_object(
  'version', 1,
  'sirep_id', '7a1c2e3f-0000-4c1e-8a5f-2d4b6c8e0f99',
  'numero_talonario', '000958',
  'fecha', '2026-10-12',
  'cliente_texto', 'Abel Cotrina',
  'equipo_texto', 'Subli 4HD',
  'tecnico_texto', 'Fabian Hidalgo',
  'motivo', 'Instalacion.',
  'procedimiento', 'Se realizo la instalacion correspondiente',
  'hora_llegada', '10:00', 'hora_salida', '18:00',
  'garantia', 'sin_dato', 'facturado', 'sin_dato',
  'revisado_por', 'Bandeja SIREP', 'revisado_en', '2026-11-16T10:30:00-05:00',
  'datos_originales', jsonb_build_object('nombre_archivo', 'COORP.LOTE_03.pdf'),
  'escaneo_sha256', repeat('b', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 1
) as d;
grant select on envio to service_role;

select pg_temp.como_servidor();
insert into res select 'id', to_jsonb(public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'), (select d from envio), 'x/958.pdf') ->> 'id');
select pg_temp.vuelve_a_postgres();

create temp table rid on commit drop as select (valor #>> '{}')::uuid as id from res where clave = 'id';
grant select on rid to authenticated, service_role;

-- 1. El Coordinador agrega la dirección y el teléfono que faltaban.
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ select public.editar_historico((select id from rid),
       '{"direccion_texto": "Lucanas - Gamarra - La Victoria", "telefono_texto": "999 111 222"}'::jsonb) $$,
  'El Coordinador corrige campos vacíos del reporte');
select pg_temp.vuelve_a_postgres();

-- 2-3. Los valores se guardan.
select is((select direccion_texto from public.reportes_historicos where id = (select id from rid)),
  'Lucanas - Gamarra - La Victoria', 'Se guarda la dirección');
select is((select telefono_texto from public.reportes_historicos where id = (select id from rid)),
  '999 111 222', 'Se guarda el teléfono');

-- 4-6. Queda la historia: un registro por campo, con el valor anterior y quién.
select is((select jsonb_array_length(ediciones) from public.reportes_historicos where id = (select id from rid)),
  2, 'Cada campo cambiado queda en ediciones');
select ok((select ediciones @> jsonb_build_array(jsonb_build_object(
    'campo', 'direccion_texto', 'antes', null, 'despues', 'Lucanas - Gamarra - La Victoria'))
  from public.reportes_historicos where id = (select id from rid)),
  'La edición guarda el valor anterior y el nuevo');
select is((select editado_por from public.reportes_historicos where id = (select id from rid)),
  (select id from auth.users where email = 'coordinador@rptech.test'), 'Queda quién editó');

-- 7. Un campo con el mismo valor no genera registro.
select pg_temp.como('gerente@rptech.test');
select public.editar_historico((select id from rid), '{"motivo": "Instalacion.", "conclusion": "Máquina operativa"}'::jsonb);
select pg_temp.vuelve_a_postgres();
select is((select jsonb_array_length(ediciones) from public.reportes_historicos where id = (select id from rid)),
  3, 'Solo se registra lo que de verdad cambió');

-- 8. Vaciar un campo con null también se puede.
select pg_temp.como('gerente@rptech.test');
select public.editar_historico((select id from rid), '{"conclusion": null}'::jsonb);
select pg_temp.vuelve_a_postgres();
select is((select conclusion from public.reportes_historicos where id = (select id from rid)),
  null, 'Se puede vaciar un campo');

-- 9-11. Tipos: fecha, hora, número y opciones cerradas.
select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ select public.editar_historico((select id from rid),
       '{"fecha": "2026-10-13", "hora_salida": "17:30", "horas": 7.5, "estado_equipo": "operativo", "garantia": "no", "firma_cliente_presente": true}'::jsonb) $$,
  'Se corrigen fecha, hora, número, opción y sí/no');
select throws_ok(
  $$ select public.editar_historico((select id from rid), '{"estado_equipo": "roto"}'::jsonb) $$,
  '23514', null, 'Una opción fuera de la lista no se acepta');
select throws_ok(
  $$ select public.editar_historico((select id from rid), '{"fecha": "13/10/2026x"}'::jsonb) $$,
  '22007', null, 'Una fecha inválida no se acepta');
select pg_temp.vuelve_a_postgres();

-- 12. Un campo que no se edita (vínculos, escaneo, SIREP) se rechaza.
select pg_temp.como('gerente@rptech.test');
select throws_ok(
  $$ select public.editar_historico((select id from rid), '{"escaneo_ruta": "otra.pdf"}'::jsonb) $$,
  '22023', null, 'Solo se editan los datos leídos del papel');
select pg_temp.vuelve_a_postgres();

-- 13. El talonario no puede repetirse en la empresa.
select pg_temp.como_servidor();
select public.importar_historico((select id from emp where nombre = 'RP Tech Demo'),
  (select d || jsonb_build_object('sirep_id', '7a1c2e3f-0000-4c1e-8a5f-2d4b6c8e0f98', 'numero_talonario', '000959',
     'escaneo_sha256', repeat('c', 64)) from envio), 'x/959.pdf');
select pg_temp.como('gerente@rptech.test');
select throws_ok(
  $$ select public.editar_historico((select id from rid), '{"numero_talonario": "000959"}'::jsonb) $$,
  '23505', null, 'No se repite un talonario de la empresa');
select pg_temp.vuelve_a_postgres();

-- 14-17. Quién no puede: Consulta, Técnico, otra empresa y escribir directo.
select pg_temp.como('consulta@rptech.test');
select throws_ok($$ select public.editar_historico((select id from rid), '{"tinta": "x"}'::jsonb) $$,
  '42501', null, 'Consulta no edita');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.editar_historico((select id from rid), '{"tinta": "x"}'::jsonb) $$,
  '42501', null, 'El técnico no edita');
select pg_temp.como('coordinador@otra.test');
select throws_ok($$ select public.editar_historico((select id from rid), '{"tinta": "x"}'::jsonb) $$,
  '42501', null, 'Un coordinador de otra empresa no edita');
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ update public.reportes_historicos set tinta = 'x' where id = (select id from rid) $$,
  '42501', null, 'Nadie escribe directo en la tabla');
select pg_temp.vuelve_a_postgres();

-- 18. El candado sigue: ni el servidor cambia datos leídos fuera de editar_historico.
select throws_ok($$ update public.reportes_historicos set tinta = 'x' where id = (select id from rid) $$,
  '42501', null, 'El reporte sigue cerrado fuera de la edición');

-- 19-20. Reimportar desde SIREP no pisa lo corregido, y lo original sigue guardado.
select pg_temp.como_servidor();
select is(public.importar_historico((select id from emp where nombre = 'RP Tech Demo'),
  (select d from envio), 'x/958.pdf') ->> 'resultado', 'ya_existia', 'Reimportar responde ya_existia');
select pg_temp.vuelve_a_postgres();
select is((select direccion_texto from public.reportes_historicos where id = (select id from rid)),
  'Lucanas - Gamarra - La Victoria', 'La corrección no se pierde al reimportar');

select * from finish();
rollback;
