-- SINOT-S1-T08: casos límite del documento del Sprint 1 ("Casos límite")
-- contra public.sinot_procesar, que usa la regla del núcleo (asistencia_calcular).
-- Ingreso 8:45, tolerancia 5, leve hasta 15, grave hasta 45, muy grave hasta 60,
-- ingreso hasta 12:00, límite en cliente 9:30. Periodo: mes.
-- Datos ficticios. Ejecutar con: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(34);

-- ---------------------------------------------------------------------------
-- Empresa de prueba. La configuración, reglas y plantillas de SINOT las crea
-- sinot_procesar con sinot_preparar_empresa (lo que pasa con una empresa nueva).
-- ---------------------------------------------------------------------------
create temp table t_ctx on commit drop as
with emp as (
  insert into public.empresas (nombre, ruc) values ('SINOT Casos Limite', '20999999901') returning id
)
select id as empresa_id from emp;

insert into public.asistencia_configuracion (
  empresa_id, hora_entrada, tolerancia_minutos, ingreso_hasta, dias_laborables,
  limite_en_cliente, leve_hasta, grave_hasta, muy_grave_hasta)
select empresa_id, '08:45', 5, '12:00', '{1,2,3,4,5,6}', '09:30', 15, 45, 60 from t_ctx;

-- Una persona por caso (código = caso). "NOREG" no aplica reglamento.
insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento)
select empresa_id, 'Persona ' || c, 'P' || c, c, 'activa', c <> 'NOREG'
from t_ctx cross join unnest(array[
  'T0850', 'T0851', 'T0900', 'T0901', 'T0930', 'T0945', 'T0946', 'DOBLE', 'TARDE',
  'CLI_OK', 'CLI_TARDE', 'CONTEO', 'PERMISO', 'AUTORIZA', 'NOAUTORIZA', 'NOREG', 'SINTEL'
]) as c;

create temp table t_per on commit drop as
select p.codigo_huellero as c, p.id from public.asistencia_personas p join t_ctx x on x.empresa_id = p.empresa_id;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, x.empresa_id, '+51900000' || lpad(row_number() over ()::text, 3, '0')
from t_per p cross join t_ctx x where p.c <> 'SINTEL';

-- Marcaciones (lunes 1 de abril de 2030 salvo el conteo).
insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, id_externo)
select x.empresa_id, p.id, v.f::date, v.h::time, 'sinot', 'cl-' || v.c || '-' || v.f || '-' || v.h
from t_ctx x
join (values
  ('T0850',      '2030-04-01', '08:50:59'),
  ('T0851',      '2030-04-01', '08:51:00'),
  ('T0900',      '2030-04-01', '09:00:59'),
  ('T0901',      '2030-04-01', '09:01:00'),
  ('T0930',      '2030-04-01', '09:30:59'),
  ('T0945',      '2030-04-01', '09:45:59'),
  ('T0946',      '2030-04-01', '09:46:00'),
  ('DOBLE',      '2030-04-01', '08:52:00'),
  ('DOBLE',      '2030-04-01', '08:53:00'),
  ('TARDE',      '2030-04-01', '16:22:00'),
  ('CLI_OK',     '2030-04-01', '09:50:00'),
  ('CLI_TARDE',  '2030-04-01', '09:55:00'),
  ('PERMISO',    '2030-04-01', '08:58:00'),
  ('AUTORIZA',   '2030-04-01', '10:05:00'),
  ('NOAUTORIZA', '2030-04-01', '10:10:00'),
  ('NOREG',      '2030-04-01', '09:10:00'),
  ('SINTEL',     '2030-04-01', '09:05:00'),
  ('CONTEO',     '2030-04-01', '08:55:00'),
  ('CONTEO',     '2030-04-02', '09:10:00'),
  ('CONTEO',     '2030-04-03', '09:35:00'),
  ('CONTEO',     '2030-04-04', '08:56:00'),
  ('CONTEO',     '2030-05-01', '08:57:00')
) as v(c, f, h) on true
join t_per p on p.c = v.c;

-- Ingreso en cliente: llegó 9:20 (límite 9:30) y 9:40.
insert into public.asistencia_novedades (empresa_id, persona_id, tipo, desde, hasta, hora_llegada, hora_limite)
select x.empresa_id, p.id, 'ingreso_en_cliente', '2030-04-01', '2030-04-01', v.h::time, '09:30'
from t_ctx x join t_per p on true
join (values ('CLI_OK', '09:20'), ('CLI_TARDE', '09:40')) as v(c, h) on v.c = p.c;

select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-01');

create temp view v_t as
select p.c, t.* from public.sinot_tardanzas t join t_per p on p.id = t.persona_id;

