-- =========================================================
-- SIMON-S2-T02: modelo de datos del módulo SIMON.
-- Tablas, rol pantalla, permisos por rol y por empresa, configuración
-- inicial y reglas de integridad.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(33);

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
select (select id from public.empresas where nombre = 'RP Tech Demo') as rp,
       (select id from public.empresas where nombre = 'Otra Empresa Demo') as otra,
       (select c.id from public.clientes c join public.empresas e on e.id = c.empresa_id
         where e.nombre = 'Otra Empresa Demo' limit 1) as cliente_otra;
grant select on d to authenticated;

-- Usuario de la TV (rol pantalla) de RP Tech Demo.
do $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
          'tv-prueba@rptech.test', extensions.crypt('x', extensions.gen_salt('bf')), now(),
          jsonb_build_object('provider', 'email', 'empresa_id', (select rp from d)),
          jsonb_build_object('nombre_completo', 'Televisor Sala'), now(), now(), '', '', '', '');
  insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
  values ((select rp from d), v_id, (select id from public.roles where codigo = 'pantalla'),
          (now() at time zone 'America/Lima')::date - 1);
  update public.simon_pantallas set usuario_id = v_id where empresa_id = (select rp from d) and codigo = 'TV-SALA-01';
end;
$$;

-- 1-4. Rol, tablas y Realtime.
select is((select activo from public.roles where codigo = 'pantalla'), true, 'Existe el rol pantalla');
select has_table('public', 'asistencia_marcaciones', 'Existe asistencia_marcaciones (núcleo compartido con SINOT)');
select has_table('public', 'simon_pantalla_estado', 'Existe simon_pantalla_estado');
select ok(exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'simon_pantalla_estado'),
  'simon_pantalla_estado está en Realtime');

-- 5-8. Configuración inicial de cada empresa.
select results_eq(
  $$ select v.vista, v.orden, v.segundos from public.simon_pantalla_vistas v
     join public.simon_pantallas p on p.id = v.pantalla_id
     where p.empresa_id = (select rp from d) and p.codigo = 'TV-SALA-01' order by v.orden $$,
  $$ values ('programacion', 1, 10), ('puntualidad_dia', 2, 10), ('puntualidad_semana', 3, 10), ('puntualidad_mes', 4, 10) $$,
  'TV-SALA-01 con las cuatro vistas de 10 segundos, en orden');
select is((select hora_entrada::text || ' ' || tolerancia_minutos || ' ' || ingreso_hasta::text || ' ' || limite_en_cliente::text
           from public.asistencia_configuracion where empresa_id = (select rp from d)),
  '08:45:00 5 12:00:00 09:30:00', 'Horario del reglamento: entrada 08:45, tolerancia 5, ingreso hasta 12:00, cliente 09:30');
select is((select dias_laborables from public.asistencia_configuracion where empresa_id = (select rp from d)),
  '{1,2,3,4,5,6}'::smallint[], 'Lunes a sábado');
select is((select fuente_servicios || ' ' || minutos_pausa || ' ' || (nombres_servicio ->> 'Mantenimiento general')
           from public.simon_configuracion where empresa_id = (select rp from d)),
  'ambas 10 Mantenimiento', 'Configuración de la pantalla con sus valores iniciales');

-- 9-13. El coordinador registra datos de origen.
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ insert into public.asistencia_personas (nombre_mostrar, nombre_corto, codigo_huellero, area, equipo_tecnico)
                   values ('Luis Prueba', 'Luis', 'T901', 'soporte_tecnico', true),
                          ('Ana Prueba', 'Ana', 'T902', 'administracion', false) $$,
  'El coordinador registra personas');
select lives_ok($$ insert into public.asistencia_marcaciones (persona_id, fecha, hora, origen)
                   select id, current_date, '08:40', 'manual' from public.asistencia_personas where codigo_huellero = 'T901' $$,
  'El coordinador registra una marcación manual');
select lives_ok($$ insert into public.asistencia_novedades (persona_id, tipo, desde, hasta)
                   select id, 'vacaciones', current_date, current_date + 5 from public.asistencia_personas where codigo_huellero = 'T902' $$,
  'El coordinador registra una novedad');
select lives_ok($$ insert into public.asistencia_novedades (tipo, desde, hasta) values ('feriado', current_date + 20, current_date + 20) $$,
  'Un feriado de toda la empresa va sin persona');
select lives_ok($$ insert into public.simon_servicios_manuales (fecha, hora, cliente_texto, tecnico_id, prioridad)
                   select current_date, '10:00', 'Estampados Prueba', id, 'urgente' from public.asistencia_personas where codigo_huellero = 'T901' $$,
  'El coordinador registra un servicio manual');

-- 14-15. El coordinador no cambia la configuración; el gerente sí.
update public.simon_configuracion set minutos_pausa = 20;
select pg_temp.vuelve_a_postgres();
select is((select minutos_pausa from public.simon_configuracion where empresa_id = (select rp from d)), 10,
  'El coordinador no cambia la configuración');
