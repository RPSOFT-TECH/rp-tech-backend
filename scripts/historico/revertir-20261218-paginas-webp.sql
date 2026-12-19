-- Reversa de 20261218100000_historico_paginas_webp.sql (contrato v2).
-- Solo si todavía no hay reportes importados con páginas: si los hay,
-- se detiene sin cambiar nada (borrar las columnas perdería sus rutas).
-- Después, volver a publicar la versión anterior de importar-historico.
begin;

do $$
begin
  if exists (select 1 from public.reportes_historicos where escaneo_paginas_rutas is not null or escaneo_tipo = 'image/webp') then
    raise exception 'Hay reportes con escaneo por páginas: no se revierte';
  end if;
end;
$$;

drop function if exists public.importar_historico_paginas(uuid, jsonb, text[], text[], text);

drop policy historicos_escaneos_leer on storage.objects;
create policy historicos_escaneos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'historicos'
    and exists (select 1 from public.reportes_historicos h where h.escaneo_ruta = name)
  );

-- historico_solo_vinculos como en 20261202110000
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
  if (to_jsonb(new) - v_libres) is distinct from (to_jsonb(old) - v_libres) then
    raise exception 'El reporte histórico está cerrado: solo se puede cambiar su vínculo'
      using errcode = '42501';
  end if;
  new.actualizado_en := now();
  return new;
end;
$$;

alter table public.reportes_historicos drop constraint reportes_historicos_paginas_check;
drop index if exists public.reportes_historicos_paginas_rutas_idx;
alter table public.reportes_historicos drop column escaneo_paginas_rutas, drop column escaneo_paginas_sha256;

alter table public.reportes_historicos drop constraint reportes_historicos_escaneo_tipo_check;
alter table public.reportes_historicos add constraint reportes_historicos_escaneo_tipo_check
  check (escaneo_tipo in ('application/pdf', 'image/jpeg', 'image/png'));

delete from supabase_migrations.schema_migrations where version = '20261218100000';
commit;
