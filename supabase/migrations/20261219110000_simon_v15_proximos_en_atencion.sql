-- ============================================================================
-- SIMON v1.5: "Próximos servicios" incluye los casos de RP-TECH en atención
-- con su visita en un día futuro.
--
-- Antes la rama rptech solo pasaba a "Próximos" los casos 'programado' con
-- fecha futura; un caso 'en_atencion' con visita futura (ej. OS-2026-00013
-- del 31/12) solo salía el día exacto de su fecha. La rama manual ya mostraba
-- todo servicio activo futuro. Solo cambia esa condición; 'proximo' ya queda
-- true para esos casos porque su fecha no es la del día pedido.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.simon_vista_programacion(p_pantalla text, p_fecha date DEFAULT NULL::date, p_fuente text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := public.empresa_actual();
  v_fecha    date := coalesce(p_fecha, (now() at time zone 'America/Lima')::date);
  v_pantalla uuid;
  v_fuente   text;
  v_nombres  jsonb;
  v_cotizacion uuid;
  v_repuesto   uuid;
  v_respuesta  uuid;
  v_res      jsonb;
begin
  -- v1.3: fuente pedida por el despliegue (manda sobre la de la empresa).
  if p_fuente is not null and p_fuente not in ('rptech', 'manual', 'ambas') then
    raise exception 'La fuente es rptech, manual o ambas' using errcode = '22023';
  end if;

  select p.id into v_pantalla
  from public.simon_pantallas p
  where p.empresa_id = v_empresa and p.codigo = p_pantalla;

  if v_pantalla is null then
    if public.tiene_rol('pantalla') or public.simon_puede_leer(v_empresa) then
      raise exception 'No existe la pantalla %', p_pantalla using errcode = 'P0002';
    end if;
    raise exception 'No tienes permiso para ver esta pantalla' using errcode = '42501';
  end if;
  if not (public.simon_es_mi_pantalla(v_pantalla) or public.simon_puede_leer(v_empresa)) then
    raise exception 'No tienes permiso para ver esta pantalla' using errcode = '42501';
  end if;

  select c.fuente_servicios, c.nombres_servicio, c.motivo_cotizacion_id into v_fuente, v_nombres, v_cotizacion
  from public.simon_configuracion c where c.empresa_id = v_empresa;
  v_fuente  := coalesce(p_fuente, v_fuente, 'ambas');
  v_nombres := coalesce(v_nombres, '{}'::jsonb);
  -- v1.4: motivos que se muestran como "Espera de repuesto" y "Espera de respuesta".
  select m.id into v_repuesto from public.motivos_espera m
  where m.empresa_id = v_empresa and m.nombre = 'Pieza o repuesto';
  select m.id into v_respuesta from public.motivos_espera m
  where m.empresa_id = v_empresa and m.nombre = 'Respuesta del cliente';

  with rptech as (
    select 'rptech'::text                                         as origen,
           c.numero                                               as numero_orden,
           cl.razon_social                                        as cliente,
           m.nombre                                               as modalidad,
           coalesce(m.remota, false)                              as remota,
           ts.nombre                                              as tipo_servicio,
           ts.alias                                               as servicio_alias,
           c.motivo_espera_id                                     as motivo_id,
           l.nombre                                               as maquina,
           case when c.estado = 'por_programar' then null else u.tecnico_id end as tecnico_perfil,
           case when c.estado = 'por_programar' then null else u.acompanante_id end as acompanante_perfil,
           coalesce(u.fecha_programada, (c.creado_en at time zone 'America/Lima')::date) as fecha,
           -- Sin técnico y en espera van sin hora (se ordenan por fecha).
           case when c.estado in ('por_programar', 'en_espera') then null else u.hora_programada end as hora,
           c.prioridad                                            as prioridad,
           case c.estado
             when 'por_programar' then 'sin_tecnico'
             when 'programado'    then 'programado'
             when 'en_atencion'   then 'atendiendo'
             -- v1.2: en espera por la cotización -> cotizar.
             when 'en_espera'     then case when v_cotizacion is not null and c.motivo_espera_id = v_cotizacion
                                         then 'cotizar' else 'en_espera' end
             when 'atendido'      then 'terminado'
           end                                                    as estado,
           case when c.estado = 'en_espera' then me.nombre end    as motivo_espera,
           public.ubicacion_sede(c.sede_id)                       as ubicacion,
           -- v1.3: visita programada para otro día (solo para "Próximos").
           not coalesce(c.estado in ('por_programar', 'en_espera')
                        or (c.estado in ('programado', 'en_atencion', 'atendido') and u.fecha_programada = v_fecha),
                        false)                                    as proximo
    from public.casos c
    left join lateral (
      select r.fecha_programada, r.hora_programada, r.tecnico_id,
             coalesce(r.acompanante_id, r.tecnico_adjunto_id) as acompanante_id
      from public.reportes r
      where r.caso_id = c.id
      order by r.numero_visita desc
      limit 1
    ) u on true
    left join public.clientes cl       on cl.id = c.cliente_id and cl.empresa_id = c.empresa_id
    left join public.modalidades m     on m.id = c.modalidad_id
    left join public.tipos_servicio ts on ts.id = c.tipo_servicio_id
    left join public.equipos e         on e.id = c.equipo_id
    left join public.lineas_maquina l  on l.id = e.linea_id
    left join public.motivos_espera me on me.id = c.motivo_espera_id
    where v_fuente in ('rptech', 'ambas')
      and c.empresa_id = v_empresa
      and (c.estado in ('por_programar', 'en_espera')
           or (c.estado in ('programado', 'en_atencion', 'atendido') and u.fecha_programada = v_fecha)
           -- v1.3: visitas programadas de los próximos días.
           -- v1.5: también los casos en atención con su visita en otro día futuro
           -- (igual que la rama manual: todo caso activo con fecha futura va a "Próximos").
           or (c.estado in ('programado', 'en_atencion') and u.fecha_programada > v_fecha))
  ),
  manuales as (
    select 'manual'::text                                         as origen,
           null::text                                             as numero_orden,
           coalesce(cl.razon_social, s.cliente_texto)             as cliente,
           m.nombre                                               as modalidad,
           coalesce(m.remota, false)                              as remota,
           ts.nombre                                              as tipo_servicio,
           ts.alias                                               as servicio_alias,
           s.motivo_espera_id                                     as motivo_id,
           l.nombre                                               as maquina,
           s.tecnico_id                                           as tecnico_persona,
           s.acompanante_id                                       as acompanante_persona,
           s.fecha,
           case when s.tecnico_id is null or s.estado = 'en_espera' then null else s.hora end as hora,
           s.prioridad,
           case when s.tecnico_id is null and s.estado = 'programado' then 'sin_tecnico'
                when s.estado = 'en_espera' and v_cotizacion is not null and s.motivo_espera_id = v_cotizacion then 'cotizar'
                else s.estado end as estado,
           case when s.estado = 'en_espera' then me.nombre end    as motivo_espera,
           -- Manual: la ciudad elegida (v1.3) o la de la dirección principal del cliente.
           coalesce(ci.nombre,
                    (select public.ubicacion_sede(sd.id) from public.sedes sd
                      where sd.cliente_id = s.cliente_id and sd.principal limit 1)) as ubicacion,
           -- v1.3: con fecha futura o sin fecha (por agendar), solo para "Próximos".
           not coalesce(s.estado = 'en_espera'
                        or (s.tecnico_id is null and s.estado = 'programado')
                        or s.fecha = v_fecha,
                        false)                                    as proximo
    from public.simon_servicios_manuales s
    left join public.clientes cl       on cl.id = s.cliente_id and cl.empresa_id = s.empresa_id
    left join public.modalidades m     on m.id = s.modalidad_id
    left join public.tipos_servicio ts on ts.id = s.tipo_servicio_id
    left join public.lineas_maquina l  on l.id = s.linea_id
    left join public.motivos_espera me on me.id = s.motivo_espera_id
    left join public.ciudades ci       on ci.id = s.ciudad_id and ci.empresa_id = s.empresa_id
    where v_fuente in ('manual', 'ambas')
      and s.empresa_id = v_empresa
      and (s.estado = 'en_espera'
           or (s.tecnico_id is null and s.estado = 'programado')
           or s.fecha = v_fecha
           -- v1.3: programados de los próximos días y sin fecha.
           or (s.estado = 'programado' and (s.fecha > v_fecha or s.fecha is null)))
  ),
  todos as (
    select r.origen, r.numero_orden, r.cliente, r.modalidad, r.remota, r.tipo_servicio, r.servicio_alias, r.motivo_id, r.maquina,
           coalesce(pt.nombre_corto, nullif(split_part(btrim(tp.nombre_completo), ' ', 1), '')) as tecnico,
           coalesce(pa.nombre_corto, nullif(split_part(btrim(ap.nombre_completo), ' ', 1), '')) as acompanante,
           r.fecha, r.hora, r.prioridad, r.estado, r.motivo_espera, r.ubicacion, r.proximo
    from rptech r
    left join public.perfiles tp            on tp.id = r.tecnico_perfil
    left join public.asistencia_personas pt on pt.perfil_id = r.tecnico_perfil and pt.empresa_id = v_empresa
    left join public.perfiles ap            on ap.id = r.acompanante_perfil
    left join public.asistencia_personas pa on pa.perfil_id = r.acompanante_perfil and pa.empresa_id = v_empresa
    union all
    select s.origen, s.numero_orden, s.cliente, s.modalidad, s.remota, s.tipo_servicio, s.servicio_alias, s.motivo_id, s.maquina,
           pt.nombre_corto, pa.nombre_corto,
           s.fecha, s.hora, s.prioridad, s.estado, s.motivo_espera, s.ubicacion, s.proximo
    from manuales s
    left join public.asistencia_personas pt on pt.id = s.tecnico_persona
    left join public.asistencia_personas pa on pa.id = s.acompanante_persona
  ),
  lista as (
    select t.*,
           public.simon_nivel_prioridad(t.prioridad)              as nivel,
           -- v1.4: estado visible (decisiones del Sprint 6).
           case
             when t.estado = 'cotizar' then 'cotizado'
             when t.estado = 'en_espera' and v_repuesto is not null and t.motivo_id = v_repuesto then 'espera_repuesto'
             when t.estado = 'en_espera' and v_respuesta is not null and t.motivo_id = v_respuesta then 'espera_respuesta'
             else t.estado
           end                                                    as estado_codigo,
           row_number() over (
             -- v1.3: los próximos van después de todos los de hoy, por fecha (sin fecha al final).
             order by t.proximo,
                      case when t.proximo then t.fecha end nulls last,
                      (t.estado = 'terminado'),
                      -- v1.4: crítica, alta (urgente), media (normal), programada.
                      public.simon_rango_prioridad(t.prioridad),
                      (t.hora is null),
                      t.hora,
                      t.fecha,
                      t.cliente,
                      t.numero_orden
           ) as n
    from todos t
  ),
  indicadores as (
    select jsonb_build_object(
             'servicios_hoy', count(*) filter (where estado = 'sin_tecnico' or (fecha = v_fecha and estado not in ('en_espera', 'cotizar'))),
             'urgentes',      count(*) filter (where public.simon_rango_prioridad(prioridad) <= 2 and estado <> 'terminado'),
             -- v1.4
             'criticas',      count(*) filter (where public.simon_rango_prioridad(prioridad) = 1 and estado <> 'terminado'),
             'espera_repuesto',  count(*) filter (where estado_codigo = 'espera_repuesto'),
             'espera_respuesta', count(*) filter (where estado_codigo = 'espera_respuesta'),
             'atendiendo',    count(*) filter (where estado = 'atendiendo'),
             'sin_tecnico',   count(*) filter (where estado = 'sin_tecnico'),
             'por_cotizar',   count(*) filter (where estado = 'cotizar'),
             'por_llamar',
               (case when v_fuente in ('rptech', 'ambas')
                     then (select count(*) from public.casos c where c.empresa_id = v_empresa and c.estado = 'atendido')
                     else 0 end)
               + (case when v_fuente in ('manual', 'ambas')
                       then (select count(*) from public.simon_servicios_manuales s
                             where s.empresa_id = v_empresa and s.posventa_pendiente)
                       else 0 end)
           ) as datos
    from lista
    -- v1.3: los próximos no cambian los indicadores de hoy.
    where not proximo
  )
  select jsonb_build_object(
           'fecha', v_fecha,
           'fuente', v_fuente,
           'indicadores', (select datos from indicadores),
           'servicios', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'n', l.n,
                      'origen', l.origen,
                      'numero_orden', l.numero_orden,
                      'cliente', l.cliente,
                      'ubicacion', l.ubicacion,
                      'atencion', case
                                    when l.remota then 'remoto'
                                    when l.modalidad ilike '%nuestro local%' then 'local'
                                    else 'visita'
                                  end,
                      'servicio', coalesce(v_nombres ->> l.tipo_servicio, l.tipo_servicio),
                      -- v1.4: alias para la TV y nombre completo para la PC.
                      'servicio_alias', coalesce(l.servicio_alias, v_nombres ->> l.tipo_servicio, l.tipo_servicio),
                      'servicio_nombre', l.tipo_servicio,
                      'maquina', l.maquina,
                      'tecnico', l.tecnico,
                      'acompanante', l.acompanante,
                      'fecha', l.fecha,
                      'hora', to_char(l.hora, 'HH24:MI'),
                      -- prioridad sigue en normal/urgente para la pantalla actual; v1.4 agrega el nivel.
                      'prioridad', case when public.simon_rango_prioridad(l.prioridad) <= 2 then 'urgente' else 'normal' end,
                      'prioridad_nivel', l.nivel,
                      'estado', l.estado,
                      'estado_codigo', l.estado_codigo,
                      'estado_texto', public.simon_estado_texto(l.estado_codigo),
                      'motivo_espera', l.motivo_espera
                    ) order by l.n)
             from lista l), '[]'::jsonb)
         )
  into v_res;

  return v_res;
end;
$function$;
