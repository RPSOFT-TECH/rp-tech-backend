-- =========================================================
-- RPT-S7-T01: estado del caso elegido por la coordinadora.
-- Crea sus propios datos. Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(47);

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
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'ESTADO CASO PRUEBA S.A.C.', '20999700001');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Flujo 1', 'Ate', true from public.clientes where ruc = '20999700001';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'María', '987111001' from public.clientes where ruc = '20999700001';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación'),
       'SUB-1900', 'ESTADO-0001', current_date - 240
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc = '20999700001';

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
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Pago pendiente') as motivo_pago,
  (select id from public.repuestos where empresa_id = c.empresa_id and descripcion = 'Damper') as damper,
  (select id from auth.users where email = 'tecnico1@rptech.test') as tecnico1,
  (select id from auth.users where email = 'tecnico2@rptech.test') as tecnico2,
  (select id from auth.users where email = 'coordinador@rptech.test') as coordinador
from public.clientes c where c.ruc = '20999700001';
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


-- "estado del caso / situación"
create or replace function pg_temp.par(p text) returns text language sql as $$
  select estado_caso || '/' || estado from public.casos where id = pg_temp.v(p)
$$;
create or replace function pg_temp.motivo(p text) returns text language sql as $$
  select m.nombre from public.casos c join public.motivos_espera m on m.id = c.motivo_espera_id where c.id = pg_temp.v(p)
$$;

-- 1-4. Catálogo y casos existentes
select ok((select motivo_pago is not null from d), '1. La empresa tiene el motivo Pago pendiente');
insert into public.empresas (nombre) values ('Empresa S7');
select is((select count(*)::int from public.motivos_espera m join public.empresas e on e.id = m.empresa_id
            where e.nombre = 'Empresa S7' and m.nombre = 'Pago pendiente'), 1, '2. Una empresa nueva también');
select is((select count(*)::int from public.casos
            where estado_caso is distinct from case estado when 'programado' then 'en_curso' when 'en_atencion' then 'en_curso'
              when 'atendido' then 'en_curso' when 'anulado' then estado_caso else estado end), 0,
  '3. Los casos tienen el estado que corresponde a su situación');
select is((select count(*)::int from pg_constraint
            where conrelid = 'public.casos'::regclass and confrelid = 'public.motivos_espera'::regclass), 1,
  '4. Una sola llave de casos a motivos_espera (con dos, la lista publicada no carga)');

-- 5-11. Reglas al elegir
select pg_temp.como('coordinador@rptech.test');
insert into v select 'c', pg_temp.nuevo_caso();
select is(pg_temp.par('c'), 'por_programar/por_programar', '5. Un caso sin técnico nace Abierto por programar');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera') $$,
  'P0001', 'Elige el motivo de la espera', '6. En espera exige motivo');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera', (select motivo_otro from d)) $$,
  'P0001', 'Con el motivo Otro, escribe el detalle', '7. Otro exige detalle');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'terminado') $$, '22023', null, '8. Solo los cuatro estados');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'por_programar') $$,
  'P0001', 'El caso ya tiene ese estado', '9. Elegir el mismo estado no deja un cambio vacío');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'cerrado') $$,
  'P0001', 'Registra la posventa: si el cliente está conforme, el caso se cierra', '10. No se cierra sin posventa');
select throws_ok($$ update public.casos set estado_caso = 'en_curso' where id = pg_temp.v('c') $$,
  'P0001', 'El estado del caso solo cambia con las acciones del flujo', '11. No se cambia a mano');

-- 12-18. Espera y salida de la espera
select is(public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera', (select motivo_pago from d)), 'en_espera', '12. En espera por pago');
select is(pg_temp.par('c'), 'en_espera/en_espera', '13. SIMON también lo ve en espera');
select is(pg_temp.motivo('c'), 'Pago pendiente', '14. Con su motivo');
select lives_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera', (select motivo_pieza from d), 'Damper') $$,
  '15. Se cambia el motivo sin salir de la espera');
select is(pg_temp.motivo('c'), 'Pieza o repuesto', '16. Queda el motivo nuevo');
select lives_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'por_programar') $$, '17. Sale de la espera');
select is(pg_temp.par('c') || coalesce(pg_temp.motivo('c'), ''), 'por_programar/por_programar', '18. Vuelve a Sin técnico y sin motivo');

-- 19-23. Historial
select is((select string_agg(anterior || '>' || nuevo || ':' || coalesce(motivo, ''), ' | ' order by anterior || nuevo, motivo)
             from public.historial_estado_caso where caso_id = pg_temp.v('c')),
  'en_espera>en_espera:Pieza o repuesto: Damper | en_espera>por_programar: | por_programar>en_espera:Pago pendiente',
  '19. Cada cambio queda en el historial con su motivo');
select is((select count(*)::int from public.historial_estado_caso
            where caso_id = pg_temp.v('c') and (usuario_id is distinct from (select coordinador from d) or fecha is null)), 0,
  '20. Con quién y cuándo');
select throws_ok($$ insert into public.historial_estado_caso (empresa_id, caso_id, anterior, nuevo)
                    select empresa_id, pg_temp.v('c'), 'en_curso', 'cerrado' from d $$, '42501', null, '21. Nadie escribe el historial');
