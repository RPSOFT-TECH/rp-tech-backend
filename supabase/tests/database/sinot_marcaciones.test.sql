-- =========================================================
-- SINOT-S1-T07: pruebas pgTAP de recepción de marcaciones (contrato 1).
-- Se corre con: npx supabase test db
--
-- Verifica:
--   - Contrato 1: id_biotime, codigo, nombre, fecha_hora (hora local de
--     Lima), tipo y terminal.
--   - Guarda en asistencia_marcaciones con origen 'huellero' e id_externo
--     único por empresa, y registra el lote en asistencia_importaciones.
--   - Persona con código nuevo queda como 'por_revisar' con nombre sugerido.
--   - Lote repetido no duplica marcaciones ni personas.
--   - Fecha y hora de Lima sin desfase UTC; fechas futuras o inválidas se
--     informan en errores (indice base 0) sin detener el lote.
--   - Al terminar, procesa la fecha recibida en sinot_procesar (T08).
--   - Solo service_role (detrás de x-sinot-clave) ejecuta la función.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(20);

insert into public.empresas (nombre, ruc)
values ('Empresa Marcaciones SINOT', '20999999910');

create temp table ctx on commit drop as
select
  (select id from public.empresas where nombre = 'Empresa Marcaciones SINOT') as empresa_id,
  ((now() at time zone 'America/Lima')::date - 2) as fecha_1,
  ((now() at time zone 'America/Lima')::date - 1) as fecha_2,
  ((now() at time zone 'America/Lima')::date + 5) as fecha_futura,
  gen_random_uuid() as lote_1,
  gen_random_uuid() as lote_2;
grant select on ctx to anon, authenticated;

insert into public.asistencia_configuracion (
  empresa_id, hora_entrada, tolerancia_minutos, ingreso_hasta,
  dias_laborables, limite_en_cliente, leve_hasta, grave_hasta, muy_grave_hasta
)
select empresa_id, '08:45:00', 5, '12:00:00', '{1,2,3,4,5,6,7}', '09:30:00', 15, 45, 60
from ctx;

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select empresa_id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
from ctx;

insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento)
select empresa_id, 'tardanza', v.vez, v.accion, 0
from ctx
cross join (values (1, 'aviso'), (2, 'advertencia'), (3, 'memorandum'), (4, 'memorandum')) as v(vez, accion);

-- Persona conocida activa (código 10)
insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, area, cargo, estado, aplica_reglamento
)
select empresa_id, 'Valeria Activa', 'Valeria', '10', 'soporte_tecnico', 'Técnica', 'activa', true
from ctx;

-- Lote Contrato 1 con 3 válidas (2 de persona activa, 1 de código nuevo "3" Ramos/Luis) y 4 errores
create temp table payload on commit drop as
select jsonb_build_array(
  jsonb_build_object(
    'id_biotime', 15873,
    'codigo', '10',
    'nombre', 'Activa/Valeria',
    'fecha_hora', to_char((select fecha_1 from ctx), 'YYYY-MM-DD') || ' 08:52:14',
    'tipo', '0',
    'terminal', 'K14'
  ),
  jsonb_build_object(
    'id_biotime', 15874,
    'codigo', '10',
    'nombre', 'Activa/Valeria',
    'fecha_hora', to_char((select fecha_2 from ctx), 'YYYY-MM-DD') || ' 23:40:09',
    'tipo', '1',
    'terminal', 'K14'
  ),
  jsonb_build_object(
    'id_biotime', 15875,
    'codigo', '3',
    'nombre', 'Ramos/Luis',
    'fecha_hora', to_char((select fecha_1 from ctx), 'YYYY-MM-DD') || ' 08:55:00',
    'tipo', '0',
    'terminal', 'K14'
  ),
  jsonb_build_object(
    'id_biotime', 15876,
    'codigo', '99',
    'nombre', 'Error/Fecha',
    'fecha_hora', '2026-02-30 08:50:00',
    'tipo', '0',
    'terminal', 'K14'
  ),
  jsonb_build_object(
    'id_biotime', '',
    'codigo', '99',
    'nombre', 'Sin/Biotime',
    'fecha_hora', to_char((select fecha_1 from ctx), 'YYYY-MM-DD') || ' 08:50:00'
  ),
  jsonb_build_object(
    'id_biotime', 15877,
    'codigo', '',
    'nombre', 'Sin/Codigo',
    'fecha_hora', to_char((select fecha_1 from ctx), 'YYYY-MM-DD') || ' 08:50:00'
  ),
  jsonb_build_object(
    'id_biotime', 15878,
    'codigo', '99',
    'nombre', 'Futura/Lima',
    'fecha_hora', to_char((select fecha_futura from ctx), 'YYYY-MM-DD') || ' 08:50:00'
  )
) as marcaciones;

-- ---------------------------------------------------------
-- 1. Primer envío del lote
-- ---------------------------------------------------------
create temp table res1 on commit drop as
select public.sinot_ingestar_marcaciones(
  (select empresa_id from ctx),
  (select lote_1 from ctx),
  (select marcaciones from payload),
  true,
  'RECEPCION-01'
) as r;

select is((select (r ->> 'recibidas')::int from res1), 7,
  'Contrato 1: cuenta las 7 marcaciones recibidas');
select is((select (r ->> 'insertadas')::int from res1), 3,
  'Contrato 1: inserta las 3 marcaciones válidas');
select is((select (r ->> 'repetidas')::int from res1), 0,
  'Contrato 1: 0 repetidas en el primer envío');
select is((select (r ->> 'personas_nuevas')::int from res1), 1,
  'Contrato 1: detecta y crea 1 persona nueva');
