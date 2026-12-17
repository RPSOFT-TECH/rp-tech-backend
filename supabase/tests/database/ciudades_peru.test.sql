-- =========================================================
-- RPT-S6-T03: ciudades del Perú (provincias con su departamento).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

create temp table d on commit drop as
select e.id as rp,
       (select id from public.clientes c where c.empresa_id = e.id order by razon_social limit 1) as cliente
from public.empresas e where e.nombre = 'RP Tech Demo';

select is((select count(*)::int from public.ciudades where empresa_id = (select rp from d)), 196,
  '1. Cada empresa tiene las 196 provincias');
select is((select string_agg(nombre, ', ' order by nombre) from public.ciudades
            where empresa_id = (select rp from d) and pide_distrito),
  'Callao, Lima', '2. Solo Lima y Callao piden distrito');
select is((select departamento from public.ciudades where empresa_id = (select rp from d) and nombre = 'Huancayo'),
  'Junín', '3. Cada provincia tiene su departamento');
select is((select string_agg(nombre, ', ' order by orden, nombre) from
            (select nombre, orden from public.ciudades where empresa_id = (select rp from d) order by orden, nombre limit 3) x),
  'Lima, Callao, Abancay', '4. Lima y Callao van primero; luego por nombre');
select is((select count(*)::int from public.sedes s join public.ciudades c on c.id = s.ciudad_id
            where s.empresa_id = (select rp from d) and c.nombre <> 'Lima'), 0,
  '5. Las direcciones existentes siguen en Lima');

select throws_ok($$
  insert into public.sedes (empresa_id, cliente_id, nombre, direccion, ciudad_id)
  values ((select rp from d), (select cliente from d), 'Sede Callao', 'Av. Prueba 1',
          (select id from public.ciudades where empresa_id = (select rp from d) and nombre = 'Callao')) $$,
  '23514', null, '6. En Callao el distrito es obligatorio');
select lives_ok($$
  insert into public.sedes (empresa_id, cliente_id, nombre, direccion, ciudad_id)
  values ((select rp from d), (select cliente from d), 'Sede Huancayo', 'Jr. Prueba 2',
          (select id from public.ciudades where empresa_id = (select rp from d) and nombre = 'Huancayo')) $$,
  '7. Fuera de Lima y Callao el distrito no se pide');
select set_config('request.jwt.claims',
  json_build_object('sub', (select id from auth.users where email = 'coordinador@rptech.test'), 'role', 'authenticated')::text, true);
select is(public.ubicacion_sede((select id from public.sedes where nombre = 'Sede Huancayo')), 'Huancayo',
  '8. La ubicación de una provincia es su nombre');
select set_config('request.jwt.claims', '', true);

insert into public.empresas (nombre) values ('Empresa Nueva Ciudades');
select is((select count(*)::int from public.ciudades c join public.empresas e on e.id = c.empresa_id
            where e.nombre = 'Empresa Nueva Ciudades'), 196, '9. Una empresa nueva nace con las 196 provincias');

select * from finish();
rollback;
