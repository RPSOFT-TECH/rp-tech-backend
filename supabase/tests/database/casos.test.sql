-- =========================================================
-- Pruebas del registro de casos: número, estado inicial,
-- validaciones, modo sugerido, permisos e historial.
-- Crea sus propios datos: no depende de los datos de prueba.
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

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

-- ---------------------------------------------------------
-- Datos propios: un cliente por empresa con sede, contacto y equipo.
-- ---------------------------------------------------------
create temp table emp on commit drop as select nombre, id from public.empresas;

insert into public.clientes (empresa_id, razon_social, ruc, soporte_vigente) values
  ((select id from emp where nombre = 'RP Tech Demo'), 'CASOS PRUEBA S.A.C.', '20999000001', false),
  ((select id from emp where nombre = 'RP Tech Demo'), 'OTRO CLIENTE CASOS S.A.C.', '20999000002', false),
  ((select id from emp where nombre = 'Otra Empresa Demo'), 'CASOS OTRA S.A.C.', '20999000003', false);

insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Prueba 100', 'Ate', true from public.clientes where ruc like '20999%';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'Contacto', '987000000' from public.clientes where ruc like '20999%';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id,
       (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación'),
       'SUB-1900', 'PRUEBA-' || c.ruc, current_date - 90
from public.clientes c join public.sedes s on s.cliente_id = c.id
where c.ruc like '20999%';

-- d: lo necesario para registrar casos en cada cliente.
create temp table d on commit drop as
select c.ruc, c.id as cliente_id, c.empresa_id,
  (select id from public.sedes     where cliente_id = c.id) as sede_id,
  (select id from public.contactos where cliente_id = c.id) as contacto_id,
  (select id from public.equipos   where cliente_id = c.id) as equipo_id,
  (select id from public.canales        where empresa_id = c.empresa_id and nombre = 'Llamada') as canal_id,
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Mantenimiento general') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre = 'En el local del cliente') as modalidad_id,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Garantía del equipo') as m_garantia,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Facturado') as m_facturado
from public.clientes c where c.ruc like '20999%';
grant select on d to authenticated;

-- Registra un caso en el cliente con ese RUC (con el usuario actual).
create or replace function pg_temp.nuevo_caso(p_ruc text, p_modo text default 'garantia', p_motivo text default null)
returns uuid language sql as $$
  insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id, motivo_cambio_modo)
  select canal_id, cliente_id, sede_id, contacto_id, '987000000', equipo_id, 'Bota tinta',
         tipo_id, modalidad_id, case p_modo when 'garantia' then m_garantia else m_facturado end, p_motivo
  from d where ruc = p_ruc
  returning id
$$;

-- Lo que ya había antes (la base local puede tener casos de prueba hechos a mano).
create temp table antes on commit drop as
select (select count(*)::int from public.casos where empresa_id = (select id from emp where nombre = 'Otra Empresa Demo')) as casos_otra,
       coalesce((select ultimo from public.correlativos
                 where empresa_id = (select id from emp where nombre = 'Otra Empresa Demo') and tipo = 'caso'
                   and anio = extract(year from now() at time zone 'America/Lima')::int), 0) as ultimo_otra;
grant select on antes to authenticated;

create temp table v (n int, id uuid);
grant select, insert on v to authenticated;

-- ---------------------------------------------------------
-- 1-6. Registro
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ insert into v select 1, pg_temp.nuevo_caso('20999000001') $$, 'El Coordinador registra un caso');
select lives_ok($$ insert into v select 2, pg_temp.nuevo_caso('20999000001') $$, 'Registra un segundo caso');
select pg_temp.vuelve_a_postgres();

select matches((select numero from public.casos where id = (select id from v where n = 1)),
  '^OS-\d{4}-\d{5}$', 'El número tiene el formato OS-AAAA-NNNNN');
select isnt((select numero from public.casos where id = (select id from v where n = 1)),
            (select numero from public.casos where id = (select id from v where n = 2)),
  'Dos casos no repiten número');
