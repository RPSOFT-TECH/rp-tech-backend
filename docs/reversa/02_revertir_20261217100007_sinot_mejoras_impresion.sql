-- ============================================================================
-- Reversión de 20261217100007_sinot_mejoras_impresion.sql (Paso 2 de 4)
-- Referencia del estado anterior: origin/main (20261217100004_sinot_impresion.sql).
-- Las columnas copias, intentos_impresion y ultimo_error_impresion ya existían
-- en 20261217100004, por lo que NO se eliminan.
-- ============================================================================

begin;

-- ---------------------------------------------------------
-- 1. Lista para el agente de recepción
-- ---------------------------------------------------------
create or replace function public.sinot_impresion_listar(p_empresa_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_empresa_id is null then
    raise exception 'p_empresa_id es obligatorio' using errcode = '22023';
  end if;

  return coalesce(
    (
      select jsonb_agg(
               jsonb_build_object(
                 'id', m.id,
                 'numero', m.numero,
                 'nombre_archivo', m.numero || '.pdf',
                 'ruta', m.pdf_ruta,
                 'sha256', m.pdf_sha256,
                 'copias', m.copias,
                 'persona', p.nombre_corto,
                 'validado_en', m.validado_en,
                 'intentos', m.intentos_impresion
               ) order by m.validado_en, m.numero
             )
        from public.sinot_memorandums m
        join public.asistencia_personas p
          on p.id = m.persona_id
       where m.empresa_id = p_empresa_id
         and m.estado = 'por_imprimir'
         and m.pdf_ruta is not null
         and m.pdf_sha256 is not null
         and m.pdf_ruta like p_empresa_id::text || '/%'
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.sinot_impresion_listar(uuid) from public, anon, authenticated;
grant execute on function public.sinot_impresion_listar(uuid) to service_role;

-- ---------------------------------------------------------
-- 2. Confirmar el resultado de la impresión
-- ---------------------------------------------------------
create or replace function public.sinot_impresion_confirmar(
  p_empresa_id uuid,
  p_memorandum_id uuid,
  p_resultado text,
  p_detalle text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m       public.sinot_memorandums;
  v_res     text := btrim(coalesce(p_resultado, ''));
  v_detalle text := nullif(btrim(coalesce(p_detalle, '')), '');
begin
  if p_empresa_id is null or p_memorandum_id is null then
    raise exception 'p_empresa_id y p_memorandum_id son obligatorios'
      using errcode = '22023';
  end if;
  if v_res not in ('impreso', 'error') then
    raise exception 'El resultado debe ser impreso o error' using errcode = '22023';
  end if;
  if v_res = 'error' and v_detalle is null then
    raise exception 'Indica el detalle del error de impresión' using errcode = '22023';
  end if;
  if v_detalle is not null and char_length(v_detalle) > 500 then
    raise exception 'El detalle no puede pasar de 500 caracteres' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_memorandums
   where id = p_memorandum_id
     and empresa_id = p_empresa_id
   for update;

  if not found then
    return jsonb_build_object('ok', false, 'error', 'no_encontrado');
  end if;
  if v_m.estado <> 'por_imprimir' then
    return jsonb_build_object(
      'ok', false,
      'error', 'estado_invalido',
      'estado', v_m.estado
    );
  end if;
  if v_m.pdf_ruta is null or v_m.pdf_sha256 is null
     or v_m.pdf_ruta not like p_empresa_id::text || '/%' then
    return jsonb_build_object('ok', false, 'error', 'sin_pdf');
  end if;

  if v_res = 'impreso' then
    update public.sinot_memorandums
       set estado                 = 'impreso',
           impreso_en             = now(),
           intentos_impresion     = intentos_impresion + 1,
           ultimo_error_impresion = null,
           actualizado_en         = now()
     where id = v_m.id
     returning * into v_m;
  else
    update public.sinot_memorandums
       set intentos_impresion     = intentos_impresion + 1,
           ultimo_error_impresion = v_detalle,
           actualizado_en         = now()
     where id = v_m.id
     returning * into v_m;
  end if;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_memorandums',
    v_m.id,
    case v_res when 'impreso' then 'memorandum_impreso' else 'memorandum_error_impresion' end,
    jsonb_build_object('estado', 'por_imprimir'),
    jsonb_build_object(
      'estado', v_m.estado,
      'resultado', v_res,
      'detalle', v_detalle,
      'intentos', v_m.intentos_impresion
    ),
    null
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'resultado', v_res,
    'impreso_en', v_m.impreso_en,
    'intentos', v_m.intentos_impresion
  );
end;
$$;

revoke all on function public.sinot_impresion_confirmar(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.sinot_impresion_confirmar(uuid, uuid, text, text)
  to service_role;


commit;
