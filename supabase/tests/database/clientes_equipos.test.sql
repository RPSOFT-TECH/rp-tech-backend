-- =========================================================
-- Pruebas de clientes, contactos, sedes y equipos.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(82);

-- Ids de los usuarios, leídos antes de cambiar de rol.
create temp table ids on commit drop as select email, id from auth.users;
grant select on ids to authenticated;

-- Empresas de prueba.
create temp table emp on commit drop as select nombre, id from public.empresas;
grant select on emp to authenticated;

-- Catálogos de líneas y cabezales.
create temp table cat on commit drop as
  select 'linea'::text as tipo, nombre, id, empresa_id from public.lineas_maquina
  union all
  select 'cabezal'::text as tipo, nombre, id, empresa_id from public.modelos_cabezal;
grant select on cat to authenticated;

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
-- Datos de prueba (como postgres: las tablas son del dueño)
-- =========================================================

-- Clientes: cuatro en RP Tech Demo y dos en Otra Empresa Demo.
insert into public.clientes (empresa_id, razon_social, ruc) values
  ((select id from emp where nombre = 'RP Tech Demo'),     'ACME Textiles S.A.C.',   '20111111111'),
  ((select id from emp where nombre = 'RP Tech Demo'),     'BETA Impresiones S.A.C.', '20111111112'),
  ((select id from emp where nombre = 'RP Tech Demo'),     'CERO S.A.C.',             '20111111113'),
  ((select id from emp where nombre = 'RP Tech Demo'),     'DELTA S.A.C.',            '20111111114'),
  ((select id from emp where nombre = 'Otra Empresa Demo'), 'GAMMA S.R.L.',            '20111111111');

-- Contactos: solo ACME tiene contacto.
insert into public.contactos (empresa_id, cliente_id, nombre, cargo, telefono)
select c.empresa_id, c.id, 'Juan Pérez', 'Jefe de planta', '999111222'
from public.clientes c where c.razon_social = 'ACME Textiles S.A.C.';

-- Sedes: BETA tiene la principal, CERO una no principal.
insert into public.sedes (empresa_id, cliente_id, nombre, direccion, distrito, principal) values
  ((select id from emp where nombre = 'RP Tech Demo'), (select id from public.clientes where razon_social = 'BETA Impresiones S.A.C.'),
   'Planta Ate', 'Av. Siempre Viva 742', 'Ate', true),
  ((select id from emp where nombre = 'RP Tech Demo'), (select id from public.clientes where razon_social = 'CERO S.A.C.'),
   'Taller Central', 'Av. Los Álamos 100', 'Lince', false),
  ((select id from emp where nombre = 'Otra Empresa Demo'), (select id from public.clientes where razon_social = 'GAMMA S.R.L.'),
   'Local Centro', 'Jr. Unión 500', 'Cercado', true);

