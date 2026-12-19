-- =========================================================
-- RPT-S4: corregir los repuestos de un reporte histórico
--
-- Complementa 20261219120000_historico_editar. El papel no siempre
-- marca Venta, Descarte o Garantía: ahora el tipo puede quedar sin
-- marcar (null). La lista se reemplaza completa con
-- public.editar_historico_repuestos y el cambio queda en "ediciones"
-- (campo "repuestos", con la lista anterior y la nueva).
-- Esta migración solo agrega: no borra datos.
-- =========================================================

alter table public.repuestos_historicos alter column tipo drop not null;

comment on column public.repuestos_historicos.tipo is
  'venta, descarte o garantia; null si el papel no lo marca.';

-- Misma función de 20261116100000, más la excepción de la edición.
create or replace function public.historico_repuestos_cerrados()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Se escriben dentro de importar_historico o de editar_historico_repuestos.
  if tg_op = 'INSERT' and (current_setting('rptech.importando_historico', true) = 'si'
                           or current_setting('rptech.editando_historico', true) = 'si') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    raise exception 'El reporte histórico está cerrado: no se agregan repuestos' using errcode = '42501';
  end if;
  raise exception 'El reporte histórico está cerrado: sus repuestos no cambian' using errcode = '42501';
end;
$$;

-- ---------------------------------------------------------
-- editar_historico_repuestos(reporte, repuestos)
-- repuestos: [{codigo?, descripcion, cantidad, tipo?}, ...] en orden.
-- Reemplaza la lista completa. Devuelve el reporte.
-- ---------------------------------------------------------
create or replace function public.editar_historico_repuestos(p_reporte uuid, p_repuestos jsonb)
returns public.reportes_historicos
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_h public.reportes_historicos;
  v_item jsonb;
  v_nueva jsonb := '[]'::jsonb;
  v_antes jsonb;
  v_desc text;
  v_cod text;
  v_tipo text;
  v_cant numeric;
begin
  if p_repuestos is null or jsonb_typeof(p_repuestos) <> 'array' then
    raise exception 'Los repuestos deben ser una lista' using errcode = '22023';
  end if;

  select * into v_h from public.reportes_historicos where id = p_reporte;
  if v_h.id is null then
    raise exception 'Reporte histórico no encontrado' using errcode = 'P0002';
  end if;
  if not (public.puede_ver_empresa(v_h.empresa_id)
          and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador'))) then
    raise exception 'Solo el Gerente o el Coordinador de la empresa corrigen reportes históricos' using errcode = '42501';
  end if;

  -- Normaliza y valida cada fila.
  for v_item in select * from jsonb_array_elements(p_repuestos) loop
    v_desc := nullif(btrim(coalesce(v_item ->> 'descripcion', '')), '');
    v_cod := nullif(btrim(coalesce(v_item ->> 'codigo', '')), '');
    v_tipo := nullif(btrim(coalesce(v_item ->> 'tipo', '')), '');
    if v_desc is null then
      raise exception 'Cada repuesto necesita una descripción' using errcode = '22023';
    end if;
    begin
      v_cant := (v_item ->> 'cantidad')::numeric;
    exception when others then
      raise exception 'La cantidad de "%" no es un número', v_desc using errcode = '22023';
    end;
    if v_cant is null or v_cant <= 0 then
      raise exception 'La cantidad de "%" debe ser mayor que cero', v_desc using errcode = '22023';
    end if;
    if v_tipo is not null and v_tipo not in ('venta', 'descarte', 'garantia') then
      raise exception 'El tipo de "%" debe ser venta, descarte, garantía o sin marcar', v_desc using errcode = '22023';
    end if;
    v_nueva := v_nueva || jsonb_build_array(jsonb_build_object(
      'codigo', v_cod, 'descripcion', v_desc, 'cantidad', v_cant, 'tipo', v_tipo));
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object(
           'codigo', codigo, 'descripcion', descripcion, 'cantidad', cantidad, 'tipo', tipo) order by orden), '[]'::jsonb)
    into v_antes
    from public.repuestos_historicos where reporte_historico_id = p_reporte;

  if v_antes = v_nueva then
    return v_h;
  end if;

  perform set_config('rptech.editando_historico', 'si', true);
  delete from public.repuestos_historicos where reporte_historico_id = p_reporte;
  insert into public.repuestos_historicos (empresa_id, reporte_historico_id, orden, codigo, descripcion, cantidad, tipo)
  select v_h.empresa_id, p_reporte, e.n, e.v ->> 'codigo', e.v ->> 'descripcion', (e.v ->> 'cantidad')::numeric, e.v ->> 'tipo'
  from jsonb_array_elements(v_nueva) with ordinality as e(v, n);

  update public.reportes_historicos set
    editado_por = auth.uid(), editado_en = now(),
    ediciones = ediciones || jsonb_build_array(jsonb_build_object(
      'campo', 'repuestos', 'antes', v_antes, 'despues', v_nueva, 'por', auth.uid(), 'en', now()))
  where id = p_reporte
  returning * into v_h;
  perform set_config('rptech.editando_historico', '', true);
  return v_h;
end;
$$;

revoke execute on function public.editar_historico_repuestos(uuid, jsonb) from public, anon;
grant execute on function public.editar_historico_repuestos(uuid, jsonb) to authenticated;
