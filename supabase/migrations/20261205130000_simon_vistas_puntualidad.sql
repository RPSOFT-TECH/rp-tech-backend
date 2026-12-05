-- =========================================================
-- SIMON-S2-T05: vistas de puntualidad (hoy, semana y mes).
--
-- Tres funciones que devuelven el JSON del contrato
-- (docs/contrato-vistas-simon.md), construidas sobre la regla de
-- asistencia de T03 (asistencia_calcular). Nunca exponen el tramo.
--
-- SOLO AGREGA funciones.
--
-- Reglas comunes (sección "Reglas de asistencia"):
--   - porcentaje = días a tiempo / (a tiempo + tardanza); falta, sin
--     registro, no aplica y pendiente no entran. Sin ingresos: null.
--   - porcentajes de varios días o personas: suma de a tiempo / suma de
--     ingresos, nunca el promedio de porcentajes. Redondeo al entero.
--   - semana de lunes a sábado; pertenece al mes que contiene su jueves.
--   - evolución mensual con los valores sin redondear, redondeada al final.
--   - fechas y horas de Lima.
--
-- Las llaman la pantalla (su rol) y quien lee el módulo (vista previa).
-- =========================================================

-- ---------------------------------------------------------
-- 1. Apoyo
-- ---------------------------------------------------------

