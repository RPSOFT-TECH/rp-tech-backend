-- =========================================================
-- SIMON-S2-T04: vista "Servicios de hoy".
--
-- simon_vista_programacion(p_pantalla, p_fecha) devuelve el JSON del
-- contrato (docs/contrato-vistas-simon.md): indicadores y la lista ya
-- ordenada y numerada. Une los servicios de RP-TECH y los manuales según
-- simon_configuracion.fuente_servicios.
--
-- SOLO AGREGA una función; solo lee RP-TECH.
--
-- Qué entra en la lista:
--   - visitas con fecha programada ese día (programado, atendiendo y
--     terminado);
--   - casos sin técnico (por programar) y en espera, de cualquier fecha.
--   Cerrados y anulados nunca. Visitas de otros días, no.
--
-- Estados RP-TECH -> SIMON:
--   por_programar -> sin_tecnico   programado -> programado
--   en_atencion   -> atendiendo    en_espera  -> en_espera (con motivo)
--   atendido      -> terminado
--
-- Indicadores:
--   servicios_hoy  visitas del día en la lista + casos sin técnico
--   urgentes       prioridad urgente sin terminar
--   atendiendo     en atención ahora
--   sin_tecnico    casos sin técnico
--   por_llamar     atendidos que esperan la llamada de posventa (de
--                  cualquier fecha; no hace falta que estén en la lista)
--
-- Orden: urgentes primero; luego los que tienen hora, por hora; luego los
-- que no tienen hora, por fecha; terminados al final. "n" es el
-- correlativo (1, 2, 3...), no el número de caso.
--
-- La llaman la pantalla dueña de p_pantalla y quien lee el módulo
-- (superadmin, gerente y coordinador, para la vista previa).
-- =========================================================

