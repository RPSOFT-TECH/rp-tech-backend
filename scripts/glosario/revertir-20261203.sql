-- =========================================================
-- Revertir "el glosario aprende solo" (migración 20261203100000).
-- Aplicado en producción el 03/12/2026 con respaldo en:
--   respaldo_rpt_s4.glosario_20261203   (glosario antes del cambio)
--   respaldo_rpt_s4.funciones_20261203  (registrar_dictado y rechazar_correccion)
-- Ejecutar completo en el SQL Editor. Todo o nada.
-- =========================================================
begin;

-- 1. Funciones como estaban (registrar_dictado deja de aprender).
do $$
declare f record;
begin
  for f in select definicion from respaldo_rpt_s4.funciones_20261203 loop
    execute f.definicion;
  end loop;
end;
$$;
drop function if exists public.aprender_correcciones(uuid, uuid);

-- 2. Lo aprendido solo: los términos nuevos se quitan y los que ya existían
--    vuelven a sus variantes de antes. Lo escrito a mano se conserva.
delete from public.glosario g
where g.aprendido_en is not null
  and not exists (select 1 from respaldo_rpt_s4.glosario_20261203 r where r.id = g.id);
update public.glosario g
set variantes = r.variantes, categoria = r.categoria
from respaldo_rpt_s4.glosario_20261203 r
where g.id = r.id and g.aprendido_en is not null;
-- Términos "Sin clasificar" escritos a mano después del cambio: a "parte".
update public.glosario set categoria = 'parte' where categoria = 'otro';

-- 3. Columnas y categoría.
alter table public.glosario drop column if exists aprendido_en;
alter table public.glosario drop constraint if exists glosario_categoria_check;
alter table public.glosario add constraint glosario_categoria_check
  check (categoria in ('repuesto', 'parte', 'cabezal', 'software', 'falla', 'accion'));
alter table public.correcciones_dictado drop column if exists rechazada;

delete from supabase_migrations.schema_migrations where version = '20261203100000';
commit;
