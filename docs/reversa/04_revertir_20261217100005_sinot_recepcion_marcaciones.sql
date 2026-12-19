-- ============================================================================
-- Reversión de 20261217100005_sinot_recepcion_marcaciones.sql (Paso 4 de 4)
-- Referencia del estado anterior: origin/main (20261217100002_sinot_ingestar_marcaciones.sql).
-- NO elimina filas de asistencia_personas, asistencia_importaciones,
-- asistencia_marcaciones ni sinot_eventos ya registradas.
-- ============================================================================

begin;

-- 1. Eliminar firma de 5 parámetros introducida por 20261217100005
drop function if exists public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean, text);

-- 2. Restaurar firma original de 4 parámetros y grants desde origin/main (20261217100002)
-- Migración SINOT Sprint 1 (T08): RPC public.sinot_ingestar_marcaciones
-- Reglas:
--   - SECURITY DEFINER + SET search_path = ''
--   - No modifica tablas core ni permisos de asistencia_*
--   - Ejecución restringida exclusivamente a service_role

create or replace function public.sinot_ingestar_marcaciones(
  p_empresa_id          uuid,
  p_lote_id             uuid,
  p_marcaciones         jsonb,
  p_procesar_automatico boolean default true
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item          jsonb;
  v_id_externo    text;
  v_codigo        text;
  v_fecha_txt     text;
  v_hora_txt      text;
  v_tipo_original text;
  v_terminal      text;
  v_fecha         date;
  v_hora          time(0);
  v_persona_id    uuid;
  v_inserted_id   uuid;
  v_insertadas    integer := 0;
  v_duplicadas    integer := 0;
  v_errores       jsonb := '[]'::jsonb;
  v_fechas        date[] := array[]::date[];
  v_f             date;
begin
  if p_empresa_id is null or p_lote_id is null then
    raise exception 'p_empresa_id y p_lote_id son obligatorios'
      using errcode = '22023';
  end if;

  if p_marcaciones is null or jsonb_typeof(p_marcaciones) <> 'array' then
    raise exception 'p_marcaciones debe ser un arreglo JSON'
      using errcode = '22023';
  end if;

  if jsonb_array_length(p_marcaciones) = 0 or jsonb_array_length(p_marcaciones) > 500 then
    raise exception 'p_marcaciones debe contener entre 1 y 500 registros'
      using errcode = '22023';
  end if;

  for v_item in
    select value from jsonb_array_elements(p_marcaciones)
  loop
    v_id_externo    := btrim(coalesce(v_item ->> 'id_externo', ''));
    v_codigo        := btrim(coalesce(v_item ->> 'codigo_huellero', ''));
    v_fecha_txt     := btrim(coalesce(v_item ->> 'fecha', ''));
    v_hora_txt      := btrim(coalesce(v_item ->> 'hora', ''));
    v_tipo_original := nullif(btrim(coalesce(v_item ->> 'tipo_original', '')), '');
    v_terminal      := nullif(btrim(coalesce(v_item ->> 'terminal', '')), '');
    v_persona_id    := null;
    v_inserted_id   := null;

    if v_id_externo = '' then
      v_errores := v_errores || jsonb_build_array(jsonb_build_object(
        'id_externo', null,
        'codigo', 'id_externo_faltante',
        'mensaje', 'id_externo es obligatorio'
      ));
      continue;
    end if;

    if v_codigo = '' then
      v_errores := v_errores || jsonb_build_array(jsonb_build_object(
        'id_externo', v_id_externo,
        'codigo', 'codigo_huellero_faltante',
        'mensaje', 'codigo_huellero es obligatorio'
      ));
      continue;
    end if;

    if v_fecha_txt !~ '^\d{4}-\d{2}-\d{2}$' then
      v_errores := v_errores || jsonb_build_array(jsonb_build_object(
        'id_externo', v_id_externo,
        'codigo', 'fecha_invalida',
        'mensaje', 'fecha debe tener formato YYYY-MM-DD'
      ));
      continue;
    end if;

    if v_hora_txt !~ '^([01]\d|2[0-3]):[0-5]\d:[0-5]\d$' then
      v_errores := v_errores || jsonb_build_array(jsonb_build_object(
        'id_externo', v_id_externo,
        'codigo', 'hora_invalida',
        'mensaje', 'hora debe tener formato HH:MM:SS'
      ));
      continue;
    end if;

    begin
      v_fecha := v_fecha_txt::date;
      v_hora  := v_hora_txt::time(0);
    exception
      when invalid_datetime_format or datetime_field_overflow then
        v_errores := v_errores || jsonb_build_array(jsonb_build_object(
          'id_externo', v_id_externo,
          'codigo', 'fecha_invalida',
          'mensaje', 'fecha u hora fuera de rango calendario'
        ));
        continue;
    end;

    select p.id
      into v_persona_id
      from public.asistencia_personas p
     where p.empresa_id = p_empresa_id
       and p.estado = 'activa'
       and p.codigo_huellero = v_codigo;

    if v_persona_id is null then
      v_errores := v_errores || jsonb_build_array(jsonb_build_object(
        'id_externo', v_id_externo,
        'codigo', 'persona_no_encontrada',
        'mensaje', format('No existe persona activa con codigo_huellero ''%s''', v_codigo)
      ));
      continue;
    end if;

    begin
      insert into public.asistencia_marcaciones (
        empresa_id,
        persona_id,
        fecha,
        hora,
        origen,
        id_externo,
        tipo_original,
        terminal
      ) values (
        p_empresa_id,
        v_persona_id,
        v_fecha,
        v_hora,
        'sinot',
        v_id_externo,
        v_tipo_original,
        v_terminal
      )
      on conflict (empresa_id, id_externo) do nothing
      returning id into v_inserted_id;

      if v_inserted_id is not null then
        v_insertadas := v_insertadas + 1;
      else
        v_duplicadas := v_duplicadas + 1;
      end if;

      if not (v_fecha = any(v_fechas)) then
        v_fechas := array_append(v_fechas, v_fecha);
      end if;
    exception
      when unique_violation then
        v_duplicadas := v_duplicadas + 1;
        if not (v_fecha = any(v_fechas)) then
          v_fechas := array_append(v_fechas, v_fecha);
        end if;
    end;
  end loop;

  if coalesce(p_procesar_automatico, true) and coalesce(cardinality(v_fechas), 0) > 0 then
    for v_f in
      select distinct u.f from unnest(v_fechas) as u(f) order by u.f
    loop
      perform public.sinot_procesar(p_empresa_id, v_f);
    end loop;
  end if;

  return jsonb_build_object(
    'ok', true,
    'lote_id', p_lote_id,
    'empresa_id', p_empresa_id,
    'recibidas', jsonb_array_length(p_marcaciones),
    'insertadas', v_insertadas,
    'duplicadas', v_duplicadas,
    'rechazadas', jsonb_array_length(v_errores),
    'detalle_errores', v_errores,
    'procesado_en', to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
  );
end;
$$;

revoke all on function public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean) from public, anon, authenticated;
grant execute on function public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean) to service_role;
alter function public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean) owner to postgres;

commit;
