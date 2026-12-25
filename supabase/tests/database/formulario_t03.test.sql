-- =========================================================
-- RPT-S7-T03: formulario ordenado (registro del caso).
-- Crea sus propios datos. Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(37);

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
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'T03 FORMULARIO S.A.C.', '20999800001');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Formulario 1', 'Ate', true from public.clientes where ruc = '20999800001';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'Ana', '987333001' from public.clientes where ruc = '20999800001';

create temp table d on commit drop as
select c.id as cliente_id, c.empresa_id,
  (select id from public.sedes     where cliente_id = c.id) as sede_id,
  (select id from public.contactos where cliente_id = c.id) as contacto_id,
  (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación') as linea_id,
  (select id from public.canales        where empresa_id = c.empresa_id and nombre = 'WhatsApp') as canal_id,
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Mantenimiento general') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre = 'En el local del cliente') as modalidad_id,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Facturado') as modo_facturado,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Garantía del equipo') as modo_garantia
from public.clientes c where c.ruc = '20999800001';
grant select on d to authenticated;

-- Un equipo con fecha de instalación y otro sin ella.
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select cliente_id, sede_id, linea_id, 'T03-1900', 'T03-CON-FECHA', current_date - 30 from d;
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select cliente_id, sede_id, linea_id, 'T03-1900', 'T03-SIN-FECHA', null from d;

create temp table eq on commit drop as
select
  (select id from public.equipos where numero_serie = 'T03-CON-FECHA') as con_fecha,
  (select id from public.equipos where numero_serie = 'T03-SIN-FECHA') as sin_fecha;
grant select on eq to authenticated;

-- ---------------------------------------------------------
-- 1-5. Cabezales de 1 a 8
-- ---------------------------------------------------------
select lives_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, cabezal_cantidad)
     select cliente_id, sede_id, linea_id, 'T03-8', 'T03-CAB-8', 8 from d $$,
  'Se acepta una máquina con 8 cabezales');

select lives_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, cabezal_cantidad)
     select cliente_id, sede_id, linea_id, 'T03-5', 'T03-CAB-5', 5 from d $$,
  'Se acepta una máquina con 5 cabezales');

select lives_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, cabezal_cantidad)
     select cliente_id, sede_id, linea_id, 'T03-7', 'T03-CAB-7', 7 from d $$,
  'Se acepta una máquina con 7 cabezales');

select throws_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, cabezal_cantidad)
     select cliente_id, sede_id, linea_id, 'T03-9', 'T03-CAB-9', 9 from d $$,
  '23514', null, 'Se rechaza una máquina con 9 cabezales');

select lives_ok(
  $$ insert into public.modelos_equipo (empresa_id, linea_id, modelo, cabezal_cantidad)
     select empresa_id, linea_id, 'T03 MODELO 5', 5 from d $$,
  'Se acepta un modelo de equipo con 5 cabezales');

-- ---------------------------------------------------------
-- 6-9. La serie es opcional
-- ---------------------------------------------------------
select lives_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie)
     select cliente_id, sede_id, linea_id, 'T03-SIN-SERIE', null from d $$,
  'Se acepta un equipo sin serie');

select lives_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie)
     select cliente_id, sede_id, linea_id, 'T03-SIN-SERIE-2', null from d $$,
  'Se aceptan dos equipos sin serie del mismo cliente');

select throws_ok(
  $$ insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie)
     select cliente_id, sede_id, linea_id, 'T03-REPETIDA', 'T03-CON-FECHA' from d $$,
  '23505', null, 'Una serie repetida en la misma empresa se sigue rechazando');

select is(
  (select is_nullable from information_schema.columns
    where table_schema = 'public' and table_name = 'equipos' and column_name = 'numero_serie'),
  'YES', 'La serie admite vacío');

-- ---------------------------------------------------------
-- 10-12. El modo dice si lleva control de pago
-- ---------------------------------------------------------
select is(
  (select requiere_pago from public.modos_servicio where id = (select modo_facturado from d)),
  true, 'Facturado lleva control de pago');

select is(
  (select requiere_pago from public.modos_servicio where id = (select modo_garantia from d)),
  false, 'La garantía del equipo no lleva control de pago');

select is(
  (select count(*)::int from public.modos_servicio where empresa_id = (select empresa_id from d) and requiere_pago),
  1, 'Solo un modo de servicio lleva control de pago');

-- ---------------------------------------------------------
-- 13-19. El caso guarda la condición y el monto solo con Facturado
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');

-- El equipo sin fecha sugiere Facturado: no hace falta motivo de cambio.
select lives_ok(
  $$ insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                               tipo_servicio_id, modalidad_id, modo_servicio_id,
                               pago_condicion, pago_monto_estimado)
     select canal_id, cliente_id, sede_id, contacto_id, '987333001', (select sin_fecha from eq),
            'Prueba T03 con pago', tipo_id, modalidad_id, modo_facturado, 'antes', 350.00 from d $$,
  'Un caso Facturado guarda la condición y el monto');

select is(
  (select pago_condicion from public.casos where incidencia = 'Prueba T03 con pago'),
  'antes', 'La condición del pago quedó guardada');

select is(
  (select pago_monto_estimado from public.casos where incidencia = 'Prueba T03 con pago'),
  350.00::numeric, 'El monto estimado quedó guardado');

