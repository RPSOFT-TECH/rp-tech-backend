-- =========================================================
-- Pruebas del correo de envío configurable por empresa.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(15);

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

create temp table emp on commit drop as select nombre, id from public.empresas;
grant select on emp to authenticated;

-- 1-3. Solo el Gerente de la empresa (o el superadmin) la configura
select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), 'smtp.gmail.com', 465, 'a@b.com', 'RP <a@b.com>', null, 'clave') $$,
  '42501', null, 'El Coordinador no configura el correo');

select pg_temp.como('gerente@rptech.test');
select throws_ok(
  $$ select public.guardar_correo_config((select id from emp where nombre = 'Otra Empresa Demo'), 'smtp.gmail.com', 465, 'a@b.com', 'RP <a@b.com>', null, 'clave') $$,
  '42501', null, 'El Gerente no configura el correo de otra empresa');

select is(
  (select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), ' smtp.gmail.com ', 465, 'reportes@rptech.test', 'RP Tech <reportes@rptech.test>', 'oficina@rptech.test', 'clave-secreta') ->> 'tiene_clave'),
  'true', 'El Gerente guarda el correo con contraseña');

-- 4-6. La app nunca recibe la contraseña ni lee la tabla
select is(
  (select public.correo_config((select id from emp where nombre = 'RP Tech Demo')) ? 'clave'),
  false, 'correo_config no devuelve la contraseña');
select is(
  (select public.correo_config((select id from emp where nombre = 'RP Tech Demo')) ->> 'host'),
  'smtp.gmail.com', 'El servidor se guarda sin espacios');
select throws_ok(
  $$ select * from public.config_correo $$,
  '42501', null, 'La tabla no se lee directo desde la app');
select throws_ok(
  $$ select public.correo_config_envio((select id from emp where nombre = 'RP Tech Demo')) $$,
  '42501', null, 'La app no puede pedir la configuración con contraseña');

-- 7. La contraseña está cifrada y la Edge Function la obtiene
select pg_temp.vuelve_a_postgres();
select is(
  (select public.correo_config_envio((select id from emp where nombre = 'RP Tech Demo')) ->> 'clave'),
  'clave-secreta', 'La función de envío lee la contraseña desde Vault');

-- 8-9. Guardar sin contraseña la conserva; con '' la borra
select pg_temp.como('gerente@rptech.test');
select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), 'smtp.gmail.com', 587, 'reportes@rptech.test', 'RP Tech <reportes@rptech.test>', null, null);
select pg_temp.vuelve_a_postgres();
select is(
  (select public.correo_config_envio((select id from emp where nombre = 'RP Tech Demo')) ->> 'clave'),
  'clave-secreta', 'Si no se envía contraseña se conserva la guardada');
select pg_temp.como('gerente@rptech.test');
select is(
  (select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), 'smtp.gmail.com', 587, 'reportes@rptech.test', 'RP Tech <reportes@rptech.test>', null, '') ->> 'tiene_clave'),
  'false', 'Con contraseña vacía se borra');

-- 10-12. Validaciones
select throws_ok(
  $$ select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), '', 465, null, 'RP <a@b.com>', null, null) $$,
  'P0001', 'Indica el servidor de correo (por ejemplo smtp.gmail.com)', 'Pide el servidor');
select throws_ok(
  $$ select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), 'smtp.gmail.com', 465, null, 'RP Tech', null, null) $$,
  'P0001', null, 'El remitente necesita un correo');
select throws_ok(
  $$ select public.guardar_correo_config((select id from emp where nombre = 'RP Tech Demo'), 'smtp.gmail.com', 70000, null, 'RP <a@b.com>', null, null) $$,
  'P0001', null, 'Rechaza un puerto inválido');

-- 13-14. Quitar la configuración propia
select lives_ok(
  $$ select public.quitar_correo_config((select id from emp where nombre = 'RP Tech Demo')) $$,
  'El Gerente quita la configuración propia');
select is(
  public.correo_config((select id from emp where nombre = 'RP Tech Demo')),
  null, 'Sin configuración propia vuelve a los secretos de Supabase');

select * from finish();
rollback;
