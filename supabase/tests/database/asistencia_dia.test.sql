-- =========================================================
-- SIMON-S2-T03: regla de asistencia (asistencia_dia).
-- Un caso límite de la sección "Reglas de asistencia" (y del ajuste del
-- 4 de diciembre) por prueba. Semana fija del lunes 4 al sábado 9 de
-- marzo de 2030, para no depender de la fecha en que se corre.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(36);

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

create temp table d on commit drop as
select (select id from public.empresas where nombre = 'RP Tech Demo') as rp;
grant select on d to authenticated;

-- Personas de prueba (una por caso).
insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, desde, estado)
select (select rp from d), 'Prueba ' || c, c, c,
       case when c = 'Z13' then date '2030-03-06' end,
       case when c = 'Z14' then 'por_revisar' else 'activa' end
from unnest(array['Z01','Z02','Z03','Z04','Z05','Z06','Z07','Z08','Z09','Z10','Z11','Z12','Z13','Z14','Z15','Z16','Z17','Z18']) as c;

create temp table p on commit drop as
select codigo_huellero as c, id from public.asistencia_personas
where empresa_id = (select rp from d) and codigo_huellero like 'Z%';
grant select on p to authenticated;

-- Marcaciones del lunes 4 de marzo de 2030 (y otras fechas donde se indica).
insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen)
select (select rp from d), p.id, x.fecha::date, x.hora::time, 'manual'
from (values
  ('Z01', '2030-03-04', '08:50:59'),
  ('Z02', '2030-03-04', '08:51:00'),
  ('Z03', '2030-03-04', '10:08:00'),
  ('Z04', '2030-03-04', '08:40:00'),
  ('Z04', '2030-03-04', '08:41:00'),
  ('Z04', '2030-03-04', '13:05:00'),
  ('Z05', '2030-03-04', '13:02:00'),
  ('Z07', '2030-03-04', '08:47:00'),
  ('Z08', '2030-03-04', '09:30:00'),
  ('Z11', '2030-03-04', '09:00:59'),
  ('Z12', '2030-03-04', '09:01:00'),
  ('Z15', '2030-03-04', '09:45:59'),
  ('Z16', '2030-03-04', '09:46:00'),
  ('Z14', '2030-03-04', '08:30:00'),
  ('Z13', '2030-03-06', '08:30:00')
) as x(c, fecha, hora)
join p on p.c = x.c;

-- Novedades.
insert into public.asistencia_novedades (empresa_id, persona_id, tipo, desde, hasta, hora_llegada, hora_limite)
select (select rp from d), p.id, x.tipo, x.desde::date, x.hasta::date, x.llegada::time, x.limite::time
from (values
  ('Z06', 'falta',              '2030-03-04', '2030-03-04', null,       null),
  ('Z07', 'falta',              '2030-03-04', '2030-03-04', null,       null),
  ('Z08', 'vacaciones',         '2030-03-04', '2030-03-08', null,       null),
  ('Z09', 'ingreso_en_cliente', '2030-03-04', '2030-03-04', '09:20:00', '09:30:00'),
  ('Z10', 'ingreso_en_cliente', '2030-03-04', '2030-03-04', '09:40:00', null),
  ('Z17', 'permiso',            '2030-03-04', '2030-03-04', null,       null)
) as x(c, tipo, desde, hasta, llegada, limite)
join p on p.c = x.c;

-- Feriado de toda la empresa el sábado 9.
insert into public.asistencia_novedades (empresa_id, tipo, desde, hasta)
values ((select rp from d), 'feriado', '2030-03-09', '2030-03-09');

-- Horario propio de Z18: entra 09:00 con 10 minutos de tolerancia.
update public.asistencia_personas set hora_entrada = '09:00', tolerancia_minutos = 10
where id = (select id from p where c = 'Z18');
insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen)
select (select rp from d), id, '2030-03-04', '09:10:30', 'manual' from p where c = 'Z18';

-- Resultado de la semana visto "después" (domingo 10 de marzo, 10:00 de Lima).
create temp table r on commit drop as
select p.c, a.*
from public.asistencia_calcular((select rp from d), '2030-03-04', '2030-03-10', '2030-03-10 10:00:00-05') a
join p on p.id = a.persona_id;

