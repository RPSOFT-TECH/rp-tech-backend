-- =========================================================
-- SIMON-S2-T04: vista "Servicios de hoy" (simon_vista_programacion).
-- Empresa propia con datos conocidos, el lunes 4 de marzo de 2030, para
-- que los indicadores y el orden no dependan de los datos de ejemplo.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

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

-- Empresa de prueba con su configuración de SIMON.
insert into public.empresas (nombre) values ('Empresa Programación SIMON');
create temp table e on commit drop as
select id from public.empresas where nombre = 'Empresa Programación SIMON';
grant select on e to authenticated;
select public.simon_preparar_empresa((select id from e));

-- Usuarios: coordinador, técnico y la TV.
create or replace function pg_temp.usuario(p_email text, p_nombre text, p_rol text) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', p_email,
          extensions.crypt('x', extensions.gen_salt('bf')), now(),
          jsonb_build_object('provider', 'email', 'empresa_id', (select id from e)),
          jsonb_build_object('nombre_completo', p_nombre), now(), now(), '', '', '', '');
  insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
  values ((select id from e), v_id, (select id from public.roles where codigo = p_rol),
          (now() at time zone 'America/Lima')::date - 1);
  return v_id;
end;
$$;

create temp table u on commit drop as
select pg_temp.usuario('coord-prog@simon.test', 'Coordinadora Prueba', 'coordinador') as coord,
       pg_temp.usuario('tec-prog@simon.test', 'Rodrigo Salas Prueba', 'tecnico') as tecnico,
       pg_temp.usuario('tv-prog@simon.test', 'Televisor Prueba', 'pantalla') as tv;
update public.simon_pantallas set usuario_id = (select tv from u)
where empresa_id = (select id from e) and codigo = 'TV-SALA-01';

-- Personas del módulo (técnicos de los servicios manuales).
insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto, perfil_id, equipo_tecnico)
values ((select id from e), 'Rodrigo Salas', 'Rodri', (select tecnico from u), true),
       ((select id from e), 'Valeria Prueba', 'Vale', null, true);

-- Clientes (nombres en orden alfabético para desempatar).
insert into public.clientes (empresa_id, razon_social)
select (select id from e), x from unnest(array[
  'C1 SIN TECNICO S.A.C.', 'C2 PROGRAMADO S.A.C.', 'C3 ATENDIENDO S.A.C.', 'C4 TERMINADO HOY S.A.C.',
  'C5 TERMINADO ANTES S.A.C.', 'C6 EN ESPERA S.A.C.', 'C7 CERRADO S.A.C.', 'C8 ANULADO S.A.C.',
  'C9 MANANA S.A.C.']) as x;
insert into public.equipos (cliente_id, linea_id, modelo, numero_serie)
select c.id, (select id from public.lineas_maquina where empresa_id = (select id from e) and nombre = 'DTF'),
       'DTF 60', 'PROG-' || left(c.razon_social, 2)
from public.clientes c where c.empresa_id = (select id from e);

-- Casos y visitas de RP-TECH. Se cargan sin disparadores (como un
-- volcado) para fijar estados y fechas sin recorrer el flujo completo.
set local session_replication_role = replica;
create temp table k on commit drop as
select x.cod, gen_random_uuid() as id, x.estado, x.visita::date as visita, x.hora::time as hora,
       x.creado::timestamptz as creado, x.modalidad, x.motivo
from (values
  ('C1', 'por_programar', null,         null,    '2030-03-01 10:00-05', 'En el local del cliente', null),
  ('C2', 'programado',    '2030-03-04', '10:00', '2030-03-01 10:00-05', 'En nuestro local',        null),
  ('C3', 'en_atencion',   '2030-03-04', '08:00', '2030-03-01 10:00-05', 'En el local del cliente', null),
  ('C4', 'atendido',      '2030-03-04', '09:00', '2030-03-01 10:00-05', 'Remoto',                  null),
  ('C5', 'atendido',      '2030-03-01', '09:00', '2030-02-27 10:00-05', 'En el local del cliente', null),
  ('C6', 'en_espera',     '2030-03-02', '15:00', '2030-02-27 10:00-05', 'En el local del cliente', 'Pieza o repuesto'),
  ('C7', 'cerrado',       '2030-03-04', '08:30', '2030-03-01 10:00-05', 'En el local del cliente', null),
  ('C8', 'anulado',       '2030-03-04', '08:30', '2030-03-01 10:00-05', 'En el local del cliente', null),
  ('C9', 'programado',    '2030-03-05', '08:00', '2030-03-01 10:00-05', 'En el local del cliente', null)
) as x(cod, estado, visita, hora, creado, modalidad, motivo);

insert into public.casos (id, empresa_id, numero, cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                          tipo_servicio_id, modalidad_id, modo_servicio_id, estado, motivo_espera_id,
                          motivo_anulacion, creado_en, actualizado_en)
