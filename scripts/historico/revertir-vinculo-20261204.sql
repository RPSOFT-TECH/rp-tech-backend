-- =========================================================
-- Revertir "equipo y sede solo del cliente elegido" (migración 20261204110000).
-- Aplicado en producción el 04/12/2026 con respaldo en
-- respaldo_rpt_s4.funciones_20261204b (sugerir_vinculo antes del cambio).
-- Ejecutar completo en el SQL Editor. Todo o nada.
-- =========================================================
begin;
drop function if exists public.sugerir_vinculo(text, text, integer, uuid);
do $$
declare f record;
begin
  for f in select definicion from respaldo_rpt_s4.funciones_20261204b loop
    execute f.definicion;
  end loop;
end;
$$;
revoke execute on function public.sugerir_vinculo(text, text, integer) from public, anon;
grant execute on function public.sugerir_vinculo(text, text, integer) to authenticated;
delete from supabase_migrations.schema_migrations where version = '20261204110000';
commit;
