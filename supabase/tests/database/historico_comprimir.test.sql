-- =========================================================
-- Histórico: conversión de un escaneo PDF a páginas WebP
-- (historico_escaneo_a_paginas, que usa scripts/historico/comprimir-escaneos).
-- Datos ficticios.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

create temp table ctx on commit drop as
select (select id from public.empresas where nombre = 'RP Tech Demo') as emp;

-- Un reporte v1 con su PDF
create temp table rep on commit drop as
select (public.importar_historico((select emp from ctx),
  jsonb_build_object('sirep_id', 'cmp-t1', 'numero_talonario', 'CMPT01', 'fecha', '2025-10-01',
                     'escaneo_sha256', repeat('c', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 2),
  (select emp from ctx) || '/' || repeat('c', 64) || '.pdf') ->> 'id')::uuid as id;

create temp table rutas on commit drop as
select array[(select emp from ctx) || '/' || repeat('a', 64) || '.webp',
             (select emp from ctx) || '/' || repeat('b', 64) || '.webp'] as r,
       array[repeat('a', 64), repeat('b', 64)] as s;

-- 1. Conversión
create temp table res on commit drop as
select public.historico_escaneo_a_paginas((select id from rep), (select r from rutas), (select s from rutas)) as v;

select is((select v ->> 'ok' from res), 'true', 'Convierte el PDF en dos páginas WebP');
select is((select v ->> 'ruta_anterior' from res), (select emp from ctx) || '/' || repeat('c', 64) || '.pdf',
  'Devuelve la ruta del PDF para borrarlo');
select results_eq(
  $$select escaneo_tipo, escaneo_paginas, escaneo_ruta, escaneo_sha256, escaneo_original_sha256, escaneo_paginas_rutas,
           escaneo_comprimido_en is not null
      from public.reportes_historicos where id = (select id from rep)$$,
  $$select 'image/webp'::text, 2, (select r from rutas)[1], repeat('a', 64), repeat('c', 64), (select r from rutas), true$$,
  'El reporte queda con sus páginas y guarda la huella del PDF original');

-- 2. Una sola vez, y solo PDF
select is((public.historico_escaneo_a_paginas((select id from rep), (select r from rutas), (select s from rutas))) ->> 'motivo',
  'ya tiene páginas', 'No se convierte dos veces');

create temp table rep2 on commit drop as
select (public.importar_historico((select emp from ctx),
  jsonb_build_object('sirep_id', 'cmp-t2', 'numero_talonario', 'CMPT02', 'fecha', '2025-10-01',
                     'escaneo_sha256', repeat('d', 64), 'escaneo_tipo', 'image/jpeg', 'escaneo_paginas', 1),
  (select emp from ctx) || '/' || repeat('d', 64) || '.jpg') ->> 'id')::uuid as id;
select is((public.historico_escaneo_a_paginas((select id from rep2), array[(select r from rutas)[1]], array[repeat('a', 64)])) ->> 'motivo',
  'no es un PDF', 'Solo convierte escaneos PDF');

create temp table rep3 on commit drop as
select (public.importar_historico((select emp from ctx),
  jsonb_build_object('sirep_id', 'cmp-t3', 'numero_talonario', 'CMPT03', 'fecha', '2025-10-01',
                     'escaneo_sha256', repeat('e', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 1),
  (select emp from ctx) || '/' || repeat('e', 64) || '.pdf') ->> 'id')::uuid as id;
select is((public.historico_escaneo_a_paginas((select id from rep3), array['otra-empresa/x.webp'], array[repeat('a', 64)])) ->> 'ok',
  'false', 'Rechaza una ruta fuera de la carpeta de la empresa');
select is((public.historico_escaneo_a_paginas((select id from rep3), array[(select emp from ctx) || '/x.png'], array[repeat('a', 64)])) ->> 'ok',
  'false', 'Rechaza una página que no es WebP');
select is((select escaneo_tipo from public.reportes_historicos where id = (select id from rep3)), 'application/pdf',
  'Un intento rechazado no cambia el reporte');

-- 3. El reporte sigue cerrado fuera de la función, y solo el servidor la llama
select throws_ok(
  $$update public.reportes_historicos set escaneo_tipo = 'image/webp' where id = (select id from rep3)$$,
  '42501', null, 'El escaneo no se cambia con un update directo');

select set_config('role', 'authenticated', true);
select throws_ok(
  $$select public.historico_escaneo_a_paginas(gen_random_uuid(), array['x'], array['y'])$$,
  '42501', null, 'Un usuario no puede llamar a historico_escaneo_a_paginas');

select * from finish();
rollback;
