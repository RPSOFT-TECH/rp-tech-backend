-- =========================================================
-- Nombre del PDF en el histórico, para relacionar con el cliente.
--
-- Quien escanea nombra cada PDF con el cliente y un correlativo:
-- "CREARTE_03.pdf" es el 3.er reporte escaneado de CREARTE. Ese nombre
-- lo escribió una persona, así que es una pista más fiable del cliente
-- que el nombre que la IA lee de la letra manuscrita.
--
-- - SIREP lo envía dentro de datos_originales (clave nombre_archivo),
--   sin cambiar el contrato (datos_originales acepta cualquier dato).
-- - nombre_archivo se llena solo al importar; cliente_archivo es el
--   nombre sin correlativo ni extensión ("CREARTE").
-- - Los reportes importados antes de este cambio se completan una vez
--   con completar_nombres_archivo. El resto del histórico sigue cerrado.
-- =========================================================

-- "CREARTE_03.pdf" -> "CREARTE"; "MUNDO_SUBLIMADO_02.pdf" -> "MUNDO SUBLIMADO".
create or replace function public.cliente_desde_archivo(p_nombre text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(replace(
           regexp_replace(regexp_replace(coalesce(p_nombre, ''), '\.[A-Za-z0-9]{2,5}$', ''), '[\s_-]*\d+$', ''),
           '_', ' ')), '')
$$;

alter table public.reportes_historicos
  add column nombre_archivo text,
  add column cliente_archivo text generated always as (public.cliente_desde_archivo(nombre_archivo)) stored;

create index reportes_historicos_cliente_archivo_idx
  on public.reportes_historicos (empresa_id, cliente_archivo);

-- Al importar, el nombre viene en datos_originales.
create or replace function public.historico_tomar_nombre_archivo()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.nombre_archivo := coalesce(nullif(btrim(new.nombre_archivo), ''),
                                 nullif(btrim(new.datos_originales ->> 'nombre_archivo'), ''));
  return new;
end;
$$;

create trigger reportes_historicos_nombre_archivo
  before insert on public.reportes_historicos
  for each row execute function public.historico_tomar_nombre_archivo();

-- El histórico sigue cerrado: solo cambian los vínculos y, si estaba
-- vacío, el nombre del archivo (para completar los ya importados).
create or replace function public.historico_solo_vinculos()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_libres text[] := array['cliente_id', 'equipo_id', 'tecnico_id', 'sede_id',
                           'vinculado_por', 'vinculado_en', 'actualizado_en'];
begin
  if old.nombre_archivo is null then
    v_libres := v_libres || array['nombre_archivo', 'cliente_archivo'];
  end if;
  if (to_jsonb(new) - v_libres) is distinct from (to_jsonb(old) - v_libres) then
    raise exception 'El reporte histórico está cerrado: solo se puede cambiar su vínculo'
      using errcode = '42501';
  end if;
  new.actualizado_en := now();
  return new;
end;
$$;

-- Carga única de los nombres de los reportes ya importados.
-- p_filas: [{"sirep_id": "...", "nombre_archivo": "CREARTE_03.pdf"}, ...]
-- Solo completa los que no tienen nombre. Devuelve cuántos completó.
-- La usan el Gerente, el Superadministrador o el SQL Editor de Supabase.
create or replace function public.completar_nombres_archivo(p_filas jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total integer;
  -- Sin claims de la API es una sesión directa a la base (el SQL Editor de
  -- Supabase), que solo tiene quien administra el proyecto.
  v_directo boolean := nullif(current_setting('request.jwt.claims', true), '') is null;
begin
  if not (v_directo or public.es_superadmin() or public.tiene_rol('gerente')) then
    raise exception 'Solo el Gerente o el Superadministrador completan los nombres de archivo' using errcode = '42501';
  end if;
  with f as (
    select btrim(x ->> 'sirep_id') as sirep_id, nullif(btrim(x ->> 'nombre_archivo'), '') as nombre
    from jsonb_array_elements(coalesce(p_filas, '[]'::jsonb)) x
  )
  update public.reportes_historicos h
  set nombre_archivo = f.nombre
  from f
  where h.sirep_id = f.sirep_id
    and f.nombre is not null
    and h.nombre_archivo is null
    and (v_directo or public.es_superadmin() or h.empresa_id = public.empresa_actual());
  get diagnostics v_total = row_count;
  return v_total;
end;
$$;

revoke execute on function public.completar_nombres_archivo(jsonb) from public, anon;
grant execute on function public.completar_nombres_archivo(jsonb) to authenticated;

-- Los que ya traían el nombre en datos_originales (si los hay).
update public.reportes_historicos
set nombre_archivo = nullif(btrim(datos_originales ->> 'nombre_archivo'), '')
where nombre_archivo is null and datos_originales ? 'nombre_archivo';
