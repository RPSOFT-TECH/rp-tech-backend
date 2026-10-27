-- =========================================================
-- Pruebas de permisos: multiempresa y roles con vigencia.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

-- Ids de los usuarios, leídos antes de cambiar de rol.
create temp table ids on commit drop as select email, id from auth.users;
grant select on ids to authenticated;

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

-- 1-2. Datos de prueba
select is((select count(*)::int from public.empresas), 2, 'Hay 2 empresas de prueba');
select is((select count(*)::int from public.perfiles where email like '%.test'), 9, 'Hay 9 perfiles de prueba');

-- 3-4. Técnico: rol vigente, pero no crea roles
select pg_temp.como('tecnico1@rptech.test');
select ok(public.tiene_rol('tecnico'), 'tecnico1 tiene el rol técnico vigente');
select throws_ok(
  $$ insert into public.roles (codigo, nombre) values ('hack', 'Hack') $$,
  '42501', null, 'Un técnico no puede crear roles');

-- 5-6. Ventas: rol inactivo, sin acceso
select pg_temp.como('ventas@rptech.test');
select ok(not public.tiene_algun_rol(), 'Ventas no tiene rol vigente (rol inactivo)');
select is((select count(*)::int from public.empresas), 0, 'Ventas no ve ningún dato');

-- 7-8. Coordinador anterior: asignación vencida ayer, sin acceso
select pg_temp.como('coordinador.anterior@rptech.test');
select ok(not public.tiene_algun_rol(), 'Un rol con fecha de fin vencida no da acceso');
select is((select count(*)::int from public.roles), 0, 'El coordinador anterior no ve ningún dato');

-- 9-10. Otra empresa: no ve datos de RP Tech Demo
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.perfiles where email like '%@rptech.test'), 0,
  'Un usuario no ve perfiles de otra empresa');
select is((select count(*)::int from public.empresas), 1, 'Un usuario solo ve su propia empresa');

-- 11. Superadmin: ve todas las empresas
select pg_temp.como('superadmin@rptech.test');
select is((select count(*)::int from public.empresas), 2, 'El superadmin ve las dos empresas');

-- 12-14. Gerente: asigna roles solo en su empresa y nunca superadmin
select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ insert into public.usuario_roles (perfil_id, rol_id)
     values ((select id from ids where email = 'tecnico2@rptech.test'),
             (select id from public.roles where codigo = 'consulta')) $$,
  'El gerente asigna un rol a un usuario de su empresa');
select throws_ok(
  $$ insert into public.usuario_roles (perfil_id, rol_id)
     values ((select id from ids where email = 'coordinador@otra.test'),
             (select id from public.roles where codigo = 'consulta')) $$,
  '42501', null, 'El gerente no asigna roles en otra empresa');
select throws_ok(
  $$ insert into public.usuario_roles (perfil_id, rol_id)
     values ((select id from ids where email = 'tecnico2@rptech.test'),
             (select id from public.roles where codigo = 'superadmin')) $$,
  '42501', null, 'El gerente no puede asignar el rol superadmin');

select * from finish();
rollback;
