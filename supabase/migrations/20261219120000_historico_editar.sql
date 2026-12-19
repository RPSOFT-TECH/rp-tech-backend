-- =========================================================
-- RPT-S4: corregir un reporte histórico desde RP-TECH
--
-- Hasta ahora el reporte en papel entraba cerrado: solo se podía
-- vincular. Coordinación necesita corregir lo que la lectura dejó mal
-- o vacío (por ejemplo, la dirección que está en el papel y no se leyó).
--
-- Reglas:
--   - Solo el Gerente, el Coordinador y el superadmin de la empresa,
--     y solo con public.editar_historico (nadie escribe en la tabla).
--   - Solo los datos leídos del papel; vínculos, escaneo y datos de
--     SIREP no se tocan por aquí.
--   - Cada cambio queda en "ediciones" (campo, antes, después, quién y
--     cuándo). Lo que envió SIREP sigue en datos_originales.
--   - Reimportar desde SIREP responde "ya_existia" y no pisa nada.
-- Esta migración solo agrega: no borra datos.
-- =========================================================

alter table public.reportes_historicos
  add column editado_por uuid references public.perfiles (id) on delete set null,
  add column editado_en  timestamptz,
  add column ediciones   jsonb not null default '[]'::jsonb;

comment on column public.reportes_historicos.ediciones is
  'Correcciones hechas en RP-TECH: [{campo, antes, despues, por, en}], la más reciente al final.';

-- Datos del papel que se pueden corregir (los mismos de la importación).
create or replace function public.historico_campos_editables()
returns text[]
language sql
immutable
set search_path = ''
as $$
  select array[
    'numero_talonario', 'fecha', 'cliente_texto', 'equipo_texto', 'tecnico_texto',
    'direccion_texto', 'contacto_texto', 'telefono_texto', 'motivo',
    'estado_equipo', 'ultimo_mantenimiento', 'limpieza', 'estado_cabezales',
    'sistema_proteccion', 'sistema_proteccion_otro', 'tinta',
    'voltaje_ln', 'voltaje_lt', 'voltaje_nt', 'operador',
    'procedimiento', 'conclusion', 'recomendaciones', 'resultado', 'requerimiento',
    'hora_llegada', 'hora_salida', 'horas', 'garantia', 'facturado',
    'firma_operador_presente', 'firma_cliente_presente'
  ]
$$;

-- Misma función de 20261218110000, más la excepción de la edición.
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
  -- Corrección desde RP-TECH: solo dentro de editar_historico.
  if current_setting('rptech.editando_historico', true) = 'si' then
    v_libres := v_libres || public.historico_campos_editables()
                         || array['editado_por', 'editado_en', 'ediciones'];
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
-- editar_historico(reporte, cambios)
-- cambios: {"campo": valor, ...}; valor null o "" vacía el campo.
-- Devuelve el reporte actualizado.
-- ---------------------------------------------------------
create or replace function public.editar_historico(p_reporte uuid, p_cambios jsonb)
returns public.reportes_historicos
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_h public.reportes_historicos;
  v_n public.reportes_historicos;
  v_campo text;
  v_valor jsonb;
  v_limpio jsonb := '{}'::jsonb;
  v_ediciones jsonb := '[]'::jsonb;
  v_antes jsonb;
  v_despues jsonb;
begin
  if p_cambios is null or jsonb_typeof(p_cambios) <> 'object' then
    raise exception 'Los cambios deben ser un objeto' using errcode = '22023';
  end if;

  select * into v_h from public.reportes_historicos where id = p_reporte;
  if v_h.id is null then
    raise exception 'Reporte histórico no encontrado' using errcode = 'P0002';
  end if;
  if not (public.puede_ver_empresa(v_h.empresa_id)
          and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador'))) then
    raise exception 'Solo el Gerente o el Coordinador de la empresa corrigen reportes históricos' using errcode = '42501';
  end if;

  -- Solo campos del papel; el texto vacío cuenta como sin dato.
  for v_campo, v_valor in select * from jsonb_each(p_cambios) loop
    if not v_campo = any (public.historico_campos_editables()) then
      raise exception 'El campo % no se puede corregir', v_campo using errcode = '22023';
    end if;
    if jsonb_typeof(v_valor) = 'string' and btrim(v_valor #>> '{}') = '' then
      v_valor := 'null'::jsonb;
    elsif jsonb_typeof(v_valor) = 'string' then
      v_valor := to_jsonb(btrim(v_valor #>> '{}'));
    end if;
    v_limpio := v_limpio || jsonb_build_object(v_campo, v_valor);
  end loop;

  -- La conversión de tipos valida fechas, horas y números (22007, 22P02...).
  v_n := jsonb_populate_record(v_h, v_limpio);

  for v_campo in select jsonb_object_keys(v_limpio) loop
    v_antes := to_jsonb(v_h) -> v_campo;
    v_despues := to_jsonb(v_n) -> v_campo;
    if v_antes is distinct from v_despues then
      v_ediciones := v_ediciones || jsonb_build_array(jsonb_build_object(
        'campo', v_campo, 'antes', v_antes, 'despues', v_despues,
        'por', auth.uid(), 'en', now()));
    end if;
  end loop;

  if jsonb_array_length(v_ediciones) = 0 then
    return v_h;
  end if;

  perform set_config('rptech.editando_historico', 'si', true);
  update public.reportes_historicos set
    numero_talonario = v_n.numero_talonario, fecha = v_n.fecha,
    cliente_texto = v_n.cliente_texto, equipo_texto = v_n.equipo_texto, tecnico_texto = v_n.tecnico_texto,
    direccion_texto = v_n.direccion_texto, contacto_texto = v_n.contacto_texto,
    telefono_texto = v_n.telefono_texto, motivo = v_n.motivo,
    estado_equipo = v_n.estado_equipo, ultimo_mantenimiento = v_n.ultimo_mantenimiento,
    limpieza = v_n.limpieza, estado_cabezales = v_n.estado_cabezales,
    sistema_proteccion = v_n.sistema_proteccion, sistema_proteccion_otro = v_n.sistema_proteccion_otro,
    tinta = v_n.tinta, voltaje_ln = v_n.voltaje_ln, voltaje_lt = v_n.voltaje_lt, voltaje_nt = v_n.voltaje_nt,
    operador = v_n.operador, procedimiento = v_n.procedimiento, conclusion = v_n.conclusion,
    recomendaciones = v_n.recomendaciones, resultado = v_n.resultado, requerimiento = v_n.requerimiento,
    hora_llegada = v_n.hora_llegada, hora_salida = v_n.hora_salida, horas = v_n.horas,
    garantia = coalesce(v_n.garantia, 'sin_dato'), facturado = coalesce(v_n.facturado, 'sin_dato'),
    firma_operador_presente = v_n.firma_operador_presente, firma_cliente_presente = v_n.firma_cliente_presente,
    editado_por = auth.uid(), editado_en = now(),
    ediciones = v_h.ediciones || v_ediciones
  where id = p_reporte
  returning * into v_n;
  perform set_config('rptech.editando_historico', '', true);
  return v_n;
end;
$$;

revoke execute on function public.editar_historico(uuid, jsonb) from public, anon;
grant execute on function public.editar_historico(uuid, jsonb) to authenticated;
revoke execute on function public.historico_campos_editables() from public, anon;
grant execute on function public.historico_campos_editables() to authenticated;
