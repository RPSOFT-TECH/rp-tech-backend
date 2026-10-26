-- =========================================================
-- Pruebas de permisos base (roles y perfiles).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

-- Simula una sesión del usuario con ese correo.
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

-- 1. Los seeds crearon los 6 usuarios y el trigger, sus perfiles con rol
select is(
  (select count(*)::int
   from public.perfiles p
   join public.roles r on r.id = p.rol_id
   where p.email like '%@rptech.test'),
  6, 'Hay 6 perfiles de prueba con rol');

-- 2 a 4. Técnico: lee roles, pero no los crea ni los modifica
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.roles), 5, 'Técnico lee los 5 roles');
select throws_ok(
  $$ insert into public.roles (codigo, nombre) values ('hack', 'Hack') $$,
  '42501', null, 'Técnico no puede crear roles');
update public.roles set nombre = 'Cambiado';
select pg_temp.como('admin@rptech.test');
select is((select count(*)::int from public.roles where nombre = 'Cambiado'), 0,
  'El intento del técnico de modificar roles no cambió nada');

-- 5 y 6. Ventas (rol inactivo): sin rol y sin acceso
select pg_temp.como('ventas@rptech.test');
select is(public.rol_actual(), null, 'Ventas no tiene rol activo');
select is((select count(*)::int from public.roles), 0, 'Ventas no ve ningún rol');

-- 7. Administrador: sí gestiona
select pg_temp.como('admin@rptech.test');
select lives_ok(
  $$ update public.roles set nombre = 'Ventas y Comercial' where codigo = 'ventas' $$,
  'Administrador puede modificar roles');

select * from finish();
rollback;
