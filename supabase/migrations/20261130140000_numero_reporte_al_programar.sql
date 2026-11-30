-- =========================================================
-- RPT-S4-T05: el N° de reporte se genera al programar la visita.
--
-- Antes se generaba al registrar la llegada. El Sprint 4 pide verlo
-- desde la programación (en Nuevo caso y en Mis servicios).
--
-- - programar_visita asigna el número.
-- - registrar_llegada conserva el que trae; solo asigna uno a los
--   reportes programados antes de este cambio.
-- - Los reportes ya programados y aún sin número lo reciben aquí,
--   en orden de programación.
-- - historial_unificado mostraba los reportes "con número" para dejar
--   fuera las visitas que aún no ocurrieron; ahora todas tienen número
--   desde que se programan, así que filtra por la llegada del técnico,
--   que era lo que se buscaba.
-- =========================================================

CREATE OR REPLACE FUNCTION public.programar_visita(p_caso uuid, p_tecnico uuid, p_fecha date, p_hora time without time zone, p_tecnico_adjunto uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caso  public.casos;
  v_n     integer;
  v_id    uuid;
begin
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not public.es_coordinador_de(v_caso.empresa_id) then
    raise exception 'Solo el Coordinador puede programar visitas' using errcode = '42501';
  end if;
  if v_caso.estado not in ('por_programar', 'en_espera') then
    raise exception 'Solo se programa un caso Por programar o En espera';
  end if;
  if p_fecha is null or p_hora is null then
    raise exception 'Indica la fecha y la hora de la visita';
  end if;
  perform public.validar_tecnicos(v_caso.empresa_id, p_tecnico, p_tecnico_adjunto);

  select coalesce(max(numero_visita), 0) + 1 into v_n from public.reportes where caso_id = p_caso;

  perform public.flujo(true, format('Visita %s para el %s a las %s', v_n,
                                    to_char(p_fecha, 'DD/MM/YYYY'), to_char(p_hora, 'HH24:MI')));
  -- RPT-S4-T05: el N° de reporte se asigna al programar, para mostrarlo
  -- desde ese momento al coordinador y al técnico.
  insert into public.reportes (empresa_id, caso_id, numero_visita, numero, tecnico_id, tecnico_adjunto_id,
                               fecha_programada, hora_programada, programado_por)
  values (v_caso.empresa_id, p_caso, v_n, public.siguiente_numero(v_caso.empresa_id, 'reporte'),
          p_tecnico, p_tecnico_adjunto, p_fecha, p_hora, auth.uid())
  returning id into v_id;
  update public.casos set estado = 'programado', motivo_espera_id = null where id = p_caso;
  perform public.flujo(false);
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_llegada(p_reporte uuid, p_hora timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_r public.reportes;
begin
  select * into v_r from public.reportes where id = p_reporte for update;
  if not found or v_r.tecnico_id <> auth.uid() or not public.tiene_rol('tecnico') then
    raise exception 'Solo el técnico asignado puede registrar su llegada' using errcode = '42501';
  end if;
  if v_r.cerrado then
    raise exception 'El reporte está cerrado';
  end if;
  if v_r.hora_llegada is not null then
    raise exception 'La llegada ya fue registrada';
  end if;
  if p_hora is not null and p_hora > now() then
    raise exception 'La hora de llegada no puede ser futura';
  end if;

  perform public.flujo(true, format('Llegada del técnico (visita %s)', v_r.numero_visita));
  update public.reportes
  set hora_llegada = coalesce(p_hora, now()),
      -- Ya trae número desde la programación; solo los programados antes de
      -- RPT-S4-T05 lo reciben aquí.
      numero = coalesce(v_r.numero, public.siguiente_numero(v_r.empresa_id, 'reporte'))
  where id = p_reporte;
  update public.casos set estado = 'en_atencion' where id = v_r.caso_id;
  perform public.flujo(false);
end;
$function$;

-- Números para los reportes ya programados (sin llegada) que no tienen.
-- Los cambios del número solo se permiten dentro del flujo.
select public.flujo(true, 'RPT-S4-T05: N° de reporte asignado al programar');
do $$
declare r record;
begin
  for r in
    select id, empresa_id from public.reportes
    where numero is null and not cerrado
    order by fecha_programada, hora_programada, creado_en
  loop
    update public.reportes set numero = public.siguiente_numero(r.empresa_id, 'reporte') where id = r.id;
  end loop;
end;
$$;
select public.flujo(false);

create or replace view public.historial_unificado with (security_invoker = true) as
SELECT 'sistema'::text AS origen,
    r.id,
    r.empresa_id,
    r.numero,
    COALESCE((r.hora_llegada AT TIME ZONE 'America/Lima'::text)::date, r.fecha_programada) AS fecha,
    c.cliente_id,
    cl.razon_social AS cliente,
    c.equipo_id,
    NULLIF(concat_ws(' '::text, e.modelo, e.numero_serie), ''::text) AS equipo,
    r.tecnico_id,
    p.nombre_completo AS tecnico,
    c.incidencia AS motivo,
    r.procedimiento,
    r.conclusion,
    r.resultado,
    r.requerimiento,
    r.cerrado
   FROM reportes r
     JOIN casos c ON c.id = r.caso_id
     LEFT JOIN clientes cl ON cl.id = c.cliente_id
     LEFT JOIN equipos e ON e.id = c.equipo_id
     LEFT JOIN perfiles p ON p.id = r.tecnico_id
  WHERE r.hora_llegada IS NOT NULL
UNION ALL
 SELECT 'historico'::text AS origen,
    h.id,
    h.empresa_id,
    h.numero_talonario AS numero,
    h.fecha,
    h.cliente_id,
    COALESCE(cl.razon_social, h.cliente_texto) AS cliente,
    h.equipo_id,
    COALESCE(NULLIF(concat_ws(' '::text, e.modelo, e.numero_serie), ''::text), h.equipo_texto) AS equipo,
    h.tecnico_id,
    COALESCE(p.nombre_completo, h.tecnico_texto) AS tecnico,
    h.motivo,
    h.procedimiento,
    h.conclusion,
    h.resultado,
    h.requerimiento,
    true AS cerrado
   FROM reportes_historicos h
     LEFT JOIN clientes cl ON cl.id = h.cliente_id
     LEFT JOIN equipos e ON e.id = h.equipo_id
     LEFT JOIN perfiles p ON p.id = h.tecnico_id;