create or replace function pg_temp.dia(p_c text, p_fecha date default '2030-03-04') returns text
language sql as $$
  select estado || ' ' || coalesce(to_char(hora_ingreso, 'HH24:MI:SS'), '-') || ' ' || coalesce(minutos::text, '-')
         || ' ' || case when en_cliente then 'cliente' else 'local' end || ' ' || coalesce(tramo, '-')
         || ' ' || coalesce(motivo, '-')
  from r where c = p_c and fecha = p_fecha
$$;

-- 1-5. Hora de ingreso, tolerancia y minutos (desde la hora de entrada 08:45).
select is(pg_temp.dia('Z01'), 'a_tiempo 08:50:59 - local a_tiempo -', 'Ingreso 08:50:59: a tiempo');
select is(pg_temp.dia('Z02'), 'tardanza 08:51:00 6 local leve -', 'Ingreso 08:51:00: tardanza +6');
select is(pg_temp.dia('Z03'), 'tardanza 10:08:00 83 local fuera_de_hora -', 'Ingreso 10:08: tardanza +83');
select is(pg_temp.dia('Z04'), 'a_tiempo 08:40:00 - local a_tiempo -', 'Marcaciones 08:40 y 08:41: ingreso 08:40, a tiempo');
select is(pg_temp.dia('Z05'), 'sin_registro - - local - -', 'Ninguna marcación hasta las 12:00 y una a las 13:02: sin registro');

-- 6-9. Tramos del ajuste del 4 de diciembre.
select is(pg_temp.dia('Z11'), 'tardanza 09:00:59 15 local leve -', 'Ingreso 09:00:59: tardanza +15, leve');
select is(pg_temp.dia('Z12'), 'tardanza 09:01:00 16 local grave -', 'Ingreso 09:01:00: tardanza +16, grave');
select is(pg_temp.dia('Z15'), 'tardanza 09:45:59 60 local muy_grave -', 'Ingreso 09:45:59: tardanza +60, muy grave');
select is(pg_temp.dia('Z16'), 'tardanza 09:46:00 61 local fuera_de_hora -', 'Ingreso 09:46:00: tardanza +61, fuera de hora');

-- 10-13. Novedades y precedencia.
select is(pg_temp.dia('Z06'), 'falta - - local - -', 'Falta registrada, sin marcación: falta');
select is(pg_temp.dia('Z07'), 'a_tiempo 08:47:00 - local a_tiempo -', 'Falta registrada y marcación 08:47: a tiempo');
select is(pg_temp.dia('Z08'), 'no_aplica - - local - Vacaciones', 'Vacaciones y marcación 09:30: no aplica (Vacaciones)');
select is(pg_temp.dia('Z17'), 'no_aplica - - local - Permiso', 'Permiso: no aplica (Permiso)');

-- 14-15. Ingreso en cliente.
select is(pg_temp.dia('Z09'), 'a_tiempo 09:20:00 - cliente a_tiempo -', 'Ingreso en cliente 09:20, límite 09:30: a tiempo, en cliente');
select is(pg_temp.dia('Z10'), 'tardanza 09:40:00 10 cliente leve -', 'Ingreso en cliente 09:40, límite 09:30 (por defecto): tardanza +10, leve, en cliente');

-- 16-17. Horario individual.
select is(pg_temp.dia('Z18'), 'a_tiempo 09:10:30 - local a_tiempo -', 'Horario propio 09:00 con 10 de tolerancia: 09:10:30 es a tiempo');
select is((select estado from r where c = 'Z18' and fecha = '2030-03-05'), 'sin_registro',
  'Con horario propio, el día sin marcación sigue siendo sin registro');

-- 18. Día pasado sin marcación ni novedad.
select is(pg_temp.dia('Z01', '2030-03-05'), 'sin_registro - - local - -', 'Día pasado sin marcación ni novedad: sin registro');

-- 19. Domingo no aparece.
select is((select count(*)::int from r where fecha = '2030-03-10'), 0, 'El domingo no aparece');