select k.id, (select id from e), 'PRG-' || k.cod, cl.id, gen_random_uuid(), gen_random_uuid(), '999999999', eq.id, 'Prueba',
       (select id from public.tipos_servicio where empresa_id = (select id from e) and nombre = 'Mantenimiento general'),
       (select id from public.modalidades where empresa_id = (select id from e) and nombre = k.modalidad),
       gen_random_uuid(), k.estado,
       (select id from public.motivos_espera where empresa_id = (select id from e) and nombre = k.motivo),
       case when k.estado = 'anulado' then 'Prueba' end, k.creado, k.creado
from k
join public.clientes cl on cl.empresa_id = (select id from e) and left(cl.razon_social, 2) = k.cod
join public.equipos eq on eq.cliente_id = cl.id;

insert into public.reportes (empresa_id, caso_id, numero_visita, tecnico_id, acompanante_id, fecha_programada, hora_programada)
select (select id from e), k.id, 1, (select tecnico from u), null, k.visita, k.hora
from k where k.visita is not null;
set local session_replication_role = origin;

-- Servicios manuales.
insert into public.simon_servicios_manuales (empresa_id, fecha, hora, cliente_texto, tipo_servicio_id, linea_id,
                                             modalidad_id, tecnico_id, prioridad, estado, posventa_pendiente)
select (select id from e), x.fecha::date, x.hora::time, x.cliente,
       (select id from public.tipos_servicio where empresa_id = (select id from e) and nombre = 'Perfilación de color'),
       case when x.linea then (select id from public.lineas_maquina where empresa_id = (select id from e) and nombre = 'DTF') end,
       (select id from public.modalidades where empresa_id = (select id from e) and nombre = 'En nuestro local'),
       (select id from public.asistencia_personas where empresa_id = (select id from e) and nombre_corto = x.tecnico),
       x.prioridad, x.estado, x.posventa
from (values
  ('2030-03-04', '11:00', 'M1 Urgente',      true,  'Vale', 'urgente', 'programado', false),
  ('2030-03-02', '16:00', 'M2 Sin tecnico',  false, null,   'normal',  'programado', false),
  ('2030-03-04', '07:00', 'M3 Terminado',    true,  'Vale', 'normal',  'terminado',  true),
  ('2030-03-03', '10:00', 'M4 Ayer',         true,  'Vale', 'normal',  'programado', false)
) as x(fecha, hora, cliente, linea, tecnico, prioridad, estado, posventa);

-- Resultado que ve la TV el lunes 4.
select pg_temp.como('tv-prog@simon.test');
create temp table j on commit drop as
select public.simon_vista_programacion('TV-SALA-01', '2030-03-04') as r;
select pg_temp.vuelve_a_postgres();

-- v1.3: la lista trae al final los próximos (otros días); "s" son los de hoy.
create temp table todo on commit drop as
select (x ->> 'n')::int as n, x from j, jsonb_array_elements(j.r -> 'servicios') as x;
create temp table s on commit drop as
select * from todo where (x ->> 'fecha')::date <= '2030-03-04';

-- 1-5. Indicadores.
select is((select (r -> 'indicadores' ->> 'servicios_hoy')::int from j), 7,
  'Servicios hoy: visitas del día (5) más los sin técnico (2)');
select is((select (r -> 'indicadores' ->> 'urgentes')::int from j), 1, 'Urgentes: prioridad urgente sin terminar');
select is((select (r -> 'indicadores' ->> 'atendiendo')::int from j), 1, 'Atendiendo ahora');
select is((select (r -> 'indicadores' ->> 'sin_tecnico')::int from j), 2, 'Sin técnico: un caso por programar y un manual sin técnico');
select is((select (r -> 'indicadores' ->> 'por_llamar')::int from j), 3,
  'Por llamar: dos atendidos de RP-TECH (de cualquier fecha) y un manual con posventa pendiente');

-- 6. Orden: urgentes, con hora por hora, sin hora por fecha, terminados al final.
select is((select string_agg(coalesce(x ->> 'numero_orden', x ->> 'cliente'), ', ' order by n) from s),
  'M1 Urgente, PRG-C3, PRG-C2, PRG-C1, PRG-C6, M2 Sin tecnico, M3 Terminado, PRG-C4',
  'El orden es el indicado (a igual fecha, por cliente)');

-- 7-9. Qué no entra.
select ok(not exists (select 1 from s where x ->> 'numero_orden' in ('PRG-C7', 'PRG-C8')), 'Cerrados y anulados no aparecen');
select ok(not exists (select 1 from s where x ->> 'numero_orden' = 'PRG-C5'),
  'Un caso atendido de otro día no aparece en la lista (pero cuenta en por llamar)');
select ok(not exists (select 1 from todo where x ->> 'numero_orden' = 'PRG-C9' and (x ->> 'n')::int <= 8)
          and not exists (select 1 from todo where x ->> 'cliente' = 'M4 Ayer'),
  'Visitas de otros días no entran en la lista de hoy (v1.3: las futuras van al final, como próximos)');

