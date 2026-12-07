-- =========================================================
-- SIMON-S2-T06: importación de marcaciones del huellero.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(21);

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

create temp table d on commit drop as
select (select id from public.empresas where nombre = 'RP Tech Demo') as rp;
grant select on d to authenticated;

-- Una persona conocida (código I01) con una marcación manual que el archivo repite.
insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero)
values ((select rp from d), 'Irma Importada', 'Irma', 'I01');
insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen)
select (select rp from d), id, '2026-11-03', '08:34:12', 'manual' from public.asistencia_personas where codigo_huellero = 'I01';

create temp table archivo on commit drop as
select '[
  {"codigo": "I01", "nombre": "IMPORTADA/IRMA", "fecha": "2026-11-03", "hora": "08:34:12"},
  {"codigo": "I01", "nombre": "IMPORTADA/IRMA", "fecha": "2026-11-03", "hora": "13:02:00"},
  {"codigo": "I01", "nombre": "IMPORTADA/IRMA", "fecha": "2026-11-04", "hora": "08:41"},
  {"codigo": "I02", "nombre": "RAMOS QUISPE/LUIS", "fecha": "2026-11-03", "hora": "08:50:59"},
  {"codigo": "I02", "nombre": "RAMOS QUISPE/LUIS", "fecha": "2026-11-04", "hora": "08:20:00"},
  {"codigo": "I02", "nombre": "RAMOS QUISPE/LUIS", "fecha": "2026-11-04", "hora": "08:20:00"},
  {"codigo": "", "nombre": "SIN/CODIGO", "fecha": "2026-11-03", "hora": "08:00"},
  {"codigo": "I03", "nombre": "MAL/FECHA", "fecha": "03/11/2026", "hora": "08:00"},
  {"codigo": "I03", "nombre": "MAL/FECHA", "fecha": "2026-02-30", "hora": "08:00"},
  {"codigo": "I03", "nombre": "MAL/HORA", "fecha": "2026-11-03", "hora": "25:00"},
  {"codigo": "I03", "nombre": "FUTURA/FECHA", "fecha": "2099-01-01", "hora": "08:00"},
  "no es una fila"
]'::jsonb as filas;
grant select on archivo to authenticated;

-- ---------------------------------------------------------
-- Primera importación
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
create temp table r1 on commit drop as
select public.asistencia_importar_marcaciones('huellero-noviembre.csv', (select filas from archivo)) as r;
select pg_temp.vuelve_a_postgres();

-- 1-4. Resumen.
select is((select (r ->> 'filas')::int from r1), 12, 'Cuenta todas las filas del archivo');
select is((select (r ->> 'insertadas')::int || ' ' || (r ->> 'repetidas')::int from r1), '4 2',
  'Inserta 4 y cuenta 2 repetidas (una ya registrada a mano y una duplicada en el archivo)');
select is((select (r ->> 'personas_nuevas')::int from r1), 1, 'Una persona nueva (el código I02)');
select is((select string_agg((x ->> 'fila') || ':' || (x ->> 'motivo'), ' | ' order by (x ->> 'fila')::int)
           from r1, jsonb_array_elements(r -> 'errores') x),
  '7:Falta el código del huellero | 8:Fecha inválida (se espera AAAA-MM-DD) | 9:Fecha inválida (se espera AAAA-MM-DD) | 10:Hora inválida (se espera HH:MM o HH:MM:SS) | 11:La fecha es posterior a hoy | 12:La fila no tiene el formato esperado',
  'Cada fila con error se informa con su número y el motivo, sin detener el lote');

-- 5-7. El lote queda registrado.
select is((select archivo || ' ' || filas || ' ' || insertadas || ' ' || repetidas || ' ' || personas_nuevas
           from public.asistencia_importaciones where id = (select (r ->> 'importacion_id')::uuid from r1)),
  'huellero-noviembre.csv 12 4 2 1', 'El lote queda en asistencia_importaciones con su resumen');
select is((select count(*)::int from public.asistencia_marcaciones
           where importacion_id = (select (r ->> 'importacion_id')::uuid from r1) and origen = 'huellero'), 4,
  'Las marcaciones importadas tienen origen huellero y su lote');
select is((select hora::text from public.asistencia_marcaciones m join public.asistencia_personas p on p.id = m.persona_id
           where p.codigo_huellero = 'I01' and m.fecha = '2026-11-04'), '08:41:00', 'Acepta la hora sin segundos');