-- Equipos: SN-1000 se repite, pero en empresas distintas.
insert into public.equipos (empresa_id, cliente_id, sede_id, linea_id, modelo, numero_serie, cabezal_modelo_id, cabezal_cantidad) values
  ((select id from emp where nombre = 'RP Tech Demo'), (select id from public.clientes where razon_social = 'CERO S.A.C.'),
   (select id from public.sedes where nombre = 'Taller Central'),
   (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
   'DTG 1000', 'SN-1000',
   (select id from cat where tipo = 'cabezal' and nombre = 'Epson i3200' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
   4),
  ((select id from emp where nombre = 'Otra Empresa Demo'), (select id from public.clientes where razon_social = 'GAMMA S.R.L.'),
   (select id from public.sedes where nombre = 'Local Centro'),
   (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'Otra Empresa Demo')),
   'DTG 2000', 'SN-1000',
   (select id from cat where tipo = 'cabezal' and nombre = 'Epson i3200' and empresa_id = (select id from emp where nombre = 'Otra Empresa Demo')),
   6);

-- =========================================================
-- 1-4. Las cuatro tablas existen
-- =========================================================
select ok(to_regclass('public.clientes') is not null, 'Existe la tabla clientes');
select ok(to_regclass('public.contactos') is not null, 'Existe la tabla contactos');
select ok(to_regclass('public.sedes') is not null, 'Existe la tabla sedes');
select ok(to_regclass('public.equipos') is not null, 'Existe la tabla equipos');

-- =========================================================
-- 5-8. RLS habilitado en las cuatro tablas
-- =========================================================
select ok((select relrowsecurity from pg_class where oid = 'public.clientes'::regclass), 'RLS habilitado en clientes');
select ok((select relrowsecurity from pg_class where oid = 'public.contactos'::regclass), 'RLS habilitado en contactos');
select ok((select relrowsecurity from pg_class where oid = 'public.sedes'::regclass), 'RLS habilitado en sedes');
select ok((select relrowsecurity from pg_class where oid = 'public.equipos'::regclass), 'RLS habilitado en equipos');

-- =========================================================
-- 9. RUC: exactamente 11 dígitos
-- =========================================================
select throws_ok(
  $$ insert into public.clientes (empresa_id, razon_social, ruc) values
       ((select id from emp where nombre = 'RP Tech Demo'), 'RUC CORTO S.A.C.', '2011111111') $$,
  '23514', null, 'Se rechaza un RUC de 10 dígitos');

select throws_ok(
  $$ insert into public.clientes (empresa_id, razon_social, ruc) values
       ((select id from emp where nombre = 'RP Tech Demo'), 'RUC LETRAS S.A.C.', '2011111ABCD') $$,
  '23514', null, 'Se rechaza un RUC que no son dígitos');

-- =========================================================
-- 10-11. RUC único dentro de la misma empresa
-- =========================================================
select throws_ok(
  $$ insert into public.clientes (empresa_id, razon_social, ruc) values
       ((select id from emp where nombre = 'RP Tech Demo'), 'REPETIDO S.A.C.', '20111111111') $$,
  '23505', null, 'Se rechaza un RUC repetido en la misma empresa');

select lives_ok(
  $$ insert into public.clientes (empresa_id, razon_social, ruc) values
       ((select id from emp where nombre = 'Otra Empresa Demo'), 'OTRO RUC S.R.L.', '20111111112') $$,
  'El mismo RUC sí se puede repetir en otra empresa');

-- =========================================================
-- 12-13. Número de serie único dentro de la misma empresa
-- =========================================================
select throws_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 3000', 'SN-1000') $$,
  '23505', null, 'Se rechaza un número de serie repetido en la misma empresa');

select is((select count(*)::int from public.equipos where numero_serie = 'SN-1000'), 2,
  'El mismo número de serie sí puede estar en dos empresas distintas');

select lives_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 4000', 'SN-4000') $$,
  'Se acepta un número de serie nuevo en la misma empresa');

-- =========================================================
-- 14-15. Cantidad de cabezales: solo 1, 2, 3, 4, 6 u 8
-- =========================================================
select throws_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie, cabezal_cantidad) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 5000', 'SN-5000', 5) $$,
  '23514', null, 'Se rechaza una cantidad de cabezales de 5');

select lives_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie, cabezal_cantidad) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 6000', 'SN-6000', 8) $$,
  'Se acepta una cantidad de cabezales válida');

-- =========================================================
-- 16-17. Solo una sede principal por cliente
-- =========================================================
select throws_ok(
  $$ insert into public.sedes (empresa_id, cliente_id, nombre, direccion, distrito, principal) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'BETA Impresiones S.A.C.'),
        'Sucursal Norte', 'Av. Argentina 900', 'Lince', true) $$,
  '23505', null, 'Se rechaza una segunda sede principal del mismo cliente');

select lives_ok(
  $$ insert into public.sedes (empresa_id, cliente_id, nombre, direccion, distrito, principal) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'BETA Impresiones S.A.C.'),
        'Sucursal Sur', 'Av. Brasil 800', 'Miraflores', false) $$,
  'Se acepta otra sede no principal del mismo cliente');

