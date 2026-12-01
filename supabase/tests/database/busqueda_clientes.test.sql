-- =========================================================
-- Pruebas de la búsqueda de clientes.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(50);

-- Simula una sesión del usuario con ese correo.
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

-- Vuelve al rol postgres (para revisar datos como el dueño).
create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
end;
$$;

-- =========================================================
-- 1-3. La función auxiliar de normalización
-- =========================================================
select is(public.normalizar_texto('Estampados PERÚ S.R.L.'), 'estampados peru s.r.l.',
  'La normalización quita acentos y pasa a minúsculas');
select is(public.normalizar_texto('  TEXTILES ANDINOS  '), 'textiles andinos',
  'La normalización recorta los espacios sobrantes');
select is(public.normalizar_texto('ÁÉÍÓÚÑ'), 'aeioun',
  'La normalización quita todos los acentos');

-- =========================================================
-- 4-5. La función de búsqueda existe y el coordinador de
--       RP Tech Demo ve sus 10 clientes
-- =========================================================
select ok(exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                   where n.nspname = 'public' and p.proname = 'buscar_clientes'),
  'Existe la función buscar_clientes');

select pg_temp.como('coordinador@rptech.test');
select is((select count(*)::int from public.buscar_clientes('a')),
  10, 'El coordinador de RP Tech Demo ve sus 10 clientes');

-- =========================================================
-- 6-11. Razón social: contiene, sin importar acentos ni mayúsculas
-- =========================================================
select is((select count(*)::int from public.buscar_clientes('textiles')),
  2, 'Buscar "textiles" trae los 2 clientes que lo tienen');
select is((select count(*)::int from public.buscar_clientes('TEXTILES')),
  2, 'Buscar "TEXTILES" trae los mismos 2 clientes');
select is((select count(*)::int from public.buscar_clientes('andinos')),
  1, 'Buscar "andinos" trae solo TEXTILES ANDINOS S.A.C.');
select is((select count(*)::int from public.buscar_clientes('perú')),
  1, 'Buscar "perú" con acento encuentra ESTAMPADOS PERÚ S.R.L.');
select is((select count(*)::int from public.buscar_clientes('peru')),
  1, 'Buscar "peru" sin acento también encuentra ESTAMPADOS PERÚ S.R.L.');
select is((select count(*)::int from public.buscar_clientes('andina')),
  1, 'Buscar "andina" trae solo el de RP Tech Demo, no COMERCIAL ANDINA de la otra empresa');

-- =========================================================
-- 12-14. RUC: empieza con el texto
-- =========================================================
select is((select count(*)::int from public.buscar_clientes('20123456789')),
  1, 'Buscar el RUC completo trae el cliente exacto');
select is((select count(*)::int from public.buscar_clientes('20123456')),
  10, 'Buscar un prefijo de RUC trae los 10 clientes que lo comparten');
select is((select count(*)::int from public.buscar_clientes('99999999999')),
  0, 'Un RUC que no existe no trae resultados');

-- =========================================================
-- 15-16. Solo clientes activos
-- =========================================================
select pg_temp.vuelve_a_postgres();
update public.clientes set activo = false where razon_social = 'GRÁFICA MODERNA S.A.C.';
select pg_temp.como('coordinador@rptech.test');

select is((select count(*)::int from public.buscar_clientes('grafica')),
  0, 'Un cliente inactivo no aparece en la búsqueda');
-- RPT-S4-T04: con los datos del rubro el total cambia; se comprueba la regla.
select ok(not exists (select 1 from public.buscar_clientes('a') b join public.clientes c on c.id = b.id where not c.activo),
  'El cliente inactivo ya no cuenta en el total');

select pg_temp.vuelve_a_postgres();
update public.clientes set activo = true where razon_social = 'GRÁFICA MODERNA S.A.C.';
select pg_temp.como('coordinador@rptech.test');

-- =========================================================
-- 17. Orden por razón social
-- =========================================================
select is(
  (select array_agg(razon_social) from public.buscar_clientes('a')),
  (select array_agg(razon_social order by razon_social) from public.buscar_clientes('a')),
  'Los resultados vienen ordenados por razón social');

-- =========================================================
-- 18-20. Texto vacío, solo espacios y comodines
-- =========================================================
select is((select count(*)::int from public.buscar_clientes('')),
  0, 'Un texto vacío no trae resultados');
select is((select count(*)::int from public.buscar_clientes('   ')),
  0, 'Un texto con solo espacios no trae resultados');
