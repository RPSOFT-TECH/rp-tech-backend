-- =========================================================
-- Motivo de cada visita (reportes.motivo, asignar_motivo).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(11);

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
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Diagnóstico') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre = 'En el local del cliente') as modalidad_id,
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
create or replace function pg_temp.completar_visita(p_reporte uuid, p_resultado text) returns void
language plpgsql as $$
begin
  perform pg_temp.como('tecnico1@rptech.test');
  perform public.registrar_llegada(p_reporte, now() - interval '2 hours');
  update public.reportes
  set procedimiento = 'Limpieza y cambio de damper', conclusion = 'Damper dañado generaba falta de inyección',
      estado_equipo = 'operativo', estado_cabezales = 'bueno', tinta = 'Original', limpieza = 'limpio',
      sistema_proteccion = 'ups', voltaje_ln = 220, voltaje_lt = 220, voltaje_nt = 1,
      firma_operador = p_reporte || '/firma-operador.png', nombre_operador_firma = 'Luis Huamán',
      firma_cliente  = p_reporte || '/firma-cliente.png',  nombre_cliente_firma  = 'María Quispe',
      -- S6-T08: la causa es obligatoria para cerrar.
      causa_id = (select c.id from public.causas c where c.empresa_id = (select empresa_id from public.reportes r where r.id = p_reporte) and c.nombre = 'Otra')
  where id = p_reporte;
  insert into public.adjuntos (reporte_id, tipo, ruta) values
    (p_reporte, 'foto_ingreso', p_reporte || '/in.jpg'), (p_reporte, 'foto_salida', p_reporte || '/out.jpg');
  perform public.cerrar_reporte(p_reporte, p_resultado, case when p_resultado = 'pendiente' then 'Cambiar cabezal' end);
  perform pg_temp.vuelve_a_postgres();
end;
$$;


create or replace function pg_temp.motivo(p uuid) returns text language sql as $$
  select motivo from public.reportes where id = p
$$;

-- 1. La app no escribe el motivo directo: solo con asignar_motivo.
select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso', pg_temp.nuevo_caso();
insert into v select 'r1', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '10:00');
select is(pg_temp.motivo(pg_temp.v('r1')), null, 'La visita 1 no tiene motivo propio (se muestra la incidencia)');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ update public.reportes set motivo = 'x' where id = pg_temp.v('r1') $$,
  'P0001', 'Estos datos del reporte solo cambian con las acciones del flujo', 'El técnico no cambia el motivo a mano');
select pg_temp.como('coordinador@rptech.test');

-- 2. El Coordinador lo escribe y lo corrige.
select lives_ok($$ select public.asignar_motivo(pg_temp.v('r1'), '  Revisar líneas en la impresión  ') $$, 'El Coordinador escribe el motivo');
select is(pg_temp.motivo(pg_temp.v('r1')), 'Revisar líneas en la impresión', 'Se guarda sin espacios sobrantes');
select lives_ok($$ select public.asignar_motivo(pg_temp.v('r1'), '') $$, 'Vacío lo quita');
select is(pg_temp.motivo(pg_temp.v('r1')), null, 'Sin motivo vuelve a mostrarse la incidencia');

-- 3. El técnico no lo cambia.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.asignar_motivo(pg_temp.v('r1'), 'otra cosa') $$, '42501', null, 'El técnico no cambia el motivo');
select pg_temp.vuelve_a_postgres();

-- 4. La visita 1 queda pendiente: la visita 2 toma lo pendiente como motivo.
select pg_temp.completar_visita(pg_temp.v('r1'), 'pendiente');
select pg_temp.como('coordinador@rptech.test');
insert into v select 'r2', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date + 1, '10:00');
select is(pg_temp.motivo(pg_temp.v('r2')), 'Se requiere: Cambiar cabezal', 'La visita 2 propone lo que quedó pendiente');
select lives_ok($$ select public.asignar_motivo(pg_temp.v('r2'), 'Cambiar cabezal Epson i3200 (llegó el repuesto)') $$,
  'El Coordinador corrige el motivo de la visita 2');

-- 5. Un reporte cerrado no cambia su motivo.
select throws_ok($$ select public.asignar_motivo(pg_temp.v('r1'), 'x') $$, 'P0001', 'El reporte está cerrado', 'Un reporte cerrado no cambia el motivo');
select pg_temp.vuelve_a_postgres();

-- 6. Límite de largo.
select throws_ok($$ insert into public.reportes (empresa_id, caso_id, numero_visita, tecnico_id, fecha_programada, hora_programada, motivo)
  select empresa_id, caso_id, 9, tecnico_id, current_date, '10:00', repeat('x', 501) from public.reportes where id = pg_temp.v('r2') $$,
  '23514', null, 'El motivo tiene como máximo 500 caracteres');

select * from finish();
rollback;
