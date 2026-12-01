-- =========================================================
-- RPT-S4-T03: búsqueda de repuestos por código o nombre,
-- parcial y sin distinguir tildes ni mayúsculas.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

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

-- 1. El Gerente agrega repuestos al catálogo de su empresa.
select pg_temp.como('gerente@rptech.test');
select lives_ok($$
  insert into public.repuestos (codigo, descripcion) values
    ('ZZ-DMP-01', 'Damper DX5'),
    ('ZZ-DMP-02', 'DÁMPER grande i3200'),
    ('ZZ-WIP-01', 'Wiper de limpieza'),
    ('ZZ-ENC-01', 'Encoder de carro')
$$, 'El Gerente agrega repuestos');
insert into public.repuestos (codigo, descripcion, activo) values ('ZZ-DMP-99', 'Damper descontinuado', false);
insert into public.repuestos (codigo, descripcion) values (null, 'ZZ-DMP-02 aaa repuesto sin código');

-- 2. El técnico no agrega repuestos.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ insert into public.repuestos (codigo, descripcion) values ('ZZ-X', 'X') $$,
  '42501', null, 'El técnico no agrega repuestos');

-- 3-8. Búsqueda (como técnico, que es quien la usa en el reporte).
select is((select count(*)::int from public.buscar_repuestos('damp') where codigo like 'ZZ-%'), 2,
  '"damp" encuentra los dampers activos, con y sin tilde');
select is((select count(*)::int from public.buscar_repuestos('DAMPER') where codigo like 'ZZ-%'), 2,
  'Sin distinguir mayúsculas');
select is((select array_agg(codigo order by codigo) from public.buscar_repuestos('zz-wip')),
  array['ZZ-WIP-01'], 'Busca por código parcial');
select is((select count(*)::int from public.buscar_repuestos('descontinuado')), 0,
  'No muestra repuestos inactivos');
select is((select count(*)::int from public.buscar_repuestos('   ')), 0, 'Texto vacío no devuelve nada');
select is((select codigo from public.buscar_repuestos('zz-dmp-02') limit 1), 'ZZ-DMP-02',
  'Primero el que coincide por código');

select is((select codigo from public.buscar_repuestos('zz-dmp-02') offset 1 limit 1), null,
  'Un repuesto sin código va después del que coincide por código');

-- 10. No ve los repuestos de otra empresa.
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.buscar_repuestos('damp') where codigo like 'ZZ-%'), 0,
  'Otra empresa no ve estos repuestos');

select * from finish();
rollback;