-- =========================================================
-- 18-19. La sede del equipo debe ser de su mismo cliente
-- =========================================================
select throws_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, sede_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from public.sedes where nombre = 'Planta Ate'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 7000', 'SN-7000') $$,
  'P0001', null, 'Se rechaza un equipo cuya sede es de otro cliente');

select lives_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, sede_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from public.sedes where nombre = 'Taller Central'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 8000', 'SN-8000') $$,
  'Se acepta un equipo con la sede de su mismo cliente');

-- =========================================================
-- 20-21. La línea y el cabezal deben ser de la misma empresa
-- =========================================================
select throws_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'Otra Empresa Demo')),
        'DTG 9000', 'SN-9000') $$,
  'P0001', null, 'Se rechaza un equipo con una línea de otra empresa');

select throws_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie, cabezal_modelo_id) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 9500', 'SN-9500',
        (select id from cat where tipo = 'cabezal' and nombre = 'Epson i3200' and empresa_id = (select id from emp where nombre = 'Otra Empresa Demo'))) $$,
  'P0001', null, 'Se rechaza un equipo con un modelo de cabezal de otra empresa');

select lives_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie, cabezal_modelo_id, cabezal_cantidad) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Sublimación' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'DTG 9600', 'SN-9600',
        (select id from cat where tipo = 'cabezal' and nombre = 'Epson i3200' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        4) $$,
  'Se acepta un equipo con línea y cabezal de su misma empresa');

-- Sin cabezal: láser, láser textil y calandra van sin cabezal.
select lives_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Láser' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'LASER 1', 'SN-9700') $$,
  'Se acepta un equipo sin cabezal ni cantidad');

-- Un equipo puede no tener sede.
select lives_ok(
  $$ insert into public.equipos (empresa_id, cliente_id, linea_id, modelo, numero_serie) values
       ((select id from emp where nombre = 'RP Tech Demo'),
        (select id from public.clientes where razon_social = 'CERO S.A.C.'),
        (select id from cat where tipo = 'linea' and nombre = 'Calandra' and empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
        'CAL 1', 'SN-9800') $$,
  'Se acepta un equipo sin sede');

-- =========================================================
-- 22-24. No se puede borrar un cliente con contactos, sedes o equipos
-- =========================================================
select throws_ok(
  $$ delete from public.clientes where razon_social = 'ACME Textiles S.A.C.' $$,
  '23503', null, 'No se puede borrar un cliente con contactos');

select throws_ok(
  $$ delete from public.clientes where razon_social = 'BETA Impresiones S.A.C.' $$,
  '23503', null, 'No se puede borrar un cliente con sedes');

select throws_ok(
  $$ delete from public.clientes where razon_social = 'CERO S.A.C.' $$,
  '23503', null, 'No se puede borrar un cliente con equipos');

select lives_ok(
  $$ delete from public.clientes where razon_social = 'DELTA S.A.C.' $$,
  'Se puede borrar un cliente sin contactos, sedes ni equipos');

-- La integridad no depende del RLS: el superadmin tampoco puede.
-- Aquí la llave foránea sí lanza error (no es el RLS, que filtra en silencio).
select pg_temp.como('superadmin@rptech.test');
select throws_ok(
  $$ delete from public.clientes where razon_social = 'ACME Textiles S.A.C.' $$,
  '23503', null, 'El superadmin tampoco puede borrar un cliente con contactos');
select pg_temp.vuelve_a_postgres();

select is((select count(*)::int from public.clientes where razon_social = 'ACME Textiles S.A.C.'), 1,
  'El cliente con contactos sigue existiendo después del intento del superadmin');

-- =========================================================
-- 25-27. Soporte vigente: fecha y usuario de quien lo cambió
-- =========================================================
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ update public.clientes set soporte_vigente = true where razon_social = 'ACME Textiles S.A.C.' $$,
  'El coordinador marca el soporte como vigente');