-- El equipo con fecha sugiere Garantía del equipo: es el modo elegido.
select lives_ok(
  $$ insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                               tipo_servicio_id, modalidad_id, modo_servicio_id,
                               pago_condicion, pago_monto_estimado)
     select canal_id, cliente_id, sede_id, contacto_id, '987333001', (select con_fecha from eq),
            'Prueba T03 sin pago', tipo_id, modalidad_id, modo_garantia, 'antes', 350.00 from d $$,
  'Un caso de garantía acepta los datos de pago en el INSERT');

select is(
  (select pago_condicion from public.casos where incidencia = 'Prueba T03 sin pago'),
  null, 'Con un modo sin control de pago, la condición del pago queda vacía');

select is(
  (select pago_monto_estimado from public.casos where incidencia = 'Prueba T03 sin pago'),
  null, 'Con un modo sin control de pago, el monto queda vacío');

select throws_ok(
  $$ insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                               tipo_servicio_id, modalidad_id, modo_servicio_id, pago_condicion)
     select canal_id, cliente_id, sede_id, contacto_id, '987333001', (select sin_fecha from eq),
            'Prueba T03 condicion mala', tipo_id, modalidad_id, modo_facturado, 'quiza' from d $$,
  '23514', null, 'Una condición de pago desconocida se rechaza');

select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 20-22. El caso se crea sin técnico, fecha ni hora
-- ---------------------------------------------------------
select is(
  (select count(*)::int from public.reportes r
    join public.casos c on c.id = r.caso_id
   where c.incidencia = 'Prueba T03 con pago'),
  0, 'Crear el caso no crea ninguna visita');

select is(
  (select estado_caso from public.casos where incidencia = 'Prueba T03 con pago'),
  'por_programar', 'El caso sin visita queda Abierto por programar');

select is(
  (select estado from public.casos where incidencia = 'Prueba T03 con pago'),
  'por_programar', 'La situación del caso es Sin técnico');

-- ---------------------------------------------------------
-- 23-30. La sugerencia del modo avisa si falta la fecha de instalación
-- ---------------------------------------------------------
select is(
  (select public.sugerir_modo_servicio_detalle((select con_fecha from eq)) ->> 'falta_fecha_instalacion'),
  'false', 'Con fecha de instalación no falta la fecha');

select is(
  (select public.sugerir_modo_servicio_detalle((select con_fecha from eq)) ->> 'en_garantia'),
  'true', 'La máquina instalada hace 30 días está en garantía');

select is(
  (select public.sugerir_modo_servicio_detalle((select con_fecha from eq)) ->> 'modo_nombre'),
  'Garantía del equipo', 'Primero se sugiere la garantía del equipo');

select is(
  (select public.sugerir_modo_servicio_detalle((select sin_fecha from eq)) ->> 'falta_fecha_instalacion'),
  'true', 'Sin fecha de instalación, la sugerencia avisa que falta');

select is(
  (select public.sugerir_modo_servicio_detalle((select sin_fecha from eq)) ->> 'modo_nombre'),
  'Facturado', 'Sin fecha y sin soporte, se sugiere Facturado');

select is(
  (select m.nombre from public.modos_servicio m
    where m.id = public.sugerir_modo_servicio((select sin_fecha from eq))),
  'Facturado', 'sugerir_modo_servicio sigue devolviendo el modo');

-- Con soporte vigente y sin fecha, se sugiere la garantía por insumos.
update public.clientes set soporte_vigente = true where ruc = '20999800001';
select is(
  (select public.sugerir_modo_servicio_detalle((select sin_fecha from eq)) ->> 'modo_nombre'),
  'Garantía por insumos', 'Sin fecha, con soporte vigente, se sugiere Garantía por insumos');

-- Con fecha y soporte, la garantía del equipo va primero.
select is(
  (select public.sugerir_modo_servicio_detalle((select con_fecha from eq)) ->> 'modo_nombre'),
  'Garantía del equipo', 'Con fecha y soporte vigente, va primero la garantía del equipo');
update public.clientes set soporte_vigente = false where ruc = '20999800001';

-- ---------------------------------------------------------
-- 31-37. Triggers y objetos de la migración
-- ---------------------------------------------------------
select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'modos_servicio' and t.tgname = 'a_modos_servicio_requiere_pago'
                     and not t.tgisinternal),
  'Existe el trigger que marca requiere_pago en modos_servicio');

select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'casos' and t.tgname = 'c_casos_validar_pago'
                     and not t.tgisinternal),
  'Existe el trigger que valida el pago del caso');

select ok(exists (select 1 from pg_indexes
                   where schemaname = 'public' and indexname = 'equipos_empresa_id_numero_serie_unico'),
  'La unicidad de la serie es un índice parcial');

select is(
  (select count(*)::int from public.equipos
    where empresa_id = (select empresa_id from d) and numero_serie is null),
  2, 'Los dos equipos sin serie quedaron guardados');

select is(
  (select count(*)::int from public.casos
    where empresa_id = (select empresa_id from d) and pago_condicion = 'antes'),
  1, 'Solo un caso guarda la condición de pago');

select is(
  (select count(*)::int from public.casos where incidencia = 'Prueba T03 con pago'
     and pago_monto_estimado = 350.00::numeric),
  1, 'El monto estimado se guardó una sola vez');

select ok(exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname = 'public' and p.proname = 'sugerir_modo_servicio_detalle'),
  'Existe la función que devuelve el detalle de la sugerencia');

select * from finish();
rollback;
