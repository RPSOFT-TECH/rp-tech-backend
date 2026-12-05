-- =========================================================
-- SIMON-S2-T05: vistas de puntualidad (hoy, semana y mes).
-- Empresa propia con datos conocidos en marzo de 2026 (un mes ya
-- cerrado, para que todas las semanas estén completas).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(32);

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

insert into public.empresas (nombre) values ('Empresa Puntualidad SIMON');
create temp table e on commit drop as select id from public.empresas where nombre = 'Empresa Puntualidad SIMON';
grant select on e to authenticated;
select public.simon_preparar_empresa((select id from e));

create or replace function pg_temp.usuario(p_email text, p_rol text) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', p_email,
          extensions.crypt('x', extensions.gen_salt('bf')), now(),
          jsonb_build_object('provider', 'email', 'empresa_id', (select id from e)),
          jsonb_build_object('nombre_completo', 'Usuario Prueba'), now(), now(), '', '', '', '');
  insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
  values ((select id from e), v_id, (select id from public.roles where codigo = p_rol), date '2026-01-01');
  return v_id;
end;
$$;

select pg_temp.usuario('coord-punt@simon.test', 'coordinador');
select pg_temp.usuario('tec-punt@simon.test', 'tecnico');
update public.simon_pantallas set usuario_id = pg_temp.usuario('tv-punt@simon.test', 'pantalla')
where empresa_id = (select id from e) and codigo = 'TV-SALA-01';

-- Personal.
insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, equipo_tecnico, estado)
values ((select id from e), 'Ana Uno',    'Ana',   'P1', true,  'activa'),
       ((select id from e), 'Beto Dos',   'Beto',  'P2', false, 'activa'),
       ((select id from e), 'Carla Tres', 'Carla', 'P3', true,  'activa'),
       ((select id from e), 'Eva Cuatro', 'Eva',   'P4', false, 'activa'),
       ((select id from e), 'Dario Cinco', 'Dario', 'P5', false, 'por_revisar');
create temp table p on commit drop as
select codigo_huellero as c, id from public.asistencia_personas where empresa_id = (select id from e);
grant select on p to authenticated;

-- Marcaciones de marzo de 2026.
--   Ana: semana del 2: 3 a tiempo y 3 tardanzas (50 %); semana del 23: 5 de 6 (83 %).
--   Beto: solo la semana del 9 (una sola semana con datos).
--   Carla: ninguna (sin dato).
--   Eva: semana del 23: 4 a tiempo, 1 tardanza y 1 sin registro (4/5).
--   Dario: por revisar, con marcaciones (no aparece).
insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen)
select (select id from e), p.id, x.fecha::date, x.hora::time, 'manual'
from (values
  ('P1', '2026-03-02', '08:40'), ('P1', '2026-03-03', '08:40'), ('P1', '2026-03-04', '08:40'),
  ('P1', '2026-03-05', '08:51'), ('P1', '2026-03-06', '09:00'), ('P1', '2026-03-07', '09:10'),
  ('P1', '2026-03-23', '08:40'), ('P1', '2026-03-24', '08:40'), ('P1', '2026-03-25', '08:40'),
  ('P1', '2026-03-26', '08:40'), ('P1', '2026-03-27', '08:40'), ('P1', '2026-03-28', '09:20'),
  ('P2', '2026-03-09', '08:30'), ('P2', '2026-03-10', '08:30'), ('P2', '2026-03-11', '08:30'),
  ('P4', '2026-03-23', '08:30'), ('P4', '2026-03-24', '08:30'), ('P4', '2026-03-25', '08:30'),
  ('P4', '2026-03-26', '08:30'), ('P4', '2026-03-27', '08:55'),
  ('P5', '2026-03-04', '08:10')
) as x(c, fecha, hora)
join p on p.c = x.c;

-- Feriado de la empresa el sábado 14 y vacaciones de Beto el lunes 16.
insert into public.asistencia_novedades (empresa_id, persona_id, tipo, desde, hasta)
values ((select id from e), null, 'feriado', '2026-03-14', '2026-03-14'),
       ((select id from e), (select id from p where c = 'P2'), 'vacaciones', '2026-03-16', '2026-03-16');

-- ---------------------------------------------------------
-- Semanas y meses
-- ---------------------------------------------------------
-- 1-3. A qué mes pertenece cada semana.
select is((select string_agg(to_char(lunes, 'DD') || '-' || to_char(sabado, 'DD'), ', ' order by lunes)
           from public.simon_semanas_del_mes(2026, 11)),
  '02-07, 09-14, 16-21, 23-28', 'Noviembre de 2026: semanas 2–7, 9–14, 16–21 y 23–28');
select is((select min(lunes) from public.simon_semanas_del_mes(2026, 12)), date '2026-11-30',
  'La semana del 30 de noviembre al 5 de diciembre es de diciembre (contiene su jueves)');