select pg_temp.vuelve_a_postgres();

select ok((select soporte_verificado_en is not null
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  'soporte_verificado_en se llenó al cambiar soporte_vigente');
select is((select soporte_verificado_por
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  (select id from ids where email = 'coordinador@rptech.test'),
  'soporte_verificado_por guarda al usuario que cambió soporte_vigente');

-- El sello solo se pone cuando cambia soporte_vigente.
select is((select soporte_verificado_en
             from public.clientes where razon_social = 'BETA Impresiones S.A.C.'),
  null, 'Un cliente sin soporte vigente no tiene soporte_verificado_en');
select is((select soporte_verificado_por
             from public.clientes where razon_social = 'BETA Impresiones S.A.C.'),
  null, 'Un cliente sin soporte vigente no tiene soporte_verificado_por');

-- Cambiar otro campo no estampa el sello.
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ update public.clientes set telefono = '555555' where razon_social = 'ACME Textiles S.A.C.' $$,
  'El coordinador cambia el teléfono del cliente');
select pg_temp.vuelve_a_postgres();

select is((select soporte_verificado_por
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  (select id from ids where email = 'coordinador@rptech.test'),
  'Cambiar otro campo no borra el sello del soporte');
select is((select soporte_verificado_en
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  (select soporte_verificado_en from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  'Cambiar otro campo no vuelve a estampar soporte_verificado_en');

-- Volver a poner el mismo valor de soporte_vigente tampoco estampa de nuevo.
select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ update public.clientes set soporte_vigente = true where razon_social = 'ACME Textiles S.A.C.' $$,
  'El gerente deja el soporte como vigente (mismo valor)');
select pg_temp.vuelve_a_postgres();

select is((select soporte_verificado_por
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  (select id from ids where email = 'coordinador@rptech.test'),
  'Repetir el mismo valor de soporte_vigente no cambia el sello');

-- Un cambio real sí vuelve a estampar, con quien lo hizo.
select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ update public.clientes set soporte_vigente = false where razon_social = 'ACME Textiles S.A.C.' $$,
  'El gerente marca el soporte como no vigente');
select pg_temp.vuelve_a_postgres();

select is((select soporte_verificado_por
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  (select id from ids where email = 'gerente@rptech.test'),
  'Un nuevo cambio de soporte_vigente guarda al usuario que lo hizo');
select ok((select soporte_verificado_en is not null
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  'soporte_verificado_en queda con la fecha del último cambio');

-- El sello solo lo escribe el trigger: no se puede falsear a mano.
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ update public.clientes
       set soporte_verificado_por = (select id from ids where email = 'coordinador@rptech.test')
     where razon_social = 'ACME Textiles S.A.C.' $$,
  'El coordinador intenta reasignar el sello del soporte a otro usuario');
select lives_ok(
  $$ update public.clientes
       set soporte_verificado_en = '2020-01-01 00:00:00+00'::timestamptz
     where razon_social = 'ACME Textiles S.A.C.' $$,
  'El coordinador intenta cambiar la fecha del sello a mano');
select pg_temp.vuelve_a_postgres();

select is((select soporte_verificado_por
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  (select id from ids where email = 'gerente@rptech.test'),
  'El sello no se puede atribuir a otro usuario a mano');
select isnt((select soporte_verificado_en
             from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  '2020-01-01 00:00:00+00'::timestamptz,
  'La fecha del sello no se puede cambiar a mano');

-- En el alta el sello tampoco se puede traer puesto.
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ insert into public.clientes (razon_social, ruc, soporte_vigente, soporte_verificado_por)
     values ('SELLO S.A.C.', '20119999997', false,
             (select id from ids where email = 'gerente@rptech.test')) $$,
  'El coordinador intenta dar de alta un cliente con el sello puesto');
select pg_temp.vuelve_a_postgres();

select is((select soporte_verificado_por
             from public.clientes where razon_social = 'SELLO S.A.C.'),
  null, 'Un alta sin soporte vigente no puede traer el sello puesto');
select is((select soporte_verificado_en
             from public.clientes where razon_social = 'SELLO S.A.C.'),
  null, 'Un alta sin soporte vigente no puede traer la fecha puesta');

-- Pero en el alta con soporte vigente sí queda el sello del que la hizo.
select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ insert into public.clientes (razon_social, ruc, soporte_vigente)
     values ('SELLO 2 S.A.C.', '20119999996', true) $$,
  'El gerente da de alta un cliente con soporte vigente');
select pg_temp.vuelve_a_postgres();

select is((select soporte_verificado_por
             from public.clientes where razon_social = 'SELLO 2 S.A.C.'),
  (select id from ids where email = 'gerente@rptech.test'),
  'El alta con soporte vigente sella con el usuario que la hizo');
select ok((select soporte_verificado_en is not null
             from public.clientes where razon_social = 'SELLO 2 S.A.C.'),
  'El alta con soporte vigente sella la fecha');

-- =========================================================
-- 28-30. Permisos por rol
-- =========================================================
select pg_temp.como('tecnico1@rptech.test');
select throws_ok(
  $$ insert into public.clientes (razon_social, ruc) values ('TECNICO S.A.C.', '20119999999') $$,
  '42501', null, 'Un técnico no puede crear clientes');
select is((select count(*)::int from public.clientes where ruc = '20111111111'), 1,
  'El técnico ve el cliente de su empresa');
select pg_temp.vuelve_a_postgres();

-- Cuántos clientes tiene Otra Empresa Demo se mide con el dueño, antes de
-- cambiar de rol: así el dato no depende de cuántas filas haya creado
-- este mismo archivo ni el seed de datos de prueba.
create temp table ref_otra on commit drop as
  select count(*)::int as n from public.clientes
   where empresa_id = (select id from emp where nombre = 'Otra Empresa Demo');
grant select on ref_otra to authenticated;

select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.clientes where empresa_id = (select id from emp where nombre = 'RP Tech Demo')), 0,
  'El coordinador de otra empresa no ve ningún cliente de RP Tech Demo');
select is((select count(*)::int from public.clientes), (select n from ref_otra),
  'El coordinador de otra empresa solo ve los clientes de su empresa');
select pg_temp.vuelve_a_postgres();

select pg_temp.como('superadmin@rptech.test');
select is((select count(*)::int from public.clientes where ruc = '20111111111'), 2,
  'El superadmin ve el cliente de las dos empresas');
select pg_temp.vuelve_a_postgres();

select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ insert into public.clientes (razon_social, ruc) values ('NUEVO S.A.C.', '20119999998') $$,
  'El coordinador crea clientes en su empresa');
-- El RLS de borrado filtra la fila en silencio: no hay error, el cliente sigue ahí.
select lives_ok(
  $$ delete from public.clientes where razon_social = 'ACME Textiles S.A.C.' $$,
  'El coordinador no puede borrar clientes');
select pg_temp.vuelve_a_postgres();

select is((select count(*)::int from public.clientes where razon_social = 'ACME Textiles S.A.C.'), 1,
  'El cliente sigue existiendo: el coordinador no lo pudo borrar');

select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ delete from public.clientes where razon_social = 'NUEVO S.A.C.' $$,
  'El gerente borra clientes de su empresa');
