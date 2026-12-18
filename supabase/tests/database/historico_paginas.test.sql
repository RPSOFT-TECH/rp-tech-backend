-- =========================================================
-- Histórico SIREP, contrato v2: escaneo por páginas (WebP o JPEG).
-- importar_historico_paginas, las columnas de páginas y la lectura
-- de cada página en Storage. Datos ficticios.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(18);

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create temp table ctx on commit drop as
select (select id from public.empresas where nombre = 'RP Tech Demo') as emp,
       repeat('a', 64) as sha1, repeat('b', 64) as sha2;
create temp table rutas on commit drop as
select array[(select emp from ctx) || '/' || (select sha1 from ctx) || '.webp',
             (select emp from ctx) || '/' || (select sha2 from ctx) || '.webp'] as r;
grant select on ctx, rutas to authenticated;

create temp table envio on commit drop as select jsonb_build_object(
  'version', 2,
  'sirep_id', 'v2-0001',
  'numero_talonario', '009901',
  'fecha', '2025-09-01',
  'cliente_texto', 'Cliente de Prueba SAC',
  'motivo', 'Prueba del contrato v2'
) as d;

create temp table res (clave text primary key, valor jsonb) on commit drop;

-- 1. Importa con dos páginas
insert into res values ('creado', public.importar_historico_paginas(
  (select emp from ctx), (select d from envio), (select r from rutas),
  array[(select sha1 from ctx), (select sha2 from ctx)], 'image/webp'));

select is((select valor ->> 'resultado' from res where clave = 'creado'), 'creado', 'v2: crea el reporte con sus páginas');

select results_eq(
  $$select escaneo_ruta, escaneo_tipo, escaneo_paginas, escaneo_sha256, escaneo_paginas_rutas, escaneo_paginas_sha256
      from public.reportes_historicos where sirep_id = 'v2-0001'$$,
  $$select (select r from rutas)[1], 'image/webp'::text, 2, (select sha1 from ctx),
           (select r from rutas), array[(select sha1 from ctx), (select sha2 from ctx)]$$,
  'v2: escaneo_ruta es la página 1, tipo WebP, 2 páginas con su ruta y huella');

-- 2. Mismas reglas que v1 (pasa por importar_historico)
select is(
  public.importar_historico_paginas((select emp from ctx), (select d from envio), (select r from rutas),
    array[(select sha1 from ctx), (select sha2 from ctx)], 'image/webp') ->> 'resultado',
  'ya_existia', 'v2: el mismo sirep_id responde ya_existia');

select is(
  public.importar_historico_paginas((select emp from ctx),
    (select d from envio) || '{"sirep_id": "v2-0002"}', (select r from rutas),
    array[(select sha1 from ctx), (select sha2 from ctx)], 'image/webp') ->> 'codigo',
  'talonario_duplicado', 'v2: el talonario repetido con otro sirep_id se rechaza');

select is(
  public.importar_historico_paginas((select emp from ctx),
    (select d from envio) || '{"sirep_id": "v2-0003", "numero_talonario": "009903", "fecha": "14/08/2025"}',
    array[(select r from rutas)[1]], array[(select sha1 from ctx)], 'image/webp') -> 'campos' ->> 'fecha',
  'formato AAAA-MM-DD', 'v2: valida los datos igual que v1');

-- 3. Páginas inválidas
select is(
  public.importar_historico_paginas((select emp from ctx), (select d from envio) || '{"sirep_id": "v2-0004", "numero_talonario": "009904"}',
    array[]::text[], array[]::text[], 'image/webp') ->> 'codigo',
  'datos_invalidos', 'v2: sin páginas se rechaza');
select is(
  public.importar_historico_paginas((select emp from ctx), (select d from envio) || '{"sirep_id": "v2-0004", "numero_talonario": "009904"}',
    (select r from rutas), array[(select sha1 from ctx)], 'image/webp') ->> 'codigo',
  'datos_invalidos', 'v2: rutas y huellas de distinto largo se rechazan');