select is((select string_agg(to_char(lunes, 'DD'), ',' order by lunes) from public.simon_semanas_del_mes(2026, 3)),
  '02,09,16,23', 'Marzo de 2026: la semana del 30 es de abril');

-- ---------------------------------------------------------
-- Puntualidad de hoy (miércoles 4 de marzo)
-- ---------------------------------------------------------
select pg_temp.como('tv-punt@simon.test');
create temp table dia on commit drop as select public.simon_vista_puntualidad_dia('TV-SALA-01', '2026-03-04') as r;
select pg_temp.vuelve_a_postgres();

-- 4-11.
select is((select r -> 'resumen' from dia),
  '{"a_tiempo": 1, "tardanzas": 0, "sin_registro": 3, "faltas": 0, "no_aplica": 0, "pendientes": 0, "personal": 4}'::jsonb,
  'Resumen del día; la persona por revisar no cuenta');
select is((select string_agg(x ->> 'nombre', ', ' order by (x ->> 'orden')::int) from dia, jsonb_array_elements(r -> 'personas') x),
  'Ana Uno, Beto Dos, Carla Tres, Eva Cuatro', 'Primero quien tiene ingreso; luego sin registro por nombre');
select is((select (r -> 'personas' -> 0) - 'persona_id' from dia),
  '{"orden": 1, "nombre": "Ana Uno", "equipo_tecnico": true, "estado": "a_tiempo", "hora": "08:40", "minutos": null, "en_cliente": false, "motivo": null}'::jsonb,
  'Fila de una persona con los campos del contrato');
select is((select (r ->> 'tolerancia_hasta') || ' ' || (r ->> 'limite_pasado') from dia), '08:50 true',
  'Hora de tolerancia y límite pasado en un día anterior');
select is((select (r -> 'semana' ->> 'promedio')::int from dia), 100,
  'Promedio de la semana en curso hasta el día mostrado (3 de 3)');
select is((select string_agg(coalesce(x ->> 'porcentaje', '—'), ',' order by x ->> 'fecha') from dia, jsonb_array_elements(r -> 'semana' -> 'dias') x),
  '100,100,100,—,—,—', 'Los días que aún no llegan quedan sin porcentaje');
select is((select r -> 'equipos' from dia),
  '[{"equipo": "tecnico", "a_tiempo": 3, "ingresos": 3, "porcentaje": 100}, {"equipo": "resto", "a_tiempo": 0, "ingresos": 0, "porcentaje": null}]'::jsonb,
  'Equipo técnico frente al resto; sin ingresos no hay dato');
select is((select r ->> 'meta' from dia), 'Meta de mañana: 0 tardanzas', 'Texto de la meta');

-- 12. Domingo: nadie.
select pg_temp.como('tv-punt@simon.test');
select is((select jsonb_array_length(public.simon_vista_puntualidad_dia('TV-SALA-01', '2026-03-08') -> 'personas')), 0,
  'El domingo no aparece nadie');

-- ---------------------------------------------------------
-- Puntualidad de la semana
-- ---------------------------------------------------------
create temp table sem on commit drop as
select public.simon_vista_puntualidad_semana('TV-SALA-01', '2026-03-25') as r23,
       public.simon_vista_puntualidad_semana('TV-SALA-01', '2026-03-09') as r9;
select pg_temp.vuelve_a_postgres();

-- 13-20.
select is((select (r23 ->> 'desde') || ' ' || (r23 ->> 'hasta') from sem), '2026-03-23 2026-03-28',
  'Cualquier día lleva al lunes de su semana; de lunes a sábado');
select is((select string_agg(x ->> 'nombre', ', ' order by ord) from sem, jsonb_array_elements(r23 -> 'personas') with ordinality as t(x, ord)),
  'Ana Uno, Carla Tres, Beto Dos, Eva Cuatro', 'Equipo técnico primero y luego el resto, por nombre');
select is((select (x ->> 'a_tiempo') || '/' || (x ->> 'ingresos') from sem, jsonb_array_elements(r23 -> 'personas') x where x ->> 'nombre' = 'Eva Cuatro'),
  '4/5', 'Semana con 4 a tiempo, 1 tardanza y 1 sin registro: 4/5');
select is((select (x ->> 'ingresos')::int from sem, jsonb_array_elements(r23 -> 'personas') x where x ->> 'nombre' = 'Carla Tres'),
  0, 'Semana sin ningún ingreso: 0 ingresos (la pantalla muestra —)');
select is((select x -> 'celdas' -> 5 from sem, jsonb_array_elements(r23 -> 'personas') x where x ->> 'nombre' = 'Ana Uno'),
  '{"fecha": "2026-03-28", "estado": "tardanza", "minutos": 35}'::jsonb, 'Celda de tardanza con sus minutos');
