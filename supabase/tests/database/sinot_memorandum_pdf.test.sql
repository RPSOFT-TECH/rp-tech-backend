-- ============================================================================
-- SINOT-S1-T10: pruebas pgTAP del bucket privado sinot-documentos y RPCs PDF
-- Ejecutar con: npx supabase db query --remote=<ref> --file supabase/tests/database/sinot_memorandum_pdf.test.sql
-- ============================================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(12);

-- Contexto 100% ficticio
create temp table t_ctx on commit drop as
with emp as (
  insert into public.empresas (nombre, ruc)
  values ('SINOT PDF Test Demo', '20999999902')
  returning id
),
emp_otra as (
  insert into public.empresas (nombre, ruc)
  values ('SINOT PDF Otra Empresa', '20999999903')
  returning id
)
select emp.id as empresa_id, emp_otra.id as otra_empresa_id
from emp, emp_otra;

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select empresa_id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
from t_ctx;

create temp table t_per on commit drop as
with per as (
  insert into public.asistencia_personas (
    empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, area, cargo, estado, aplica_reglamento
  )
  select empresa_id, 'Persona Ficticia PDF', 'PerPDF', 'PDF01', 'soporte_tecnico', 'Técnico de Campo', 'activa', true
  from t_ctx
  returning id
)
select id as persona_id from per;

-- 3 tardanzas ficticias en 2030-05
insert into public.sinot_tardanzas (
  empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo,
  en_cliente, periodo, vez, accion, estado
)
select x.empresa_id, p.persona_id, v.fecha::date, v.hora::time, v.mins, 'leve',
       false, '2030-05', v.vez, v.accion, 'vigente'
from t_ctx x
cross join t_per p
cross join (values
  ('2030-05-02', '08:53:00', 8,  1, 'aviso'),
  ('2030-05-06', '08:55:00', 10, 2, 'advertencia'),
  ('2030-05-09', '08:58:00', 13, 3, 'memorandum')
) as v(fecha, hora, mins, vez, accion);

-- Memorándum ficticio en estado por_validar
create temp table t_mem on commit drop as
with m as (
  insert into public.sinot_memorandums (
    empresa_id, numero, persona_id, periodo, numero_acumulado, estado
  )
  select x.empresa_id, 'MEM-2030-0001', p.persona_id, '2030-05', 3, 'por_validar'
  from t_ctx x
  cross join t_per p
  returning id
)
select id as mem_id from m;

-- Vincular detalle de la 3ra tardanza
insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
select x.empresa_id, m.mem_id, t.id
from t_ctx x
cross join t_mem m
join public.sinot_tardanzas t on t.empresa_id = x.empresa_id and t.vez = 3;

-- 1. Bucket privado sinot-documentos
select ok(
  exists (
    select 1 from storage.buckets
     where id = 'sinot-documentos' and public = false
  ),
  'Bucket privado sinot-documentos existe con public = false'
);

-- 2. RPC sinot_memorandum_datos_pdf devuelve datos del trabajador, 3 tardanzas y 0 avisos
select ok(
  (
    select (d -> 'memorandum' ->> 'numero') = 'MEM-2030-0001'
       and (d -> 'trabajador' ->> 'nombre_mostrar') = 'Persona Ficticia PDF'
       and (d -> 'trabajador' ->> 'cargo') = 'Técnico de Campo'
       and jsonb_array_length(d -> 'tardanzas') = 3
       and jsonb_array_length(d -> 'avisos') = 0
      from (
        select public.sinot_memorandum_datos_pdf(
          (select empresa_id from t_ctx),
          (select mem_id from t_mem)
        ) as d
      ) q
  ),
  'sinot_memorandum_datos_pdf devuelve trabajador, 3 tardanzas y avisos vacío'
);

-- 3..7. Roles no autorizados son rechazados con 42501
select throws_ok(
  $$select public.sinot_validar_memorandum_pdf(
      (select empresa_id from t_ctx), (select mem_id from t_mem),
      '22222222-2222-4222-8222-222222222201'::uuid, 'coordinador',
      'ruta/test.pdf', repeat('a', 64)
    )$$,
  '42501', null,
  'Rol coordinador es rechazado al validar memorándum'
);

select throws_ok(
  $$select public.sinot_validar_memorandum_pdf(
      (select empresa_id from t_ctx), (select mem_id from t_mem),
      '22222222-2222-4222-8222-222222222202'::uuid, 'tecnico',
      'ruta/test.pdf', repeat('a', 64)
    )$$,
  '42501', null,
  'Rol tecnico es rechazado al validar memorándum'
);