-- 20. Seis días laborables por persona activa (lunes a sábado).
select is((select count(*)::int from r where c = 'Z01'), 6, 'Una fila por día de lunes a sábado');

-- 21-22. Persona que ingresó el miércoles.
select is((select string_agg(estado || ':' || coalesce(motivo, '-'), ',' order by fecha) from r
           where c = 'Z13' and fecha <= '2030-03-06'),
  'no_aplica:Antes de su ingreso,no_aplica:Antes de su ingreso,a_tiempo:-',
  'Ingresó el miércoles: lunes y martes no aplica');
select is(pg_temp.dia('Z13', '2030-03-07'), 'sin_registro - - local - -', 'Desde su ingreso cuenta como cualquiera');

-- 23. Persona por revisar con marcaciones.
select is((select count(*)::int from r where c = 'Z14'), 0, 'Persona por revisar: no aparece hasta que se confirma');

-- 24. Feriado de toda la empresa.
select is((select count(*)::int from r where fecha = '2030-03-09' and (estado <> 'no_aplica' or motivo <> 'Feriado')), 0,
  'Feriado de la empresa: todos no aplica (Feriado)');

-- 25-27. "Hoy" (lunes 4 a las 08:40): quien no marcó está pendiente.
create temp table hoy0840 on commit drop as
select p.c, a.* from public.asistencia_calcular((select rp from d), '2030-03-04', '2030-03-04', '2030-03-04 08:40:00-05') a
join p on p.id = a.persona_id;
select is((select estado from hoy0840 where c = 'Z05'), 'pendiente', 'Hoy a las 08:40, sin marcación ni novedad: pendiente');
select is((select minutos from hoy0840 where c = 'Z05'), null, 'Pendiente no tiene minutos');
select is((select estado from public.asistencia_calcular((select rp from d), '2030-03-04', '2030-03-04', '2030-03-04 08:51:00-05') a
           where a.persona_id = (select id from p where c = 'Z05')), 'sin_registro',
  'Hoy desde las 08:51, sin marcación: sin registro');

-- 28. Un día futuro queda pendiente.
select is((select estado from public.asistencia_calcular((select rp from d), '2030-03-05', '2030-03-05', '2030-03-04 18:00:00-05') a
           where a.persona_id = (select id from p where c = 'Z01')), 'pendiente', 'Un día que aún no llega: pendiente');

-- 29-32. Permisos de asistencia_dia.
select pg_temp.como('coordinador@rptech.test');
select ok((select count(*) from public.asistencia_dia('2030-03-04', '2030-03-04')) >= 17, 'El coordinador consulta la asistencia de su empresa');
select pg_temp.como('gerente@rptech.test');
select is((select estado from public.asistencia_dia('2030-03-04', '2030-03-04') a where a.persona_id = (select id from p where c = 'Z02')),
  'tardanza', 'El gerente consulta la asistencia');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select * from public.asistencia_dia('2030-03-04', '2030-03-04') $$, '42501', null,
  'El técnico no consulta la asistencia');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.asistencia_dia('2030-03-04', '2030-03-04') a
           where a.persona_id in (select id from p)), 0, 'Otra empresa no ve la asistencia de RP Tech');

-- 33-34. Rango de fechas.
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select * from public.asistencia_dia('2030-03-09', '2030-03-04') $$, '22023', null,
  'La fecha final no puede ser anterior a la inicial');
select throws_ok($$ select * from public.asistencia_dia('2028-01-01', '2030-03-04') $$, '22023', null,
  'El rango no pasa de un año');

-- 35. La función interna no se llama desde el cliente.
select throws_ok($$ select * from public.asistencia_calcular((select rp from d), '2030-03-04', '2030-03-04') $$, '42501', null,
  'asistencia_calcular no se expone a los usuarios');

-- 36. Sin fechas usa hoy.
select ok((select coalesce(bool_and(fecha = (now() at time zone 'America/Lima')::date), true) from public.asistencia_dia()),
  'Sin fechas, devuelve el día de hoy en Lima');

select * from finish();
rollback;