-- 10-12. Mapeo de estados.
select is((select (x ->> 'estado') || ' ' || coalesce(x ->> 'tecnico', 'null') || ' ' || coalesce(x ->> 'hora', 'null')
           from s where x ->> 'numero_orden' = 'PRG-C1'),
  'sin_tecnico null null', 'Un caso por programar aparece como sin técnico, sin hora');
select is((select string_agg(x ->> 'estado', ',' order by n) from s where x ->> 'origen' = 'rptech'),
  'atendiendo,programado,sin_tecnico,en_espera,terminado', 'Estados de RP-TECH mapeados');
select is((select (x ->> 'motivo_espera') || ' ' || coalesce(x ->> 'hora', 'null') from s where x ->> 'numero_orden' = 'PRG-C6'),
  'Pieza o repuesto null', 'En espera con su motivo y sin hora');

-- 13-17. Campos de cada fila.
select is((select x - 'n' from s where x ->> 'numero_orden' = 'PRG-C2'),
  jsonb_build_object('origen', 'rptech', 'numero_orden', 'PRG-C2', 'cliente', 'C2 PROGRAMADO S.A.C.',
                     'atencion', 'local', 'servicio', 'Mantenimiento', 'maquina', 'DTF', 'tecnico', 'Rodri',
                     'acompanante', null, 'fecha', '2030-03-04', 'hora', '10:00', 'prioridad', 'normal',
                     'estado', 'programado', 'motivo_espera', null,
                     -- v1.2: estos casos se cargan con una dirección que no existe.
                     'ubicacion', null)
  -- v1.4: nivel de prioridad, estado visible y alias del servicio.
  || jsonb_build_object('prioridad_nivel', 'media', 'estado_codigo', 'programado', 'estado_texto', 'Programado',
                        'servicio_alias', 'Mant.', 'servicio_nombre', 'Mantenimiento general'),
  'Fila de RP-TECH con los campos del contrato (nombre corto del servicio y del técnico)');
select is((select x ->> 'atencion' from s where x ->> 'numero_orden' = 'PRG-C4'), 'remoto', 'Atención remota');
select is((select x ->> 'atencion' from s where x ->> 'numero_orden' = 'PRG-C3'), 'visita', 'Atención en el local del cliente');
select is((select (x ->> 'servicio') || ' ' || coalesce(x ->> 'maquina', 'null') || ' ' || (x ->> 'tecnico') || ' ' || (x ->> 'prioridad')
           from s where x ->> 'cliente' = 'M1 Urgente'),
  'Perfilación DTF Vale urgente', 'Fila manual con su prioridad y el nombre corto de la persona');
select is((select string_agg((x ->> 'n'), ',' order by n) from s), '1,2,3,4,5,6,7,8', 'n es el correlativo');

-- 18-19. Fuente de los servicios.
update public.simon_configuracion set fuente_servicios = 'rptech' where empresa_id = (select id from e);
select pg_temp.como('tv-prog@simon.test');
select is((select count(*)::int from jsonb_array_elements(public.simon_vista_programacion('TV-SALA-01', '2030-03-04') -> 'servicios') x
           where x ->> 'origen' = 'manual'), 0, 'Fuente rptech: sin servicios manuales');
select pg_temp.vuelve_a_postgres();
update public.simon_configuracion set fuente_servicios = 'manual' where empresa_id = (select id from e);
select pg_temp.como('tv-prog@simon.test');
select is((select (public.simon_vista_programacion('TV-SALA-01', '2030-03-04') -> 'indicadores' ->> 'por_llamar')::int), 1,
  'Fuente manual: por llamar solo cuenta los manuales');
select pg_temp.vuelve_a_postgres();
update public.simon_configuracion set fuente_servicios = 'ambas' where empresa_id = (select id from e);

-- 20-24. Permisos.
select pg_temp.como('coord-prog@simon.test');
select is((select jsonb_array_length(public.simon_vista_programacion('TV-SALA-01', '2030-03-04') -> 'servicios')), 9,
  'El coordinador ve la vista previa (8 de hoy y 1 próximo)');
select throws_ok($$ select public.simon_vista_programacion('TV-NO-EXISTE', '2030-03-04') $$, 'P0002', null,
  'Una pantalla que no existe da error claro');
select pg_temp.como('tec-prog@simon.test');
select throws_ok($$ select public.simon_vista_programacion('TV-SALA-01', '2030-03-04') $$, '42501', null,
  'El técnico no lee la vista');
select pg_temp.como('coordinador@rptech.test');
select ok(not exists (select 1 from jsonb_array_elements(public.simon_vista_programacion('TV-SALA-01', '2030-03-04') -> 'servicios') x
                      where x ->> 'numero_orden' like 'PRG-%'), 'Otra empresa no ve estos servicios');
select pg_temp.como('tv-sala@simon.local');
select ok(not exists (select 1 from jsonb_array_elements(public.simon_vista_programacion('TV-SALA-01', '2030-03-04') -> 'servicios') x
                      where x ->> 'numero_orden' like 'PRG-%'), 'La TV de otra empresa no ve estos servicios');

select * from finish();
rollback;
