-- =========================================================
-- Histórico SIREP: convertir los escaneos PDF ya guardados a páginas
-- WebP (el formato del contrato v2), para liberar Storage.
--
-- Lo usa el script scripts/historico/comprimir-escaneos (se corre a
-- mano con la clave de servicio). El script sube las páginas WebP y
-- llama a historico_escaneo_a_paginas; si todo sale bien, borra el PDF.
--
-- - escaneo_original_sha256: huella del archivo que mandó SIREP (el
--   PDF), para no perder el rastro de lo recibido.
-- - escaneo_comprimido_en: cuándo se convirtió. Un reporte se convierte
--   una sola vez.
-- - El reporte sigue cerrado: solo esta función cambia el escaneo, y
--   solo una vez (marca rptech.comprimiendo_escaneo).
-- =========================================================

alter table public.reportes_historicos
  add column escaneo_original_sha256 text check (escaneo_original_sha256 is null or escaneo_original_sha256 ~ '^[0-9a-f]{64}$'),
  add column escaneo_comprimido_en   timestamptz;

comment on column public.reportes_historicos.escaneo_original_sha256 is
  'SHA-256 del escaneo que envió SIREP (el PDF), cuando se convirtió a páginas WebP.';
comment on column public.reportes_historicos.escaneo_comprimido_en is
  'Cuándo el escaneo PDF se convirtió a páginas WebP (scripts/historico/comprimir-escaneos).';

-- Misma función de 20261218100000, más la excepción de la conversión.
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
  -- Conversión del PDF a páginas WebP: una sola vez por reporte.
  if old.escaneo_comprimido_en is null and current_setting('rptech.comprimiendo_escaneo', true) = 'si' then
    v_libres := v_libres || array['escaneo_ruta', 'escaneo_sha256', 'escaneo_tipo', 'escaneo_paginas',
                                  'escaneo_paginas_rutas', 'escaneo_paginas_sha256',
                                  'escaneo_original_sha256', 'escaneo_comprimido_en'];
  end if;
  if (to_jsonb(new) - v_libres) is distinct from (to_jsonb(old) - v_libres) then
    raise exception 'El reporte histórico está cerrado: solo se puede cambiar su vínculo'
      using errcode = '42501';
  end if;
  new.actualizado_en := now();
  return new;
end;
$$;

-- ---------------------------------------------------------
-- Cambia el escaneo PDF de un reporte por sus páginas WebP (solo el servidor).
-- Devuelve la ruta del PDF anterior para que el script lo borre.
-- ---------------------------------------------------------
create or replace function public.historico_escaneo_a_paginas(
  p_id     uuid,
  p_rutas  text[],
  p_sha256 text[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_h public.reportes_historicos;
  v_n integer := coalesce(cardinality(p_rutas), 0);
  i   integer;
begin
  select * into v_h from public.reportes_historicos where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'motivo', 'no existe el reporte');
  end if;
  if v_h.escaneo_comprimido_en is not null or v_h.escaneo_paginas_rutas is not null then
    return jsonb_build_object('ok', false, 'motivo', 'ya tiene páginas');
  end if;
  if v_h.escaneo_tipo <> 'application/pdf' then
    return jsonb_build_object('ok', false, 'motivo', 'no es un PDF');
  end if;
  if v_n not between 1 and 20 or coalesce(cardinality(p_sha256), 0) <> v_n then
    return jsonb_build_object('ok', false, 'motivo', 'de 1 a 20 páginas, con su huella');
  end if;
  for i in 1 .. v_n loop
    if p_sha256[i] is null or p_sha256[i] !~ '^[0-9a-f]{64}$'
       or p_rutas[i] is null or p_rutas[i] not like v_h.empresa_id::text || '/%.webp' then
      return jsonb_build_object('ok', false, 'motivo', format('página %s: ruta o huella no válida', i));
    end if;
  end loop;

  perform set_config('rptech.comprimiendo_escaneo', 'si', true);
  update public.reportes_historicos
     set escaneo_original_sha256 = v_h.escaneo_sha256,
         escaneo_ruta = p_rutas[1],
         escaneo_sha256 = p_sha256[1],
         escaneo_tipo = 'image/webp',
         escaneo_paginas = v_n,
         escaneo_paginas_rutas = p_rutas,
         escaneo_paginas_sha256 = p_sha256,
         escaneo_comprimido_en = now()
   where id = p_id;
  perform set_config('rptech.comprimiendo_escaneo', '', true);

  return jsonb_build_object('ok', true, 'ruta_anterior', v_h.escaneo_ruta, 'paginas', v_n);
end;
$$;

comment on function public.historico_escaneo_a_paginas(uuid, text[], text[]) is
  'Cambia el escaneo PDF de un reporte histórico por sus páginas WebP (scripts/historico/comprimir-escaneos). Solo el servidor.';

revoke execute on function public.historico_escaneo_a_paginas(uuid, text[], text[]) from public, anon, authenticated;
grant execute on function public.historico_escaneo_a_paginas(uuid, text[], text[]) to service_role;
