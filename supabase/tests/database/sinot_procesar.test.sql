-- SINOT-S1-T08: pruebas pgTAP de public.sinot_procesar(p_empresa_id, p_fecha)
-- Ejecutar con: npx supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(18);

create temp table t_ctx on commit drop as
with emp as (
  insert into public.empresas (nombre, ruc)
  values ('SINOT Test Demo', '20999999901')
  returning id
)
select id as empresa_id from emp;

insert into public.asistencia_configuracion (
  empresa_id, hora_entrada, tolerancia_minutos, ingreso_hasta,
  dias_laborables, limite_en_cliente, leve_hasta, grave_hasta, muy_grave_hasta
)
select empresa_id, '08:45:00', 5, '12:00:00', '{1,2,3,4,5,6}', '09:30:00', 15, 45, 60
from t_ctx;

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select empresa_id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
from t_ctx;

insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento)
select empresa_id, 'tardanza', v.vez, v.accion, v.dias
from t_ctx
cross join (values
  (1, 'aviso',       0),
  (2, 'advertencia', 0),
  (3, 'memorandum',  0),
  (4, 'memorandum',  1)
) as v(vez, accion, dias);

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
select empresa_id, v.tipo, v.texto
from t_ctx
cross join (values
  ('aviso',       'Hola {{nombre}}, tardanza {{fecha}} {{hora}} ({{minutos}}m), vez {{vez}} en {{periodo}}.'),
  ('advertencia', 'Hola {{nombre}}, 2da tardanza {{fecha}} ({{minutos}}m), vez {{vez}} en {{periodo}}.'),
  ('memorandum',  'Hola {{nombre}}, memo {{numero}} por vez {{vez}} el {{fecha}} ({{minutos}}m) en {{periodo}}.'),
  ('correccion',  'Hola {{nombre}}, corrección del {{fecha}}.')
) as v(tipo, texto);

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento
)
select empresa_id, 'Persona ' || c, 'Per' || c, c, 'activa', true
from t_ctx
cross join unnest(array['S01','S02','S03','S04','S05','S06']) as c;

create temp table t_per on commit drop as
select p.codigo_huellero as c, p.id
from public.asistencia_personas p
join t_ctx x on x.empresa_id = p.empresa_id;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, x.empresa_id, '+519000002' || right(p.c, 2)
from t_per p
cross join t_ctx x;

insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, id_externo)
select x.empresa_id, p.id, v.fecha::date, v.hora::time, 'sinot', 'test-' || v.c || '-' || v.fecha
from t_ctx x
join (values
  ('S01', '2030-04-01', '08:48:00'),
  ('S02', '2030-04-01', '08:53:00'),
  ('S02', '2030-04-02', '08:54:00'),
  ('S02', '2030-04-03', '08:55:00'),
  ('S02', '2030-04-04', '08:56:00'),
  ('S03', '2030-04-01', '09:05:00'),
  ('S04', '2030-04-01', '09:35:00'),
  ('S05', '2030-04-01', '09:55:00'),
  ('S06', '2030-04-01', '08:55:00')
) as v(c, fecha, hora) on true
join t_per p on p.c = v.c;

insert into public.sinot_tardanzas (
  empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo,
  en_cliente, periodo, vez, accion, estado, motivo
)
select x.empresa_id, p.id, date '2030-04-01', time '08:55:00', 10, 'leve',
       false, '2030-04', null, 'ninguna', 'autorizada', 'Permiso aprobado'
from t_ctx x
join t_per p on p.c = 'S06';

select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-01');

select ok(
  exists (
    select 1 from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
     where p.c = 'S01' and t.fecha = '2030-04-01'
       and t.tramo = 'a_tiempo' and t.minutos = 0 and t.vez is null
       and t.accion = 'ninguna' and t.estado = 'vigente'
  ),
  'S01 puntual se registra como a_tiempo / ninguna / vigente'
);

select ok(
  exists (
    select 1 from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
     where p.c = 'S02' and t.fecha = '2030-04-01'
       and t.tramo = 'leve' and t.minutos = 8 and t.vez = 1
       and t.accion = 'aviso' and t.estado = 'vigente'
  ),
  'S02 día 1 se registra como leve / vez 1 / aviso'
);

select ok(
  exists (
    select 1 from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
     where p.c = 'S03' and t.fecha = '2030-04-01'
       and t.tramo = 'grave' and t.minutos = 20 and t.vez = 1
       and t.accion = 'aviso' and t.estado = 'vigente'
  ),
  'S03 día 1 se registra como grave / vez 1 / aviso'
);

