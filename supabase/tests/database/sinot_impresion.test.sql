-- =========================================================
-- SINOT-S1-T11: pruebas pgTAP de la función sinot_impresion
--   GET  -> sinot_impresion_listar: documentos en Por imprimir.
--   POST -> sinot_impresion_confirmar: confirma impreso o error.
-- Se corre con: npx supabase test db
--
-- Reglas verificadas:
--   - La lista solo trae documentos con PDF, SHA-256 y ruta de la
--     empresa pedida (estado Por imprimir).
--   - Confirmar "impreso" deja el documento fuera de la lista.
--   - Confirmar "error" lo deja para el siguiente ciclo y guarda el
--     detalle; nunca sale solo.
--   - Ningún documento se confirma sin el PDF o desde otro estado.
--   - Solo service_role ejecuta las funciones (protegido por clave propia).
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(22);

insert into public.empresas (nombre, ruc)
values ('Empresa Impresion SINOT', '20999999912');
create temp table e on commit drop as
  select id from public.empresas where nombre = 'Empresa Impresion SINOT';
grant select on e to authenticated;

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}' from e;

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, area, cargo, estado, aplica_reglamento
)
select id, 'Persona Impresion', 'Imp', 'I01', 'soporte_tecnico', 'Técnico de campo', 'activa', true
from e;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, p.empresa_id, '+51900000902'
from public.asistencia_personas p
where p.empresa_id = (select id from e) and p.codigo_huellero = 'I01';

create temp table m on commit drop as
select
  gen_random_uuid() as memo_por_imprimir_id,
  gen_random_uuid() as memo_error_id;
grant select on m to authenticated;

-- 1. Documento listable: por imprimir, con PDF, SHA-256 y dos copias.
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, pdf_ruta, pdf_sha256,
  copias, validado_en, creado_en
)
select
  (select memo_por_imprimir_id from m),
  (select id from e),
  'MEM-2030-0001',
  (select p.id from public.asistencia_personas p
     where p.empresa_id = (select id from e) and p.codigo_huellero = 'I01'),
  '2030-04', 1, 'por_imprimir',
  (select id from e) || '/MEM-2030-0001.pdf',
  repeat('b', 64),
  2,
  now() - interval '5 minutes', now() - interval '5 minutes';

-- 2. Documento por validar sin PDF: nunca entra en la lista ni se puede confirmar.
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, pdf_ruta, pdf_sha256,
  copias, validado_en, creado_en
)
select
  gen_random_uuid(), (select id from e), 'MEM-2030-0002',
  (select p.id from public.asistencia_personas p
     where p.empresa_id = (select id from e) and p.codigo_huellero = 'I01'),
  '2030-04', 2, 'por_validar',
  null, null, 1, null, now() - interval '4 minutes';

-- 3. Segundo documento listable para el caso de error de impresión.
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, pdf_ruta, pdf_sha256,
  copias, validado_en, creado_en
)
select
  (select memo_error_id from m),
  (select id from e),
  'MEM-2030-0004',
  (select p.id from public.asistencia_personas p
     where p.empresa_id = (select id from e) and p.codigo_huellero = 'I01'),
  '2030-04', 4, 'por_imprimir',
  (select id from e) || '/MEM-2030-0004.pdf', repeat('c', 64), 3,
  now() - interval '1 minute', now() - interval '1 minute';

-- ---------------------------------------------------------
-- 1. Lista: solo los dos documentos con PDF en estado Por imprimir
-- ---------------------------------------------------------
select is(
  jsonb_array_length(public.sinot_impresion_listar((select id from e))),
  2, 'La lista trae solo los 2 documentos en Por imprimir con PDF (excluye por_validar)');
select is(
  jsonb_array_element(public.sinot_impresion_listar((select id from e)), 0) ->> 'numero',
  'MEM-2030-0001', 'El primer elemento ordenado por validado_en es MEM-2030-0001');
select is(
  (jsonb_array_element(public.sinot_impresion_listar((select id from e)), 0) ->> 'copias')::int,
  2, 'La lista trae las copias configuradas');
