-- =========================================================
-- RPT-S4-T11: conformidad a distancia para servicios remotos.
-- El técnico crea un enlace (vence a las 48 h); el cliente lo abre
-- sin cuenta, lee el reporte y firma; al firmar el reporte se cierra.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(15);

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
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'CONFORMIDAD PRUEBA S.A.C.', '20999100009');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Flujo 1', 'Ate', true from public.clientes where ruc = '20999100009';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'María', '987111001' from public.clientes where ruc = '20999100009';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'Sublimación'),
       'SUB-1900', 'CONF-0001', current_date - 240
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc = '20999100009';

create temp table d on commit drop as
select c.id as cliente_id, c.empresa_id,
  (select id from public.sedes     where cliente_id = c.id) as sede_id,
  (select id from public.contactos where cliente_id = c.id) as contacto_id,
  (select id from public.equipos   where cliente_id = c.id) as equipo_id,
  (select id from public.canales        where empresa_id = c.empresa_id and nombre = 'WhatsApp') as canal_id,
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Diagnóstico') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre = 'Remoto') as modalidad_id,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Garantía del equipo') as modo_id,
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Pieza o repuesto') as motivo_pieza,
  (select id from public.motivos_espera where empresa_id = c.empresa_id and nombre = 'Otro') as motivo_otro,
  (select id from public.repuestos where empresa_id = c.empresa_id and descripcion = 'Damper') as damper,
  (select id from auth.users where email = 'tecnico1@rptech.test') as tecnico1,
  (select id from auth.users where email = 'tecnico2@rptech.test') as tecnico2,
  (select id from auth.users where email = 'coordinador@rptech.test') as coordinador
from public.clientes c where c.ruc = '20999100009';
grant select on d to authenticated;

create temp table v (clave text primary key, id uuid);
grant select, insert, update on v to authenticated;
create or replace function pg_temp.v(p text) returns uuid language sql as $$ select id from v where clave = p $$;


create or replace function pg_temp.nuevo_caso() returns uuid language sql as $$
  insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id)
  select canal_id, cliente_id, sede_id, contacto_id, '987111001', equipo_id, 'No reconoce el cabezal',
         tipo_id, modalidad_id, modo_id from d
  returning id
$$;

-- Visita remota con llegada y el reporte lleno (sin fotos ni firmas: es remota).
create or replace function pg_temp.visita_lista(p_clave text, p_con_procedimiento boolean default true) returns void
language plpgsql as $$
begin
  perform pg_temp.como('coordinador@rptech.test');
  insert into v select 'caso_' || p_clave, pg_temp.nuevo_caso();
  insert into v select p_clave, public.programar_visita(pg_temp.v('caso_' || p_clave), (select tecnico1 from d), current_date, '10:00');
  perform pg_temp.como('tecnico1@rptech.test');
  perform public.registrar_llegada(pg_temp.v(p_clave), now() - interval '2 hours');
  update public.reportes
  set procedimiento = case when p_con_procedimiento then 'Reinstalación del driver y prueba de inyectores por videollamada' end,
      conclusion = 'El software no reconocía el cabezal',
      estado_equipo = 'operativo', estado_cabezales = 'bueno', tinta = 'Original'
  where id = pg_temp.v(p_clave);
  -- S6-T08: la causa es obligatoria para cerrar.
  update public.reportes set causa_id = (select c.id from public.causas c where c.empresa_id = (select empresa_id from public.reportes r where r.id = pg_temp.v(p_clave)) and c.nombre = 'Otra')
  where id = pg_temp.v(p_clave);
  perform pg_temp.vuelve_a_postgres();
end;
$$;

create or replace function pg_temp.estado(p uuid) returns text language sql as $$
  select estado from public.casos where id = p
$$;

create temp table tok (clave text primary key, token text);
grant select, insert, update on tok to authenticated, anon;

select pg_temp.visita_lista('r1');

-- 1. Solo el técnico asignado crea el enlace.
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.crear_conformidad_remota(pg_temp.v('r1'), 'resuelto') $$,
  '42501', null, 'El coordinador no crea el enlace');

-- 2-4. El técnico crea el enlace; el reporte aún no se cierra.
select pg_temp.como('tecnico1@rptech.test');
insert into tok select 'r1', public.crear_conformidad_remota(pg_temp.v('r1'), 'resuelto');
select pg_temp.vuelve_a_postgres();
select is(length((select token from tok where clave = 'r1')), 48, 'Se genera un token');
select is((select cerrado from public.reportes where id = pg_temp.v('r1')), false, 'El reporte sigue abierto hasta que firme el cliente');
select is((select count(*)::int from public.conformidades_remotas where token_hash = (select token from tok where clave = 'r1')), 0,
  'El token no se guarda tal cual, solo su huella');

-- 5. Si al reporte le falta algo, no se crea el enlace (mismo control que cerrar).
select pg_temp.visita_lista('r2', false);
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.crear_conformidad_remota(pg_temp.v('r2'), 'resuelto') $$,
  'P0001', 'Completa el procedimiento y la conclusión', 'Con datos incompletos no se crea el enlace');
select pg_temp.vuelve_a_postgres();

-- 6-8. Sin cuenta: se ve el reporte con el token; nada sin él.
set local role anon;
select is((public.ver_conformidad_remota((select token from tok where clave = 'r1')) ->> 'procedimiento'),
  'Reinstalación del driver y prueba de inyectores por videollamada', 'Con el token se ve el reporte');
select is(public.ver_conformidad_remota('token-falso'), null, 'Con un token falso no se ve nada');
select throws_ok($$ select count(*) from public.conformidades_remotas $$, '42501', null, 'Sin cuenta no se lee la tabla');

-- 9. Firmar solo lo hace la función del servidor (no un visitante directamente).
select throws_ok($$ select public.firmar_conformidad_remota((select token from tok where clave = 'r1'), 'María', 'x.png') $$,
  '42501', null, 'Un visitante no firma directamente');
reset role;

-- 10-13. Al firmar se cierra el reporte como si lo cerrara el técnico.
select lives_ok($$ select public.firmar_conformidad_remota((select token from tok where clave = 'r1'), 'María Quispe', 'r1/firma-cliente.png') $$,
  'La función del servidor registra la firma');
select is((select cerrado from public.reportes where id = pg_temp.v('r1')), true, 'Al firmar se cierra el reporte');
select is((select nombre_cliente_firma from public.reportes where id = pg_temp.v('r1')), 'María Quispe', 'Queda el nombre de quien firmó');
select is(pg_temp.estado(pg_temp.v('caso_r1')), 'atendido', 'Con Resuelto el caso pasa a Atendido');

-- 14. El enlace no se usa dos veces.
select throws_ok($$ select public.firmar_conformidad_remota((select token from tok where clave = 'r1'), 'Otra', 'x.png') $$,
  'P0001', 'El enlace ya no es válido', 'El enlace no se usa dos veces');

-- 15. Un enlace vencido no sirve.
select pg_temp.visita_lista('r3');
select pg_temp.como('tecnico1@rptech.test');
insert into tok select 'r3', public.crear_conformidad_remota(pg_temp.v('r3'), 'resuelto');
select pg_temp.vuelve_a_postgres();
update public.conformidades_remotas set vence_en = now() - interval '1 minute' where reporte_id = pg_temp.v('r3');
select is(public.ver_conformidad_remota((select token from tok where clave = 'r3')), null, 'Un enlace vencido no se abre');

select * from finish();
rollback;
