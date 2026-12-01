-- =========================================================
-- Pruebas de los ajustes de la especificación v1:
-- RUC opcional, catálogo "Otro", repuestos, parámetros por
-- empresa, empresa tomada del cliente y auditoría de roles.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

create temp table emp on commit drop as select nombre, id from public.empresas;
grant select on emp to authenticated;
create temp table ids on commit drop as select email, id from auth.users;
grant select on ids to authenticated;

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

-- ---------------------------------------------------------
-- 1-5. RUC opcional
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select lives_ok(
  $$ insert into public.clientes (razon_social) values ('ZZPRUEBA SIN RUC UNO') $$,
  'Se crea un cliente sin RUC');
select lives_ok(
  $$ insert into public.clientes (razon_social, ruc) values ('ZZPRUEBA SIN RUC DOS', '') $$,
  'Dos clientes sin RUC no chocan (el vacío se guarda como nulo)');
select is((select count(*)::int from public.clientes where razon_social like 'ZZPRUEBA SIN RUC%' and ruc is null), 2,
  'El RUC vacío queda nulo');
select throws_ok(
  $$ insert into public.clientes (razon_social, ruc) values ('RUC MALO S.A.C.', '123') $$,
  '23514', null, 'Si se escribe, el RUC sigue siendo de 11 dígitos');
select pg_temp.vuelve_a_postgres();

-- La búsqueda sigue funcionando con clientes sin RUC.
select pg_temp.como('coordinador@rptech.test');
select is((select count(*)::int from public.buscar_clientes('zzprueba sin ruc')), 2,
  'La búsqueda encuentra clientes sin RUC por su razón social');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 6-8. Catálogos
-- ---------------------------------------------------------
-- RPT-S4-T01: el Sprint 4 quita "Otro" de los cabezales. Se desactiva
-- (no se borra) para que los equipos que lo usan sigan siendo válidos.
select is(
  (select count(*)::int from public.modelos_cabezal where nombre = 'Otro' and activo),
  0,
  'El cabezal "Otro" ya no se ofrece');
select is((select count(*)::int from public.modelos_cabezal where nombre = 'Otros'), 0,
  'Ya no existe el valor "Otros"');
select is(
  (select count(*)::int from public.repuestos
    where empresa_id = (select id from emp where nombre = 'RP Tech Demo') and consumible
      and descripcion in ('Cabezal', 'Cap', 'Filtro', 'Damper', 'Flex', 'Bomba (ink pump)', 'Tanque',
                          'Cartucho', 'Wiper', 'Fan', 'Vacuum', 'Resistencia', 'Belt')),
  13, 'El catálogo de repuestos trae las 13 piezas consumibles');

-- ---------------------------------------------------------
-- 9-14. Parámetros por empresa
-- ---------------------------------------------------------
select is(
  public.parametro((select id from emp where nombre = 'RP Tech Demo'), 'garantia_meses')::int, 12,
  'La garantía del equipo es de 12 meses por defecto');

select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ select public.actualizar_parametros((select id from emp where nombre = 'RP Tech Demo'),
       '{"plazo_misma_falla_horas": 48, "clave_inventada": 1}') $$,
  'El Gerente cambia los parámetros de su empresa');
select throws_ok(
  $$ select public.actualizar_parametros((select id from emp where nombre = 'Otra Empresa Demo'), '{"garantia_meses": 6}') $$,
  '42501', null, 'El Gerente no cambia los parámetros de otra empresa');
select throws_ok(
  $$ select public.actualizar_parametros((select id from emp where nombre = 'RP Tech Demo'), '{"formato_caso": "OS-{AAAA}"}') $$,
  'P0001', null, 'El formato de numeración debe tener el correlativo');
select pg_temp.vuelve_a_postgres();

select is(
  (select parametros ->> 'plazo_misma_falla_horas' from public.empresas where nombre = 'RP Tech Demo')
  || '/' || coalesce((select parametros ->> 'clave_inventada' from public.empresas where nombre = 'RP Tech Demo'), 'ignorada'),
  '48/ignorada', 'Se guarda la clave conocida y se ignora la inventada');

select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ select public.actualizar_parametros((select id from emp where nombre = 'RP Tech Demo'), '{"garantia_meses": 6}') $$,
  '42501', null, 'El Coordinador no configura parámetros');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 15-17. Contactos, sedes y equipos toman la empresa del cliente
-- ---------------------------------------------------------
insert into public.clientes (empresa_id, razon_social) values ((select id from emp where nombre = 'Otra Empresa Demo'), 'CLIENTE DE OTRA S.A.C.');
create temp table otro on commit drop as select id from public.clientes where razon_social = 'CLIENTE DE OTRA S.A.C.';
grant select on otro to authenticated;

select pg_temp.como('superadmin@rptech.test');
select lives_ok(
  $$ insert into public.contactos (cliente_id, nombre)
     values ((select id from otro), 'Contacto de otra') $$,
  'El superadmin agrega un contacto a un cliente de otra empresa sin enviar empresa_id');
select pg_temp.vuelve_a_postgres();
select is(
  (select empresa_id from public.contactos where nombre = 'Contacto de otra'),
  (select id from emp where nombre = 'Otra Empresa Demo'),
  'El contacto queda en la empresa del cliente');

select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ insert into public.sedes (cliente_id, nombre, direccion, distrito)
     values ((select id from otro), 'X', 'X', 'X') $$,
  '42501', null, 'Un coordinador no escribe en clientes de otra empresa');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 18-20. Asignaciones de rol: quién la hizo y quién la cambió
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
insert into public.usuario_roles (perfil_id, rol_id, desde)
values ((select id from ids where email = 'tecnico1@rptech.test'),
        (select id from public.roles where codigo = 'coordinador'), (now() at time zone 'America/Lima')::date);  -- fecha de Lima, como tiene_rol()
select pg_temp.vuelve_a_postgres();
select is(
  (select asignado_por from public.usuario_roles
    where perfil_id = (select id from ids where email = 'tecnico1@rptech.test')
      and rol_id = (select id from public.roles where codigo = 'coordinador')),
  (select id from ids where email = 'gerente@rptech.test'),
  'La asignación guarda quién la hizo');

select pg_temp.como('gerente@rptech.test');
update public.usuario_roles set hasta = current_date
where perfil_id = (select id from ids where email = 'tecnico1@rptech.test')
  and rol_id = (select id from public.roles where codigo = 'coordinador');
select pg_temp.vuelve_a_postgres();
select is(
  (select modificado_por from public.usuario_roles
    where perfil_id = (select id from ids where email = 'tecnico1@rptech.test')
      and rol_id = (select id from public.roles where codigo = 'coordinador')),
  (select id from ids where email = 'gerente@rptech.test'),
  'El cambio guarda quién lo hizo');
select isnt(
  (select asignado_por from public.usuario_roles
    where perfil_id = (select id from ids where email = 'tecnico1@rptech.test')
      and rol_id = (select id from public.roles where codigo = 'coordinador')),
  null, 'Quien asignó no se pierde al modificar');

select * from finish();
rollback;