-- ---------------------------------------------------------------------------
-- Tramos (tabla "Casos límite")
-- ---------------------------------------------------------------------------
select is((select count(*)::int from v_t where c = 'T0850'), 0, 'Ingreso 8:50:59: a tiempo, sin tardanza');
select results_eq($$select tramo, minutos from v_t where c = 'T0851'$$, $$values ('leve'::text, 6)$$, 'Ingreso 8:51:00: leve, +6');
select results_eq($$select tramo, minutos from v_t where c = 'T0900'$$, $$values ('leve'::text, 15)$$, 'Ingreso 9:00:59: leve, +15');
select results_eq($$select tramo, minutos from v_t where c = 'T0901'$$, $$values ('grave'::text, 16)$$, 'Ingreso 9:01:00: grave, +16');
select results_eq($$select tramo, minutos from v_t where c = 'T0930'$$, $$values ('grave'::text, 45)$$, 'Ingreso 9:30:59: grave, +45');
select results_eq(
  $$select tramo, minutos, estado, vez, accion from v_t where c = 'T0945'$$,
  $$values ('muy_grave'::text, 60, 'vigente'::text, 1, 'aviso'::text)$$,
  'Ingreso 9:45:59: muy grave, +60, cuenta como tardanza (vez 1, aviso)');
select results_eq(
  $$select tramo, estado, vez from v_t where c = 'T0946'$$,
  $$values ('fuera_de_hora'::text, 'por_decidir'::text, null::int)$$,
  'Ingreso 9:46:00: fuera de hora, por decidir, sin contar');
select results_eq(
  $$select count(*)::int, min(hora_ingreso) from v_t where c = 'DOBLE'$$,
  $$values (1, '08:52'::time)$$,
  'Marcaciones 8:52 y 8:53: una sola tardanza, ingreso 8:52');
select is((select count(*)::int from v_t where c = 'TARDE'), 0, 'Sin marcación hasta las 12:00 y una a las 16:22: no es tardanza');
select is((select count(*)::int from v_t where c = 'CLI_OK'), 0, 'Ingreso en cliente 9:20, límite 9:30: a tiempo');
select results_eq(
  $$select tramo, minutos, en_cliente from v_t where c = 'CLI_TARDE'$$,
  $$values ('leve'::text, 10, true)$$,
  'Ingreso en cliente 9:40, límite 9:30: leve, +10');
select is((select count(*)::int from v_t where c = 'NOREG'), 0, 'Persona con "aplica reglamento" en no: no genera tardanzas');

-- ---------------------------------------------------------------------------
-- Mensajes
-- ---------------------------------------------------------------------------
select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c in ('T0946', 'NOAUTORIZA')),
  0, 'Fuera de hora sin decisión: no hay mensaje');
select ok(
  (select texto from public.sinot_mensajes m join t_per p on p.id = m.persona_id where p.c = 'T0945')
    like '%Hola, PT0945. Hoy 01/04/2030 tu ingreso se registró a las 09:45: 60 min de tardanza (muy grave). Es tu 1.ª tardanza del mes.%',
  'El aviso usa la plantilla del documento con sus variables');
select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c = 'T0945' and (m.texto like '%{%' or m.estado <> 'por_aprobar')),
  0, 'Sin variables sin resolver; en modo revisión queda por aprobar');
select results_eq(
  $$select m.telefono is null, m.estado from public.sinot_mensajes m join t_per p on p.id = m.persona_id where p.c = 'SINTEL'$$,
  $$values (true, 'por_aprobar'::text)$$,
  'Persona sin teléfono: el mensaje queda en la bandeja sin teléfono');

-- ---------------------------------------------------------------------------
-- Conteo y acciones (1.ª a 4.ª del mes, y el mes siguiente)
-- ---------------------------------------------------------------------------
select public.sinot_procesar((select empresa_id from t_ctx), d)
from unnest(array[date '2030-04-02', date '2030-04-03', date '2030-04-04']) as d;

select results_eq(
  $$select fecha, vez, accion from v_t where c = 'CONTEO' and periodo = '2030-04' order by fecha$$,
  $$values ('2030-04-01'::date, 1, 'aviso'::text), ('2030-04-02'::date, 2, 'advertencia'::text),
           ('2030-04-03'::date, 3, 'memorandum'::text), ('2030-04-04'::date, 4, 'memorandum'::text)$$,
  '1.ª aviso, 2.ª advertencia, 3.ª y 4.ª memorándum (la 3.ª es muy grave y cuenta)');
select results_eq(
  $$select m.estado, m.numero_acumulado from public.sinot_memorandums m join t_per p on p.id = m.persona_id
     where p.c = 'CONTEO' order by m.numero$$,
  $$values ('por_validar'::text, 1), ('por_validar'::text, 2)$$,
  'Tercera tardanza: memorándum por validar; cuarta: otro memorándum');
select results_eq(
  $$select (public.sinot_memorandum_datos(m.id) ->> 'numero_acumulado')::int
      from public.sinot_memorandums m join t_per p on p.id = m.persona_id
     where p.c = 'CONTEO' order by m.numero$$,
  $$values (1), (2)$$,
  'El acumulado del PDF cuenta hasta ese memorándum, aunque se hayan creado juntos');