select is((select count(*)::int from public.buscar_clientes('%')),
  0, 'El comodín % no funciona como comodín');

-- =========================================================
-- 21-24. Aislamiento entre empresas: el coordinador de otra
--         empresa solo ve los clientes de su empresa
-- =========================================================
select pg_temp.vuelve_a_postgres();
select pg_temp.como('coordinador@otra.test');

select is((select count(*)::int from public.buscar_clientes('a')),
  2, 'El coordinador de Otra Empresa Demo ve solo sus 2 clientes');
select is((select count(*)::int from public.buscar_clientes('textiles')),
  0, 'El coordinador de Otra Empresa Demo no encuentra clientes de RP Tech Demo');
select is((select count(*)::int from public.buscar_clientes('20123456789')),
  0, 'El coordinador de Otra Empresa Demo no encuentra el RUC de RP Tech Demo');
select is((select count(*)::int from public.buscar_clientes('comercial')),
  1, 'El coordinador de Otra Empresa Demo encuentra su propio cliente');

-- =========================================================
-- 25-26. El número de serie repetido entre empresas
-- =========================================================
select pg_temp.vuelve_a_postgres();

select is((select count(*)::int from public.equipos where numero_serie = 'SN-1007'), 2,
  'El número de serie SN-1007 está en un equipo de cada empresa');
select is((select count(*)::int from public.equipos
             where numero_serie = 'SN-1007'
               and empresa_id = (select id from public.empresas where nombre = 'RP Tech Demo')),
  1, 'En RP Tech Demo el SN-1007 es del cliente TEJIDOS DEL NORTE S.A.C.');

-- =========================================================
-- 27-44. Los datos de prueba del seed
-- =========================================================
-- Datos de 02_clientes_equipos.sql (los del rubro, 03_datos_rubro.sql, tienen RUC 20777… y series EJ-).
select is((select count(*)::int from public.clientes
             where empresa_id = (select id from public.empresas where nombre = 'RP Tech Demo') and ruc not like '20777%'),
  10, 'RP Tech Demo tiene 10 clientes de prueba');
select is((select count(*)::int from public.clientes
             where empresa_id = (select id from public.empresas where nombre = 'Otra Empresa Demo')),
  2, 'Otra Empresa Demo tiene 2 clientes de prueba');
select is((select count(*)::int from public.clientes
             where razon_social = 'TEXTILES ANDINOS S.A.C.'), 1,
  'Existe el cliente TEXTILES ANDINOS S.A.C.');
select is((select count(*)::int from public.clientes
             where razon_social = 'ESTAMPADOS PERÚ S.R.L.'), 1,
  'Existe el cliente ESTAMPADOS PERÚ S.R.L.');
select ok((select count(*) from public.clientes
             where empresa_id = (select id from public.empresas where nombre = 'RP Tech Demo')
               and soporte_vigente) >= 2,
  'RP Tech Demo tiene al menos 2 clientes con soporte vigente');
select is((select count(*)::int from public.clientes where soporte_vigente and ruc not like '20777%'), 4,
  'Hay 4 clientes con soporte vigente en total (3 de RP Tech Demo y 1 de Otra)');

-- Contactos: de 1 a 3 por cliente.
select ok((select min(n) >= 1 and max(n) <= 3 from (
            select count(*) as n from public.contactos group by cliente_id) x),
  'Cada cliente tiene entre 1 y 3 contactos');
-- Sedes: de 1 a 3 por cliente, y una sola principal.
select ok((select min(n) >= 1 and max(n) <= 3 from (
            select count(*) as n from public.sedes group by cliente_id) x),
  'Cada cliente tiene entre 1 y 3 sedes');
select ok((select count(*) = 0 from (
            select cliente_id from public.sedes group by cliente_id
             having count(*) filter (where principal) <> 1) x),
  'Cada cliente tiene exactamente una sede principal');

-- Equipos: 15 en RP Tech Demo, repartidos entre las 8 líneas.
select is((select count(*)::int from public.equipos
             where empresa_id = (select id from public.empresas where nombre = 'RP Tech Demo') and numero_serie not like 'EJ-%'),
  15, 'RP Tech Demo tiene 15 equipos de prueba');
select is((select count(distinct linea_id)::int from public.equipos
             where empresa_id = (select id from public.empresas where nombre = 'RP Tech Demo')),
  8, 'Los equipos de RP Tech Demo usan las 8 líneas de máquina');
select is((select count(*)::int from public.equipos
             where empresa_id = (select id from public.empresas where nombre = 'Otra Empresa Demo')),
  2, 'Otra Empresa Demo tiene 2 equipos de prueba');