create or replace function public.simon_vista_programacion(p_pantalla text, p_fecha date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_fecha    date := coalesce(p_fecha, (now() at time zone 'America/Lima')::date);
  v_pantalla uuid;
  v_fuente   text;
  v_nombres  jsonb;
  v_res      jsonb;
begin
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

  select c.fuente_servicios, c.nombres_servicio into v_fuente, v_nombres
  from public.simon_configuracion c where c.empresa_id = v_empresa;
  v_fuente  := coalesce(v_fuente, 'ambas');
  v_nombres := coalesce(v_nombres, '{}'::jsonb);

  with rptech as (
    select 'rptech'::text                                         as origen,
           c.numero                                               as numero_orden,
           cl.razon_social                                        as cliente,
           m.nombre                                               as modalidad,
           coalesce(m.remota, false)                              as remota,
           ts.nombre                                              as tipo_servicio,
           l.nombre                                               as maquina,
           case when c.estado = 'por_programar' then null else u.tecnico_id end as tecnico_perfil,
           case when c.estado = 'por_programar' then null else u.acompanante_id end as acompanante_perfil,
           coalesce(u.fecha_programada, (c.creado_en at time zone 'America/Lima')::date) as fecha,
           -- Sin técnico y en espera van sin hora (se ordenan por fecha).
           case when c.estado in ('por_programar', 'en_espera') then null else u.hora_programada end as hora,
           'normal'::text                                         as prioridad,
           case c.estado
             when 'por_programar' then 'sin_tecnico'
             when 'programado'    then 'programado'
             when 'en_atencion'   then 'atendiendo'
             when 'en_espera'     then 'en_espera'
             when 'atendido'      then 'terminado'
           end                                                    as estado,
           case when c.estado = 'en_espera' then me.nombre end    as motivo_espera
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
           or (c.estado in ('programado', 'en_atencion', 'atendido') and u.fecha_programada = v_fecha))
  ),
  manuales as (
    select 'manual'::text                                         as origen,
           null::text                                             as numero_orden,
           coalesce(cl.razon_social, s.cliente_texto)             as cliente,
           m.nombre                                               as modalidad,
           coalesce(m.remota, false)                              as remota,
           ts.nombre                                              as tipo_servicio,
           l.nombre                                               as maquina,
           s.tecnico_id                                           as tecnico_persona,
           s.acompanante_id                                       as acompanante_persona,
           s.fecha,
           case when s.tecnico_id is null or s.estado = 'en_espera' then null else s.hora end as hora,
           s.prioridad,
           case when s.tecnico_id is null and s.estado = 'programado' then 'sin_tecnico' else s.estado end as estado,
           case when s.estado = 'en_espera' then me.nombre end    as motivo_espera
    from public.simon_servicios_manuales s
    left join public.clientes cl       on cl.id = s.cliente_id and cl.empresa_id = s.empresa_id
    left join public.modalidades m     on m.id = s.modalidad_id
    left join public.tipos_servicio ts on ts.id = s.tipo_servicio_id
    left join public.lineas_maquina l  on l.id = s.linea_id
    left join public.motivos_espera me on me.id = s.motivo_espera_id
    where v_fuente in ('manual', 'ambas')
      and s.empresa_id = v_empresa
      and (s.estado = 'en_espera'
           or (s.tecnico_id is null and s.estado = 'programado')
           or s.fecha = v_fecha)
  ),
  todos as (
    select r.origen, r.numero_orden, r.cliente, r.modalidad, r.remota, r.tipo_servicio, r.maquina,
           coalesce(pt.nombre_corto, nullif(split_part(btrim(tp.nombre_completo), ' ', 1), '')) as tecnico,
           coalesce(pa.nombre_corto, nullif(split_part(btrim(ap.nombre_completo), ' ', 1), '')) as acompanante,
           r.fecha, r.hora, r.prioridad, r.estado, r.motivo_espera
    from rptech r
    left join public.perfiles tp            on tp.id = r.tecnico_perfil
    left join public.asistencia_personas pt on pt.perfil_id = r.tecnico_perfil and pt.empresa_id = v_empresa
    left join public.perfiles ap            on ap.id = r.acompanante_perfil
    left join public.asistencia_personas pa on pa.perfil_id = r.acompanante_perfil and pa.empresa_id = v_empresa
    union all
    select s.origen, s.numero_orden, s.cliente, s.modalidad, s.remota, s.tipo_servicio, s.maquina,
           pt.nombre_corto, pa.nombre_corto,
           s.fecha, s.hora, s.prioridad, s.estado, s.motivo_espera
    from manuales s
    left join public.asistencia_personas pt on pt.id = s.tecnico_persona
    left join public.asistencia_personas pa on pa.id = s.acompanante_persona
  ),
  lista as (
    select t.*,
           row_number() over (
             order by (t.estado = 'terminado'),
                      (t.prioridad = 'urgente') desc,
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
             'servicios_hoy', count(*) filter (where estado = 'sin_tecnico' or (fecha = v_fecha and estado <> 'en_espera')),
             'urgentes',      count(*) filter (where prioridad = 'urgente' and estado <> 'terminado'),
             'atendiendo',    count(*) filter (where estado = 'atendiendo'),
             'sin_tecnico',   count(*) filter (where estado = 'sin_tecnico'),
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
                      'atencion', case
                                    when l.remota then 'remoto'
                                    when l.modalidad ilike '%nuestro local%' then 'local'
                                    else 'visita'
                                  end,
                      'servicio', coalesce(v_nombres ->> l.tipo_servicio, l.tipo_servicio),
                      'maquina', l.maquina,
                      'tecnico', l.tecnico,
                      'acompanante', l.acompanante,
                      'fecha', l.fecha,
                      'hora', to_char(l.hora, 'HH24:MI'),
                      'prioridad', l.prioridad,
                      'estado', l.estado,
                      'motivo_espera', l.motivo_espera
                    ) order by l.n)
             from lista l), '[]'::jsonb)
         )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_programacion(text, date) from public, anon;
grant execute on function public.simon_vista_programacion(text, date) to authenticated;
