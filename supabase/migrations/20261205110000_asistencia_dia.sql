-- =========================================================
-- SIMON-S2-T03: regla de asistencia (núcleo compartido con SINOT).
--
-- asistencia_dia(desde, hasta) devuelve una fila por persona y día
-- laborable con estado, hora de ingreso, minutos de tardanza, si fue en
-- cliente, motivo y tramo (sección "Reglas de asistencia" y ajuste del
-- 4 de diciembre). La usan las vistas de puntualidad (T05), el formulario
-- de marcaciones y SINOT.
--
-- SOLO AGREGA funciones; no cambia tablas.
--
-- Regla, en orden de precedencia:
--   1. Antes de su fecha de ingreso o después de su cese: no_aplica.
--   2. Feriado, permiso, vacaciones o licencia: no_aplica con su motivo
--      (mandan sobre la marcación).
--   3. Ingreso en cliente: minutos desde la hora límite (09:30 por
--      defecto); a tiempo hasta el minuto de la hora límite.
--   4. Ingreso: primera marcación hasta ingreso_hasta (12:00:59).
--      Minutos completos desde hora_entrada; a tiempo hasta la tolerancia
--      (08:50:59), tardanza desde 08:51:00 (+6).
--   5. Falta registrada (una marcación de ingreso manda sobre la falta).
--   6. Día futuro, u hoy antes de la hora límite (08:51): pendiente.
--   7. Si no: sin_registro (no es falta).
--
-- Tramos (para SINOT; nunca viajan al televisor):
--   a_tiempo, leve (hasta 15), grave (hasta 45), muy_grave (hasta 60),
--   fuera_de_hora (más de 60). En cliente, los mismos tramos desde la
--   hora límite.
--
-- Solo personas activas: las "por revisar" no aparecen hasta que se
-- confirman. Los días no laborables (domingo) no tienen fila.
-- Fechas y horas de Lima (America/Lima).
-- =========================================================

-- ---------------------------------------------------------
-- 1. Tramo según los minutos y los límites de la empresa
-- ---------------------------------------------------------
create or replace function public.asistencia_tramo(
  p_minutos integer, p_tolerancia integer, p_leve integer, p_grave integer, p_muy_grave integer)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_minutos is null then null
    when p_minutos <= p_tolerancia then 'a_tiempo'
    when p_minutos <= p_leve then 'leve'
    when p_minutos <= p_grave then 'grave'
    when p_minutos <= p_muy_grave then 'muy_grave'
    else 'fuera_de_hora'
  end
$$;

-- ---------------------------------------------------------
-- 2. Cálculo para una empresa (uso interno)
--    p_ahora permite probar "hoy antes de la hora límite".
--    No se expone a los usuarios: lo llaman asistencia_dia y las vistas.
-- ---------------------------------------------------------
create or replace function public.asistencia_calcular(
  p_empresa uuid, p_desde date, p_hasta date, p_ahora timestamptz default now())
