-- Reversa de 20261218110000_historico_comprimir_escaneo.sql.
-- Solo si ningún reporte se convirtió todavía: los convertidos ya no tienen
-- su PDF en Storage (está en la carpeta respaldo/ del script).
begin;

do $$
begin
  if exists (select 1 from public.reportes_historicos where escaneo_comprimido_en is not null) then
    raise exception 'Hay reportes convertidos a páginas WebP: no se revierte';
  end if;
end;
$$;

drop function if exists public.historico_escaneo_a_paginas(uuid, text[], text[]);

-- historico_solo_vinculos como en 20261218100000
create or replace function public.historico_solo_vinculos()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_libres text[] := array['cliente_id', 'equipo_id', 'tecnico_id', 'sede_id',
                           'vinculado_por', 'vinculado_en', 'actualizado_en', 'cliente_archivo'];
begin
  if old.nombre_archivo is null then
    v_libres := v_libres || array['nombre_archivo'];
  end if;
  if old.escaneo_paginas_rutas is null and current_setting('rptech.importando_historico', true) = 'si' then
    v_libres := v_libres || array['escaneo_paginas_rutas', 'escaneo_paginas_sha256'];
  end if;
  if (to_jsonb(new) - v_libres) is distinct from (to_jsonb(old) - v_libres) then
    raise exception 'El reporte histórico está cerrado: solo se puede cambiar su vínculo'
      using errcode = '42501';
  end if;
  new.actualizado_en := now();
  return new;
end;
$$;

alter table public.reportes_historicos drop column escaneo_original_sha256, drop column escaneo_comprimido_en;
delete from supabase_migrations.schema_migrations where version = '20261218110000';
commit;