select pg_temp.vuelve_a_postgres();
select throws_ok($$ delete from public.historial_estado_caso where caso_id = pg_temp.v('c') $$, '42501', null, '22. Ni lo borra');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.historial_estado_caso where caso_id = pg_temp.v('c')), 0, '23. Otra empresa no lo ve');

-- 24-27. Permisos
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_curso') $$, '42501', null, '24. Otra empresa no lo cambia');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_curso') $$, '42501', null, '25. El técnico no');
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_curso') $$, '42501', null, '26. El gerente no');
select ok(not has_function_privilege('anon', 'public.cambiar_estado_caso(uuid, text, uuid, text)', 'execute'), '27. Sin sesión tampoco');

-- 28-33. Programar y visita que no empezó
select pg_temp.como('coordinador@rptech.test');
insert into v select 'r1', public.programar_visita(pg_temp.v('c'), (select tecnico1 from d), current_date, '10:00');
select is(pg_temp.par('c'), 'en_curso/programado', '28. Programar la visita lo pasa a Abierto en curso');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'por_programar') $$, 'P0001', null,
  '29. Con visita programada no vuelve a Por programar');
select lives_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera', (select motivo_pieza from d)) $$, '30. Con visita sin iniciar se pone en espera');
select is((select count(*)::int from public.reportes where caso_id = pg_temp.v('c')), 0, '31. ...y la visita se quita, como antes');
insert into v select 'r2', public.programar_visita(pg_temp.v('c'), (select tecnico1 from d), current_date, '11:00');
select is(pg_temp.par('c') || coalesce(pg_temp.motivo('c'), ''), 'en_curso/programado', '32. Desde la espera se programa otra visita');
select lives_ok($$ select public.poner_en_espera(pg_temp.v('c'), (select motivo_pieza from d)) $$, '33. La acción de antes sigue funcionando');

-- 34-41. El técnico no mueve el estado del caso
insert into v select 'r3', public.programar_visita(pg_temp.v('c'), (select tecnico1 from d), current_date, '12:00');
select pg_temp.completar_visita(pg_temp.v('r3'), 'pendiente');
select is(pg_temp.par('c'), 'en_curso/por_programar', '34. Un reporte Pendiente no cambia el estado del caso');
select pg_temp.como('coordinador@rptech.test');
insert into v select 'r4', public.programar_visita(pg_temp.v('c'), (select tecnico1 from d), current_date, '13:00');
select pg_temp.como('tecnico1@rptech.test');
select public.registrar_llegada(pg_temp.v('r4'), now() - interval '1 hour');
select is(pg_temp.par('c'), 'en_curso/en_atencion', '35. La llegada tampoco');
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'por_programar') $$, 'P0001', null, '36. Con el técnico en atención no vuelve a Por programar');
select lives_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera', (select motivo_pieza from d)) $$, '37. Sí se pone en espera');
select is(pg_temp.par('c'), 'en_espera/en_atencion', '38. La situación del técnico no cambia');
select is((select count(*)::int from public.reportes where id = pg_temp.v('r4')), 1, '39. Su reporte sigue');
select pg_temp.vuelve_a_postgres();
select public.flujo(true);
update public.reportes set hora_llegada = null where id = pg_temp.v('r4');
select public.flujo(false);
select pg_temp.completar_visita(pg_temp.v('r4'), 'pendiente');
select is(pg_temp.par('c'), 'en_espera/en_espera', '40. Si cierra Pendiente, el caso sigue en espera');
select is(pg_temp.motivo('c'), 'Pieza o repuesto', '41. Con el motivo de la coordinadora');

-- 42-47. Posventa, cierre, reapertura y anulación
select pg_temp.como('coordinador@rptech.test');
insert into v select 'r5', public.programar_visita(pg_temp.v('c'), (select tecnico1 from d), current_date, '14:00');
select pg_temp.completar_visita(pg_temp.v('r5'), 'resuelto');
select pg_temp.como('coordinador@rptech.test');
select public.cambiar_estado_caso(pg_temp.v('c'), 'en_espera', (select motivo_pago from d));
select is(pg_temp.par('c'), 'en_espera/atendido', '42. Atendido puede quedar en espera por pago');
select public.registrar_posventa(pg_temp.v('c'), 'conforme');
select is(pg_temp.par('c') || coalesce(pg_temp.motivo('c'), ''), 'cerrado/cerrado', '43. La posventa conforme lo cierra');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_curso') $$, 'P0001', null, '44. Cerrado ya no se cambia');
select public.reabrir_caso(pg_temp.v('c'), 'Volvió la falla');
select is(pg_temp.par('c'), 'por_programar/por_programar', '45. Reabrir lo deja por programar');
select public.anular_caso(pg_temp.v('c'), 'Duplicado');
select throws_ok($$ select public.cambiar_estado_caso(pg_temp.v('c'), 'en_curso') $$, 'P0001', null, '46. Anulado ya no se cambia');
select is((select string_agg(distinct (select nombre_completo from public.perfiles p where p.id = h.usuario_id), ',')
             from public.historial_estado_caso h where h.caso_id = pg_temp.v('c')),
  (select nombre_completo from public.perfiles where id = (select coordinador from d)), '47. Todos los cambios son de la coordinadora');

select * from finish();
rollback;