select is((select jsonb_array_length(r -> 'errores') from res1), 4,
  'Contrato 1: devuelve los 4 errores por ítem sin detener el lote');
select is(
  (select (r #>> '{errores,0,indice}') || ':' || (r #>> '{errores,0,motivo}') from res1),
  '3:fecha_hora inválida',
  'Contrato 1: informa índice base 0 y motivo fecha_hora inválida'
);

-- ---------------------------------------------------------
-- 2. Origen huellero, fecha/hora local de Lima y registro del lote
-- ---------------------------------------------------------
select is(
  (select count(*)::int from public.asistencia_marcaciones
    where empresa_id = (select empresa_id from ctx)
      and importacion_id = (select lote_1 from ctx)
      and origen = 'huellero'),
  3,
  'Guarda las marcaciones con origen huellero y vinculadas al lote'
);

select is(
  (select fecha::text || ' ' || hora::text || ' / ' || tipo_original || ' / ' || terminal
     from public.asistencia_marcaciones
    where empresa_id = (select empresa_id from ctx) and id_externo = '15874'),
  to_char((select fecha_2 from ctx), 'YYYY-MM-DD') || ' 23:40:09 / 1 / K14',
  'Conserva fecha y hora local de Lima exacta (sin desfase UTC) junto a punch_state y terminal'
);

select is(
  (select archivo || ':' || filas || ':' || insertadas || ':' || repetidas || ':' || personas_nuevas
     from public.asistencia_importaciones
    where id = (select lote_1 from ctx)),
  'biotime:RECEPCION-01:7:3:0:1',
  'Registra el resumen del lote en asistencia_importaciones'
);

-- ---------------------------------------------------------
-- 3. Persona nueva por revisar y disparo de T08 (sinot_procesar)
-- ---------------------------------------------------------
select is(
  (select nombre_mostrar || ' / ' || nombre_corto || ' / ' || nombre_huellero || ' / ' || estado
     from public.asistencia_personas
    where empresa_id = (select empresa_id from ctx) and codigo_huellero = '3'),
  'Luis Ramos / Luis / Ramos/Luis / por_revisar',
  'Código nuevo crea persona en estado por_revisar con nombre sugerido sin barra'
);

select is(
  (select count(*)::int from public.asistencia_personas
    where empresa_id = (select empresa_id from ctx) and codigo_huellero = '99'),
  0,
  'Las marcaciones con error no crean personas por_revisar'
);

select is(
  (select count(*)::int from public.sinot_tardanzas t
     join public.asistencia_personas p on p.id = t.persona_id
    where t.empresa_id = (select empresa_id from ctx) and p.codigo_huellero = '3'),
  0,
  'La persona por_revisar tiene su marcación guardada pero no genera tardanzas aún'
);

select is(
  (select t.tramo || ':' || t.minutos || ':' || t.vez || ':' || t.accion
     from public.sinot_tardanzas t
     join public.asistencia_personas p on p.id = t.persona_id
    where t.empresa_id = (select empresa_id from ctx)
      and p.codigo_huellero = '10'
      and t.fecha = (select fecha_1 from ctx)),
  'leve:7:1:aviso',
  'Al terminar la recepción se ejecuta sinot_procesar sobre la fecha recibida'
);

-- ---------------------------------------------------------
-- 4. Lote repetido sin duplicados
-- ---------------------------------------------------------
create temp table res2 on commit drop as
select public.sinot_ingestar_marcaciones(
  (select empresa_id from ctx),
  (select lote_2 from ctx),
  (select marcaciones from payload),
  true,
  'RECEPCION-01'
) as r;

select is((select (r ->> 'insertadas')::int from res2), 0,
  'Reenviar el mismo lote da 0 insertadas');
select is((select (r ->> 'repetidas')::int from res2), 3,
  'Reenviar el mismo lote cuenta las 3 marcaciones como repetidas');
select is((select (r ->> 'personas_nuevas')::int from res2), 0,
  'Reenviar el mismo lote no vuelve a crear personas');
select is(
  (select count(*)::int from public.asistencia_marcaciones
    where empresa_id = (select empresa_id from ctx)),
  3,
  'El total de marcaciones en la base permanece sin duplicados'
);

-- Si Coordinación activa a la persona nueva y se procesa la fecha, su marcación guardada ya cuenta
update public.asistencia_personas
   set estado = 'activa'
 where empresa_id = (select empresa_id from ctx) and codigo_huellero = '3';
select public.sinot_procesar((select empresa_id from ctx), (select fecha_1 from ctx));

select is(
  (select t.tramo || ':' || t.minutos from public.sinot_tardanzas t
     join public.asistencia_personas p on p.id = t.persona_id
    where t.empresa_id = (select empresa_id from ctx)
      and p.codigo_huellero = '3'
      and t.fecha = (select fecha_1 from ctx)),
  'leve:10',
  'Confirmada la persona nueva, su marcación histórica ya guardada se procesa'
);

-- ---------------------------------------------------------
-- 5. Permisos: anon y authenticated rechazados (solo service_role)
-- ---------------------------------------------------------
set local role anon;
select throws_ok(
  $$ select public.sinot_ingestar_marcaciones(
       (select empresa_id from ctx), gen_random_uuid(), '[]'::jsonb, false, 'X') $$,
  '42501', null,
  'Rol anon no puede invocar sinot_ingestar_marcaciones'
);
reset role;

set local role authenticated;
select throws_ok(
  $$ select public.sinot_ingestar_marcaciones(
       (select empresa_id from ctx), gen_random_uuid(), '[]'::jsonb, false, 'X') $$,
  '42501', null,
  'Un usuario authenticated sin clave del agente no puede invocar sinot_ingestar_marcaciones'
);
reset role;

select * from finish();
rollback;
