-- =========================================================
-- Pruebas del flujo completo del servicio (especificación v1):
-- programar (con adjunto) → reprogramar → llegada → reporte →
-- cierre Pendiente → espera → visita 2 → cierre Resuelto →
-- posventa (regla de cierre, no conforme, conforme) →
-- reapertura por misma falla → caso vinculado → anulación.
-- Crea sus propios datos: no depende de los datos de prueba.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(52);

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

create or replace function pg_temp.estado(p uuid) returns text language sql as $$
  select estado from public.casos where id = p
$$;

-- El Coordinador registra el caso
select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso', pg_temp.nuevo_caso();

-- ---------------------------------------------------------
-- 1-7. Programación
-- ---------------------------------------------------------
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '10:00') $$,
  '42501', null, 'Un técnico no programa visitas');

select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '10:00', (select tecnico1 from d)) $$,
  'P0001', 'El técnico adjunto debe ser otra persona', 'El adjunto no puede ser el mismo técnico');
select lives_ok(
  $$ insert into v select 'r1', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '10:00', (select tecnico2 from d)) $$,
  'El Coordinador programa la visita 1 con técnico adjunto');
select is(pg_temp.estado(pg_temp.v('caso')), 'programado', 'El caso pasa a Programado');
select throws_ok($$ select public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '11:00') $$,
  'P0001', null, 'No se programa otra visita mientras haya una abierta');
select lives_ok($$ select public.reprogramar_visita(pg_temp.v('r1'), (select tecnico1 from d), current_date, '15:30', (select tecnico2 from d)) $$,
  'El Coordinador reprograma la visita antes de que empiece');
select is((select hora_programada from public.reportes where id = pg_temp.v('r1')), '15:30'::time, 'La visita queda a la nueva hora');

-- ---------------------------------------------------------
-- 8-11. Mis servicios y técnico adjunto
-- ---------------------------------------------------------
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.mis_servicios where reporte_id = pg_temp.v('r1')), 1,
  'El técnico asignado ve la visita en Mis servicios');
select pg_temp.como('tecnico2@rptech.test');
select is((select soy_adjunto from public.mis_servicios where reporte_id = pg_temp.v('r1')), true,
  'El técnico adjunto también la ve, marcada como adjunto');
select throws_ok($$ select public.registrar_llegada(pg_temp.v('r1')) $$, '42501', null,
  'El adjunto no registra la llegada (no hace reporte propio)');
update public.reportes set procedimiento = 'intento' where id = pg_temp.v('r1');
select pg_temp.vuelve_a_postgres();
select is((select procedimiento from public.reportes where id = pg_temp.v('r1')), null, 'El adjunto no edita el reporte');

-- ---------------------------------------------------------
-- 12-17. Llegada y llenado del reporte
-- ---------------------------------------------------------
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('r1'), 'resuelto') $$, 'P0001',
  'Registra tu llegada antes de cerrar el reporte', 'No se cierra sin registrar la llegada');
select lives_ok($$ select public.registrar_llegada(pg_temp.v('r1')) $$, 'El técnico registra su llegada');
select pg_temp.vuelve_a_postgres();
select is(pg_temp.estado(pg_temp.v('caso')), 'en_atencion', 'El caso pasa a En atención');
select matches((select numero from public.reportes where id = pg_temp.v('r1')), '^RT-\d{4}-\d{5}$',
  'Al llegar se genera el N° de reporte');

select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ update public.reportes set tecnico_id = (select tecnico2 from d) where id = pg_temp.v('r1') $$,
  'P0001', null, 'El técnico no cambia el técnico ni las fechas');
select lives_ok(
  $$ update public.reportes
     set numero_fisico = '004512', estado_equipo = 'inoperativo', ultimo_mantenimiento = current_date - 200,
         limpieza = 'sucio', estado_cabezales = 'regular', sistema_proteccion = 'estabilizador', tinta = 'Original',
         voltaje_ln = 220, voltaje_lt = 220, voltaje_nt = 1.5, operador = 'Luis Huamán',
         procedimiento = 'Limpieza profunda de cabezal', conclusion = 'Cabezal dañado'
     where id = pg_temp.v('r1') $$,
  'El técnico llena la revisión inicial y el desarrollo');

-- ---------------------------------------------------------
-- 18-20. Repuestos requeridos
-- ---------------------------------------------------------
select lives_ok(
  $$ insert into public.reporte_repuestos (reporte_id, repuesto_id, cantidad, tipo, descripcion)
     values (pg_temp.v('r1'), (select damper from d), 2, 'venta', '') $$,
  'Agrega un repuesto del catálogo');
select is((select descripcion from public.reporte_repuestos where reporte_id = pg_temp.v('r1')), 'Damper',
  'La descripción se copia del catálogo');
