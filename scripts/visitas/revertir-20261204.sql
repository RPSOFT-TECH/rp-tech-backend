-- =========================================================
-- Revertir "motivo de cada visita" (migración 20261204100000).
-- Aplicado en producción el 04/12/2026 con respaldo en:
--   respaldo_rpt_s4.funciones_20261204  (reportes_proteger antes del cambio)
--   respaldo_rpt_s4.motivos_20261204    (se llena al revertir: motivos escritos)
-- Ejecutar completo en el SQL Editor. Todo o nada.
-- Después, volver a desplegar reporte-pdf desde main sin este cambio
-- (sin motivo propio el PDF ya muestra la incidencia, así que no es urgente).
-- =========================================================
begin;

-- 1. Guardar los motivos escritos, por si se quieren recuperar.
create table if not exists respaldo_rpt_s4.motivos_20261204 as
  select id, caso_id, numero_visita, motivo from public.reportes where motivo is not null;

-- 2. Protección de reportes como estaba.
do $$
declare f record;
begin
  for f in select definicion from respaldo_rpt_s4.funciones_20261204 loop
    execute f.definicion;
  end loop;
end;
$$;

-- 3. Quitar lo nuevo.
drop trigger if exists reportes_motivo_inicial on public.reportes;
drop function if exists public.reportes_motivo_inicial();
drop function if exists public.asignar_motivo(uuid, text);
alter table public.reportes drop column if exists motivo;

delete from supabase_migrations.schema_migrations where version = '20261204100000';
commit;
