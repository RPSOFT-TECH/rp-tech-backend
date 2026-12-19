-- =========================================================
-- Repuestos de un reporte histórico corregidos desde RP-TECH
-- (editar_historico_repuestos): se reemplaza la lista completa, el tipo
-- puede quedar sin marcar (el papel no siempre lo marca) y el cambio
-- queda en "ediciones" con la lista anterior y la nueva.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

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
  'sirep_id', '7a1c2e3f-0000-4c1e-8a5f-2d4b6c8e0f77',
  'numero_talonario', '000930',
  'fecha', '2024-12-13',
  'cliente_texto', 'Cliente Ficticio',
  'repuestos', jsonb_build_array(jsonb_build_object('codigo', 'DMP-1', 'descripcion', 'Damper', 'cantidad', 2, 'tipo', 'venta')),
  'garantia', 'sin_dato', 'facturado', 'sin_dato',
  'escaneo_sha256', repeat('d', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 1
) as d;
grant select on envio to service_role;

select pg_temp.como_servidor();
insert into res select 'id', to_jsonb(public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'), (select d from envio), 'x/930.pdf') ->> 'id');
select pg_temp.vuelve_a_postgres();
create temp table rid on commit drop as select (valor #>> '{}')::uuid as id from res where clave = 'id';
grant select on rid to authenticated, service_role;

-- 1-4. El Coordinador reemplaza la lista: tipos sin marcar y cantidades del papel.
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ select public.editar_historico_repuestos((select id from rid), '[
    {"descripcion": "Dampers", "cantidad": 12},
    {"descripcion": "Flexs", "cantidad": 4},
    {"codigo": "FIL-1", "descripcion": "Filtros", "cantidad": 4, "tipo": "garantia"},
    {"descripcion": "Mangueras de desechos", "cantidad": 2, "tipo": null}
  ]'::jsonb) $$, 'El Coordinador corrige los repuestos');
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.repuestos_historicos where reporte_historico_id = (select id from rid)), 4, 'Quedan los 4 repuestos del papel');
select is((select count(*)::int from public.repuestos_historicos where reporte_historico_id = (select id from rid) and tipo is null), 3, 'El tipo puede quedar sin marcar');
select is((select string_agg(descripcion, ',' order by orden) from public.repuestos_historicos where reporte_historico_id = (select id from rid)),
  'Dampers,Flexs,Filtros,Mangueras de desechos', 'Se respeta el orden');

-- 5-6. Queda en ediciones, con la lista anterior y quién.
select ok((select ediciones -> -1 ->> 'campo' = 'repuestos' and jsonb_array_length(ediciones -> -1 -> 'antes') = 1
             and jsonb_array_length(ediciones -> -1 -> 'despues') = 4
           from public.reportes_historicos where id = (select id from rid)), 'La edición guarda la lista anterior y la nueva');
select is((select editado_por from public.reportes_historicos where id = (select id from rid)),
  (select id from auth.users where email = 'coordinador@rptech.test'), 'Queda quién editó');

-- 7. La misma lista otra vez no genera otra edición.
select pg_temp.como('gerente@rptech.test');
select public.editar_historico_repuestos((select id from rid), (select jsonb_agg(jsonb_build_object(
  'codigo', codigo, 'descripcion', descripcion, 'cantidad', cantidad, 'tipo', tipo) order by orden)
  from public.repuestos_historicos where reporte_historico_id = (select id from rid)));
select pg_temp.vuelve_a_postgres();
select is((select jsonb_array_length(ediciones) from public.reportes_historicos where id = (select id from rid)), 1, 'Sin cambios no hay edición nueva');

-- 8-10. Validaciones.
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ select public.editar_historico_repuestos((select id from rid), '[{"descripcion": "", "cantidad": 1}]'::jsonb) $$,
  '22023', null, 'La descripción es obligatoria');
select throws_ok($$ select public.editar_historico_repuestos((select id from rid), '[{"descripcion": "X", "cantidad": 0}]'::jsonb) $$,
  '22023', null, 'La cantidad debe ser mayor que cero');
select throws_ok($$ select public.editar_historico_repuestos((select id from rid), '[{"descripcion": "X", "cantidad": 1, "tipo": "regalo"}]'::jsonb) $$,
  '22023', null, 'Solo venta, descarte, garantía o sin marcar');

-- 11. Lista vacía: el reporte queda sin repuestos.
select public.editar_historico_repuestos((select id from rid), '[]'::jsonb);
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.repuestos_historicos where reporte_historico_id = (select id from rid)), 0, 'Se pueden quitar todos');

-- 12-13. Quién no puede.
select pg_temp.como('consulta@rptech.test');
select throws_ok($$ select public.editar_historico_repuestos((select id from rid), '[]'::jsonb) $$, '42501', null, 'Consulta no edita repuestos');
select pg_temp.como('coordinador@otra.test');
select throws_ok($$ select public.editar_historico_repuestos((select id from rid), '[]'::jsonb) $$, '42501', null, 'Otra empresa no edita repuestos');
select pg_temp.vuelve_a_postgres();

-- 14. Fuera de la función, los repuestos siguen cerrados.
select throws_ok($$ insert into public.repuestos_historicos (empresa_id, reporte_historico_id, orden, descripcion, cantidad, tipo)
  values ((select id from emp where nombre = 'RP Tech Demo'), (select id from rid), 9, 'X', 1, 'venta') $$,
  '42501', null, 'No se agregan repuestos fuera de la edición');

select * from finish();
rollback;