select throws_ok(
  $$ insert into public.reporte_repuestos (reporte_id, descripcion, cantidad, tipo) values (pg_temp.v('r1'), 'Belt', 1, 'regalo') $$,
  '23514', null, 'El tipo de repuesto debe ser Venta, Descarte o Garantía');

-- ---------------------------------------------------------
-- 21-25. Reglas de cierre del reporte
-- ---------------------------------------------------------
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('r1'), 'pendiente', 'Cabezal nuevo') $$, 'P0001',
  'Falta al menos una foto de ingreso y una de salida', 'Sin fotos de ingreso y salida no se cierra');
insert into public.adjuntos (reporte_id, tipo, ruta, tipo_mime) values
  (pg_temp.v('r1'), 'foto_ingreso', pg_temp.v('r1') || '/in.jpg', 'image/jpeg'),
  (pg_temp.v('r1'), 'foto_salida',  pg_temp.v('r1') || '/out.jpg', 'image/jpeg'),
  (pg_temp.v('r1'), 'otro',         pg_temp.v('r1') || '/video.mp4', 'video/mp4');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('r1'), 'pendiente', 'Cabezal nuevo') $$, 'P0001',
  'Faltan las firmas del operador y del cliente', 'Las dos firmas son obligatorias también si queda Pendiente');
update public.reportes
set firma_operador = pg_temp.v('r1') || '/fo.png', nombre_operador_firma = 'Luis Huamán',
    firma_cliente  = pg_temp.v('r1') || '/fc.png', nombre_cliente_firma  = 'María Quispe'
where id = pg_temp.v('r1');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('r1'), 'pendiente') $$, 'P0001',
  'Indica qué se requiere para continuar', 'Con Pendiente hay que indicar qué se requiere');
update public.reportes set causa_id = (select c.id from public.causas c where c.empresa_id = (select empresa_id from public.reportes r where r.id = pg_temp.v('r1')) and c.nombre = 'Otra') where id = pg_temp.v('r1');  -- S6-T08
select lives_ok($$ select public.cerrar_reporte(pg_temp.v('r1'), 'pendiente', 'Cambiar cabezal i3200') $$,
  'El técnico guarda y cierra el reporte como Pendiente');
select pg_temp.vuelve_a_postgres();
select is(pg_temp.estado(pg_temp.v('caso')), 'por_programar', 'Con Pendiente el caso vuelve a Por programar');

-- ---------------------------------------------------------
-- 26-31. Reporte cerrado y notas
-- ---------------------------------------------------------
select throws_ok($$ update public.reportes set conclusion = 'cambio' where id = pg_temp.v('r1') $$,
  '42501', null, 'Nadie modifica un reporte cerrado, ni siquiera el dueño de la base');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ insert into public.adjuntos (reporte_id, tipo, ruta) values (pg_temp.v('r1'), 'otro', 'x') $$,
  '42501', null, 'No se agregan adjuntos a un reporte cerrado');
select lives_ok($$ insert into public.notas (reporte_id, texto) values (pg_temp.v('r1'), 'El cliente pidió cotización') $$,
  'El técnico agrega una nota al reporte cerrado');
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ insert into public.notas (reporte_id, texto) values (pg_temp.v('r1'), 'Cotización enviada') $$,
  'El Coordinador agrega una nota');
select pg_temp.vuelve_a_postgres();
select throws_ok($$ update public.notas set texto = 'otro' where reporte_id = pg_temp.v('r1') $$,
  '42501', null, 'Una nota no se edita');
select throws_ok($$ delete from public.historial_estados where caso_id = pg_temp.v('caso') $$,
  '42501', null, 'El historial no se borra');

-- ---------------------------------------------------------
-- 32-35. En espera y segunda visita
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.poner_en_espera(pg_temp.v('caso'), (select motivo_otro from d)) $$, 'P0001',
  'Con el motivo Otro, escribe el detalle', 'El motivo Otro pide detalle');
select lives_ok($$ select public.poner_en_espera(pg_temp.v('caso'), (select motivo_pieza from d), 'Esperando cabezal') $$,
  'El Coordinador pone el caso en espera');
select is(pg_temp.estado(pg_temp.v('caso')), 'en_espera', 'El caso queda En espera');
select lives_ok(
  $$ insert into v select 'r2', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '09:00') $$,
  'Llegó la pieza: programa la visita 2');

-- ---------------------------------------------------------
-- 36-41. Visita 2, posventa y regla de cierre
-- ---------------------------------------------------------
select pg_temp.vuelve_a_postgres();
select pg_temp.completar_visita(pg_temp.v('r2'), 'resuelto');
select is(pg_temp.estado(pg_temp.v('caso')), 'atendido', 'Con Resuelto el caso pasa a Atendido');
select is((select numero_visita from public.reportes where id = pg_temp.v('r2')), 2, 'La visita 2 tiene su propio reporte');

