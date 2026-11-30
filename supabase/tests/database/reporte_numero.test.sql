-- =========================================================
-- RPT-S4-T05: el N° de reporte se genera al programar la visita
-- (antes, al registrar la llegada), para mostrarlo desde ese momento.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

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

-- ---------------------------------------------------------
-- Datos propios
-- ---------------------------------------------------------
insert into public.clientes (empresa_id, razon_social, ruc)
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'FLUJO PRUEBA S.A.C.', '20999100001');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Flujo 1', 'Ate', true from public.clientes where ruc = '20999100001';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'María', '987111001' from public.clientes where ruc = '20999100001';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación'),
       'SUB-1900', 'FLUJO-0001', current_date - 240
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc = '20999100001';

create temp table d on commit drop as
select c.id as cliente_id, c.empresa_id,
  (select id from public.sedes     where cliente_id = c.id) as sede_id,
  (select id from public.contactos where cliente_id = c.id) as contacto_id,
  (select id from public.equipos   where cliente_id = c.id) as equipo_id,
  (select id from public.canales        where empresa_id = c.empresa_id and nombre = 'WhatsApp') as canal_id,
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Inspección y diagnóstico') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre in ('Presencial','En el local del cliente')) as modalidad_id,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Garantía del equipo') as modo_id,
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Pieza o repuesto') as motivo_pieza,
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Otro') as motivo_otro,
  (select id from public.repuestos where empresa_id = c.empresa_id and descripcion = 'Damper') as damper,
  (select id from auth.users where email = 'tecnico1@rptech.test') as tecnico1,
  (select id from auth.users where email = 'tecnico2@rptech.test') as tecnico2,
  (select id from auth.users where email = 'coordinador@rptech.test') as coordinador
from public.clientes c where c.ruc = '20999100001';
grant select on d to authenticated;

create temp table v (clave text primary key, id uuid);
grant select, insert, update on v to authenticated;
create or replace function pg_temp.v(p text) returns uuid language sql as $$ select id from v where clave = p $$;

create or replace function pg_temp.nuevo_caso() returns uuid language sql as $$
  insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id)
  select canal_id, cliente_id, sede_id, contacto_id, '987111001', equipo_id, 'Imprime con líneas blancas',
         tipo_id, modalidad_id, modo_id from d
  returning id
$$;

-- Llena y cierra una visita como el técnico 1 (para los pasos que se repiten).

select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso', pg_temp.nuevo_caso();
insert into v select 'r1', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '10:00');

-- 1. Al programar ya tiene número.
select matches((select numero from public.reportes where id = pg_temp.v('r1')), '^RT-\d{4}-\d{5}$',
  'Al programar, el reporte ya tiene N° de reporte');

-- 2. Al registrar la llegada el número no cambia.
create temp table antes on commit drop as select numero from public.reportes where id = pg_temp.v('r1');
grant select on antes to authenticated;
select pg_temp.como('tecnico1@rptech.test');
select public.registrar_llegada(pg_temp.v('r1'), now() - interval '1 hour');
select is((select numero from public.reportes where id = pg_temp.v('r1')), (select numero from antes),
  'Al llegar se conserva el mismo número');

-- 3. Una segunda visita recibe otro número.
select pg_temp.vuelve_a_postgres();
select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso2', pg_temp.nuevo_caso();
insert into v select 'r2', public.programar_visita(pg_temp.v('caso2'), (select tecnico1 from d), current_date + 1, '09:00');
select isnt((select numero from public.reportes where id = pg_temp.v('r2')), (select numero from antes),
  'Otra visita tiene otro número');

-- 4. Un reporte programado antes de este cambio (sin número) lo recibe al llegar.
select pg_temp.vuelve_a_postgres();
select public.flujo(true, 'prueba');
update public.reportes set numero = null where id = pg_temp.v('r2');
select public.flujo(false);
select pg_temp.como('tecnico1@rptech.test');
select public.registrar_llegada(pg_temp.v('r2'), now() - interval '1 hour');
select matches((select numero from public.reportes where id = pg_temp.v('r2')), '^RT-\d{4}-\d{5}$',
  'Un reporte sin número lo recibe al llegar');

-- 5-6. El historial muestra solo visitas atendidas (con llegada), no las programadas.
select pg_temp.vuelve_a_postgres();
select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso3', pg_temp.nuevo_caso();
insert into v select 'r3', public.programar_visita(pg_temp.v('caso3'), (select tecnico2 from d), current_date + 2, '11:00');
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.historial_unificado where id = pg_temp.v('r3')), 0,
  'Una visita solo programada no aparece en el historial');
select is((select count(*)::int from public.historial_unificado where id = pg_temp.v('r1')), 1,
  'Una visita con llegada sí aparece en el historial');

select * from finish();
rollback;