-- 8-10. Persona nueva, por revisar, con nombre sugerido.
select is((select nombre_mostrar || ' / ' || nombre_corto || ' / ' || nombre_huellero || ' / ' || estado
           from public.asistencia_personas where empresa_id = (select rp from d) and codigo_huellero = 'I02'),
  'Luis Ramos Quispe / Luis / RAMOS QUISPE/LUIS / por_revisar',
  'Código nuevo: persona por revisar con nombre sugerido sin "/"');
select is((select count(*)::int from public.asistencia_personas where empresa_id = (select rp from d) and codigo_huellero = 'I03'), 0,
  'Las filas con error no crean personas');
select is((select count(*)::int from public.asistencia_calcular((select rp from d), '2026-11-03', '2026-11-04') a
           join public.asistencia_personas p on p.id = a.persona_id where p.codigo_huellero = 'I02'), 0,
  'Una persona por revisar no aparece en las vistas');

-- ---------------------------------------------------------
-- Segunda importación del mismo archivo
-- ---------------------------------------------------------
create temp table antes on commit drop as select count(*) as n from public.asistencia_marcaciones;
select pg_temp.como('coordinador@rptech.test');
create temp table r2 on commit drop as
select public.asistencia_importar_marcaciones('huellero-noviembre.csv', (select filas from archivo)) as r;
select pg_temp.vuelve_a_postgres();

-- 11-13.
select is((select (r ->> 'insertadas')::int || ' ' || (r ->> 'repetidas')::int || ' ' || (r ->> 'personas_nuevas')::int from r2),
  '0 6 0', 'Importar dos veces el mismo archivo no agrega marcaciones ni personas');
select is((select count(*) from public.asistencia_marcaciones) - (select n from antes), 0::bigint,
  'El total de marcaciones no cambia');
select is((select count(*)::int from public.asistencia_importaciones where archivo = 'huellero-noviembre.csv'), 2,
  'Cada importación queda registrada como un lote');

-- 14-15. Confirmada, la persona aparece y su marcación cuenta.
update public.asistencia_personas set estado = 'activa' where empresa_id = (select rp from d) and codigo_huellero = 'I02';
select is((select a.estado from public.asistencia_calcular((select rp from d), '2026-11-03', '2026-11-03') a
           join public.asistencia_personas p on p.id = a.persona_id where p.codigo_huellero = 'I02'), 'a_tiempo',
  'Confirmada, su marcación importada de 08:50:59 cuenta a tiempo');
select is((select a.hora_ingreso::text from public.asistencia_calcular((select rp from d), '2026-11-04', '2026-11-04') a
           join public.asistencia_personas p on p.id = a.persona_id where p.codigo_huellero = 'I02'), '08:20:00',
  'Su ingreso del día siguiente sale del archivo');

-- 16. Una marcación importada no se edita.
select pg_temp.como('coordinador@rptech.test');
update public.asistencia_marcaciones set hora = '08:00' where importacion_id = (select (r ->> 'importacion_id')::uuid from r1);
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.asistencia_marcaciones
           where importacion_id = (select (r ->> 'importacion_id')::uuid from r1) and hora = '08:00'), 0,
  'El coordinador no edita una marcación importada');

-- 17-18. Entradas inválidas.
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.asistencia_importar_marcaciones('x.csv', '{"codigo": "1"}'::jsonb) $$, '22023', null,
  'Las filas deben ser una lista');
select throws_ok($$ select public.asistencia_importar_marcaciones('  ', '[]'::jsonb) $$, '22023', null,
  'Se pide el nombre del archivo');

-- 19-21. Permisos.
select pg_temp.como('gerente@rptech.test');
select is((public.asistencia_importar_marcaciones('vacio.csv', '[]'::jsonb) ->> 'filas')::int, 0, 'El gerente también importa');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.asistencia_importar_marcaciones('x.csv', '[]'::jsonb) $$, '42501', null,
  'El técnico no importa marcaciones');
select pg_temp.como('tv-sala@simon.local');
select throws_ok($$ select public.asistencia_importar_marcaciones('x.csv', '[]'::jsonb) $$, '42501', null,
  'La pantalla no importa marcaciones');

select * from finish();
rollback;
