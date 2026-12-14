-- =========================================================
-- SIMON v1.4: lo que el Sprint 6 pide para la pantalla (T04, T07, T09, T10).
--
--   1. Prioridad en cuatro niveles (T04): crítica, alta, media, programada.
--      La pantalla recibe prioridad_nivel; prioridad sigue en normal/urgente
--      para la pantalla actual. Mientras los casos usen normal/urgente,
--      urgente es alta y normal es media. Los servicios manuales ya aceptan
--      los cuatro niveles.
--   2. Estados visibles (T07): estado_codigo y estado_texto. Sin técnico,
--      Programado, Atendiendo, Espera de repuesto, Cotizado, Espera de
--      respuesta y Terminado (otros motivos de espera: En espera).
--   3. Motivo de espera nuevo "Respuesta del cliente" en cada empresa.
--   4. Alias de cada servicio (T07): tipos_servicio.alias. La TV muestra el
--      alias (servicio_alias) y la PC el nombre completo (servicio_nombre).
--   5. simon_comparar_fuentes (T10): compara lo que muestran la pantalla
--      manual y la de RP-TECH, y dice qué servicios manuales faltan
--      registrar en RP-TECH antes de cambiar el monitor.
--
-- SOLO AGREGA, salvo la lista de prioridades de simon_servicios_manuales,
-- que se amplía. No cambia ni borra datos. Reversa en
-- docs/reversa/20261214120000_simon_v14.sql.
-- =========================================================

