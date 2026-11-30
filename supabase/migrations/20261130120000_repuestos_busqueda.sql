-- =========================================================
-- RPT-S4-T03: búsqueda de repuestos para el reporte técnico.
--
-- El técnico busca por código o por nombre, con parte del texto y
-- sin distinguir tildes ni mayúsculas ("damp" encuentra "DÁMPER").
-- Solo aparecen los repuestos activos de su empresa: la función es
-- security invoker, así que las políticas del catálogo siguen
-- decidiendo qué ve cada usuario.
--
-- Escribir en el catálogo sigue siendo solo del Gerente y del
-- Superadministrador (aplicar_rls_catalogo en ajustes_v1).
-- =========================================================

-- Para dar de alta un repuesto basta con código y nombre.
alter table public.repuestos alter column consumible set default false;

create or replace function public.buscar_repuestos(p_texto text)
returns table (id uuid, codigo text, descripcion text, consumible boolean)
language sql
stable
security invoker
set search_path = ''
as $$
  with t as (
    select public.normalizar_texto(p_texto) as txt
  )
  select r.id, r.codigo, r.descripcion, r.consumible
  from public.repuestos r
  cross join t
  where r.activo
    and t.txt <> ''
    and (
      strpos(public.normalizar_texto(r.codigo), t.txt) > 0
      or strpos(public.normalizar_texto(r.descripcion), t.txt) > 0
    )
  -- Primero los que empiezan por el código buscado: el técnico que
  -- conoce el código lo encuentra arriba.
  -- coalesce: un repuesto sin código daría null y quedaría primero.
  order by coalesce(starts_with(public.normalizar_texto(r.codigo), t.txt), false) desc, r.descripcion
  limit 20
$$;

revoke execute on function public.buscar_repuestos(text) from public, anon;
grant execute on function public.buscar_repuestos(text) to authenticated;
