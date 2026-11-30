-- =========================================================
-- RPT-S4-T13 y T14: glosario técnico del dictado y su aprendizaje.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(13);

create temp table emp on commit drop as select nombre, id from public.empresas;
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

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

-- 1-3. Carga inicial con los términos del Sprint 4.
select ok((select count(*) >= 11 from public.glosario
            where empresa_id = (select id from emp where nombre = 'RP Tech Demo')), 'Carga inicial del glosario');
select ok((select 'guaiper' = any(variantes) from public.glosario
            where empresa_id = (select id from emp where nombre = 'RP Tech Demo') and termino = 'wiper'),
  'Cada término trae sus variantes (wiper <- guaiper)');
select throws_ok($$ insert into public.glosario (empresa_id, termino, categoria) values ((select id from emp where nombre = 'RP Tech Demo'), 'zz', 'otra cosa') $$,
  '23514', null, 'La categoría es una de las del Sprint 4');

-- 4-5. El vocabulario reúne glosario y catálogos (cabezales, modelos de equipo, repuestos).
select pg_temp.como('tecnico1@rptech.test');
select ok((select count(*) > 0 from public.vocabulario_dictado where termino = 'damper'), 'El vocabulario incluye el glosario');
select ok((select count(*) > 0 from public.vocabulario_dictado where termino = 'Epson i3200'), 'El vocabulario incluye los cabezales');

-- 6-7. El técnico registra un dictado con sus correcciones.
select lives_ok($$ select public.registrar_dictado(40, '[{"dictado":"guayper","corregido":"wiper"},{"dictado":"guayper","corregido":"wiper"}]'::jsonb, 'navegador') $$,
  'El técnico registra un dictado y sus correcciones');
select throws_ok($$ insert into public.glosario (termino, categoria) values ('zz', 'parte') $$,
  '42501', null, 'El técnico no escribe en el glosario');

-- 8-9. El Gerente ve las correcciones frecuentes y aprueba una como variante.
select pg_temp.como('gerente@rptech.test');
select is((select veces from public.correcciones_frecuentes where dictado = 'guayper' and corregido = 'wiper'), 2,
  'Las correcciones repetidas se agrupan');
select lives_ok($$ select public.aprobar_correccion('guayper', 'wiper', 'parte') $$, 'El Gerente aprueba la corrección');
select pg_temp.vuelve_a_postgres();
select ok((select 'guayper' = any(variantes) from public.glosario
            where empresa_id = (select id from emp where nombre = 'RP Tech Demo') and termino = 'wiper'),
  'La corrección aprobada pasa a ser una variante del término');

-- 10. Aprobar una corrección de un término nuevo lo crea en el glosario.
select pg_temp.como('gerente@rptech.test');
select public.aprobar_correccion('flexi prin', 'Flexiprint 2', 'software');
select pg_temp.vuelve_a_postgres();
select ok((select 'flexi prin' = any(variantes) from public.glosario where termino = 'Flexiprint 2'), 'Un término nuevo se crea al aprobar');

-- 11. El técnico no aprueba.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.aprobar_correccion('x', 'y', 'parte') $$, '42501', null, 'El técnico no aprueba correcciones');

-- 12. Métrica semanal: palabras corregidas por cada 100 dictadas (2 de 40 = 5).
select pg_temp.como('gerente@rptech.test');
select is((select corregidas_por_100 from public.metrica_dictado_semanal order by semana desc limit 1), 5.0::numeric,
  'Métrica: 5 palabras corregidas por cada 100');
select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
