-- =========================================================
-- SIMON-S2-T06: importación de marcaciones del archivo del huellero.
--
-- asistencia_importar_marcaciones(p_archivo, p_filas) recibe las filas que
-- el administrador ya leyó del archivo (CSV o XLSX) y:
--   - guarda cada marcación con origen "huellero", sin duplicar: la
--     misma persona, fecha y hora (o el mismo id_externo) no se vuelve a
--     guardar, venga del agente de SINOT o del archivo;
--   - crea como "por revisar" a las personas con un código del huellero
--     que no existe, con un nombre sugerido ("RAMOS/LUIS" -> "Luis Ramos");
--     no aparecen en las vistas hasta que la coordinación las confirma;
--   - registra el lote en asistencia_importaciones;
--   - devuelve el resumen del contrato, con los errores por fila.
--
-- Una fila con error no detiene el lote: se informa y se sigue.
-- La pueden usar superadmin, gerente y coordinador.
--
-- SOLO AGREGA funciones.
-- =========================================================

-- Nombre a mostrar sugerido a partir del nombre del huellero:
-- "RAMOS/LUIS" -> "Luis Ramos"; "LUIS RAMOS" -> "Luis Ramos".
create or replace function public.asistencia_nombre_sugerido(p_nombre text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(left(btrim(regexp_replace(
           initcap(lower(
             case when position('/' in coalesce(p_nombre, '')) > 0
                  then btrim(split_part(p_nombre, '/', 2)) || ' ' || btrim(split_part(p_nombre, '/', 1))
                  else coalesce(p_nombre, '') end)),
           '[/\s]+', ' ', 'g')), 80), '')
$$;

create or replace function public.asistencia_importar_marcaciones(p_archivo text, p_filas jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  -- Un mes de ~50 personas con 4 marcaciones diarias (~6000) cabe en una
  -- llamada. 10 000 filas tardan ~3 s en local, lejos del límite de 8 s de
  -- las llamadas de usuario en Supabase. Lotes más grandes, en partes.
  c_max_filas constant integer := 10000;
  v_empresa    uuid := public.empresa_actual();
  v_hoy        date := (now() at time zone 'America/Lima')::date;
  v_importacion uuid;
  v_fila       jsonb;
  v_n          integer;
  v_codigo     text;
  v_nombre     text;
  v_mostrar    text;
  v_fecha      date;
  v_hora       time(0);
  v_persona    uuid;
  v_total      integer := 0;
  v_insertadas integer := 0;
  v_validas    integer := 0;
  v_nuevas     integer := 0;
  v_errores    jsonb := '[]'::jsonb;
  v_filas_ins  integer;
begin
  if v_empresa is null or not public.simon_puede_escribir(v_empresa) then
    raise exception 'No tienes permiso para importar marcaciones' using errcode = '42501';
  end if;
  if coalesce(btrim(p_archivo), '') = '' then
    raise exception 'Indica el nombre del archivo' using errcode = '22023';
  end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' then
    raise exception 'Las filas deben ser una lista' using errcode = '22023';
  end if;
  v_total := jsonb_array_length(p_filas);
  if v_total > c_max_filas then
    raise exception 'El archivo tiene % filas; el máximo por importación es %', v_total, c_max_filas
      using errcode = '22023';
  end if;

  insert into public.asistencia_importaciones (empresa_id, archivo, filas)
  values (v_empresa, left(btrim(p_archivo), 200), v_total)
  returning id into v_importacion;

  for v_fila, v_n in select x, i::integer from jsonb_array_elements(p_filas) with ordinality as t(x, i) loop
    if jsonb_typeof(v_fila) <> 'object' then
      v_errores := v_errores || jsonb_build_object('fila', v_n, 'motivo', 'La fila no tiene el formato esperado');
      continue;
    end if;

    v_codigo := nullif(btrim(v_fila ->> 'codigo'), '');
    v_nombre := nullif(btrim(v_fila ->> 'nombre'), '');
    if v_codigo is null then
      v_errores := v_errores || jsonb_build_object('fila', v_n, 'motivo', 'Falta el código del huellero');
      continue;
    end if;
    if char_length(v_codigo) > 20 then
      v_errores := v_errores || jsonb_build_object('fila', v_n, 'motivo', 'El código del huellero pasa de 20 caracteres');
      continue;
    end if;

    begin
      if coalesce(v_fila ->> 'fecha', '') !~ '^\d{4}-\d{2}-\d{2}$' then
        raise invalid_datetime_format;
      end if;
      v_fecha := (v_fila ->> 'fecha')::date;
    exception when others then
      v_errores := v_errores || jsonb_build_object('fila', v_n, 'motivo', 'Fecha inválida (se espera AAAA-MM-DD)');
      continue;
    end;
    begin
      if coalesce(v_fila ->> 'hora', '') !~ '^\d{1,2}:\d{2}(:\d{2})?$' then
        raise invalid_datetime_format;
      end if;
      v_hora := (v_fila ->> 'hora')::time(0);
      if v_hora >= '24:00'::time then
        raise invalid_datetime_format;
      end if;
    exception when others then
      v_errores := v_errores || jsonb_build_object('fila', v_n, 'motivo', 'Hora inválida (se espera HH:MM o HH:MM:SS)');
      continue;
    end;
    if v_fecha > v_hoy then
      v_errores := v_errores || jsonb_build_object('fila', v_n, 'motivo', 'La fecha es posterior a hoy');
      continue;
    end if;

    select p.id into v_persona
    from public.asistencia_personas p
    where p.empresa_id = v_empresa and p.codigo_huellero = v_codigo;

    if v_persona is null then
      v_mostrar := coalesce(public.asistencia_nombre_sugerido(v_nombre), 'Código ' || v_codigo);
      if char_length(v_mostrar) < 2 then
        v_mostrar := 'Código ' || v_codigo;
      end if;
      insert into public.asistencia_personas
        (empresa_id, nombre_mostrar, nombre_corto, nombre_huellero, codigo_huellero, estado)
      values (v_empresa, v_mostrar, left(split_part(v_mostrar, ' ', 1), 30), left(v_nombre, 120), v_codigo, 'por_revisar')
      returning id into v_persona;
      v_nuevas := v_nuevas + 1;
    end if;

    v_validas := v_validas + 1;
    insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, importacion_id)
    values (v_empresa, v_persona, v_fecha, v_hora, 'huellero', v_importacion)
    on conflict do nothing;
    get diagnostics v_filas_ins = row_count;
    v_insertadas := v_insertadas + v_filas_ins;
  end loop;

  update public.asistencia_importaciones
  set insertadas = v_insertadas,
      repetidas = v_validas - v_insertadas,
      personas_nuevas = v_nuevas
  where id = v_importacion;

  return jsonb_build_object(
    'importacion_id', v_importacion,
    'filas', v_total,
    'insertadas', v_insertadas,
    'repetidas', v_validas - v_insertadas,
    'personas_nuevas', v_nuevas,
    'errores', v_errores
  );
end;
$$;

revoke execute on function public.asistencia_importar_marcaciones(text, jsonb) from public, anon;
grant execute on function public.asistencia_importar_marcaciones(text, jsonb) to authenticated;
