-- =========================================================
-- RPT-S4-T01: valores de catálogos del Sprint 4.
-- Los valores viejos se renombran (conservan su id), así los casos
-- ya registrados muestran el valor nuevo sin tocar cada caso.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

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

-- Nombres activos de un catálogo en la empresa demo, ordenados.
create or replace function pg_temp.activos(p_tabla text) returns text[]
language plpgsql as $$
declare v text[];
begin
  execute format(
    'select array_agg(nombre order by orden) from public.%I
      where activo and empresa_id = (select id from emp where nombre = %L)',
    p_tabla, 'RP Tech Demo') into v;
  return v;
end;
$$;

-- ---------------------------------------------------------
-- 1-5. Valores exactos
-- ---------------------------------------------------------
select is(pg_temp.activos('tipos_servicio'),
  -- S6-T07: los servicios de las decisiones del Sprint 6 reemplazan a los del Sprint 4.
  array['Diagnóstico','Mantenimiento','Capacitación','Perfilación','Reparación','Instalación','Activación'],
  'Tipos de servicio (Sprint 6)');
select is(pg_temp.activos('modos_servicio'),
  array['Facturado','Garantía del equipo','Garantía por insumos'],
  'Modos de servicio del Sprint 4');
select is(pg_temp.activos('modalidades'),
  array['En el local del cliente','En nuestro local','Remoto'],
  'Atención: dónde se atiende');
select is(pg_temp.activos('modelos_cabezal'),
  array['Epson i3200','Epson i1600','Epson 4720','Epson DX5','Epson DX7','Epson XP600','Epson TX800','Konica 512i'],
  'Modelos de cabezal (sin "Otro")');
select is(pg_temp.activos('tintas'),
  array['Original','De terceros','No se sabe'],
  'Catálogo de tinta');

-- ---------------------------------------------------------
-- 6-8. Los valores viejos se renombraron: no quedan activos
-- y el id se conserva (los casos ya registrados lo siguen usando)
-- ---------------------------------------------------------
select is(
  -- S6-T07: ahora los nombres que no deben quedar son los del Sprint 4.
  (select count(*)::int from public.tipos_servicio
    where activo and nombre in ('Mantenimiento general','Entrenamiento técnico','Inspección y diagnóstico','Perfilación de color')),
  0, 'No quedan tipos viejos activos');
select is(
  (select count(*)::int from public.modos_servicio where activo and nombre = 'Garantía de soporte técnico'),
  0, 'No queda "Garantía de soporte técnico" activo');
select is(
  (select count(*)::int from public.modalidades where activo and nombre in ('Presencial','En taller')),
  0, 'No quedan modalidades viejas activas');

-- 9. La sugerencia de modo usa el nombre nuevo: equipo fuera de
-- garantía y cliente con soporte vigente -> Garantía por insumos.
create temp table eq_soporte on commit drop as
select e.id
from public.equipos e join public.clientes c on c.id = e.cliente_id
where c.empresa_id = (select id from emp where nombre = 'RP Tech Demo')
limit 1;
update public.equipos set fecha_instalacion = current_date - 3650 where id = (select id from eq_soporte);
update public.clientes set soporte_vigente = true
 where id = (select cliente_id from public.equipos where id = (select id from eq_soporte));
select is(
  (select m.nombre from public.modos_servicio m
    where m.id = public.sugerir_modo_servicio((select id from eq_soporte))),
  'Garantía por insumos',
  'Con soporte vigente se sugiere Garantía por insumos');

-- ---------------------------------------------------------
-- 10-12. El canal es opcional
-- ---------------------------------------------------------
select is(
  (select is_nullable from information_schema.columns
    where table_schema = 'public' and table_name = 'casos' and column_name = 'canal_id'),
  'YES', 'casos.canal_id admite vacío');

