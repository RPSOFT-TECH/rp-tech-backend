-- =========================================================
-- Corrige el vínculo del histórico cuando el reporte tiene nombre de PDF.
--
-- cliente_archivo es una columna calculada (generated stored). En un
-- trigger BEFORE UPDATE, Postgres aún no la calcula: en NEW viene vacía
-- y en OLD tiene valor. historico_solo_vinculos comparaba toda la fila y
-- lo tomaba como un cambio, así que vincular un reporte con nombre de
-- PDF fallaba con "El reporte histórico está cerrado".
-- La columna se excluye siempre de la comparación: nadie puede escribirla
-- a mano (la base lo impide) y se recalcula de nombre_archivo.
-- =========================================================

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
