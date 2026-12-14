-- =========================================================
-- SINOT-S1-T07: recepción de marcaciones (contrato 1).
--
-- Alinea sinot_ingestar_marcaciones con el contrato 1 y con las reglas
-- del núcleo asistencia_* (misma convención que SIMON-S2-T06):
--   - Guarda en asistencia_marcaciones con origen 'huellero' e id_externo
--     único por empresa (id_biotime), sin duplicar aunque el lote se
--     reenvíe o coincida con una marcación ya importada.
--   - Crea como 'por_revisar' a las personas con código del huellero
--     nuevo usando asistencia_nombre_sugerido(nombre), y guarda también
--     sus marcaciones para que cuenten cuando Coordinación las active.
--   - Valida fecha y hora local de Lima (sin desfase UTC y sin aceptar
--     fechas futuras en Lima); una fila con error no detiene el lote.
--   - Registra cada lote en asistencia_importaciones y en sinot_eventos.
--   - Al terminar, ejecuta sinot_procesar para cada fecha recibida (T08).
--
-- SOLO AGREGA / REEMPLAZA funciones sinot_*; no modifica tablas existentes.
-- =========================================================

drop function if exists public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean);

create or replace function public.sinot_ingestar_marcaciones(
  p_empresa_id          uuid,
  p_lote_id             uuid,
  p_marcaciones         jsonb,
  p_procesar_automatico boolean default true,
  p_agente              text default 'RECEPCION-01'
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hoy_lima        date := (now() at time zone 'America/Lima')::date;
  v_agente          text := coalesce(nullif(btrim(p_agente), ''), 'RECEPCION-01');
  v_recibidas       integer;
  v_item            jsonb;
  v_ord             integer;
  v_indice          integer;
  v_id_externo      text;
  v_codigo          text;
  v_nombre          text;
  v_mostrar         text;
  v_corto           text;
  v_fh              text;
  v_tipo_original   text;
  v_terminal        text;
  v_fecha           date;
  v_hora            time(0);
  v_persona_id      uuid;
  v_filas_ins       integer;
  v_insertadas      integer := 0;
  v_repetidas       integer := 0;
  v_personas_nuevas integer := 0;
  v_errores         jsonb := '[]'::jsonb;
  v_fechas          date[] := array[]::date[];
  v_f               date;
begin
  if p_empresa_id is null or p_lote_id is null then
    raise exception 'p_empresa_id y p_lote_id son obligatorios'
      using errcode = '22023';
  end if;

  if not exists (select 1 from public.empresas e where e.id = p_empresa_id) then
    raise exception 'La empresa % no existe', p_empresa_id
      using errcode = 'P0002';
  end if;

  if p_marcaciones is null or jsonb_typeof(p_marcaciones) <> 'array' then
    raise exception 'p_marcaciones debe ser un arreglo JSON'
      using errcode = '22023';
  end if;

  v_recibidas := jsonb_array_length(p_marcaciones);
  if v_recibidas = 0 or v_recibidas > 500 then
    raise exception 'p_marcaciones debe contener entre 1 y 500 registros'
      using errcode = '22023';
  end if;

  insert into public.asistencia_importaciones (
    id, empresa_id, archivo, filas, registrado_por
  ) values (
    p_lote_id,
    p_empresa_id,
    left('biotime:' || v_agente, 200),
    v_recibidas,
    null
  )
  on conflict (id) do nothing;

  for v_item, v_ord in
    select x, i::integer
      from jsonb_array_elements(p_marcaciones) with ordinality as t(x, i)
  loop
    v_indice := v_ord - 1;

    if jsonb_typeof(v_item) <> 'object' then
      v_errores := v_errores || jsonb_build_array(
        jsonb_build_object('indice', v_indice, 'motivo', 'formato de marcación inválido')
      );
      continue;
    end if;

    -- Identificador de BioTime (contrato 1: id_biotime numérico; legado: id_externo)
    if v_item ? 'id_biotime' then
      v_id_externo := btrim(coalesce(v_item ->> 'id_biotime', ''));
      if v_id_externo = '' then
        v_errores := v_errores || jsonb_build_array(
          jsonb_build_object('indice', v_indice, 'motivo', 'id_biotime faltante')
        );
        continue;
      end if;
      if v_id_externo !~ '^\d+$' then
        v_errores := v_errores || jsonb_build_array(
          jsonb_build_object('indice', v_indice, 'motivo', 'id_biotime inválido')
        );
        continue;
      end if;
    else
      v_id_externo := btrim(coalesce(v_item ->> 'id_externo', ''));
      if v_id_externo = '' then
        v_errores := v_errores || jsonb_build_array(
          jsonb_build_object('indice', v_indice, 'motivo', 'id_biotime faltante')
        );
        continue;
      end if;
    end if;

    -- Código del huellero
    v_codigo := btrim(coalesce(v_item ->> 'codigo', v_item ->> 'codigo_huellero', ''));
    if v_codigo = '' then
      v_errores := v_errores || jsonb_build_array(
        jsonb_build_object('indice', v_indice, 'motivo', 'código del huellero faltante')
      );
      continue;
    end if;
    if char_length(v_codigo) > 20 then
      v_errores := v_errores || jsonb_build_array(
        jsonb_build_object('indice', v_indice, 'motivo', 'código del huellero inválido')
      );
      continue;
    end if;

    -- Fecha y hora local de Lima (contrato 1: "YYYY-MM-DD HH:MM:SS")
    v_fh := btrim(coalesce(v_item ->> 'fecha_hora', ''));
    if v_fh = '' and (v_item ? 'fecha' or v_item ? 'hora') then
      v_fh := btrim(coalesce(v_item ->> 'fecha', '')) || ' ' || btrim(coalesce(v_item ->> 'hora', ''));
    end if;

    if v_fh !~ '^\d{4}-\d{2}-\d{2} ([01]\d|2[0-3]):[0-5]\d:[0-5]\d$' then
      v_errores := v_errores || jsonb_build_array(
        jsonb_build_object('indice', v_indice, 'motivo', 'fecha_hora inválida')
      );
      continue;
    end if;

    begin
      v_fecha := substring(v_fh from 1 for 10)::date;
      v_hora  := substring(v_fh from 12 for 8)::time(0);
    exception
      when others then
        v_errores := v_errores || jsonb_build_array(
          jsonb_build_object('indice', v_indice, 'motivo', 'fecha_hora inválida')
        );
        continue;
    end;

    if v_fecha > v_hoy_lima then
      v_errores := v_errores || jsonb_build_array(
        jsonb_build_object('indice', v_indice, 'motivo', 'fecha posterior a hoy en Lima')
      );
      continue;
    end if;

    v_nombre        := nullif(btrim(coalesce(v_item ->> 'nombre', '')), '');
    v_tipo_original := nullif(btrim(coalesce(v_item ->> 'tipo', v_item ->> 'tipo_original', '')), '');
    v_terminal      := nullif(btrim(coalesce(v_item ->> 'terminal', '')), '');
    v_persona_id    := null;

    select p.id
      into v_persona_id
      from public.asistencia_personas p
     where p.empresa_id = p_empresa_id
       and p.codigo_huellero = v_codigo;

    if v_persona_id is null then
      v_mostrar := coalesce(public.asistencia_nombre_sugerido(v_nombre), 'Código ' || v_codigo);
      if char_length(v_mostrar) < 2 then
        v_mostrar := 'Código ' || v_codigo;
      end if;
      v_corto := coalesce(nullif(btrim(left(split_part(v_mostrar, ' ', 1), 30)), ''), left(v_mostrar, 30));

      insert into public.asistencia_personas (
        empresa_id, nombre_mostrar, nombre_corto, nombre_huellero,
        codigo_huellero, area, estado, aplica_reglamento
      ) values (
        p_empresa_id, v_mostrar, v_corto, left(v_nombre, 120),
        v_codigo, 'por_confirmar', 'por_revisar', true
      )
      returning id into v_persona_id;

      v_personas_nuevas := v_personas_nuevas + 1;
    end if;

    insert into public.asistencia_marcaciones (
      empresa_id,
      persona_id,
      fecha,
      hora,
      origen,
      importacion_id,
      id_externo,
      tipo_original,
      terminal,
      registrado_por
    ) values (
      p_empresa_id,
      v_persona_id,
      v_fecha,
      v_hora,
      'huellero',
      p_lote_id,
      v_id_externo,
      v_tipo_original,
      v_terminal,
      null
    )
    on conflict do nothing;

    get diagnostics v_filas_ins = row_count;
    if v_filas_ins > 0 then
      v_insertadas := v_insertadas + 1;
    else
      v_repetidas := v_repetidas + 1;
    end if;

    if not (v_fecha = any(v_fechas)) then
      v_fechas := array_append(v_fechas, v_fecha);
    end if;
  end loop;

  update public.asistencia_importaciones
     set filas           = v_recibidas,
         insertadas      = v_insertadas,
         repetidas       = v_repetidas,
         personas_nuevas = v_personas_nuevas
   where id = p_lote_id
     and empresa_id = p_empresa_id;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    p_empresa_id,
    'asistencia_importaciones',
    p_lote_id,
    'sinot_recepcion_marcaciones',
    null,
    jsonb_build_object(
      'agente', v_agente,
      'recibidas', v_recibidas,
      'insertadas', v_insertadas,
      'repetidas', v_repetidas,
      'personas_nuevas', v_personas_nuevas,
      'errores', jsonb_array_length(v_errores)
    ),
    null
  );

  if coalesce(p_procesar_automatico, true)
     and coalesce(cardinality(v_fechas), 0) > 0
     and exists (select 1 from public.sinot_configuracion c where c.empresa_id = p_empresa_id) then
    for v_f in
      select distinct u.f from unnest(v_fechas) as u(f) order by u.f
    loop
      perform public.sinot_procesar(p_empresa_id, v_f);
    end loop;
  end if;

  return jsonb_build_object(
    'ok', true,
    'lote_id', p_lote_id,
    'recibidas', v_recibidas,
    'insertadas', v_insertadas,
    'repetidas', v_repetidas,
    'personas_nuevas', v_personas_nuevas,
    'errores', v_errores
  );
end;
$$;

revoke all on function public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean, text)
  from public, anon, authenticated;
grant execute on function public.sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean, text)
  to service_role;