select is((select x -> 'celdas' -> 5 from sem, jsonb_array_elements(r23 -> 'personas') x where x ->> 'nombre' = 'Eva Cuatro'),
  '{"fecha": "2026-03-28", "estado": "sin_registro"}'::jsonb, 'Celda sin registro, sin minutos ni motivo');
select is((select string_agg(x ->> 'feriado', ',' order by x ->> 'fecha') from sem, jsonb_array_elements(r9 -> 'dias') x),
  'false,false,false,false,false,true', 'El feriado de la empresa marca su columna');
select is((select x -> 'celdas' -> 5 from sem, jsonb_array_elements(r9 -> 'personas') x where x ->> 'nombre' = 'Beto Dos'),
  '{"fecha": "2026-03-14", "estado": "no_aplica", "motivo": "Feriado"}'::jsonb, 'Celda no aplica con su motivo');

-- 21. Sin lunes, la última semana completa.
select pg_temp.como('tv-punt@simon.test');
select is((public.simon_vista_puntualidad_semana('TV-SALA-01') ->> 'desde')::date,
  public.simon_lunes((now() at time zone 'America/Lima')::date - 6), 'Sin fecha: la última semana completa');

-- ---------------------------------------------------------
-- Puntualidad del mes
-- ---------------------------------------------------------
create temp table mes on commit drop as select public.simon_vista_puntualidad_mes(2026, 3) as r;
select pg_temp.vuelve_a_postgres();

-- 22-28.
select is((select (r ->> 'periodo') || ' ' || coalesce(r ->> 'al', '-') || ' ' || jsonb_array_length(r -> 'semanas') from mes),
  'cerrado - 4', 'Marzo de 2026 cerrado, con sus cuatro semanas');
select is((select x -> 'porcentajes' from mes, jsonb_array_elements(r -> 'personas') x where x ->> 'nombre' = 'Ana Uno'),
  '[50, null, null, 83]'::jsonb, 'Porcentaje por semana; sin ingresos, null');
select is((select x -> 'evolucion' from mes, jsonb_array_elements(r -> 'personas') x where x ->> 'nombre' = 'Ana Uno'),
  '{"tipo": "mejoro", "pp": 33}'::jsonb, 'Primera semana 3 de 6 (50 %) y última 5 de 6 (83 %): mejoró, +33 pp');
select is((select x -> 'evolucion' from mes, jsonb_array_elements(r -> 'personas') x where x ->> 'nombre' = 'Beto Dos'),
  '{"tipo": "sin_datos", "pp": null}'::jsonb, 'Mes con una sola semana con datos: sin datos');
select is((select x -> 'porcentajes' from mes, jsonb_array_elements(r -> 'personas') x where x ->> 'nombre' = 'Carla Tres'),
  '[null, null, null, null]'::jsonb, 'Sin ingresos en el mes: sin dato en cada semana');
select ok(not exists (select 1 from mes, jsonb_array_elements(r -> 'personas') x where x ->> 'nombre' = 'Dario Cinco'),
  'Una persona por revisar no aparece en las vistas');
select is((select string_agg(x ->> 'nombre', ', ' order by ord) from mes, jsonb_array_elements(r -> 'personas') with ordinality as t(x, ord)),
  'Ana Uno, Carla Tres, Beto Dos, Eva Cuatro', 'Mismo orden que la vista semanal');

-- 29. Se mantuvo.
update public.asistencia_marcaciones set hora = '08:40'
where persona_id = (select id from p where c = 'P1') and fecha in ('2026-03-05', '2026-03-06');
select pg_temp.como('tv-punt@simon.test');
select is((select x -> 'evolucion' from jsonb_array_elements(public.simon_vista_puntualidad_mes(2026, 3) -> 'personas') x
           where x ->> 'nombre' = 'Ana Uno'),
  '{"tipo": "se_mantuvo", "pp": 0}'::jsonb, 'Misma puntualidad la primera y la última semana: se mantuvo');

-- 30-32. Permisos.
select pg_temp.como('tec-punt@simon.test');
select throws_ok($$ select public.simon_vista_puntualidad_dia('TV-SALA-01', '2026-03-04') $$, '42501', null,
  'El técnico no lee la puntualidad del día');
select throws_ok($$ select public.simon_vista_puntualidad_mes(2026, 3) $$, '42501', null,
  'El técnico no lee la puntualidad del mes');
select pg_temp.como('coordinador@rptech.test');
select ok(not exists (select 1 from jsonb_array_elements(public.simon_vista_puntualidad_mes(2026, 3) -> 'personas') x
                      where x ->> 'persona_id' in (select id::text from p)),
  'Otra empresa no ve este personal');

select * from finish();
rollback;
