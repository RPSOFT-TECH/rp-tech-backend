-- =========================================================
-- El glosario del dictado aprende solo (aprender_correcciones).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

create temp table emp on commit drop as select id from public.empresas where nombre = 'RP Tech Demo';
grant select on emp to authenticated;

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

-- Un dictado de un técnico con una sola corrección.
create or replace function pg_temp.dicta(p_email text, p_dictado text, p_corregido text) returns void
language plpgsql as $$
begin
  perform pg_temp.como(p_email);
  perform public.registrar_dictado(20, jsonb_build_array(jsonb_build_object('dictado', p_dictado, 'corregido', p_corregido)), 'navegador');
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create or replace function pg_temp.variantes(p_termino text) returns text[]
language sql as $$
  select variantes from public.glosario where empresa_id = (select id from emp) and termino = p_termino
$$;

-- 1. Nadie de la app llama directo a aprender.
select is(has_function_privilege('authenticated', 'public.aprender_correcciones(uuid, uuid)', 'execute'), false,
  'La app no llama directo a aprender_correcciones');

-- 2-4. Un mismo técnico: se aprende recién en el tercer dictado.
select pg_temp.dicta('tecnico1@rptech.test', 'dumpar', 'damper');
select pg_temp.dicta('tecnico1@rptech.test', 'dumpar', 'damper');
select ok(not ('dumpar' = any(pg_temp.variantes('damper'))), 'Con 2 dictados todavía no se aprende');
select pg_temp.dicta('tecnico1@rptech.test', 'dumpar', 'damper');
select ok('dumpar' = any(pg_temp.variantes('damper')), 'En el tercer dictado se aprende sola como variante');
select is((select count(*)::int from public.correcciones_frecuentes where dictado = 'dumpar'), 0,
  'Lo aprendido sale de las pendientes');

-- 5-6. Dos técnicos distintos: término nuevo, se crea "Sin clasificar".
select pg_temp.dicta('tecnico1@rptech.test', 'flaxer', 'flasher');
select pg_temp.dicta('tecnico2@rptech.test', 'flaxer', 'flasher');
select is((select categoria from public.glosario where empresa_id = (select id from emp) and termino = 'flasher'), 'otro',
  'Un término nuevo se crea solo, como "Sin clasificar"');
select ok((select aprendido_en is not null from public.glosario where empresa_id = (select id from emp) and termino = 'flasher'),
  'Queda marcado como aprendido solo');

-- 7. Si el término es un cabezal del catálogo, toma esa categoría.
select pg_temp.dicta('tecnico1@rptech.test', 'epsom i3200', 'Epson i3200');
select pg_temp.dicta('tecnico2@rptech.test', 'epsom i3200', 'Epson i3200');
select is((select categoria from public.glosario where empresa_id = (select id from emp) and termino = 'Epson i3200'), 'cabezal',
  'La categoría se deduce del catálogo de cabezales');

-- 8. Palabras comunes no se aprenden.
select pg_temp.dicta('tecnico1@rptech.test', 'que', 'qué');
select pg_temp.dicta('tecnico2@rptech.test', 'que', 'qué');
select is((select count(*)::int from public.glosario where empresa_id = (select id from emp) and termino = 'qué'), 0,
  'Una palabra común no se aprende sola');

-- 9. Si la misma palabra se corrigió de formas distintas, espera al Gerente.
select pg_temp.dicta('tecnico1@rptech.test', 'encodar', 'encoder');
select pg_temp.dicta('tecnico2@rptech.test', 'encodar', 'encóder');
select ok(not ('encodar' = any(pg_temp.variantes('encoder'))), 'Una corrección ambigua no se aprende sola');
select is((select count(*)::int from public.correcciones_frecuentes where dictado = 'encodar'), 2,
  'La corrección ambigua queda pendiente para el Gerente');

-- 10. Lo que el Gerente rechazó no se vuelve a aprender.
select pg_temp.dicta('tecnico1@rptech.test', 'guaipar', 'wiper');
select pg_temp.como('gerente@rptech.test');
select public.rechazar_correccion('guaipar', 'wiper');
select set_config('role', 'postgres', true);
select pg_temp.dicta('tecnico1@rptech.test', 'guaipar', 'wiper');
select pg_temp.dicta('tecnico2@rptech.test', 'guaipar', 'wiper');
select ok(not ('guaipar' = any(pg_temp.variantes('wiper'))), 'Una corrección rechazada no se aprende sola');

-- 11. Si la palabra dictada ya es un término, no se cambia por otra.
select pg_temp.dicta('tecnico1@rptech.test', 'cap', 'capping station');
select pg_temp.dicta('tecnico2@rptech.test', 'cap', 'capping station');
select ok(not ('cap' = any(pg_temp.variantes('capping station'))), 'Un término del glosario no se vuelve variante de otro');

-- 12. Un término desactivado por el Gerente no aprende.
update public.glosario set activo = false where empresa_id = (select id from emp) and termino = 'PrintExp';
select pg_temp.dicta('tecnico1@rptech.test', 'print expo', 'PrintExp');
select pg_temp.dicta('tecnico2@rptech.test', 'print expo', 'PrintExp');
select ok(not ('print expo' = any(pg_temp.variantes('PrintExp'))), 'Un término desactivado no aprende solo');

-- 13. El dictado aprendido se corrige en el vocabulario que usa el técnico.
select pg_temp.como('tecnico1@rptech.test');
select ok((select 'dumpar' = any(variantes) from public.vocabulario_dictado where termino = 'damper'),
  'El técnico ya recibe la variante aprendida');
select set_config('role', 'postgres', true);

select * from finish();
rollback;
