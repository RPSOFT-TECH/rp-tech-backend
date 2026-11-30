-- =========================================================
-- RPT-S4-T05: acompañante en capacitación de la visita.
-- Se elige de la lista de técnicos activos (no se escribe a mano).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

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
-- Datos propios
-- ---------------------------------------------------------
insert into public.clientes (empresa_id, razon_social, ruc)
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'FLUJO PRUEBA S.A.C.', '20999100001');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Flujo 1', 'Ate', true from public.clientes where ruc = '20999100001';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'María', '987111001' from public.clientes where ruc = '20999100001';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación'),
       'SUB-1900', 'FLUJO-0001', current_date - 240
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc = '20999100001';

create temp table d on commit drop as
select c.id as cliente_id, c.empresa_id,
  (select id from public.sedes     where cliente_id = c.id) as sede_id,
  (select id from public.contactos where cliente_id = c.id) as contacto_id,
  (select id from public.equipos   where cliente_id = c.id) as equipo_id,
  (select id from public.canales        where empresa_id = c.empresa_id and nombre = 'WhatsApp') as canal_id,
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Inspección y diagnóstico') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre in ('Presencial','En el local del cliente')) as modalidad_id,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Garantía del equipo') as modo_id,
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Pieza o repuesto') as motivo_pieza,
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Otro') as motivo_otro,
  (select id from public.repuestos where empresa_id = c.empresa_id and descripcion = 'Damper') as damper,
  (select id from auth.users where email = 'tecnico1@rptech.test') as tecnico1,
  (select id from auth.users where email = 'tecnico2@rptech.test') as tecnico2,
  (select id from auth.users where email = 'coordinador@rptech.test') as coordinador
from public.clientes c where c.ruc = '20999100001';
grant select on d to authenticated;

create temp table v (clave text primary key, id uuid);
grant select, insert, update on v to authenticated;
create or replace function pg_temp.v(p text) returns uuid language sql as $$ select id from v where clave = p $$;

create or replace function pg_temp.nuevo_caso() returns uuid language sql as $$
  insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id)
  select canal_id, cliente_id, sede_id, contacto_id, '987111001', equipo_id, 'Imprime con líneas blancas',
         tipo_id, modalidad_id, modo_id from d
  returning id
$$;

-- Llena y cierra una visita como el técnico 1 (para los pasos que se repiten).


select pg_temp.como('coordinador@rptech.test');
insert into v select 'caso', pg_temp.nuevo_caso();
insert into v select 'r1', public.programar_visita(pg_temp.v('caso'), (select tecnico1 from d), current_date, '10:00');

-- 1-2. El coordinador asigna un acompañante de la lista de técnicos.
select lives_ok($$ select public.asignar_acompanante(pg_temp.v('r1'), (select tecnico2 from d)) $$,
  'El coordinador asigna un acompañante');
select is((select acompanante_id from public.reportes where id = pg_temp.v('r1')), (select tecnico2 from d),
  'El acompañante queda guardado');

-- 3. No puede ser el mismo técnico de la visita.
select throws_ok($$ select public.asignar_acompanante(pg_temp.v('r1'), (select tecnico1 from d)) $$,
  'P0001', 'El acompañante debe ser otra persona', 'El acompañante no es el mismo técnico');

-- 4. Debe ser un técnico vigente de la empresa.
select throws_ok($$ select public.asignar_acompanante(pg_temp.v('r1'), (select coordinador from d)) $$,
  'P0001', 'El acompañante no es un técnico vigente de la empresa', 'Solo técnicos vigentes');

-- 5. Se puede quitar (null).
select lives_ok($$ select public.asignar_acompanante(pg_temp.v('r1'), null) $$, 'Se quita el acompañante');

-- 6. El técnico no lo asigna.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.asignar_acompanante(pg_temp.v('r1'), (select tecnico2 from d)) $$,
  '42501', null, 'El técnico no asigna acompañantes');

-- 7. No se cambia editando el reporte a mano.
-- Puede fallar (protección del reporte) o no tocar filas (permisos): da igual,
-- lo que importa es que el valor no cambie.
do $$ begin
  update public.reportes set acompanante_id = (select tecnico2 from d) where id = pg_temp.v('r1');
exception when others then null;
end $$;
select pg_temp.vuelve_a_postgres();
select is((select acompanante_id from public.reportes where id = pg_temp.v('r1')), null,
  'El acompañante no se cambia editando el reporte');

-- 8. Con el reporte cerrado ya no se cambia.
select public.flujo(true, 'prueba');
update public.reportes set cerrado = true where id = pg_temp.v('r1');
select public.flujo(false);
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.asignar_acompanante(pg_temp.v('r1'), (select tecnico2 from d)) $$,
  'P0001', 'El reporte está cerrado', 'Con el reporte cerrado no se cambia');

select * from finish();
rollback;