select is(
  public.importar_historico_paginas((select emp from ctx), (select d from envio) || '{"sirep_id": "v2-0004", "numero_talonario": "009904"}',
    array['otra-empresa/x.webp'], array[(select sha1 from ctx)], 'image/webp') ->> 'codigo',
  'datos_invalidos', 'v2: una ruta fuera de la carpeta de la empresa se rechaza');
select is(
  public.importar_historico_paginas((select emp from ctx), (select d from envio) || '{"sirep_id": "v2-0004", "numero_talonario": "009904"}',
    array[(select r from rutas)[1]], array[(select sha1 from ctx)], 'application/pdf') ->> 'codigo',
  'datos_invalidos', 'v2: solo WebP o JPEG');
select is((select count(*)::int from public.reportes_historicos where sirep_id = 'v2-0004'), 0, 'v2: un envío rechazado no guarda nada');

select is(
  public.importar_historico_paginas((select emp from ctx), (select d from envio) || '{"sirep_id": "v2-0004", "numero_talonario": "009904", "version": 1}',
    array[(select r from rutas)[1]], array[(select sha1 from ctx)], 'image/webp') -> 'campos' ->> 'version',
  'con escaneo.imagenes la versión es 2', 'v2: el envío con páginas declara la versión 2');

-- 4. La tabla no acepta listas incoherentes
select throws_ok(
  $$update public.reportes_historicos set escaneo_paginas_rutas = array['x'] where sirep_id = 'v2-0001'$$,
  '42501', null, 'Las páginas no se cambian después de importar (el reporte está cerrado)');
select throws_ok(
  $$insert into public.reportes_historicos
      (empresa_id, sirep_id, escaneo_ruta, escaneo_sha256, escaneo_tipo, escaneo_paginas, escaneo_paginas_rutas, escaneo_paginas_sha256)
    values ((select emp from ctx), 'v2-mal', 'y', repeat('d', 64), 'image/webp', 1, array['x'], array[repeat('d', 64)])$$,
  '23514', null, 'La primera página tiene que ser escaneo_ruta');

-- 5. Lectura de cada página en Storage (el archivo lo sube el servidor)
insert into storage.objects (bucket_id, name, owner, metadata)
select 'historicos', x, null, '{"mimetype": "image/webp"}'::jsonb from unnest((select r from rutas)) as x;

select pg_temp.como('gerente@rptech.test');
select is(
  (select count(*)::int from storage.objects where bucket_id = 'historicos' and name in (select unnest(r) from rutas)),
  2, 'El gerente lee las dos páginas del reporte');
select pg_temp.como('coordinador@otra.test');
select is(
  (select count(*)::int from storage.objects where bucket_id = 'historicos' and name in (select unnest(r) from rutas)),
  0, 'Otra empresa no lee las páginas');
select pg_temp.como('tecnico1@rptech.test');
select is(
  (select count(*)::int from storage.objects where bucket_id = 'historicos' and name in (select unnest(r) from rutas)),
  0, 'Un técnico no lee las páginas (no ve el histórico)');

-- 6. Solo el servidor importa
select throws_ok(
  $$select public.importar_historico_paginas((select emp from ctx), '{}'::jsonb, array['x'], array['y'], 'image/webp')$$,
  '42501', null, 'Un usuario no puede llamar a importar_historico_paginas');
select set_config('role', 'postgres', true);
select set_config('request.jwt.claims', '', true);

-- 7. v1 sigue funcionando (PDF en un solo archivo)
select is(
  public.importar_historico((select emp from ctx),
    ((select d from envio) - 'version') || jsonb_build_object('sirep_id', 'v1-0001', 'numero_talonario', '009905',
      'escaneo_sha256', repeat('c', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 1),
    (select emp from ctx) || '/' || repeat('c', 64) || '.pdf') ->> 'resultado',
  'creado', 'v1: un PDF se sigue importando igual');

select * from finish();
rollback;
