-- =========================================================
-- Pruebas del logo de la empresa (bucket "empresas") y de
-- la lectura del rol ventas cuando se active.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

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

-- ---------------------------------------------------------
-- 1-5. Logo de la empresa
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ insert into storage.objects (bucket_id, name) values ('empresas', (select id from emp where nombre = 'RP Tech Demo') || '/logo.png') $$,
  'El Gerente sube el logo de su empresa');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name) values ('empresas', (select id from emp where nombre = 'Otra Empresa Demo') || '/logo.png') $$,
  '42501', null, 'El Gerente no sube archivos de otra empresa');
select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name) values ('empresas', (select id from emp where nombre = 'RP Tech Demo') || '/otro.png') $$,
  '42501', null, 'El Coordinador no cambia el logo');
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from storage.objects where bucket_id = 'empresas'), 1, 'Los usuarios de la empresa ven el logo (para el PDF)');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from storage.objects where bucket_id = 'empresas'), 0, 'Otra empresa no ve el logo');

-- ---------------------------------------------------------
-- 6-9. Rol ventas: inactivo no ve nada; activo, solo lectura
-- ---------------------------------------------------------
select pg_temp.como('ventas@rptech.test');
select is((select count(*)::int from public.clientes), 0, 'Con el rol inactivo, ventas no ve nada');
select pg_temp.vuelve_a_postgres();

update public.roles set activo = true where codigo = 'ventas';
create temp table ref on commit drop as
select count(*)::int as n from public.clientes where empresa_id = (select id from emp where nombre = 'RP Tech Demo');
grant select on ref to authenticated;

select pg_temp.como('ventas@rptech.test');
select is((select count(*)::int from public.clientes), (select n from ref), 'Activo, ventas consulta los clientes y su garantía');
select throws_ok(
  $$ insert into public.clientes (razon_social) values ('VENTAS S.A.C.') $$,
  '42501', null, 'Ventas no registra clientes');
select throws_ok(
  $$ select public.programar_visita(gen_random_uuid(), gen_random_uuid(), current_date, '10:00') $$,
  '42501', null, 'Ventas no programa visitas');

select * from finish();
rollback;