returns table (
  persona_id   uuid,
  fecha        date,
  estado       text,
  hora_ingreso time,
  minutos      integer,
  en_cliente   boolean,
  motivo       text,
  tramo        text
)
language sql
stable
security definer
set search_path = ''
as $$
  with ahora as (
    select (p_ahora at time zone 'America/Lima')::date as hoy,
           (p_ahora at time zone 'America/Lima')::time as hora
  ),
  base as (
    select p.id as persona_id,
           d::date as fecha,
           p.desde,
           p.hasta,
           coalesce(p.hora_entrada, c.hora_entrada)             as entrada,
           coalesce(p.tolerancia_minutos, c.tolerancia_minutos) as tolerancia,
           c.ingreso_hasta,
           c.limite_en_cliente,
           c.leve_hasta,
           c.grave_hasta,
           c.muy_grave_hasta
    from public.asistencia_personas p
    join public.asistencia_configuracion c on c.empresa_id = p.empresa_id
    cross join generate_series(p_desde, p_hasta, interval '1 day') as d
    where p.empresa_id = p_empresa
      and p.estado = 'activa'
      and extract(isodow from d)::smallint = any (coalesce(p.dias_laborables, c.dias_laborables))
  ),
  dia as (
    select b.*,
           -- Primera marcación del día hasta ingreso_hasta (inclusive el minuto).
           (select min(m.hora)
              from public.asistencia_marcaciones m
             where m.persona_id = b.persona_id
               and m.fecha = b.fecha
               and m.hora - b.ingreso_hasta < interval '1 minute') as marcacion,
           -- Ausencia justificada (manda sobre la marcación).
           (select n.tipo
              from public.asistencia_novedades n
             where n.empresa_id = p_empresa
               and (n.persona_id = b.persona_id or (n.persona_id is null and n.tipo = 'feriado'))
               and b.fecha between n.desde and n.hasta
               and n.tipo in ('feriado', 'licencia', 'vacaciones', 'permiso')
             order by case n.tipo when 'feriado' then 1 when 'licencia' then 2 when 'vacaciones' then 3 else 4 end
             limit 1) as ausencia,
           cli.hora_llegada as cliente_llegada,
           cli.hora_limite  as cliente_limite,
           exists (select 1
                     from public.asistencia_novedades n
                    where n.persona_id = b.persona_id
                      and n.tipo = 'falta'
                      and b.fecha between n.desde and n.hasta) as falta
    from base b
    left join lateral (
      select n.hora_llegada, coalesce(n.hora_limite, b.limite_en_cliente) as hora_limite
        from public.asistencia_novedades n
       where n.persona_id = b.persona_id
         and n.tipo = 'ingreso_en_cliente'
         and b.fecha between n.desde and n.hasta
       order by n.creado_en desc
       limit 1
    ) cli on true
  ),
  calculo as (
    select d.*,
           case
             when d.cliente_llegada is not null
               then floor(extract(epoch from (d.cliente_llegada - d.cliente_limite)) / 60)::integer
             when d.marcacion is not null
               then floor(extract(epoch from (d.marcacion - d.entrada)) / 60)::integer
           end as minutos_calc,
           case when d.cliente_llegada is not null then 0 else d.tolerancia end as tolerancia_calc
    from dia d
  )
  select c.persona_id,
         c.fecha,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)        then 'no_aplica'
           when c.ausencia is not null                            then 'no_aplica'
           when c.minutos_calc is not null and c.minutos_calc <= c.tolerancia_calc then 'a_tiempo'
           when c.minutos_calc is not null                        then 'tardanza'
           when c.falta                                           then 'falta'
           when c.fecha > a.hoy
             or (c.fecha = a.hoy
                 and a.hora - c.entrada < make_interval(mins => c.tolerancia + 1)) then 'pendiente'
           else 'sin_registro'
         end as estado,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)
             or c.ausencia is not null then null
           else coalesce(c.cliente_llegada, c.marcacion)
         end as hora_ingreso,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)
             or c.ausencia is not null then null
           when c.minutos_calc > c.tolerancia_calc then c.minutos_calc
         end as minutos,
         c.cliente_llegada is not null
           and c.ausencia is null
           and (c.desde is null or c.fecha >= c.desde)
           and (c.hasta is null or c.fecha <= c.hasta) as en_cliente,
         case
           when c.desde is not null and c.fecha < c.desde then 'Antes de su ingreso'
           when c.hasta is not null and c.fecha > c.hasta then 'Después de su cese'
           when c.ausencia is not null then initcap(c.ausencia)
         end as motivo,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)
             or c.ausencia is not null then null
           else public.asistencia_tramo(c.minutos_calc, c.tolerancia_calc,
                                        c.leve_hasta, c.grave_hasta, c.muy_grave_hasta)
         end as tramo
  from calculo c
  cross join ahora a
  order by c.fecha, c.persona_id
$$;

revoke execute on function public.asistencia_calcular(uuid, date, date, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------
-- 3. asistencia_dia: la función que se llama desde el cliente
--    Lee la empresa del usuario. Sin fechas, hoy en Lima.
--    Pueden llamarla superadmin, gerente y coordinador (los que leen el
--    módulo). La pantalla no: sus vistas (T05) no exponen el tramo.
-- ---------------------------------------------------------
create or replace function public.asistencia_dia(p_desde date default null, p_hasta date default null)
returns table (
  persona_id   uuid,
  fecha        date,
  estado       text,
  hora_ingreso time,
  minutos      integer,
  en_cliente   boolean,
  motivo       text,
  tramo        text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_hoy     date := (now() at time zone 'America/Lima')::date;
  v_desde   date := coalesce(p_desde, v_hoy);
  v_hasta   date := coalesce(p_hasta, p_desde, v_hoy);
begin
  if v_empresa is null or not public.simon_puede_leer(v_empresa) then
    raise exception 'No tienes permiso para ver la asistencia' using errcode = '42501';
  end if;
  if v_hasta < v_desde then
    raise exception 'La fecha final debe ser igual o posterior a la inicial' using errcode = '22023';
  end if;
  if v_hasta - v_desde > 366 then
    raise exception 'El rango no puede pasar de un año' using errcode = '22023';
  end if;

  return query
  select * from public.asistencia_calcular(v_empresa, v_desde, v_hasta, now());
end;
$$;

revoke execute on function public.asistencia_dia(date, date) from public, anon;
grant execute on function public.asistencia_dia(date, date) to authenticated;
