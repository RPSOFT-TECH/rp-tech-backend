-- =========================================================
-- Pruebas de los permisos del rol consulta (los define el
-- superadmin), de los envíos del reporte y de la vista de
-- reportes para el historial.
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

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create temp table emp on commit drop as select nombre, id from public.empresas;
grant select on emp to authenticated;

-- Un caso con un reporte cerrado, creado como dueño de la base.
insert into public.clientes (empresa_id, razon_social) values ((select id from emp where nombre = 'RP Tech Demo'), 'CONSULTA PRUEBA S.A.C.');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. 1', 'Ate', true from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.';
insert into public.contactos (cliente_id, nombre) select id, 'Ana' from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'DTF'), 'DTF-60', 'CONSULTA-1'
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.razon_social = 'CONSULTA PRUEBA S.A.C.';

select pg_temp.como('coordinador@rptech.test');
insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia, tipo_servicio_id, modalidad_id, modo_servicio_id)
select (select id from public.canales where empresa_id = c.empresa_id and nombre = 'Llamada'), c.id,
       (select id from public.sedes where cliente_id = c.id), (select id from public.contactos where cliente_id = c.id), '987000000',
       (select id from public.equipos where cliente_id = c.id), 'No imprime',
       (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Mantenimiento general'),
       (select id from public.modalidades where empresa_id = c.empresa_id and nombre = 'En el local del cliente'),
       (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Facturado')
from public.clientes c where c.razon_social = 'CONSULTA PRUEBA S.A.C.';
select public.programar_visita((select id from public.casos order by creado_en desc limit 1),
  (select id from public.tecnicos where nombre_completo like 'Tomás%'), current_date, '10:00');
select pg_temp.vuelve_a_postgres();

create temp table ref on commit drop as
select (select id from public.casos c where c.cliente_id = (select id from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.')) as caso,
       (select r.id from public.reportes r join public.casos c on c.id = r.caso_id
         where c.cliente_id = (select id from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.')) as reporte;
grant select on ref to authenticated;

-- ---------------------------------------------------------
-- 1-3. Por defecto, consulta ve casos, reportes y clientes
-- ---------------------------------------------------------
select pg_temp.como('consulta@rptech.test');
select is((select count(*)::int from public.casos where id = (select caso from ref)), 1, 'Por defecto consulta ve los casos');
select is((select count(*)::int from public.reportes where id = (select reporte from ref)), 1, 'Por defecto consulta ve los reportes');
select is((select count(*)::int from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.'), 1, 'Por defecto consulta ve los clientes');

-- ---------------------------------------------------------
-- 4-5. Solo el superadmin define los permisos
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
select throws_ok(
  $$ select public.definir_permisos_consulta((select id from emp where nombre = 'RP Tech Demo'), '{"casos": false}') $$,
  '42501', null, 'El Gerente no define los permisos de consulta');
select pg_temp.como('superadmin@rptech.test');
select lives_ok(
  $$ select public.definir_permisos_consulta((select id from emp where nombre = 'RP Tech Demo'),
       '{"casos": false, "reportes": false, "clientes": false}') $$,
  'El superadmin restringe al rol consulta');

-- ---------------------------------------------------------
-- 6-10. Con los permisos quitados
-- ---------------------------------------------------------
select pg_temp.como('consulta@rptech.test');
select is((select count(*)::int from public.casos), 0, 'Consulta ya no ve casos');
select is((select count(*)::int from public.reportes), 0, 'Consulta ya no ve reportes');
select is((select count(*)::int from public.clientes), 0, 'Consulta ya no ve clientes');
select is((select count(*)::int from public.equipos), 0, 'Consulta ya no ve equipos');
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.'), 1,
  'El técnico sigue viendo los clientes');

-- ---------------------------------------------------------
-- 11-12. Envíos: los escribe solo la Edge Function
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ insert into public.envios_reporte (empresa_id, reporte_id, canal, estado)
     values ((select id from emp where nombre = 'RP Tech Demo'), (select reporte from ref), 'correo', 'enviado') $$,
  '42501', null, 'Nadie registra envíos desde la app');
select pg_temp.vuelve_a_postgres();
insert into public.envios_reporte (empresa_id, reporte_id, canal, destino, estado)
values ((select id from emp where nombre = 'RP Tech Demo'), (select reporte from ref), 'correo', 'ana@cliente.test', 'enviado');
select throws_ok(
  $$ delete from public.envios_reporte where reporte_id = (select reporte from ref) $$,
  '42501', null, 'El registro de envíos no se borra');

-- ---------------------------------------------------------
-- 13-14. Historial por cliente y por equipo
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select is((select count(*)::int from public.reportes_lista
           where cliente_id = (select id from public.clientes where razon_social = 'CONSULTA PRUEBA S.A.C.')),
  1, 'El historial del cliente muestra su reporte');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.reportes_lista where id = (select reporte from ref)), 0,
  'Otra empresa no ve el historial');

select * from finish();
rollback;
