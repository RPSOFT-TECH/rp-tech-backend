-- =========================================================
-- Pruebas de los campos obligatorios al cerrar un reporte:
-- presencial exige revisión completa, voltajes, fotos y firmas;
-- remoto solo estado del equipo, cabezales, tinta y desarrollo.
-- Crea sus propios datos: no depende de los datos de prueba.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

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

-- Datos propios
insert into public.clientes (empresa_id, razon_social, ruc)
values ((select id from public.empresas where nombre = 'RP Tech Demo'), 'OBLIGATORIOS PRUEBA S.A.C.', '20999200001');
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', 'Av. Prueba 2', 'Ate', true from public.clientes where ruc = '20999200001';
insert into public.contactos (cliente_id, nombre, telefono)
select id, 'Rosa', '987222001' from public.clientes where ruc = '20999200001';
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'DTF'),
       'DTF-60', 'OBLIG-0001', current_date - 100
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc = '20999200001';

create temp table d on commit drop as
select c.id as cliente_id, c.empresa_id,
  (select id from public.sedes     where cliente_id = c.id) as sede_id,
  (select id from public.contactos where cliente_id = c.id) as contacto_id,
  (select id from public.equipos   where cliente_id = c.id) as equipo_id,
  (select id from public.canales        where empresa_id = c.empresa_id and nombre = 'Llamada') as canal_id,
  (select id from public.tipos_servicio where empresa_id = c.empresa_id and nombre = 'Mantenimiento') as tipo_id,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre = 'En el local del cliente') as presencial,
  (select id from public.modalidades    where empresa_id = c.empresa_id and nombre = 'Remoto') as remoto,
  (select id from public.modos_servicio where empresa_id = c.empresa_id and nombre = 'Garantía del equipo') as modo_id,
  (select id from auth.users where email = 'tecnico1@rptech.test') as tecnico1
from public.clientes c where c.ruc = '20999200001';
grant select on d to authenticated;

create temp table v (clave text primary key, id uuid);
grant select, insert, update on v to authenticated;
create or replace function pg_temp.v(p text) returns uuid language sql as $$ select id from v where clave = p $$;

-- Crea un caso con la modalidad dada, programa la visita y registra la llegada. Devuelve el reporte.
create or replace function pg_temp.visita_en_curso(p_modalidad uuid) returns uuid
language plpgsql as $$
declare v_caso uuid; v_rep uuid;
begin
  perform pg_temp.como('coordinador@rptech.test');
  insert into public.casos (canal_id, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                            tipo_servicio_id, modalidad_id, modo_servicio_id)
  select canal_id, cliente_id, sede_id, contacto_id, '987222001', equipo_id, 'No avanza el film',
         tipo_id, p_modalidad, modo_id from d
  returning id into v_caso;
  v_rep := public.programar_visita(v_caso, (select tecnico1 from d), current_date, '09:00');
  perform pg_temp.como('tecnico1@rptech.test');
  perform public.registrar_llegada(v_rep, now() - interval '1 hour');
  perform pg_temp.vuelve_a_postgres();
  return v_rep;
end;
$$;

-- 1-2. El catálogo sabe cuál modalidad es remota
select is((select remota from public.modalidades where id = (select remoto from d)), true, 'Remoto está marcado como remota');
select is((select remota from public.modalidades where id = (select presencial from d)), false, 'Presencial no es remota');

-- ---------------------------------------------------------
-- 3-11. Visita presencial
-- ---------------------------------------------------------
insert into v select 'p', pg_temp.visita_en_curso((select presencial from d));
select pg_temp.como('tecnico1@rptech.test');

update public.reportes set procedimiento = 'Se revisó', conclusion = 'Ok' where id = pg_temp.v('p');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('p'), 'resuelto') $$, 'P0001',
  'Describe el procedimiento con más detalle (mínimo 20 caracteres)', 'Un procedimiento de trámite ("Se revisó") no cierra');

update public.reportes set procedimiento = 'Se limpió el encoder y se calibró el avance del film' where id = pg_temp.v('p');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('p'), 'resuelto') $$, 'P0001',
  'Completa la revisión inicial: estado del equipo, estado de los cabezales, tinta, limpieza del equipo, sistema de protección, voltajes L+N, L+T y N+T',
  'Sin revisión inicial no cierra y dice todo lo que falta');

update public.reportes set estado_equipo = 'inoperativo', estado_cabezales = 'bueno', tinta = 'Original',
  limpieza = 'sucio', sistema_proteccion = 'otro', voltaje_ln = 220, voltaje_lt = 221