select ok(
  exists (
    select 1 from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
     where p.c = 'S04' and t.fecha = '2030-04-01'
       and t.tramo = 'muy_grave' and t.vez is null
       and t.accion = 'por_decidir' and t.estado = 'por_decidir'
  ),
  'S04 muy_grave queda en estado por_decidir sin acumular vez'
);

select ok(
  exists (
    select 1 from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
     where p.c = 'S05' and t.fecha = '2030-04-01'
       and t.tramo = 'fuera_de_hora' and t.vez is null
       and t.accion = 'inasistencia' and t.estado = 'por_decidir'
  ),
  'S05 fuera_de_hora queda como inasistencia / por_decidir'
);

select ok(
  exists (
    select 1 from public.sinot_mensajes m join t_per p on p.id = m.persona_id
     where p.c = 'S02' and m.tipo = 'aviso' and m.estado = 'por_aprobar'
       and m.telefono = '+51900000202'
       and m.texto like 'Hola PerS02,%'
       and position('{{' in m.texto) = 0
  ),
  'S02 genera mensaje aviso por_aprobar con teléfono y placeholders resueltos'
);

select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c in ('S01', 'S04', 'S05', 'S06')),
  0,
  'No se generan mensajes para a_tiempo, muy_grave, fuera_de_hora ni autorizada'
);

select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-02');
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-03');
select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-04');

select is(
  (select t.vez || ':' || t.accion from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'S02' and t.fecha = '2030-04-02'),
  '2:advertencia',
  'S02 día 2 acumula vez 2 con acción advertencia'
);

select is(
  (select t.vez || ':' || t.accion from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'S02' and t.fecha = '2030-04-03'),
  '3:memorandum',
  'S02 día 3 acumula vez 3 con acción memorandum'
);

select is(
  (select m.numero || ':' || m.estado || ':' || m.numero_acumulado
     from public.sinot_memorandums m join t_per p on p.id = m.persona_id
    where p.c = 'S02' and m.periodo = '2030-04' and m.numero_acumulado = 3),
  'MEM-2030-0001:por_validar:3',
  'S02 vez 3 crea MEM-2030-0001 en estado por_validar'
);

select is(
  (select count(*)::int from public.sinot_memorandum_detalle d
     join public.sinot_memorandums m on m.id = d.memorandum_id
    where m.empresa_id = (select empresa_id from t_ctx) and m.numero = 'MEM-2030-0001'),
  1,
  'MEM-2030-0001 tiene su detalle vinculado en sinot_memorandum_detalle'
);

select is(
  (select m.numero || ':' || m.estado || ':' || m.numero_acumulado
     from public.sinot_memorandums m join t_per p on p.id = m.persona_id
    where p.c = 'S02' and m.periodo = '2030-04' and m.numero_acumulado = 4),
  'MEM-2030-0002:por_validar:4',
  'S02 vez 4 crea MEM-2030-0002 en estado por_validar'
);

select ok(
  exists (
    select 1 from public.sinot_mensajes m join t_per p on p.id = m.persona_id
     where p.c = 'S02' and m.tipo = 'memorandum'
       and m.texto like '%MEM-2030-0002%'
       and position('{{' in m.texto) = 0
  ),
  'Mensaje de memorándum resuelve {{numero}} correctamente'
);

select is(
  (select t.estado || ':' || t.accion from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'S06' and t.fecha = '2030-04-01'),
  'autorizada:ninguna',
  'S06 mantiene estado autorizada sin ser sobreescrita por sinot_procesar'
);

select public.sinot_procesar((select empresa_id from t_ctx), date '2030-04-03');

select is(
  (select count(*)::int from public.sinot_tardanzas
    where empresa_id = (select empresa_id from t_ctx) and fecha = '2030-04-03'),
  1,
  'Re-ejecutar sinot_procesar no duplica registros en sinot_tardanzas'
);

select is(
  (select count(*)::int from public.sinot_memorandums
    where empresa_id = (select empresa_id from t_ctx)),
  2,
  'Re-ejecutar sinot_procesar no duplica registros en sinot_memorandums'
);

select is(
  (select count(*)::int from public.sinot_mensajes m join t_per p on p.id = m.persona_id
    where p.c = 'S02'),
  4,
  'Re-ejecutar sinot_procesar no duplica registros en sinot_mensajes'
);

select ok(
  exists (
    select 1 from public.sinot_eventos
     where empresa_id = (select empresa_id from t_ctx)
       and accion = 'sinot_procesar'
       and despues ->> 'fecha' = '2030-04-03'
  ),
  'sinot_eventos registra auditoría de ejecución de sinot_procesar'
);

select * from finish();
rollback;