-- ---------------------------------------------------------
-- Prioridad: nivel y orden
-- ---------------------------------------------------------
create or replace function public.simon_nivel_prioridad(p text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p when 'urgente' then 'alta' when 'normal' then 'media' else p end
$$;

create or replace function public.simon_rango_prioridad(p text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case public.simon_nivel_prioridad(p)
           when 'critica' then 1 when 'alta' then 2 when 'media' then 3 when 'programada' then 4 else 3 end
$$;

alter table public.simon_servicios_manuales drop constraint simon_servicios_manuales_prioridad_check;
alter table public.simon_servicios_manuales add constraint simon_servicios_manuales_prioridad_check
  check (prioridad in ('normal', 'urgente', 'critica', 'alta', 'media', 'programada'));

-- ---------------------------------------------------------
-- Estados visibles
-- ---------------------------------------------------------
create or replace function public.simon_estado_texto(p_codigo text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_codigo
           when 'sin_tecnico'      then 'Sin técnico'
           when 'programado'       then 'Programado'
           when 'atendiendo'       then 'Atendiendo'
           when 'espera_repuesto'  then 'Espera de repuesto'
           when 'cotizado'         then 'Cotizado'
           when 'espera_respuesta' then 'Espera de respuesta'
           when 'terminado'        then 'Terminado'
           when 'en_espera'        then 'En espera'
         end
$$;

-- ---------------------------------------------------------
-- Motivo de espera "Respuesta del cliente"
-- ---------------------------------------------------------
create or replace function public.crear_motivo_respuesta_cliente(p_empresa uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.motivos_espera (empresa_id, nombre, orden)
  values (p_empresa, 'Respuesta del cliente', 3)
  on conflict (empresa_id, nombre) do nothing;
$$;
revoke execute on function public.crear_motivo_respuesta_cliente(uuid) from public, anon, authenticated;

create or replace function public.empresas_crear_motivo_respuesta_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_motivo_respuesta_cliente(new.id);
  return new;
end;
$$;
revoke execute on function public.empresas_crear_motivo_respuesta_trg() from public, anon, authenticated;

-- Después de empresas_crear_catalogos (los triggers corren por nombre).
create trigger empresas_crear_motivo_respuesta
  after insert on public.empresas
  for each row execute function public.empresas_crear_motivo_respuesta_trg();

select public.crear_motivo_respuesta_cliente(id) from public.empresas;

-- ---------------------------------------------------------
-- Alias de los servicios
-- ---------------------------------------------------------
alter table public.tipos_servicio
  add column alias text check (alias is null or char_length(btrim(alias)) between 1 and 12);

-- Alias de las decisiones del Sprint 6 para los nombres conocidos.
create or replace function public.alias_servicio_defecto(p_nombre text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case lower(btrim(p_nombre))
           when 'inspección y diagnóstico' then 'Diag.'
           when 'diagnóstico'              then 'Diag.'
           when 'mantenimiento general'    then 'Mant.'
           when 'mantenimiento'            then 'Mant.'
           when 'entrenamiento técnico'    then 'Capac.'
           when 'capacitación'             then 'Capac.'
           when 'perfilación de color'     then 'Perfil.'
           when 'perfilación'              then 'Perfil.'
           when 'reparación'               then 'Repar.'
           when 'instalación'              then 'Inst.'
           when 'activación'               then 'Activ.'
         end
$$;

create or replace function public.tipos_servicio_alias_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.alias is null then
    new.alias := public.alias_servicio_defecto(new.nombre);
  end if;
  return new;
end;
$$;
revoke execute on function public.tipos_servicio_alias_trg() from public, anon, authenticated;

create trigger tipos_servicio_alias
  before insert on public.tipos_servicio
  for each row execute function public.tipos_servicio_alias_trg();

update public.tipos_servicio set alias = public.alias_servicio_defecto(nombre) where alias is null;

-- ---------------------------------------------------------
-- Vista "Servicios de hoy" v1.4
--    Mismo texto que en 20261214100000 (v1.3), salvo lo marcado con "v1.4".
-- ---------------------------------------------------------
create or replace function public.simon_vista_programacion(p_pantalla text, p_fecha date default null, p_fuente text default null)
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
           or (c.estado = 'programado' and u.fecha_programada > v_fecha))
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
$$;
revoke execute on function public.simon_vista_programacion(text, date, text) from public, anon;
grant execute on function public.simon_vista_programacion(text, date, text) to authenticated;

-- ---------------------------------------------------------
-- T10: comparar la pantalla manual con la de RP-TECH
-- ---------------------------------------------------------
-- Nombre de cliente para comparar: sin tildes, sin S.A.C./E.I.R.L./S.R.L./S.A.
-- y solo letras y números.
create or replace function public.simon_normalizar_cliente(p text)
returns text
language sql
stable
set search_path = ''
as $$
  select btrim(regexp_replace(
           regexp_replace(lower(extensions.unaccent('extensions.unaccent'::regdictionary, coalesce(p, ''))),
                          '\m(s\.?\s?a\.?\s?c|e\.?\s?i\.?\s?r\.?\s?l|s\.?\s?r\.?\s?l|s\.?\s?a)\.?\M', ' ', 'g'),
           '[^a-z0-9]+', ' ', 'g'))
$$;

-- Lo que la coordinación revisa antes de cambiar el monitor (T10). Un
-- servicio manual coincide con uno de RP-TECH si el cliente es el mismo
-- (o uno contiene al otro). Solo superadmin, gerente y coordinador.
create or replace function public.simon_comparar_fuentes(p_pantalla text, p_fecha date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_manual  jsonb;
  v_rptech  jsonb;
  v_res     jsonb;
begin
  if not public.simon_puede_leer(v_empresa) then
    raise exception 'No tienes permiso para comparar las pantallas' using errcode = '42501';
  end if;
  v_manual := public.simon_vista_programacion(p_pantalla, p_fecha, 'manual');
  v_rptech := public.simon_vista_programacion(p_pantalla, p_fecha, 'rptech');

  with m as (
    select x, public.simon_normalizar_cliente(x ->> 'cliente') as k
    from jsonb_array_elements(v_manual -> 'servicios') x
  ),
  r as (
    select x, public.simon_normalizar_cliente(x ->> 'cliente') as k
    from jsonb_array_elements(v_rptech -> 'servicios') x
  ),
  pares as (
    select m.x as mx, (
             select r.x from r
             where r.k <> '' and m.k <> ''
               and (r.k = m.k or (length(m.k) >= 4 and r.k like '%' || m.k || '%')
                    or (length(r.k) >= 4 and m.k like '%' || r.k || '%'))
             order by (r.k = m.k) desc, abs(coalesce((r.x ->> 'fecha')::date, current_date)
                                            - coalesce((m.x ->> 'fecha')::date, current_date))
             limit 1) as rx
    from m
  ),
  resumen as (
    select
      coalesce(jsonb_agg(jsonb_build_object(
        'cliente', mx ->> 'cliente', 'fecha', mx -> 'fecha', 'servicio', mx ->> 'servicio_nombre',
        'estado_texto', mx ->> 'estado_texto', 'prioridad_nivel', mx ->> 'prioridad_nivel'))
        filter (where rx is null), '[]') as faltan,
      coalesce(jsonb_agg(jsonb_build_object(
        'cliente', mx ->> 'cliente', 'numero_orden', rx ->> 'numero_orden',
        'manual', jsonb_build_object('fecha', mx -> 'fecha', 'estado_texto', mx ->> 'estado_texto'),
        'rptech', jsonb_build_object('fecha', rx -> 'fecha', 'estado_texto', rx ->> 'estado_texto'),
        'diferencias', to_jsonb(array_remove(array[
            case when mx -> 'fecha' is distinct from rx -> 'fecha' then 'fecha' end,
            case when mx ->> 'estado_codigo' is distinct from rx ->> 'estado_codigo' then 'estado' end,
            case when mx ->> 'tecnico' is distinct from rx ->> 'tecnico' then 'tecnico' end], null))))
        filter (where rx is not null), '[]') as coinciden
    from pares
  ),
  solo_rptech as (
    select coalesce(jsonb_agg(jsonb_build_object(
             'cliente', r.x ->> 'cliente', 'numero_orden', r.x ->> 'numero_orden', 'fecha', r.x -> 'fecha',
             'estado_texto', r.x ->> 'estado_texto')), '[]') as lista
    from r
    where not exists (select 1 from pares p where p.rx = r.x)
  )
  select jsonb_build_object(
           'fecha', v_manual -> 'fecha',
           'resumen', jsonb_build_object(
             'manuales', jsonb_array_length(v_manual -> 'servicios'),
             'rptech', jsonb_array_length(v_rptech -> 'servicios'),
             'coinciden', jsonb_array_length(re.coinciden),
             'faltan_en_rptech', jsonb_array_length(re.faltan),
             'solo_en_rptech', jsonb_array_length(so.lista),
             'con_diferencias', (select count(*) from jsonb_array_elements(re.coinciden) c
                                 where jsonb_array_length(c -> 'diferencias') > 0)),
           'iguales', jsonb_array_length(re.faltan) = 0 and jsonb_array_length(so.lista) = 0
                      and not exists (select 1 from jsonb_array_elements(re.coinciden) c
                                      where jsonb_array_length(c -> 'diferencias') > 0),
           'faltan_en_rptech', re.faltan,
           'solo_en_rptech', so.lista,
           'coinciden', re.coinciden)
  into v_res
  from resumen re, solo_rptech so;

  return v_res;
end;
$$;
revoke execute on function public.simon_comparar_fuentes(text, date) from public, anon;
grant execute on function public.simon_comparar_fuentes(text, date) to authenticated;