select is((select estado from public.casos where id = (select id from v where n = 1)), 'por_programar',
  'El caso nace Por programar');
select is((select creado_por from public.casos where id = (select id from v where n = 1)),
  (select id from auth.users where email = 'coordinador@rptech.test'), 'Se guarda quién lo registró');

-- ---------------------------------------------------------
-- 7-8. Modo de servicio sugerido
-- ---------------------------------------------------------
select is(
  (select m.nombre from public.casos c join public.modos_servicio m on m.id = c.modo_sugerido_id where c.id = (select id from v where n = 1)),
  'Garantía del equipo', 'Equipo instalado hace 3 meses: se sugiere Garantía del equipo');

update public.empresas set parametros = parametros || '{"garantia_meses": 2}' where nombre = 'RP Tech Demo';
select is(
  (select m.nombre from public.modos_servicio m where m.id = public.sugerir_modo_servicio((select equipo_id from d where ruc = '20999000001'))),
  'Facturado', 'Con garantía de 2 meses y sin soporte: se sugiere Facturado');
update public.empresas set parametros = parametros || '{"garantia_meses": 12}' where nombre = 'RP Tech Demo';

-- ---------------------------------------------------------
-- 9-11. Validaciones
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select pg_temp.nuevo_caso('20999000001', 'facturado') $$,
  '23514', null, 'Cambiar el modo sugerido sin motivo se rechaza');
select lives_ok($$ select pg_temp.nuevo_caso('20999000001', 'facturado', 'El cliente usó tinta de terceros') $$,
  'Cambiar el modo sugerido con motivo se acepta');
select throws_ok(
  $$ insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                               tipo_servicio_id, modalidad_id, modo_servicio_id)
     select a.canal_id, a.cliente_id, b.sede_id, a.contacto_id, '987000000', a.equipo_id, 'x',
            a.tipo_id, a.modalidad_id, a.m_garantia
     from d a, d b where a.ruc = '20999000001' and b.ruc = '20999000002' $$,
  'P0001', 'La sede no pertenece al cliente', 'Una sede de otro cliente se rechaza');

-- ---------------------------------------------------------
-- 12-13. El estado no se cambia a mano; historial
-- ---------------------------------------------------------
select throws_ok(
  $$ update public.casos set estado = 'cerrado' where id = (select id from v where n = 1) $$,
  'P0001', 'El estado del caso solo cambia con las acciones del flujo', 'El estado no se cambia a mano');
select pg_temp.vuelve_a_postgres();

select is((select count(*)::int from public.historial_estados
           where caso_id = (select id from v where n = 1) and estado_nuevo = 'por_programar' and estado_anterior is null),
  1, 'El registro queda en el historial');

-- ---------------------------------------------------------
-- 14-17. Permisos para registrar
-- ---------------------------------------------------------
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select pg_temp.nuevo_caso('20999000001') $$, '42501', null, 'Un técnico no registra casos');
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ select pg_temp.nuevo_caso('20999000001') $$, '42501', null, 'El Gerente no registra casos');
select pg_temp.como('consulta@rptech.test');
select throws_ok($$ select pg_temp.nuevo_caso('20999000001') $$, '42501', null, 'Consulta no registra casos');
select is((select count(*)::int from public.casos where id = (select id from v where n = 1)), 1, 'Consulta ve los casos');

-- ---------------------------------------------------------
-- 18-20. Multiempresa
-- ---------------------------------------------------------
select pg_temp.como('coordinador@otra.test');
select lives_ok($$ insert into v select 3, pg_temp.nuevo_caso('20999000003') $$, 'Otra empresa registra su caso');
select is((select count(*)::int from public.casos), (select casos_otra + 1 from antes), 'Otra empresa solo ve sus casos');
select pg_temp.vuelve_a_postgres();
select is(
  right((select numero from public.casos where id = (select id from v where n = 3)), 5)::int,
  (select ultimo_otra + 1 from antes),
  'Cada empresa tiene su propia numeración');

select * from finish();
rollback;