select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c = 'CONTEO' and m.tipo = 'memorandum'),
  0, 'El mensaje del memorándum sale después de la validación, no antes');
select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c = 'CONTEO' and m.tipo in ('aviso', 'advertencia')),
  2, 'Aviso y advertencia preparados una vez cada uno');

select public.sinot_procesar((select empresa_id from t_ctx), date '2030-05-01');
select results_eq(
  $$select vez, accion from v_t where c = 'CONTEO' and fecha = '2030-05-01'$$,
  $$values (1, 'aviso'::text)$$,
  'Primer día del periodo siguiente: el conteo vuelve a cero');

-- Reprocesar (marcación tardía o lote repetido): nada se duplica ni se repite.
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-03');
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-01');
select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id where p.c = 'CONTEO'),
  3, 'Reprocesar un día no repite los avisos ya preparados');
select is(
  (select count(*)::int from public.sinot_memorandums m join t_per p on p.id = m.persona_id where p.c = 'CONTEO'),
  2, 'Reprocesar un día no duplica memorándums');

-- ---------------------------------------------------------------------------
-- Permiso registrado después del aviso: anulada, conteo recalculado y corrección
-- ---------------------------------------------------------------------------
update public.sinot_mensajes m set estado = 'enviado', enviado_en = now()
  from t_per p where p.id = m.persona_id and p.c = 'PERMISO';
insert into public.asistencia_novedades (empresa_id, persona_id, tipo, desde, hasta)
select x.empresa_id, p.id, 'permiso', '2030-04-01', '2030-04-01' from t_ctx x join t_per p on p.c = 'PERMISO';
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-01');

select results_eq(
  $$select estado, vez from v_t where c = 'PERMISO'$$,
  $$values ('anulada'::text, null::int)$$,
  'Permiso después del aviso: la tardanza se anula');
select ok(
  (select texto from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c = 'PERMISO' and m.tipo = 'correccion') like '%Se anuló la tardanza del 01/04/2030 por permiso. Tu conteo del mes queda en 0.%',
  'Permiso después del aviso: mensaje de corrección con el conteo recalculado');

-- Si el permiso se borra, la tardanza vuelve.
delete from public.asistencia_novedades n using t_per p where p.id = n.persona_id and p.c = 'PERMISO';
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-01');
select results_eq(
  $$select estado, vez from v_t where c = 'PERMISO'$$,
  $$values ('vigente'::text, 1)$$,
  'Si se borra el permiso, la tardanza vuelve a contar');

-- ---------------------------------------------------------------------------
-- Fuera de hora: Autorizado (cuenta como muy grave) o No autorizado
-- ---------------------------------------------------------------------------
create temp table t_ids on commit drop as select c, id from v_t where c in ('AUTORIZA', 'NOAUTORIZA');
grant select on t_ids to authenticated;

select set_config('request.jwt.claims',
  json_build_object('sub', (select id from auth.users where email = 'superadmin@rptech.test'), 'role', 'authenticated')::text, true);
set local role authenticated;

select results_eq(
  $$select public.sinot_decidir((select id from t_ids where c = 'AUTORIZA'), true, 'Servicio de urgencia') ->> 'estado',
           public.sinot_decidir((select id from t_ids where c = 'NOAUTORIZA'), false) ->> 'estado'$$,
  $$values ('autorizada'::text, 'no_autorizada'::text)$$,
  'La coordinación decide Autorizado o No autorizado');

reset role;
select results_eq(
  $$select tramo, vez, accion from v_t where c = 'AUTORIZA'$$,
  $$values ('muy_grave'::text, 1, 'aviso'::text)$$,
  'Fuera de hora autorizado: cuenta como tardanza muy grave');
select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id where p.c = 'AUTORIZA' and m.tipo = 'aviso'),
  1, 'Fuera de hora autorizado: se prepara el aviso');
select results_eq(
  $$select estado, accion, vez from v_t where c = 'NOAUTORIZA'$$,
  $$values ('no_autorizada'::text, 'inasistencia'::text, null::int)$$,
  'Fuera de hora no autorizado: queda como inasistencia, sin contar');

-- Una decisión no se pisa al reprocesar.
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-01');
select is((select estado from v_t where c = 'AUTORIZA'), 'autorizada', 'Reprocesar respeta la decisión de la coordinación');

-- ---------------------------------------------------------------------------
-- Permisos de las funciones
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims',
  json_build_object('sub', (select id from auth.users where email = 'tecnico1@rptech.test'), 'role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok($$select public.sinot_reprocesar(date '2030-04-01')$$, '42501', null, 'Un técnico no recalcula la asistencia de SINOT');
select throws_ok($$select public.sinot_decidir((select id from t_ids where c = 'NOAUTORIZA'), true)$$, null, null, 'Un técnico no decide un fuera de hora');
reset role;

select * from finish();
rollback;