where id = pg_temp.v('p');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('p'), 'resuelto') $$, 'P0001',
  'Completa la revisión inicial: cuál sistema de protección, voltajes L+N, L+T y N+T',
  'Con protección "otro" pide cuál, y faltan los tres voltajes');

update public.reportes set sistema_proteccion_otro = 'Regulador', voltaje_nt = 2 where id = pg_temp.v('p');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('p'), 'resuelto') $$, 'P0001',
  'Falta al menos una foto de ingreso y una de salida', 'Presencial: sin fotos no cierra');

insert into public.adjuntos (reporte_id, tipo, ruta) values
  (pg_temp.v('p'), 'foto_ingreso', pg_temp.v('p') || '/in.jpg'), (pg_temp.v('p'), 'foto_salida', pg_temp.v('p') || '/out.jpg');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('p'), 'resuelto') $$, 'P0001',
  'Faltan las firmas del operador y del cliente', 'Presencial: sin firmas no cierra');

update public.reportes
set firma_operador = pg_temp.v('p') || '/fo.png', nombre_operador_firma = 'Rosa',
    firma_cliente  = pg_temp.v('p') || '/fc.png', nombre_cliente_firma  = 'Jorge'
where id = pg_temp.v('p');
update public.reportes set causa_id = (select c.id from public.causas c where c.empresa_id = (select empresa_id from public.reportes r where r.id = pg_temp.v('p')) and c.nombre = 'Otra') where id = pg_temp.v('p');  -- S6-T08
select lives_ok($$ select public.cerrar_reporte(pg_temp.v('p'), 'resuelto') $$, 'Presencial completo: cierra');
select is((select cerrado from public.reportes where id = pg_temp.v('p')), true, 'El reporte queda cerrado');
select pg_temp.vuelve_a_postgres();

-- Último mantenimiento, operador y recomendaciones siguen siendo opcionales
select is((select (ultimo_mantenimiento is null and operador is null and recomendaciones is null)
           from public.reportes where id = pg_temp.v('p')), true,
  'Último mantenimiento, operador y recomendaciones son opcionales');

-- Taller se trata como presencial
select is((select remota from public.modalidades where empresa_id = (select empresa_id from d) and nombre = 'En nuestro local'), false,
  'En taller exige lo mismo que presencial');

-- ---------------------------------------------------------
-- 12-16. Visita remota
-- ---------------------------------------------------------
insert into v select 'r', pg_temp.visita_en_curso((select remoto from d));
select pg_temp.como('tecnico1@rptech.test');
update public.reportes set procedimiento = 'Se actualizó el firmware por acceso remoto', conclusion = 'Equipo operativo'
where id = pg_temp.v('r');
select throws_ok($$ select public.cerrar_reporte(pg_temp.v('r'), 'resuelto') $$, 'P0001',
  'Completa la revisión inicial: estado del equipo, estado de los cabezales, tinta',
  'Remoto: pide estado del equipo, cabezales y tinta, pero no voltajes, limpieza ni protección');

update public.reportes set estado_equipo = 'operativo', estado_cabezales = 'regular', tinta = 'Original'
where id = pg_temp.v('r');
update public.reportes set causa_id = (select c.id from public.causas c where c.empresa_id = (select empresa_id from public.reportes r where r.id = pg_temp.v('r')) and c.nombre = 'Otra') where id = pg_temp.v('r');  -- S6-T08
select lives_ok($$ select public.cerrar_reporte(pg_temp.v('r'), 'resuelto') $$, 'Remoto: cierra sin fotos ni firmas');
select pg_temp.vuelve_a_postgres();
select is((select estado from public.casos c join public.reportes r on r.caso_id = c.id where r.id = pg_temp.v('r')),
  'atendido', 'El caso remoto pasa a Atendido');

-- El Gerente puede marcar otra modalidad como remota desde el catálogo
select pg_temp.como('gerente@rptech.test');
select lives_ok($$ update public.modalidades set remota = true
                   where empresa_id = (select empresa_id from d) and nombre = 'En nuestro local' $$,
  'El Gerente cambia si una modalidad es remota');
select pg_temp.vuelve_a_postgres();
select is((select remota from public.modalidades where empresa_id = (select empresa_id from d) and nombre = 'En nuestro local'), true,
  'El cambio queda guardado');

select * from finish();
rollback;