select pg_temp.vuelve_a_postgres();

-- Editar: el coordinador y el gerente de la empresa sí pueden.
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ update public.clientes set telefono = '111111111' where razon_social = 'ACME Textiles S.A.C.' $$,
  'El coordinador edita clientes de su empresa');
select lives_ok(
  $$ update public.sedes set referencia = 'Frente al parque' where nombre = 'Planta Ate' $$,
  'El coordinador edita sedes de su empresa');
select lives_ok(
  $$ update public.contactos set cargo = 'Gerente de planta' where nombre = 'Juan Pérez' $$,
  'El coordinador edita contactos de su empresa');
select lives_ok(
  $$ update public.equipos set modelo = 'DTG 1000 PRO' where numero_serie = 'SN-1000' $$,
  'El coordinador edita equipos de su empresa');
select pg_temp.vuelve_a_postgres();

-- Editar: el técnico no.
select pg_temp.como('tecnico1@rptech.test');
select lives_ok(
  $$ update public.clientes set telefono = '999999999' where razon_social = 'ACME Textiles S.A.C.' $$,
  'Un técnico no puede editar clientes');
select pg_temp.vuelve_a_postgres();

select is((select telefono from public.clientes where razon_social = 'ACME Textiles S.A.C.'),
  '111111111', 'El teléfono del cliente no lo cambió el técnico');