-- Pantalla por código, si quien llama puede verla. Errores claros:
-- 42501 sin permiso, P0002 si no existe.
create or replace function public.simon_pantalla_permitida(p_pantalla text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_pantalla uuid;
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
  return v_pantalla;
end;
$$;

revoke execute on function public.simon_pantalla_permitida(text) from public, anon;
grant execute on function public.simon_pantalla_permitida(text) to authenticated;

-- Vista mensual (el contrato no recibe pantalla): la ve una pantalla
-- activa de la empresa o quien lee el módulo.
create or replace function public.simon_puede_ver_vistas(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.simon_puede_leer(p_empresa)
      or (public.tiene_rol('pantalla')
          and p_empresa = public.empresa_actual()
          and exists (select 1 from public.simon_pantallas p
                      where p.empresa_id = p_empresa and p.usuario_id = auth.uid() and p.activa))
$$;

revoke execute on function public.simon_puede_ver_vistas(uuid) from public, anon;
grant execute on function public.simon_puede_ver_vistas(uuid) to authenticated;

-- Porcentaje redondeado al entero; sin ingresos, null.
create or replace function public.simon_porcentaje(p_a_tiempo bigint, p_ingresos bigint)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case when coalesce(p_ingresos, 0) > 0 then round(100.0 * p_a_tiempo / p_ingresos)::integer end
$$;

-- Lunes de la semana de una fecha.
create or replace function public.simon_lunes(p_fecha date)
returns date
language sql
immutable
set search_path = ''
as $$
  select date_trunc('week', p_fecha)::date
$$;

-- Semanas (lunes a sábado) de un mes: las que tienen su jueves en el mes.
create or replace function public.simon_semanas_del_mes(p_anio integer, p_mes integer)
returns table (lunes date, sabado date)
language sql
immutable
set search_path = ''
as $$
  select l::date, l::date + 5
  from generate_series(public.simon_lunes(make_date(p_anio, p_mes, 1)),
                       make_date(p_anio, p_mes, 1) + interval '1 month',
                       interval '7 days') as l
  where extract(year from l::date + 3) = p_anio
    and extract(month from l::date + 3) = p_mes
  order by 1
$$;

-- ---------------------------------------------------------
-- 2. Puntualidad de hoy
-- ---------------------------------------------------------
create or replace function public.simon_vista_puntualidad_dia(p_pantalla text, p_fecha date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_ahora    timestamp := now() at time zone 'America/Lima';
  v_hoy      date := (now() at time zone 'America/Lima')::date;
  v_fecha    date := coalesce(p_fecha, (now() at time zone 'America/Lima')::date);
  v_lunes    date;
  v_cfg      public.asistencia_configuracion%rowtype;
  v_meta     text;
  v_res      jsonb;
begin
  perform public.simon_pantalla_permitida(p_pantalla);

  select * into v_cfg from public.asistencia_configuracion where empresa_id = v_empresa;
  select meta_texto into v_meta from public.simon_configuracion where empresa_id = v_empresa;
  v_lunes := public.simon_lunes(v_fecha);

  with semana as (
    -- Semana en curso hasta el día que se muestra.
    select a.*, p.nombre_mostrar, p.equipo_tecnico
    from public.asistencia_calcular(v_empresa, v_lunes, v_fecha, now()) a
    join public.asistencia_personas p on p.id = a.persona_id
  ),
  hoy as (
    select s.*,
           row_number() over (
             order by case s.estado
                        when 'a_tiempo' then 1 when 'tardanza' then 1
                        when 'pendiente' then 2 when 'sin_registro' then 3
                        when 'falta' then 4 else 5 end,
                      s.hora_ingreso nulls last,
                      s.nombre_mostrar,
                      s.persona_id
           ) as orden
    from semana s
    where s.fecha = v_fecha
  ),
  dias as (
    select d::date as fecha
    from generate_series(v_lunes, v_lunes + 5, interval '1 day') as d
    where extract(isodow from d)::smallint = any (v_cfg.dias_laborables)
  ),
  por_dia as (
    select d.fecha,
           count(s.*) filter (where s.estado = 'a_tiempo')                 as a_tiempo,
           count(s.*) filter (where s.estado in ('a_tiempo', 'tardanza'))  as ingresos
    from dias d
    left join semana s on s.fecha = d.fecha
    group by d.fecha
  )
  select jsonb_build_object(
    'fecha', v_fecha,
    'hora_entrada', to_char(v_cfg.hora_entrada, 'HH24:MI'),
    'tolerancia_hasta', to_char(v_cfg.hora_entrada + make_interval(mins => v_cfg.tolerancia_minutos), 'HH24:MI'),
    'limite_pasado', v_fecha < v_hoy
                     or (v_fecha = v_hoy
                         and v_ahora::time - v_cfg.hora_entrada >= make_interval(mins => v_cfg.tolerancia_minutos + 1)),
    'resumen', (select jsonb_build_object(
                  'a_tiempo',     count(*) filter (where estado = 'a_tiempo'),
                  'tardanzas',    count(*) filter (where estado = 'tardanza'),
                  'sin_registro', count(*) filter (where estado = 'sin_registro'),
                  'faltas',       count(*) filter (where estado = 'falta'),
                  'no_aplica',    count(*) filter (where estado = 'no_aplica'),
                  'pendientes',   count(*) filter (where estado = 'pendiente'),
                  'personal',     count(*))
                from hoy),
    'personas', coalesce((select jsonb_agg(jsonb_build_object(
                    'orden', h.orden,
                    'persona_id', h.persona_id,
                    'nombre', h.nombre_mostrar,
                    'equipo_tecnico', h.equipo_tecnico,
                    'estado', h.estado,
                    'hora', to_char(h.hora_ingreso, 'HH24:MI'),
                    'minutos', h.minutos,
                    'en_cliente', h.en_cliente,
                    'motivo', h.motivo) order by h.orden)
                  from hoy h), '[]'::jsonb),
    'semana', jsonb_build_object(
                'desde', v_lunes,
                'hasta', v_lunes + 5,
                'promedio', (select public.simon_porcentaje(sum(a_tiempo)::bigint, sum(ingresos)::bigint) from por_dia),
                'dias', coalesce((select jsonb_agg(jsonb_build_object(
                           'fecha', d.fecha,
                           'a_tiempo', d.a_tiempo,
                           'ingresos', d.ingresos,
                           'porcentaje', public.simon_porcentaje(d.a_tiempo, d.ingresos)) order by d.fecha)
                         from por_dia d), '[]'::jsonb)),
    'equipos', (select jsonb_agg(jsonb_build_object(
                         'equipo', g.equipo,
                         'a_tiempo', g.a_tiempo,
                         'ingresos', g.ingresos,
                         'porcentaje', public.simon_porcentaje(g.a_tiempo, g.ingresos)) order by g.equipo = 'resto')
                from (select x.equipo,
                             count(s.*) filter (where s.estado = 'a_tiempo') as a_tiempo,
                             count(s.*) filter (where s.estado in ('a_tiempo', 'tardanza')) as ingresos
                      from (values ('tecnico', true), ('resto', false)) as x(equipo, tecnico)
                      left join semana s on s.equipo_tecnico = x.tecnico
                      group by x.equipo) g),
    'meta', coalesce(v_meta, 'Meta de mañana: 0 tardanzas')
  )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_puntualidad_dia(text, date) from public, anon;
grant execute on function public.simon_vista_puntualidad_dia(text, date) to authenticated;

-- ---------------------------------------------------------
-- 3. Puntualidad de la semana
--    Sin p_lunes: la última semana completa (su sábado ya pasó).
-- ---------------------------------------------------------
create or replace function public.simon_vista_puntualidad_semana(p_pantalla text, p_lunes date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_hoy     date := (now() at time zone 'America/Lima')::date;
  v_lunes   date;
  v_dias    smallint[];
  v_res     jsonb;
begin
  perform public.simon_pantalla_permitida(p_pantalla);

  v_lunes := public.simon_lunes(coalesce(p_lunes, v_hoy - 6));
  select dias_laborables into v_dias from public.asistencia_configuracion where empresa_id = v_empresa;

  with semana as (
    select a.*, p.nombre_mostrar, p.equipo_tecnico
    from public.asistencia_calcular(v_empresa, v_lunes, v_lunes + 5, now()) a
    join public.asistencia_personas p on p.id = a.persona_id
  ),
  dias as (
    select d::date as fecha,
           exists (select 1 from public.asistencia_novedades n
                   where n.empresa_id = v_empresa and n.persona_id is null and n.tipo = 'feriado'
                     and d::date between n.desde and n.hasta) as feriado
    from generate_series(v_lunes, v_lunes + 5, interval '1 day') as d
    where extract(isodow from d)::smallint = any (v_dias)
  ),
  personas as (
    select s.persona_id, s.nombre_mostrar, s.equipo_tecnico,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'fecha', s.fecha,
             'estado', s.estado,
             'minutos', case when s.estado = 'tardanza' then s.minutos end,
             'motivo', case when s.estado = 'no_aplica' then s.motivo end)) order by s.fecha) as celdas,
           count(*) filter (where s.estado = 'a_tiempo') as a_tiempo,
           count(*) filter (where s.estado in ('a_tiempo', 'tardanza')) as ingresos
    from semana s
    group by s.persona_id, s.nombre_mostrar, s.equipo_tecnico
  )
  select jsonb_build_object(
    'desde', v_lunes,
    'hasta', v_lunes + 5,
    'dias', coalesce((select jsonb_agg(jsonb_build_object('fecha', d.fecha, 'feriado', d.feriado) order by d.fecha) from dias d), '[]'::jsonb),
    'personas', coalesce((select jsonb_agg(jsonb_build_object(
                    'persona_id', p.persona_id,
                    'nombre', p.nombre_mostrar,
                    'equipo_tecnico', p.equipo_tecnico,
                    'celdas', p.celdas,
                    'a_tiempo', p.a_tiempo,
                    'ingresos', p.ingresos) order by p.equipo_tecnico desc, p.nombre_mostrar, p.persona_id)
                  from personas p), '[]'::jsonb)
  )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_puntualidad_semana(text, date) from public, anon;
grant execute on function public.simon_vista_puntualidad_semana(text, date) to authenticated;

-- ---------------------------------------------------------
-- 4. Puntualidad del mes
--    Sin año ni mes: el mes en curso si ya tiene dos semanas completas;
--    si no, el anterior (cerrado).
-- ---------------------------------------------------------
create or replace function public.simon_vista_puntualidad_mes(p_anio integer default null, p_mes integer default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_hoy     date := (now() at time zone 'America/Lima')::date;
  v_mes     date;
  v_desde   date;
  v_hasta   date;
  v_parcial boolean;
  v_res     jsonb;
begin
  if not public.simon_puede_ver_vistas(v_empresa) then
    raise exception 'No tienes permiso para ver esta vista' using errcode = '42501';
  end if;
  if (p_anio is null) <> (p_mes is null) then
    raise exception 'Indica el año y el mes, o ninguno de los dos' using errcode = '22023';
  end if;
  if p_mes is not null and p_mes not between 1 and 12 then
    raise exception 'El mes debe estar entre 1 y 12' using errcode = '22023';
  end if;

  if p_anio is not null then
    v_mes := make_date(p_anio, p_mes, 1);
  else
    -- El mes de la semana en curso (por su jueves).
    v_mes := date_trunc('month', public.simon_lunes(v_hoy) + 3)::date;
    if (select count(*) from public.simon_semanas_del_mes(extract(year from v_mes)::int, extract(month from v_mes)::int) s
        where s.sabado < v_hoy) < 2 then
      v_mes := (v_mes - interval '1 month')::date;
    end if;
  end if;

  select min(s.lunes), max(s.sabado), bool_or(s.sabado >= v_hoy)
    into v_desde, v_hasta, v_parcial
  from public.simon_semanas_del_mes(extract(year from v_mes)::int, extract(month from v_mes)::int) s;

  with semanas as (
    select row_number() over (order by s.lunes) as i, s.lunes, s.sabado, s.sabado < v_hoy as completa
    from public.simon_semanas_del_mes(extract(year from v_mes)::int, extract(month from v_mes)::int) s
  ),
  datos as (
    select a.*, p.nombre_mostrar, p.equipo_tecnico
    from public.asistencia_calcular(v_empresa, v_desde, least(v_hasta, v_hoy), now()) a
    join public.asistencia_personas p on p.id = a.persona_id
  ),
  personas as (
    select distinct d.persona_id, d.nombre_mostrar, d.equipo_tecnico from datos d
  ),
  celdas as (
    select p.persona_id, w.i, w.completa,
           count(d.*) filter (where d.estado = 'a_tiempo') as a_tiempo,
           count(d.*) filter (where d.estado in ('a_tiempo', 'tardanza')) as ingresos
    from personas p
    cross join semanas w
    left join datos d on d.persona_id = p.persona_id and d.fecha between w.lunes and w.sabado
    group by p.persona_id, w.i, w.completa
  ),
  evolucion as (
    -- Primera semana con datos y última semana completa con datos, sin redondear.
    select c.persona_id,
           (array_agg(c.a_tiempo::numeric / c.ingresos order by c.i))[1]       as primera,
           (array_agg(c.a_tiempo::numeric / c.ingresos order by c.i desc))[1]  as ultima,
           count(*)                                                             as semanas
    from celdas c
    where c.completa and c.ingresos > 0
    group by c.persona_id
  )
  select jsonb_build_object(
    'anio', extract(year from v_mes)::int,
    'mes', extract(month from v_mes)::int,
    'periodo', case when v_parcial then 'parcial' else 'cerrado' end,
    'al', case when v_parcial then v_hoy end,
    'semanas', (select jsonb_agg(jsonb_build_object('desde', w.lunes, 'hasta', w.sabado, 'completa', w.completa) order by w.i)
                from semanas w),
    'personas', coalesce((select jsonb_agg(jsonb_build_object(
                    'persona_id', p.persona_id,
                    'nombre', p.nombre_mostrar,
                    'equipo_tecnico', p.equipo_tecnico,
                    'porcentajes', (select jsonb_agg(public.simon_porcentaje(c.a_tiempo, c.ingresos) order by c.i)
                                    from celdas c where c.persona_id = p.persona_id),
                    'evolucion', (select case
                                           when e.semanas is null or e.semanas < 2 then jsonb_build_object('tipo', 'sin_datos', 'pp', null)
                                           else jsonb_build_object(
                                                  'tipo', case
                                                            when round((e.ultima - e.primera) * 100) >= 1 then 'mejoro'
                                                            when round((e.ultima - e.primera) * 100) <= -1 then 'empeoro'
                                                            else 'se_mantuvo'
                                                          end,
                                                  'pp', round((e.ultima - e.primera) * 100)::int)
                                         end
                                  from (select 1) x
                                  left join evolucion e on e.persona_id = p.persona_id))
                  order by p.equipo_tecnico desc, p.nombre_mostrar, p.persona_id)
                  from personas p), '[]'::jsonb)
  )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_puntualidad_mes(integer, integer) from public, anon;
grant execute on function public.simon_vista_puntualidad_mes(integer, integer) to authenticated;
