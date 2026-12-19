-- =========================================================
-- Histórico SIREP, contrato v2: el escaneo llega como una imagen por
-- página (WebP o JPEG) en vez de un PDF. Una página WebP pesa unos
-- 100 a 200 KB; el PDF original, ~1,3 MB. Así caben los reportes que
-- faltan en el Storage del plan gratuito.
--
-- - reportes_historicos.escaneo_paginas_rutas / escaneo_paginas_sha256:
--   ruta y huella de cada página, en orden. Vacías en los reportes v1
--   (un solo archivo en escaneo_ruta). En v2 escaneo_ruta es la página 1.
-- - escaneo_tipo acepta image/webp.
-- - La política de lectura del bucket cubre todas las páginas.
-- - importar_historico_paginas: la llama la Edge Function para v2;
--   guarda el reporte con importar_historico (las mismas reglas) y sus
--   páginas en la misma transacción.
-- Los reportes v1 (PDF, JPG, PNG) siguen igual.
-- =========================================================

alter table public.reportes_historicos drop constraint reportes_historicos_escaneo_tipo_check;
alter table public.reportes_historicos add constraint reportes_historicos_escaneo_tipo_check
  check (escaneo_tipo in ('application/pdf', 'image/jpeg', 'image/png', 'image/webp'));

alter table public.reportes_historicos
  add column escaneo_paginas_rutas  text[],
  add column escaneo_paginas_sha256 text[];

comment on column public.reportes_historicos.escaneo_paginas_rutas is
  'Contrato v2: ruta de cada página en el bucket historicos, en orden. La primera es escaneo_ruta. Vacía en v1.';
comment on column public.reportes_historicos.escaneo_paginas_sha256 is
  'Contrato v2: SHA-256 de cada página, en el mismo orden que escaneo_paginas_rutas.';

-- Las dos listas van juntas, con 1 a 20 páginas, la primera es escaneo_ruta
-- y su largo coincide con escaneo_paginas.
alter table public.reportes_historicos add constraint reportes_historicos_paginas_check check (
  (escaneo_paginas_rutas is null and escaneo_paginas_sha256 is null)
  or (cardinality(escaneo_paginas_rutas) between 1 and 20
      and cardinality(escaneo_paginas_sha256) = cardinality(escaneo_paginas_rutas)
      and escaneo_paginas_rutas[1] = escaneo_ruta
      and escaneo_paginas = cardinality(escaneo_paginas_rutas))
);

create index reportes_historicos_paginas_rutas_idx
  on public.reportes_historicos using gin (escaneo_paginas_rutas);

-- Lectura del escaneo: cualquiera de sus páginas, si se puede ver el reporte.
drop policy historicos_escaneos_leer on storage.objects;
create policy historicos_escaneos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'historicos'
    and exists (
      select 1 from public.reportes_historicos h
       where h.escaneo_ruta = name
          or h.escaneo_paginas_rutas @> array[name]
    )
  );

-- El reporte sigue cerrado: las páginas se escriben una sola vez, dentro
-- de la importación (rptech.importando_historico), igual que los repuestos.
-- Misma función de 20261202110000, con esa excepción.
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

-- ---------------------------------------------------------
-- Importación v2 (solo el servidor)
-- ---------------------------------------------------------
create or replace function public.importar_historico_paginas(
  p_empresa uuid,
  p_datos   jsonb,
  p_rutas   text[],
  p_sha256  text[],
  p_tipo    text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n   integer := coalesce(cardinality(p_rutas), 0);
  v_res jsonb;
  i     integer;
begin
  if coalesce(p_datos ->> 'version', '2') <> '2' then
    return jsonb_build_object('resultado', 'error', 'codigo', 'datos_invalidos',
      'campos', jsonb_build_object('version', 'con escaneo.imagenes la versión es 2'));
  end if;
  if v_n not between 1 and 20 or coalesce(cardinality(p_sha256), 0) <> v_n then
    return jsonb_build_object('resultado', 'error', 'codigo', 'datos_invalidos',
      'campos', jsonb_build_object('escaneo.imagenes', 'de 1 a 20 páginas'));
  end if;
  if p_tipo is null or p_tipo not in ('image/webp', 'image/jpeg') then
    return jsonb_build_object('resultado', 'error', 'codigo', 'datos_invalidos',
      'campos', jsonb_build_object('escaneo.imagenes', 'image/webp o image/jpeg'));
  end if;
  for i in 1 .. v_n loop
    if p_sha256[i] is null or p_sha256[i] !~ '^[0-9a-f]{64}$'
       or p_rutas[i] is null or p_rutas[i] not like p_empresa::text || '/%' then
      return jsonb_build_object('resultado', 'error', 'codigo', 'datos_invalidos',
        'campos', jsonb_build_object(format('escaneo.imagenes[%s]', i - 1), 'ruta o huella no válida'));
    end if;
  end loop;

  -- Los datos del reporte son los mismos de v1: se validan y guardan con
  -- importar_historico. Solo cambia el escaneo.
  v_res := public.importar_historico(
    p_empresa,
    (p_datos - 'version') || jsonb_build_object('escaneo_sha256', p_sha256[1], 'escaneo_tipo', p_tipo, 'escaneo_paginas', v_n),
    p_rutas[1]);

  if v_res ->> 'resultado' = 'creado' then
    perform set_config('rptech.importando_historico', 'si', true);
    update public.reportes_historicos
       set escaneo_paginas_rutas = p_rutas,
           escaneo_paginas_sha256 = p_sha256
     where id = (v_res ->> 'id')::uuid;
    perform set_config('rptech.importando_historico', '', true);
  end if;
  return v_res;
end;
$$;

comment on function public.importar_historico_paginas(uuid, jsonb, text[], text[], text) is
  'Importa un reporte en papel de SIREP con el escaneo por páginas (contrato v2). Solo la llama el servidor.';

revoke execute on function public.importar_historico_paginas(uuid, jsonb, text[], text[], text) from public, anon, authenticated;
grant execute on function public.importar_historico_paginas(uuid, jsonb, text[], text[], text) to service_role;