select is(
  jsonb_array_element(public.sinot_impresion_listar((select id from e)), 0) ->> 'sha256',
  repeat('b', 64), 'La lista trae la huella SHA-256 del PDF');
select is(
  jsonb_array_element(public.sinot_impresion_listar((select id from e)), 0) ->> 'nombre_archivo',
  'MEM-2030-0001.pdf', 'El nombre de archivo es <numero>.pdf');
select is(
  (jsonb_array_element(public.sinot_impresion_listar((select id from e)), 0) ->> 'intentos')::int,
  0, 'El documento nuevo arranca sin intentos de impresión');

-- ---------------------------------------------------------
-- 2. Confirmar la impresión
-- ---------------------------------------------------------
select is(
  public.sinot_impresion_confirmar(
    (select id from e), (select memo_por_imprimir_id from m), 'impreso', null) ->> 'ok',
  'true', 'Confirmar impreso devuelve ok');

select is(
  (select estado from public.sinot_memorandums where id = (select memo_por_imprimir_id from m)),
  'impreso', 'La impresión confirma el estado a Impreso');
select ok(
  (select impreso_en is not null from public.sinot_memorandums where id = (select memo_por_imprimir_id from m)),
  'La impresión registra la fecha y hora');
select is(
  (select intentos_impresion from public.sinot_memorandums where id = (select memo_por_imprimir_id from m)),
  1, 'La confirmación de impresión registra un intento');

select is(
  public.sinot_impresion_confirmar(
    (select id from e), (select memo_por_imprimir_id from m), 'impreso', null) ->> 'ok',
  'false', 'Un documento impreso ya no se puede confirmar otra vez');

select is(
  jsonb_array_length(public.sinot_impresion_listar((select id from e))),
  1, 'La lista ya no incluye el documento confirmado como impreso');

-- ---------------------------------------------------------
-- 3. Error de impresión: queda para el siguiente ciclo
-- ---------------------------------------------------------
select is(
  public.sinot_impresion_confirmar(
    (select id from e), (select memo_error_id from m), 'error', 'La impresora no responde') ->> 'ok',
  'true', 'Confirmar error devuelve ok');

select is(
  (select estado from public.sinot_memorandums where id = (select memo_error_id from m)),
  'por_imprimir', 'El error deja el documento Por imprimir');
select is(
  (select intentos_impresion from public.sinot_memorandums where id = (select memo_error_id from m)),
  1, 'El error registra el intento');
select is(
  (select ultimo_error_impresion from public.sinot_memorandums where id = (select memo_error_id from m)),
  'La impresora no responde', 'El error guarda el detalle del fallo');

select is(
  (select count(*)::int from public.sinot_eventos where registro_id = (select memo_error_id from m)
     and accion = 'memorandum_error_impresion'),
  1, 'El error de impresión queda en sinot_eventos');
select is(
  (jsonb_array_element(public.sinot_impresion_listar((select id from e)), 0) ->> 'numero'),
  'MEM-2030-0004', 'La lista sigue con el documento que tuvo error para el siguiente ciclo');

-- ---------------------------------------------------------
-- 4. Validaciones de entrada
-- ---------------------------------------------------------
select throws_ok(
  $$ select public.sinot_impresion_confirmar(
       (select id from e), (select memo_error_id from m), 'error', null) $$,
  '22023', null, 'Confirmar error sin detalle requiere el detalle del fallo');

select throws_ok(
  $$ select public.sinot_impresion_confirmar(
       (select id from e), (select memo_error_id from m), 'no_existe', null) $$,
  '22023', null, 'Confirmar con un resultado inválido se rechaza');

select is(
  public.sinot_impresion_confirmar(
    '33333333-3333-4333-8333-333333333333', (select memo_error_id from m), 'impreso', null) ->> 'ok',
  'false', 'Confirmar un documento ajeno a la empresa devuelve error');

-- ---------------------------------------------------------
-- 5. Permisos: solo el service_role ejecuta las funciones
-- ---------------------------------------------------------
set local role authenticated;
select throws_ok(
  $$ select public.sinot_impresion_listar((select id from e)) $$,
  '42501', null, 'Un usuario de la app no ejecuta la lista de impresión');
reset role;

select * from finish();
rollback;
