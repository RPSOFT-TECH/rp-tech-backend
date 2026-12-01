-- =========================================================
-- Sprint 4: foto de lo que las migraciones cambian, ANTES de aplicarlas.
-- Se ejecuta en la misma transacción que las migraciones. La usa
-- revertir.sql para dejar la base como estaba.
-- =========================================================
create schema respaldo_rpt_s4;
revoke all on schema respaldo_rpt_s4 from public, anon, authenticated;

-- Definición de las funciones y vistas que se reemplazan.
create table respaldo_rpt_s4.funciones as
select p.oid::regprocedure::text as firma, pg_get_functiondef(p.oid) as definicion
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('sugerir_modo_servicio', 'casos_preparar', 'crear_catalogos_iniciales',
                    'programar_visita', 'registrar_llegada', 'reportes_proteger',
                    'historico_solo_vinculos');

create table respaldo_rpt_s4.vistas as
select c.relname as nombre, pg_get_viewdef(c.oid) as definicion, c.reloptions as opciones
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relname in ('casos_lista', 'historial_unificado');

-- Datos que se modifican.
create table respaldo_rpt_s4.tipos_servicio  as select id, nombre, orden, activo from public.tipos_servicio;
create table respaldo_rpt_s4.modos_servicio  as select id, nombre, orden, activo from public.modos_servicio;
create table respaldo_rpt_s4.modalidades     as select id, nombre, orden, activo from public.modalidades;
create table respaldo_rpt_s4.modelos_cabezal as select id, nombre, orden, activo from public.modelos_cabezal;
create table respaldo_rpt_s4.reportes        as select id, numero from public.reportes;
create table respaldo_rpt_s4.equipos         as select id, linea_id, modelo from public.equipos;