select throws_ok(
  $$select public.sinot_validar_memorandum_pdf(
      (select empresa_id from t_ctx), (select mem_id from t_mem),
      '22222222-2222-4222-8222-222222222203'::uuid, 'consulta',
      'ruta/test.pdf', repeat('a', 64)
    )$$,
  '42501', null,
  'Rol consulta es rechazado al validar memorándum'
);

select throws_ok(
  $$select public.sinot_validar_memorandum_pdf(
      (select empresa_id from t_ctx), (select mem_id from t_mem),
      '22222222-2222-4222-8222-222222222204'::uuid, 'ventas',
      'ruta/test.pdf', repeat('a', 64)
    )$$,
  '42501', null,
  'Rol ventas es rechazado al validar memorándum'
);

select throws_ok(
  $$select public.sinot_validar_memorandum_pdf(
      (select empresa_id from t_ctx), (select mem_id from t_mem),
      '22222222-2222-4222-8222-222222222205'::uuid, 'pantalla',
      'ruta/test.pdf', repeat('a', 64)
    )$$,
  '42501', null,
  'Rol pantalla es rechazado al validar memorándum'
);

-- 8. Aislamiento por empresa: otra empresa no puede validar el memorándum
select throws_ok(
  $$select public.sinot_validar_memorandum_pdf(
      (select otra_empresa_id from t_ctx), (select mem_id from t_mem),
      '22222222-2222-4222-8222-222222222210'::uuid, 'gerente',
      'ruta/test.pdf', repeat('b', 64)
    )$$,
  'P0002', null,
  'Otra empresa no puede validar un memorándum ajeno'
);

-- 9. Gerente valida exitosamente: pasa de por_validar a por_imprimir con ruta y SHA-256
select ok(
  (
    select (res ->> 'estado') = 'por_imprimir'
       and (res ->> 'numero') = 'MEM-2030-0001'
       and (res ->> 'numero_acumulado')::int = 3
       and (res ->> 'pdf_ruta') = 'emp/2030-05/MEM-2030-0001.pdf'
       and (res ->> 'pdf_sha256') = repeat('c', 64)
       and (res ->> 'ya_procesado')::boolean = false
      from (
        select public.sinot_validar_memorandum_pdf(
          (select empresa_id from t_ctx),
          (select mem_id from t_mem),
          '22222222-2222-4222-8222-222222222210'::uuid,
          'gerente',
          'emp/2030-05/MEM-2030-0001.pdf',
          repeat('c', 64)
        ) as res
      ) q
  ),
  'Gerente transiciona memorándum por_validar -> por_imprimir con pdf_ruta y pdf_sha256'
);

-- 10. Auditoría registrada en sinot_eventos
select is(
  (select count(*)::int from public.sinot_eventos
    where empresa_id = (select empresa_id from t_ctx)
      and tabla = 'sinot_memorandums'
      and registro_id = (select mem_id from t_mem)
      and accion = 'validar_memorandum_pdf'
      and antes ->> 'estado' = 'por_validar'
      and despues ->> 'estado' = 'por_imprimir'),
  1,
  'Se registra evento de auditoría validar_memorandum_pdf en sinot_eventos'
);

-- 11. Idempotencia: repetir con mismo SHA-256 devuelve ya_procesado = true sin duplicar evento
select ok(
  (
    select (res ->> 'ya_procesado')::boolean = true
       and (res ->> 'estado') = 'por_imprimir'
      from (
        select public.sinot_validar_memorandum_pdf(
          (select empresa_id from t_ctx),
          (select mem_id from t_mem),
          '22222222-2222-4222-8222-222222222210'::uuid,
          'gerente',
          'emp/2030-05/MEM-2030-0001.pdf',
          repeat('c', 64)
        ) as res
      ) q
  ),
  'Re-validación idempotente devuelve ya_procesado = true'
);

-- 12. No duplicó el evento en sinot_eventos tras la re-validación idempotente
select is(
  (select count(*)::int from public.sinot_eventos
    where empresa_id = (select empresa_id from t_ctx)
      and registro_id = (select mem_id from t_mem)
      and accion = 'validar_memorandum_pdf'),
  1,
  'Re-validación idempotente no duplica evento en sinot_eventos'
);

select * from finish();
rollback;
