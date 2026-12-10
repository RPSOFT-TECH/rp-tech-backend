-- =========================================================
-- Revierte el módulo SIMON (SIMON-S2-T02 a T07 y v1.1) en producción.
-- Migraciones 20261205100000 a 20261205150000, aplicadas el 7 de
-- diciembre de 2026, 20261208100000 (v1.1) y 20261208110000 (vincular TV),
-- si están aplicadas.
--
-- Qué hace, en una sola transacción:
--   1. Copia las tablas del módulo al esquema respaldo_simon (por si ya
--      hay personal, marcaciones o servicios cargados).
--   2. Quita simon_pantalla_estado de Realtime.
--   3. Borra las funciones y las tablas del módulo (sus triggers,
--      políticas e índices se van con ellas).
--   4. Quita el rol "pantalla" y sus asignaciones.
--   5. Borra el registro de las 8 migraciones.
--
-- No toca ninguna tabla ni función de RP-TECH. simon_servicios (la
-- función congelada del 2 de diciembre) se conserva.
--
-- Uso: pegar completo en el editor SQL de Supabase (o psql) y ejecutar.
-- =========================================================
begin;

-- 1. Respaldo de los datos del módulo.
create schema if not exists respaldo_simon;
do $$
declare t text;
begin
  foreach t in array array[
    'asistencia_configuracion', 'asistencia_personas', 'asistencia_personas_contacto',
    'asistencia_importaciones', 'asistencia_marcaciones', 'asistencia_novedades',
    'simon_configuracion', 'simon_servicios_manuales', 'simon_pantallas',
    'simon_pantalla_vistas', 'simon_pantalla_estado', 'simon_ordenes',
    -- v1.1
    'simon_anuncios', 'simon_cinta', 'simon_metas', 'simon_actividades',
    'simon_actividades_bitacora', 'asistencia_notas_dia'
  ] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop table if exists respaldo_simon.%I', t || '_20261207');
      execute format('create table respaldo_simon.%I as table public.%I', t || '_20261207', t);
    end if;
  end loop;
end;
$$;
revoke all on schema respaldo_simon from public, anon, authenticated;

-- 2. Realtime.
do $$
declare t text;
begin
  foreach t in array array['simon_pantalla_estado', 'simon_anuncios', 'simon_cinta'] loop
    if exists (select 1 from pg_publication_tables
               where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime drop table public.%I', t);
    end if;
  end loop;
end;
$$;

-- 3. Tablas (con sus políticas, triggers e índices) y después las funciones.
-- v1.1 primero: apuntan a las tablas de la v1.
drop table if exists public.simon_actividades_bitacora;
drop table if exists public.simon_actividades;
drop table if exists public.simon_metas;
drop table if exists public.simon_cinta;
drop table if exists public.simon_anuncios;
drop table if exists public.asistencia_notas_dia;

drop table if exists public.simon_ordenes;
drop table if exists public.simon_pantalla_estado;
drop table if exists public.simon_pantalla_vistas;
drop table if exists public.simon_pantallas;
drop table if exists public.simon_servicios_manuales;
drop table if exists public.simon_configuracion;
drop table if exists public.asistencia_novedades;
drop table if exists public.asistencia_marcaciones;
drop table if exists public.asistencia_importaciones;
drop table if exists public.asistencia_personas_contacto;
drop table if exists public.asistencia_personas;
drop table if exists public.asistencia_configuracion;

drop function if exists public.simon_vincular_pantalla(text, uuid);
drop function if exists public.simon_crear_pantalla(uuid, text);
drop function if exists public.simon_ajustar_pantalla(text, jsonb);
drop function if exists public.simon_orden(text, text, text);
drop function if exists public.asistencia_importar_marcaciones(text, jsonb);
drop function if exists public.asistencia_nombre_sugerido(text);
drop function if exists public.simon_vista_puntualidad_mes(integer, integer);
drop function if exists public.simon_vista_puntualidad_semana(text, date);
drop function if exists public.simon_vista_puntualidad_dia(text, date);
drop function if exists public.simon_semanas_del_mes(integer, integer);
drop function if exists public.simon_lunes(date);
drop function if exists public.simon_porcentaje(bigint, bigint);
drop function if exists public.simon_puede_ver_vistas(uuid);
drop function if exists public.simon_pantalla_permitida(text);
drop function if exists public.simon_vista_programacion(text, date);
drop function if exists public.asistencia_dia(date, date);
drop function if exists public.asistencia_calcular(uuid, date, date, timestamptz);
drop function if exists public.asistencia_tramo(integer, integer, integer, integer, integer);
drop function if exists public.simon_preparar_empresa(uuid);


-- Funciones de los triggers y de acceso (ya sin tablas ni políticas que las usen).
drop function if exists public.simon_bitacora_empresa();
drop function if exists public.simon_configuracion_motivo_cotizacion();
drop function if exists public.simon_es_mi_pantalla(uuid);
drop function if exists public.asistencia_marcaciones_proteger();
drop function if exists public.asistencia_empresa_de_persona();
drop function if exists public.simon_validar_empresa();
drop function if exists public.simon_puede_configurar(uuid);
drop function if exists public.simon_puede_escribir(uuid);
drop function if exists public.simon_puede_leer(uuid);

-- 4. Rol "pantalla". Las cuentas de la TV quedan sin rol (no ven nada).
delete from public.usuario_roles where rol_id = (select id from public.roles where codigo = 'pantalla');
delete from public.roles where codigo = 'pantalla';

-- 5. Registro de migraciones.
delete from supabase_migrations.schema_migrations
where version in ('20261205100000', '20261205110000', '20261205120000',
                  '20261205130000', '20261205140000', '20261205150000',
                  '20261208100000', '20261208110000');

commit;
