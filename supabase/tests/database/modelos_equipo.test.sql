-- =========================================================
-- RPT-S4-T02: catálogo de modelos de equipo.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

create temp table emp on commit drop as select nombre, id from public.empresas;
grant select on emp to authenticated;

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

-- 1-2. Carga inicial con los modelos que vende la empresa.
select is(
  (select array_agg(modelo order by orden) from public.modelos_equipo
    where empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
  array['Subli 1804','Subli 2008','DTF FK-0604','DTF All in One','DTF UV RTR',
        'UV cama plana 6090','Ecosolvente 3204','Calandra 1842','Láser Textil 1925'],
  'Los 9 modelos de la empresa');
select is(
  (select l.nombre from public.modelos_equipo m join public.lineas_maquina l on l.id = m.linea_id
    where m.empresa_id = (select id from emp where nombre = 'RP Tech Demo') and m.modelo = 'DTF UV RTR'),
  'DTF UV', 'Cada modelo tiene su línea');

-- 3-4. Permisos: todos leen, solo el Gerente agrega.
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.modelos_equipo), 9, 'El técnico lee los modelos de su empresa');
select throws_ok(
  $$ insert into public.modelos_equipo (linea_id, modelo) select id, 'ZZ Otro' from public.lineas_maquina limit 1 $$,
  '42501', null, 'El técnico no agrega modelos');

select pg_temp.como('gerente@rptech.test');
select lives_ok($$
  insert into public.modelos_equipo (linea_id, marca, modelo, modelo_cabezal_id, cabezal_cantidad, orden)
  select l.id, 'Mimaki', 'ZZ TS100', (select id from public.modelos_cabezal where nombre = 'Epson i3200' limit 1), 2, 10
  from public.lineas_maquina l where l.nombre = 'Sublimación' limit 1
$$, 'El Gerente agrega un modelo de otra marca');

-- 5-7. Un equipo nuevo toma del modelo el nombre, el cabezal y la cantidad.
select pg_temp.vuelve_a_postgres();
create temp table cli on commit drop as
select c.id, c.empresa_id, (select id from public.sedes s where s.cliente_id = c.id limit 1) as sede_id
from public.clientes c where c.empresa_id = (select id from emp where nombre = 'RP Tech Demo') limit 1;

insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, modelo_equipo_id)
select cli.id, cli.sede_id, m.linea_id, 'texto viejo', 'ZZ-SERIE-T02', m.id
from cli, public.modelos_equipo m where m.modelo = 'ZZ TS100';

select is((select modelo from public.equipos where numero_serie = 'ZZ-SERIE-T02'), 'ZZ TS100',
  'El nombre del equipo es el del modelo');
select is(
  (select mc.nombre from public.equipos e join public.modelos_cabezal mc on mc.id = e.cabezal_modelo_id
    where e.numero_serie = 'ZZ-SERIE-T02'),
  'Epson i3200', 'Toma el cabezal del modelo');
select is((select cabezal_cantidad from public.equipos where numero_serie = 'ZZ-SERIE-T02'), 2,
  'Toma el N° de cabezales del modelo');

-- 8. Un modelo de otra empresa se rechaza.
select throws_ok($$
  insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, modelo_equipo_id)
  select cli.id, cli.sede_id, m.linea_id, 'x', 'ZZ-SERIE-AJENO', m.id
  from cli, public.modelos_equipo m
  where m.empresa_id = (select id from emp where nombre = 'Otra Empresa Demo') limit 1
$$, 'P0001', 'El modelo de equipo no pertenece a la empresa', 'Un modelo de otra empresa se rechaza');

-- 9. Los textos libres sin modelo quedan listados para revisarlos.
select ok(
  (select count(*) > 0 from public.equipos_modelo_por_revisar
    where empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
  'Los equipos sin modelo aparecen para revisar');

-- 10. Un equipo con el texto de un modelo pero en otra línea no se
-- vincula solo: se revisa (vincularlo le cambiaría la línea).
-- Se simula repitiendo el UPDATE de la migración.
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie)
select cli.id, cli.sede_id, (select id from public.lineas_maquina where empresa_id = cli.empresa_id and nombre = 'DTF'),
       'DTF UV RTR', 'ZZ-SERIE-LINEA'
from cli;
update public.equipos e set modelo_equipo_id = m.id
from public.modelos_equipo m
where e.modelo_equipo_id is null and m.empresa_id = e.empresa_id and m.linea_id = e.linea_id
  and public.normalizar_texto(m.modelo) = public.normalizar_texto(e.modelo);
select is(
  (select l.nombre from public.equipos e join public.lineas_maquina l on l.id = e.linea_id
    where e.numero_serie = 'ZZ-SERIE-LINEA' and e.modelo_equipo_id is null),
  'DTF', 'Un equipo en otra línea no se vincula ni cambia de línea');

-- 11. Una empresa nueva nace con los 9 modelos.
insert into public.empresas (nombre) values ('ZZ Empresa T02');
select is(
  (select count(*)::int from public.modelos_equipo
    where empresa_id = (select id from public.empresas where nombre = 'ZZ Empresa T02')),
  9, 'Empresa nueva: 9 modelos');

select * from finish();
rollback;
