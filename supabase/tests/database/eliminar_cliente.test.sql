-- =========================================================
-- Eliminar un cliente desde Administración (eliminar_cliente).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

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

-- Un cliente con sede, contacto y equipo, sin casos.
insert into public.clientes (empresa_id, razon_social, ruc)
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'BORRAR PRUEBA S.A.C.', '20999300001');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Borrar 1', 'Ate', true from public.clientes where ruc = '20999300001';
insert into public.contactos (cliente_id, nombre) select id, 'Ana' from public.clientes where ruc = '20999300001';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación'),
       'SUB-1900', 'BORRAR-0001', current_date
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc = '20999300001';

create temp table d on commit drop as
select id as cliente_id from public.clientes where ruc = '20999300001';
grant select on d to authenticated;

-- 1. El Coordinador no elimina clientes.
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.eliminar_cliente((select cliente_id from d)) $$, '42501', null,
  'El Coordinador no puede eliminar clientes');

-- 2-5. El Gerente lo elimina con sus sedes, contactos y equipos.
select pg_temp.como('gerente@rptech.test');
select is((select public.eliminar_cliente((select cliente_id from d)) ->> 'historicos_desvinculados'), '0',
  'El Gerente elimina el cliente');
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.clientes where ruc = '20999300001'), 0, 'El cliente ya no existe');
select is((select count(*)::int from public.equipos where numero_serie = 'BORRAR-0001'), 0, 'Sus equipos se borran');
select is((select count(*)::int from public.sedes where direccion = 'Av. Borrar 1'), 0, 'Sus sedes se borran');

-- 6. Un cliente con casos no se elimina.
select pg_temp.como('gerente@rptech.test');
select throws_like(
  $$ select public.eliminar_cliente((select cliente_id from public.casos limit 1)) $$,
  '%caso(s)%', 'Un cliente con casos no se elimina');
select pg_temp.vuelve_a_postgres();
select ok((select count(*) from public.casos) > 0, 'Hay casos en los datos de prueba (la prueba anterior es válida)');

-- 7. Un visitante sin cuenta no puede llamarla.
select is(has_function_privilege('anon', 'public.eliminar_cliente(uuid)', 'execute'), false,
  'Sin cuenta no se puede llamar');

select * from finish();
rollback;
