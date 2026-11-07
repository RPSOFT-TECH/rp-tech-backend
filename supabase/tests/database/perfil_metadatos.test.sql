-- =========================================================
-- Pruebas: el perfil se crea aunque empresa_id llegue después
-- del INSERT en auth.users (como hace Auth en la nube).
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

create temp table emp on commit drop as select nombre, id from public.empresas;

-- 1-2. Como Auth en la nube: INSERT sin empresa, luego UPDATE con empresa
select lives_ok(
  $$ insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
     values ('00000000-0000-0000-0000-000000000000', '11111111-0000-0000-0000-00000000aaaa', 'authenticated', 'authenticated',
             'tardio@rptech.test', '{"provider":"email","providers":["email"]}', '{"nombre_completo":"Usuario Tardío"}') $$,
  'Crear un usuario sin empresa_id ya no falla');
select is(
  (select count(*)::int from public.perfiles where id = '11111111-0000-0000-0000-00000000aaaa'),
  0, 'Sin empresa todavía no hay perfil');

update auth.users
set raw_app_meta_data = raw_app_meta_data || jsonb_build_object('empresa_id', (select id from emp where nombre = 'RP Tech Demo'))
where id = '11111111-0000-0000-0000-00000000aaaa';

select is(
  (select empresa_id from public.perfiles where id = '11111111-0000-0000-0000-00000000aaaa'),
  (select id from emp where nombre = 'RP Tech Demo'),
  'Al llegar empresa_id se crea el perfil con esa empresa');
select is(
  (select nombre_completo from public.perfiles where id = '11111111-0000-0000-0000-00000000aaaa'),
  'Usuario Tardío', 'El perfil toma el nombre de los metadatos');

-- 5. Cambiar empresa_id después no mueve el perfil de empresa
update auth.users
set raw_app_meta_data = raw_app_meta_data || jsonb_build_object('empresa_id', (select id from emp where nombre = 'Otra Empresa Demo'))
where id = '11111111-0000-0000-0000-00000000aaaa';
select is(
  (select empresa_id from public.perfiles where id = '11111111-0000-0000-0000-00000000aaaa'),
  (select id from emp where nombre = 'RP Tech Demo'),
  'Cambiar empresa_id en Auth no cambia la empresa del perfil');

-- 6. Con empresa_id en el INSERT sigue funcionando como antes
insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
values ('00000000-0000-0000-0000-000000000000', '11111111-0000-0000-0000-00000000bbbb', 'authenticated', 'authenticated',
        'directo@rptech.test', jsonb_build_object('empresa_id', (select id from emp where nombre = 'RP Tech Demo')), '{}');
select is(
  (select count(*)::int from public.perfiles where id = '11111111-0000-0000-0000-00000000bbbb'),
  1, 'Con empresa_id en el INSERT el perfil se crea al momento');

select * from finish();
rollback;
