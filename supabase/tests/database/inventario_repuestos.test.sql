-- =========================================================
-- Inventario de repuestos: stock y precio en el catálogo, movimientos
-- (ingreso, ajuste, salida por reporte) y descuento al cerrar el reporte.
--   - Gerente, Coordinador y superadmin cargan ingresos, ajustes y precio.
--   - Al cerrar el reporte se descuentan Venta y Garantía (no Descarte).
--   - Si no alcanza, se descuenta igual: el stock puede quedar negativo.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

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

create or replace function pg_temp.como_servidor() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
end;
$$;

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create temp table emp on commit drop as select nombre, id from public.empresas;
grant select on emp to authenticated, service_role;

-- Repuestos de prueba (ficticios) y dos visitas abiertas de RP Tech Demo.
insert into public.repuestos (empresa_id, codigo, descripcion, consumible)
select id, 'INV-A', 'Damper de prueba', true from emp where nombre = 'RP Tech Demo';
insert into public.repuestos (empresa_id, codigo, descripcion, consumible)
select id, 'INV-B', 'Cabezal de prueba', false from emp where nombre = 'RP Tech Demo';
create temp table rep on commit drop as
  select codigo, id from public.repuestos where codigo in ('INV-A', 'INV-B');
create temp table vis on commit drop as
  select row_number() over (order by r.creado_en) as n, r.id
  from public.reportes r where not r.cerrado and r.empresa_id = (select id from emp where nombre = 'RP Tech Demo')
  limit 2;
grant select on rep, vis to authenticated, service_role;

-- 1-2. El Coordinador registra un ingreso.
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ select public.repuesto_movimiento((select id from rep where codigo = 'INV-A'), 'ingreso', 10, 'Compra de prueba') $$,
  'El Coordinador registra un ingreso');
select pg_temp.vuelve_a_postgres();
select is((select stock from public.repuestos where codigo = 'INV-A'), 10::numeric, 'El ingreso suma al stock');

-- 3-4. El Gerente ajusta el stock contado (queda en 8: movimiento de -2).
select pg_temp.como('gerente@rptech.test');
select public.repuesto_movimiento((select id from rep where codigo = 'INV-A'), 'ajuste', 8, 'Conteo físico');
select pg_temp.vuelve_a_postgres();
select is((select stock from public.repuestos where codigo = 'INV-A'), 8::numeric, 'El ajuste deja el stock contado');
select is((select cantidad from public.repuesto_movimientos where tipo = 'ajuste' and repuesto_id = (select id from rep where codigo = 'INV-A')),
  -2::numeric, 'El ajuste guarda la diferencia');

-- 5. Precio de venta.
select pg_temp.como('coordinador@rptech.test');
select public.repuesto_precio((select id from rep where codigo = 'INV-A'), 150.50);
select pg_temp.vuelve_a_postgres();
select is((select precio_venta from public.repuestos where codigo = 'INV-A'), 150.50::numeric, 'Se guarda el precio de venta');

-- 6-8. Validaciones.
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ select public.repuesto_movimiento((select id from rep where codigo = 'INV-A'), 'ingreso', 0, null) $$,
  '22023', null, 'Un ingreso debe ser mayor que cero');
select throws_ok($$ select public.repuesto_movimiento((select id from rep where codigo = 'INV-A'), 'ajuste', -1, null) $$,
  '22023', null, 'El stock contado no puede ser negativo');
select throws_ok($$ select public.repuesto_precio((select id from rep where codigo = 'INV-A'), -5) $$,
  '22023', null, 'El precio no puede ser negativo');

-- 9-11. Quién no puede.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.repuesto_movimiento((select id from rep where codigo = 'INV-A'), 'ingreso', 1, null) $$,
  '42501', null, 'El técnico no mueve stock');
select pg_temp.como('coordinador@otra.test');
select throws_ok($$ select public.repuesto_movimiento((select id from rep where codigo = 'INV-A'), 'ingreso', 1, null) $$,
  '42501', null, 'Otra empresa no mueve stock');
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ update public.repuestos set stock = 99 where codigo = 'INV-A' $$,
  '42501', null, 'El stock no se cambia directo, solo con movimientos');
select pg_temp.vuelve_a_postgres();

-- 12. El técnico ve el stock (para el aviso al agregar).
select pg_temp.como('tecnico1@rptech.test');
select is((select stock from public.repuestos where codigo = 'INV-A'), 8::numeric, 'El técnico ve el stock');
select pg_temp.vuelve_a_postgres();

-- 13-16. Al cerrar la visita: Venta y Garantía descuentan, Descarte no;
-- sin repuesto_id se busca por código; lo escrito a mano sin código se ignora.
insert into public.reporte_repuestos (empresa_id, reporte_id, repuesto_id, codigo, descripcion, cantidad, tipo)
select r.empresa_id, r.id, x.repuesto_id, x.codigo, x.descripcion, x.cantidad, x.tipo
from public.reportes r, (values
  ((select id from rep where codigo = 'INV-A'), 'INV-A', 'Damper de prueba', 3, 'venta'),
  (null::uuid, 'INV-A', 'Damper de prueba', 2, 'garantia'),
  ((select id from rep where codigo = 'INV-B'), 'INV-B', 'Cabezal de prueba', 5, 'descarte'),
  (null::uuid, 'MANUAL', 'Algo escrito a mano', 1, 'venta')
) as x(repuesto_id, codigo, descripcion, cantidad, tipo)
where r.id = (select id from vis where n = 1);
select public.flujo(true, 'Cierre de prueba');
update public.reportes set cerrado = true, cerrado_en = now() where id = (select id from vis where n = 1);
select is((select stock from public.repuestos where codigo = 'INV-A'), 3::numeric, 'Venta y Garantía se descuentan al cerrar');
select is((select stock from public.repuestos where codigo = 'INV-B'), 0::numeric, 'Descarte no descuenta');
select is((select count(*)::int from public.repuesto_movimientos where tipo = 'salida_reporte' and reporte_id = (select id from vis where n = 1)),
  1, 'Un movimiento por repuesto y reporte (Venta y Garantía juntos)');
select ok((select bool_and(cantidad < 0) from public.repuesto_movimientos where tipo = 'salida_reporte'), 'Las salidas restan');

-- 17. El movimiento resta el total de Venta y Garantía (3 + 2).
select is((select cantidad from public.repuesto_movimientos where tipo = 'salida_reporte' and reporte_id = (select id from vis where n = 1)),
  -5::numeric, 'La salida resta el total del reporte');

-- 18. Si no alcanza, se descuenta igual (stock negativo).
insert into public.reporte_repuestos (empresa_id, reporte_id, repuesto_id, codigo, descripcion, cantidad, tipo)
select r.empresa_id, r.id, (select id from rep where codigo = 'INV-A'), 'INV-A', 'Damper de prueba', 10, 'venta'
from public.reportes r where r.id = (select id from vis where n = 2);
select public.flujo(true, 'Cierre de prueba');
update public.reportes set cerrado = true, cerrado_en = now() where id = (select id from vis where n = 2);
select is((select stock from public.repuestos where codigo = 'INV-A'), -7::numeric, 'El stock puede quedar negativo');

-- 19-20. Los movimientos los ve la oficina, no el técnico.
select pg_temp.como('coordinador@rptech.test');
select ok((select count(*) from public.repuesto_movimientos) >= 4, 'El Coordinador ve los movimientos');
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.repuesto_movimientos), 0, 'El técnico no ve los movimientos');
select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