-- Leer: el técnico y el consulta ven los clientes de su empresa.
-- Se compara contra lo que el dueño ve, para que el dato no dependa
-- de cuántas filas haya creado este mismo archivo.
select pg_temp.vuelve_a_postgres();
create temp table ref on commit drop as
  select 'clientes'::text as tabla, count(*)::int as n from public.clientes where empresa_id = (select id from emp where nombre = 'RP Tech Demo')
  union all select 'sedes',     count(*)::int from public.sedes     where empresa_id = (select id from emp where nombre = 'RP Tech Demo')
  union all select 'contactos', count(*)::int from public.contactos where empresa_id = (select id from emp where nombre = 'RP Tech Demo')
  union all select 'equipos',   count(*)::int from public.equipos   where empresa_id = (select id from emp where nombre = 'RP Tech Demo');
grant select on ref to authenticated;

select pg_temp.como('consulta@rptech.test');
select is((select count(*)::int from public.clientes where empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
  (select n from ref where tabla = 'clientes'), 'El rol consulta ve los clientes de RP Tech Demo');
select is((select count(*)::int from public.sedes where empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
  (select n from ref where tabla = 'sedes'), 'El rol consulta ve las sedes de RP Tech Demo');
select is((select count(*)::int from public.contactos where empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
  (select n from ref where tabla = 'contactos'), 'El rol consulta ve los contactos de RP Tech Demo');
select is((select count(*)::int from public.equipos where empresa_id = (select id from emp where nombre = 'RP Tech Demo')),
  (select n from ref where tabla = 'equipos'), 'El rol consulta ve los equipos de RP Tech Demo');
select is((select count(*)::int from public.clientes where empresa_id = (select id from emp where nombre = 'Otra Empresa Demo')), 0,
  'El rol consulta no ve los clientes de otra empresa');
select pg_temp.vuelve_a_postgres();

-- El técnico también lee, pero no de otra empresa.
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.equipos where empresa_id = (select id from emp where nombre = 'Otra Empresa Demo')), 0,
  'El técnico no ve los equipos de otra empresa');
select pg_temp.vuelve_a_postgres();

-- =========================================================
-- 31-34. Triggers de la migración
-- =========================================================
select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'clientes' and t.tgname = 'clientes_actualizado_en'
                     and not t.tgisinternal),
  'Existe el trigger de actualizado_en en clientes');
select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'contactos' and t.tgname = 'contactos_actualizado_en'
                     and not t.tgisinternal),
  'Existe el trigger de actualizado_en en contactos');
select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'sedes' and t.tgname = 'sedes_actualizado_en'
                     and not t.tgisinternal),
  'Existe el trigger de actualizado_en en sedes');
select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'equipos' and t.tgname = 'equipos_actualizado_en'
                     and not t.tgisinternal),
  'Existe el trigger de actualizado_en en equipos');

select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'clientes' and t.tgname = 'clientes_soporte_verificado'
                     and not t.tgisinternal),
  'Existe el trigger de soporte verificado en clientes');
select ok(exists (select 1 from pg_trigger t join pg_class c on c.oid = t.tgrelid
                   where c.relname = 'equipos' and t.tgname = 'equipos_validar_referencias'
                     and not t.tgisinternal),
  'Existe el trigger que valida la sede del equipo');

select * from finish();
rollback;