select pg_temp.como('gerente@rptech.test');
update public.asistencia_configuracion set tolerancia_minutos = 6;
select pg_temp.vuelve_a_postgres();
select is((select tolerancia_minutos from public.asistencia_configuracion where empresa_id = (select rp from d)), 6,
  'El gerente cambia el horario');

-- 16-19. Reglas de integridad.
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ insert into public.asistencia_marcaciones (persona_id, fecha, hora, origen)
                    select id, current_date, '08:40', 'manual' from public.asistencia_personas where codigo_huellero = 'T901' $$,
  '23505', null, 'Una marcación repetida (persona, fecha y hora) no se guarda dos veces');
select throws_ok($$ insert into public.asistencia_novedades (tipo, desde, hasta) values ('permiso', current_date, current_date) $$,
  '23514', null, 'Una novedad sin persona solo puede ser feriado');
select throws_ok($$ insert into public.asistencia_personas (nombre_mostrar, nombre_corto) values ('RAMOS/LUIS', 'Luis') $$,
  '23514', null, 'El nombre a mostrar no lleva "/"');
select throws_ok($$ insert into public.simon_servicios_manuales (fecha, cliente_id) values (current_date, (select cliente_otra from d)) $$,
  '23514', null, 'Un servicio manual no apunta a un cliente de otra empresa');

-- 20-21. La marcación importada no se edita.
select pg_temp.vuelve_a_postgres();
insert into public.asistencia_marcaciones (persona_id, fecha, hora, origen, id_externo)
select id, current_date - 1, '08:55', 'huellero', 'BT-1' from public.asistencia_personas where codigo_huellero = 'T901';
select pg_temp.como('coordinador@rptech.test');
update public.asistencia_marcaciones set hora = '08:30' where origen = 'huellero';
select pg_temp.vuelve_a_postgres();
select is((select hora::text from public.asistencia_marcaciones where id_externo = 'BT-1'), '08:55:00',
  'El coordinador no corrige una marcación del huellero');
select throws_ok($$ insert into public.asistencia_marcaciones (persona_id, fecha, hora, origen, id_externo)
                    select id, current_date - 2, '08:50', 'huellero', 'BT-1' from public.asistencia_personas where codigo_huellero = 'T901' $$,
  '23505', null, 'El mismo id_externo del huellero no se guarda dos veces');

-- 22-23. Teléfono de WhatsApp: solo gerencia y coordinación.
select pg_temp.como('coordinador@rptech.test');
select lives_ok($$ insert into public.asistencia_personas_contacto (persona_id, telefono_whatsapp)
                   select id, '987654321' from public.asistencia_personas where codigo_huellero = 'T901' $$,
  'El coordinador registra el WhatsApp');
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.asistencia_personas_contacto), 0, 'El técnico no lee teléfonos');

-- 24-28. La pantalla: solo el estado de su pantalla, nada de personas ni marcaciones.
select pg_temp.como('tv-prueba@rptech.test');
select is((select count(*)::int from public.asistencia_personas), 0, 'La pantalla no lee asistencia_personas');
select is((select count(*)::int from public.asistencia_marcaciones), 0, 'La pantalla no lee asistencia_marcaciones');
select is((select count(*)::int from public.asistencia_personas_contacto), 0, 'La pantalla no lee teléfonos');
select is((select count(*)::int from public.simon_pantalla_estado), 1, 'La pantalla lee el estado de su propia pantalla');
select throws_ok($$ insert into public.simon_ordenes (empresa_id, pantalla_id, accion, origen)
                    select empresa_id, pantalla_id, 'pausa', 'tv' from public.simon_pantalla_estado $$,
  '42501', null, 'La pantalla no escribe órdenes directo (solo con simon_orden)');

-- 29-31. Técnico, consulta y otra empresa: nada del módulo.
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.asistencia_personas) + (select count(*)::int from public.simon_pantalla_estado), 0,
  'El técnico no lee nada del módulo');
select pg_temp.como('consulta@rptech.test');
select is((select count(*)::int from public.asistencia_marcaciones) + (select count(*)::int from public.simon_servicios_manuales), 0,
  'Consulta no lee nada del módulo');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.asistencia_personas), 0, 'Un coordinador de otra empresa no ve el personal de RP Tech');

-- 32-33. Gerente lee todo; otra empresa no escribe en la de RP Tech.
select pg_temp.como('gerente@rptech.test');
select ok((select count(*) from public.asistencia_personas where codigo_huellero in ('T901', 'T902')) = 2,
  'El gerente lee el personal de su empresa');
select pg_temp.como('coordinador@otra.test');
select throws_ok($$ insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto) values ((select rp from d), 'Intruso Prueba', 'Intruso') $$,
  '42501', null, 'Un coordinador de otra empresa no escribe en RP Tech');

select * from finish();
rollback;