-- El técnico 1 recibe además el rol Coordinador (como el coordinador del mes).
insert into public.usuario_roles (perfil_id, rol_id, desde)
values ((select tecnico1 from d), (select id from public.roles where codigo = 'coordinador'), (now() at time zone 'America/Lima')::date);  -- fecha de Lima, como tiene_rol()
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.registrar_posventa(pg_temp.v('caso'), 'conforme', 'Todo bien') $$, '42501',
  'Fuiste técnico en este caso: lo cierra otro Coordinador o el Gerente', 'Nadie cierra un caso donde fue técnico');

select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ select public.registrar_posventa(pg_temp.v('caso'), 'no_conforme', 'Sigue con líneas') $$,
  'Posventa No conforme');
select is(pg_temp.estado(pg_temp.v('caso')), 'por_programar', 'No conforme: el caso vuelve a Por programar');
insert into v select 'r3', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '16:00');
select pg_temp.vuelve_a_postgres();
select pg_temp.completar_visita(pg_temp.v('r3'), 'resuelto');

select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ select public.registrar_posventa(pg_temp.v('caso'), 'conforme', 'Cliente conforme') $$,
  'Posventa Conforme');
select pg_temp.vuelve_a_postgres();
select is(pg_temp.estado(pg_temp.v('caso')), 'cerrado', 'Conforme: el caso se cierra');
select is((select count(*)::int from public.posventas where caso_id = pg_temp.v('caso')), 2,
  'Cada llamada de posventa queda registrada');

-- ---------------------------------------------------------
-- 44-48. Misma falla, caso vinculado
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ update public.casos set incidencia = 'cambio' where id = pg_temp.v('caso') $$,
  'P0001', null, 'Un caso cerrado ya no se edita');
select lives_ok($$ select public.reabrir_caso(pg_temp.v('caso'), 'Vuelven las líneas blancas') $$,
  'Dentro del plazo se reabre el mismo caso');
select pg_temp.vuelve_a_postgres();
select is((select estado || '/' || reaperturas from public.casos where id = pg_temp.v('caso')), 'por_programar/1',
  'El caso reabierto vuelve a Por programar y cuenta la reapertura');

-- Se vuelve a cerrar y se simula que pasaron 3 días.
select pg_temp.como('coordinador@rptech.test');
insert into v select 'r4', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '17:00');
select pg_temp.vuelve_a_postgres();
select pg_temp.completar_visita(pg_temp.v('r4'), 'resuelto');
select pg_temp.como('coordinador@rptech.test');
select public.registrar_posventa(pg_temp.v('caso'), 'conforme', null);
select pg_temp.vuelve_a_postgres();
select set_config('rp.flujo', 'on', true);
update public.casos set cerrado_en = now() - interval '3 days' where id = pg_temp.v('caso');
select set_config('rp.flujo', 'off', true);

select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.reabrir_caso(pg_temp.v('caso'), 'Otra vez') $$, 'P0001',
  'Venció el plazo de misma falla: registra un caso nuevo vinculado a este', 'Vencido el plazo no se reabre');
select lives_ok(
  $$ insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                               tipo_servicio_id, modalidad_id, modo_servicio_id, caso_origen_id)
     select canal_id, cliente_id, sede_id, contacto_id, '987111001', equipo_id, 'Falla nueva',
            tipo_id, modalidad_id, modo_id, pg_temp.v('caso') from d $$,
  'Se registra un caso nuevo vinculado al anterior');

-- ---------------------------------------------------------
-- 49-52. Anulación
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso2', pg_temp.nuevo_caso();
insert into v select 'r5', public.programar_visita(pg_temp.v('caso2'), (select tecnico1 from d), current_date, '18:00');
select pg_temp.como('tecnico2@rptech.test');
select throws_ok($$ select public.anular_caso(pg_temp.v('caso2'), 'Duplicado') $$, '42501', null, 'Un técnico no anula casos');
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ select public.anular_caso(pg_temp.v('caso2'), '  ') $$, 'P0001',
  'Escribe el motivo de la anulación', 'La anulación pide motivo');
select lives_ok($$ select public.anular_caso(pg_temp.v('caso2'), 'El cliente desistió') $$, 'El Gerente anula un caso');
select pg_temp.vuelve_a_postgres();
select is(
  (select estado from public.casos where id = pg_temp.v('caso2'))
  || '/' || (select count(*) from public.reportes where caso_id = pg_temp.v('caso2')),
  'anulado/0', 'El caso queda Anulado y se quita la visita que no empezó');

select * from finish();
rollback;
