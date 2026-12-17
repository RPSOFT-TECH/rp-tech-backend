-- =========================================================
-- SIMON v1.3: fuente por despliegue, próximos y pedidos de SIMON
-- (servicios sin fecha y con ciudad, metas, semanas de la TV, vista
-- previa y estados de actividades).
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

create temp table d on commit drop as
select e.id as rp,
       (select id from public.empresas where nombre = 'Otra Empresa Demo') as otra,
       (now() at time zone 'America/Lima')::date as hoy,
       (select id from public.ciudades c where c.empresa_id = e.id and c.nombre = 'Lima') as lima,
       (select c.id from public.ciudades c join public.empresas o on o.id = c.empresa_id
         where o.nombre = 'Otra Empresa Demo' and c.nombre = 'Lima') as lima_otra
from public.empresas e where e.nombre = 'RP Tech Demo';
grant select on d to authenticated;

-- La fuente de la empresa queda en "ambas" (como producción).
update public.simon_configuracion set fuente_servicios = 'ambas' where empresa_id = (select rp from d);

-- Servicios manuales de prueba (nombres ficticios).
select pg_temp.como('coordinador@rptech.test');
insert into public.simon_servicios_manuales (fecha, cliente_texto, estado, ciudad_id)
values ((select hoy from d), 'V13 Hoy con ciudad', 'programado', (select lima from d)),
       ((select hoy from d) + 5, 'V13 Futuro', 'programado', null),
       (null, 'V13 Por agendar', 'programado', null);
update public.simon_servicios_manuales set prioridad = 'urgente' where cliente_texto = 'V13 Futuro';
-- Con técnico: sin técnico van siempre a la lista de hoy (regla v1.2, sigue igual).
update public.simon_servicios_manuales
set tecnico_id = (select id from public.asistencia_personas where empresa_id = (select rp from d) order by nombre_corto limit 1)
where cliente_texto in ('V13 Futuro', 'V13 Por agendar');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 1-12. Fuente por despliegue y próximos
-- ---------------------------------------------------------
select pg_temp.como('tv-sala@simon.local');
create temp table sin on commit drop as select public.simon_vista_programacion('TV-SALA-01', (select hoy from d)) as r;
create temp table rpt on commit drop as select public.simon_vista_programacion('TV-SALA-01', (select hoy from d), 'rptech') as r;
create temp table man on commit drop as select public.simon_vista_programacion('TV-SALA-01', (select hoy from d), 'manual') as r;
select pg_temp.vuelve_a_postgres();

select is((select r ->> 'fuente' from sin), 'ambas', '1. Sin p_fuente usa la de la empresa');
select is((select r ->> 'fuente' from rpt), 'rptech', '2. p_fuente rptech manda sobre la empresa');
select is((select count(*)::int from rpt, jsonb_array_elements(r -> 'servicios') x where x ->> 'origen' = 'manual'), 0,
  '3. Con rptech no aparece ningún servicio manual');
select is((select count(*)::int from man, jsonb_array_elements(r -> 'servicios') x where x ->> 'origen' = 'rptech'), 0,
  '4. Con manual no aparece ningún caso de RP-TECH');
select ok((select count(*) from man, jsonb_array_elements(r -> 'servicios') x where x ->> 'origen' = 'manual') > 0,
  '5. Con manual aparecen los manuales');
select is((select r -> 'indicadores' ->> 'por_llamar' from man),
          (select count(*)::text from public.simon_servicios_manuales
            where empresa_id = (select rp from d) and posventa_pendiente),
  '6. Con manual, por llamar solo cuenta los manuales');

select pg_temp.como('tv-sala@simon.local');
select throws_ok($$ select public.simon_vista_programacion('TV-SALA-01', null, 'otra') $$, '22023', null,
  '7. Una fuente desconocida da error claro');
select pg_temp.vuelve_a_postgres();

-- Próximos de RP-TECH: visitas programadas de los próximos días.
select ok(exists (select 1 from rpt, jsonb_array_elements(r -> 'servicios') x
                  where x ->> 'origen' = 'rptech' and x ->> 'estado' = 'programado'
                    and (x ->> 'fecha')::date > (select hoy from d)),
  '8. Las visitas programadas de los próximos días llegan (para Próximos)');
select ok(not exists (
    select 1 from rpt, jsonb_array_elements(r -> 'servicios') a, jsonb_array_elements(r -> 'servicios') b
    where (a ->> 'fecha')::date > (select hoy from d) and a ->> 'estado' = 'programado'
      and coalesce((b ->> 'fecha')::date, (select hoy from d)) <= (select hoy from d)
      and (a ->> 'n')::int < (b ->> 'n')::int),
  '9. Los próximos van después de todos los de hoy');
select is((select (r -> 'indicadores' ->> 'urgentes')::int from man),
          (select count(*)::int from man, jsonb_array_elements(r -> 'servicios') x
            where x ->> 'prioridad' = 'urgente' and x ->> 'estado' <> 'terminado' and x ->> 'cliente' <> 'V13 Futuro'),
  '10. Un urgente de otro día no cuenta en urgentes de hoy');
select is((select (r -> 'indicadores' ->> 'servicios_hoy')::int from rpt),
          (select count(*)::int from rpt, jsonb_array_elements(r -> 'servicios') x
            where x ->> 'estado' = 'sin_tecnico'
               or ((x ->> 'fecha')::date = (select hoy from d) and x ->> 'estado' not in ('en_espera', 'cotizar'))),
  '11. Servicios hoy no cuenta los próximos');