-- Láser, láser textil y calandra van sin cabezal.
select is((select count(*)::int from public.equipos where cabezal_modelo_id is null and numero_serie not like 'EJ-%'), 5,
  'Hay 5 equipos sin cabezal');
select is((select count(*)::int from public.equipos eq
             join public.lineas_maquina l on l.id = eq.linea_id
             where eq.cabezal_modelo_id is null and eq.numero_serie not like 'EJ-%'
               and l.nombre in ('Láser', 'Láser textil', 'Calandra')), 5,
  'Los equipos sin cabezal son láser, láser textil y calandra');

-- El equipo de TEXTILES ANDINOS: sublimación, 4 cabezales, hace 8 meses.
select is((select count(*)::int from public.equipos eq
             join public.clientes c on c.id = eq.cliente_id
             join public.lineas_maquina l on l.id = eq.linea_id
             where c.razon_social = 'TEXTILES ANDINOS S.A.C.'
               and l.nombre = 'Sublimación'), 1,
  'TEXTILES ANDINOS tiene un equipo de sublimación');
select is((select count(*)::int from public.equipos eq
             join public.clientes c on c.id = eq.cliente_id
             where c.razon_social = 'TEXTILES ANDINOS S.A.C.'
               and eq.cabezal_cantidad = 4), 1,
  'TEXTILES ANDINOS tiene un equipo con 4 cabezales');
select is((select m.nombre from public.equipos eq
             join public.clientes c on c.id = eq.cliente_id
             join public.modelos_cabezal m on m.id = eq.cabezal_modelo_id
             where c.razon_social = 'TEXTILES ANDINOS S.A.C.'
               and eq.cabezal_cantidad = 4), 'Epson i3200',
  'Los 4 cabezales del equipo de TEXTILES ANDINOS son Epson i3200');
select is((select eq.fecha_instalacion
             from public.equipos eq
             join public.clientes c on c.id = eq.cliente_id
             where c.razon_social = 'TEXTILES ANDINOS S.A.C.'
               and eq.cabezal_cantidad = 4),
  ((now() at time zone 'America/Lima')::date - make_interval(months => 8))::date,
  'El equipo de 4 cabezales se instaló hace 8 meses');

-- =========================================================
-- 45-47. Máximo 10 resultados
-- Se prueban al final para no alterar los conteos de arriba.
-- =========================================================
select pg_temp.vuelve_a_postgres();
insert into public.clientes (empresa_id, razon_social, ruc) values
  ((select id from public.empresas where nombre = 'RP Tech Demo'), 'EXTRA ALFA S.A.C.',    '20199999991'),
  ((select id from public.empresas where nombre = 'RP Tech Demo'), 'EXTRA BETA S.A.C.',    '20199999992'),
  ((select id from public.empresas where nombre = 'RP Tech Demo'), 'EXTRA DELTA S.A.C.',   '20199999993'),
  ((select id from public.empresas where nombre = 'RP Tech Demo'), 'EXTRA EPSILON S.A.C.', '20199999994'),
  ((select id from public.empresas where nombre = 'RP Tech Demo'), 'EXTRA GAMMA S.A.C.',   '20199999995');
select pg_temp.como('coordinador@rptech.test');

select is((select count(*)::int from public.buscar_clientes('a')),
  10, 'Con 15 clientes que coinciden, la búsqueda sigue devolviendo 10');
select ok(exists (select 1 from public.buscar_clientes('a')
                   where razon_social = 'ACABADOS PREMIUM S.A.C.'),
  'Con más de 10 coincidencias, la búsqueda trae el primero por razón social');
select ok(not exists (select 1 from public.buscar_clientes('a')
                       where razon_social = 'SERIGRAFÍA ANDINA S.A.C.'),
  'Con más de 10 coincidencias, la búsqueda corta en la décima');

-- RPT-S4-T04: datos de prueba del rubro (03_datos_rubro.sql).
select is((select count(*)::int from public.clientes where ruc like '20777%'), 10, 'Datos del rubro: 10 empresas');
select is((select count(*)::int from public.equipos where numero_serie like 'EJ-%' and modelo_equipo_id is not null), 15,
  'Datos del rubro: 15 equipos del catálogo de modelos');
select is((select count(*)::int from public.casos c join public.clientes cl on cl.id = c.cliente_id where cl.ruc like '20777%'), 20,
  'Datos del rubro: 20 casos');

select * from finish();
rollback;