select pg_temp.como('coordinador@rptech.test');
select lives_ok($$
  insert into public.casos (cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id, motivo_cambio_modo)
  select c.id,
         (select id from public.sedes where cliente_id = c.id limit 1),
         (select id from public.contactos where cliente_id = c.id limit 1),
         '987000000',
         (select id from public.equipos where cliente_id = c.id limit 1),
         'ZZS4 caso sin canal',
         (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Mantenimiento'),
         (select id from public.modalidades where empresa_id = c.empresa_id and nombre = 'En el local del cliente'),
         (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Facturado'),
         'Prueba: el modo no importa aquí'
  from public.clientes c
  where c.empresa_id = (select id from emp where nombre = 'RP Tech Demo')
    and exists (select 1 from public.equipos e where e.cliente_id = c.id)
  limit 1
$$, 'Se registra un caso sin canal');

select is(
  (select count(*)::int from public.casos_lista l
    where l.id = (select c.id from public.casos c where c.incidencia = 'ZZS4 caso sin canal')
      and l.canal is null),
  1, 'Un caso sin canal aparece en la lista de casos');

-- ---------------------------------------------------------
-- 13-16. Permisos del catálogo de tinta y del canal
-- ---------------------------------------------------------
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.tintas), 3, 'El técnico lee el catálogo de tinta');
select throws_ok(
  $$ insert into public.tintas (nombre, orden) values ('ZZ tinta', 9) $$,
  '42501', null, 'El técnico no agrega valores al catálogo de tinta');

select pg_temp.como('gerente@rptech.test');
select lives_ok(
  $$ insert into public.tintas (nombre, orden) values ('ZZ tinta del gerente', 9) $$,
  'El Gerente agrega valores al catálogo de tinta');

select pg_temp.vuelve_a_postgres();
set local role anon;
select is((select count(*)::int from public.tintas), 0, 'Sin sesión no se lee el catálogo de tinta');
reset role;

-- Un canal de otra empresa se sigue rechazando aunque el canal sea opcional.
-- El id se toma como postgres: el coordinador no ve los canales ajenos.
create temp table canal_ajeno on commit drop as
select id from public.canales where empresa_id = (select id from emp where nombre = 'Otra Empresa Demo') limit 1;
grant select on canal_ajeno to authenticated;
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$
  insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id, motivo_cambio_modo)
  select (select id from canal_ajeno),
         c.id,
         (select id from public.sedes where cliente_id = c.id limit 1),
         (select id from public.contactos where cliente_id = c.id limit 1),
         '987000000',
         (select id from public.equipos where cliente_id = c.id limit 1),
         'ZZS4 canal ajeno',
         (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Mantenimiento'),
         (select id from public.modalidades where empresa_id = c.empresa_id and nombre = 'En el local del cliente'),
         (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Facturado'),
         'Prueba'
  from public.clientes c
  where c.empresa_id = (select id from emp where nombre = 'RP Tech Demo')
    and exists (select 1 from public.equipos e where e.cliente_id = c.id)
  limit 1
$$, 'P0001', 'Hay valores de catálogo que no pertenecen a la empresa', 'Un canal de otra empresa se rechaza');

-- ---------------------------------------------------------
-- 17-19. Una empresa nueva nace con los valores nuevos
-- ---------------------------------------------------------
select pg_temp.vuelve_a_postgres();
insert into public.empresas (nombre) values ('ZZ Empresa S4');
select is(
  (select array_agg(nombre order by orden) from public.tipos_servicio
    where empresa_id = (select id from public.empresas where nombre = 'ZZ Empresa S4')),
  array['Diagnóstico','Mantenimiento','Capacitación','Perfilación','Reparación','Instalación','Activación'],
  'Empresa nueva: tipos de servicio nuevos (Sprint 6)');
select is(
  (select array_agg(nombre order by orden) from public.modalidades
    where empresa_id = (select id from public.empresas where nombre = 'ZZ Empresa S4')),
  array['En el local del cliente','En nuestro local','Remoto'],
  'Empresa nueva: atención nueva');
select is(
  (select count(*)::int from public.tintas
    where empresa_id = (select id from public.empresas where nombre = 'ZZ Empresa S4')),
  3, 'Empresa nueva: catálogo de tinta');

select * from finish();
rollback;