-- Próximos manuales: con fecha futura y sin fecha (por agendar, al final).
select is((select string_agg(x ->> 'cliente', ', ' order by (x ->> 'n')::int)
             from man, jsonb_array_elements(r -> 'servicios') x where x ->> 'cliente' like 'V13 %'),
  'V13 Hoy con ciudad, V13 Futuro, V13 Por agendar',
  '12. Manuales: hoy, luego con fecha futura y al final sin fecha');

-- ---------------------------------------------------------
-- 13-17. Servicios manuales: sin fecha y ciudad
-- ---------------------------------------------------------
select is((select x -> 'fecha' from man, jsonb_array_elements(r -> 'servicios') x where x ->> 'cliente' = 'V13 Por agendar'),
  'null'::jsonb, '13. Un manual sin fecha llega con fecha null');
select is((select x ->> 'ubicacion' from man, jsonb_array_elements(r -> 'servicios') x where x ->> 'cliente' = 'V13 Hoy con ciudad'),
  'Lima', '14. La ciudad del manual es su ubicación');
select is((select fecha from public.simon_servicios_manuales where cliente_texto = 'V13 Por agendar'), null,
  '15. La fecha del servicio manual es opcional');
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ insert into public.simon_servicios_manuales (fecha, cliente_texto, ciudad_id)
                    values (current_date, 'V13 Ciudad ajena', (select lima_otra from d)) $$, '23514', null,
  '16. No se usa una ciudad de otra empresa');
select pg_temp.vuelve_a_postgres();
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ insert into public.simon_servicios_manuales (fecha, cliente_texto) values (null, 'V13 Tecnico') $$, '42501', null,
  '17. El técnico sigue sin crear servicios manuales');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 18-24. Metas
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
insert into public.simon_metas (anio, mes, porcentaje) values (2030, 1, 10);
select lives_ok($$ insert into public.simon_metas (anio, mes, porcentaje, titulo, estado, visible, fecha_limite, imagen_url)
                   values (2030, 1, 40, 'Cero tardanzas', 'en_progreso', false, '2030-01-31', 'https://ejemplo.test/meta.png') $$,
  '18. Varias metas en el mismo mes, con todos sus campos');
select is((select titulo || ' ' || estado || ' ' || visible from public.simon_metas where anio = 2030 and porcentaje = 10),
  'Meta del mes iniciado true', '19. Sin título ni estado, toma los valores por defecto (front actual)');
select throws_ok($$ insert into public.simon_metas (anio, mes, estado) values (2030, 2, 'otro') $$, '23514', null,
  '20. Estado de meta fuera de la lista');
select throws_ok($$ insert into public.simon_metas (anio, mes, imagen_url) values (2030, 2, 'http://inseguro.test/a.png') $$, '23514', null,
  '21. La imagen va por https');
select throws_ok($$ insert into public.simon_metas (anio, mes, titulo) values (2030, 2, ' ') $$, '23514', null,
  '22. El título no va vacío');
select pg_temp.vuelve_a_postgres();
select pg_temp.como('tv-sala@simon.local');
select is((select count(*)::int from public.simon_metas where anio = 2030 and mes = 1), 2, '23. La TV lee las metas del mes');
select throws_ok($$ insert into public.simon_metas (anio, mes) values (2030, 3) $$, '42501', null, '24. La TV no escribe metas');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 25-29. Configuración
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
select lives_ok($$ update public.simon_configuracion
                   set semana_tv_primera = '2030-03-04', semana_tv_segunda = '2030-02-25',
                       url_vista_previa = 'https://ejemplo.test/vista'
                   where empresa_id = (select rp from d) $$,
  '25. Se guardan las semanas de la TV y el enlace de vista previa');
select throws_ok($$ update public.simon_configuracion set semana_tv_primera = '2030-03-05' where empresa_id = (select rp from d) $$,
  '23514', null, '26. La semana se guarda por su lunes');
select throws_ok($$ update public.simon_configuracion set url_vista_previa = 'javascript:alert(1)' where empresa_id = (select rp from d) $$,
  '23514', null, '27. El enlace de vista previa va por https');
select pg_temp.vuelve_a_postgres();
select pg_temp.como('tv-sala@simon.local');
select is((select semana_tv_primera || ' ' || semana_tv_segunda from public.simon_configuracion where empresa_id = (select rp from d)),
  '2030-03-04 2030-02-25', '28. La TV lee las semanas fijadas');
select pg_temp.vuelve_a_postgres();
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.simon_configuracion where empresa_id = (select rp from d)), 0,
  '29. Otra empresa no lee esta configuración');
select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- 30-32. Actividades
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ insert into public.simon_actividades (titulo, estado) values ('V13 Actividad nueva', 'iniciado') $$,
  '30. Una actividad puede estar iniciada');
select lives_ok($$ update public.simon_actividades set estado = 'cancelado' where titulo = 'V13 Actividad nueva' $$,
  '31. Una actividad puede cancelarse');
select throws_ok($$ insert into public.simon_actividades (titulo, estado) values ('V13 Otra', 'terminada') $$, '23514', null,
  '32. Estado de actividad fuera de la lista');
select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
