-- =========================================================
-- Motivo de cada visita.
--
-- La incidencia es del caso; una visita 2 o 3 puede ir por otra cosa
-- (lo que quedó pendiente en la anterior, un repuesto que llegó...).
-- Cada visita guarda su motivo: se ve en el avance del caso, en la
-- pantalla del técnico y en el PDF de esa visita.
--
-- - Visita 1: sin motivo propio; se muestra la incidencia del caso.
-- - Visita 2 en adelante: si no se escribe, toma lo que quedó
--   pendiente en la visita anterior ("Se requiere: ...").
-- - El Coordinador lo escribe o corrige con asignar_motivo mientras la
--   visita no esté cerrada. Como el acompañante, es una función aparte
--   para no cambiar la firma de programar_visita.
-- =========================================================

alter table public.reportes
  add column motivo text check (motivo is null or char_length(motivo) <= 500);

-- El motivo, como el técnico, solo cambia con las acciones del flujo.
CREATE OR REPLACE FUNCTION public.reportes_proteger()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'DELETE' then
    if old.cerrado then
      raise exception 'El reporte está cerrado: no se puede borrar' using errcode = '42501';
    end if;
    if not public.en_flujo() then
      raise exception 'Las visitas no se borran a mano' using errcode = '42501';
    end if;
    return old;
  end if;

  if old.cerrado then
    if old.pdf is null and new.pdf is not null
       and (to_jsonb(new) - 'pdf' - 'actualizado_en' - 'horas') = (to_jsonb(old) - 'pdf' - 'actualizado_en' - 'horas') then
      return new;
    end if;
    raise exception 'El reporte está cerrado: no se puede modificar. Agrega una nota adicional.' using errcode = '42501';
  end if;

  if public.en_flujo() then
    return new;
  end if;

  if (new.empresa_id, new.caso_id, new.numero_visita, new.numero, new.tecnico_id, new.tecnico_adjunto_id,
      new.fecha_programada, new.hora_programada, new.programado_por, new.acompanante_id, new.motivo, new.hora_llegada, new.hora_salida,
      new.resultado, new.requerimiento, new.cerrado, new.cerrado_en, new.cerrado_por, new.pdf)
     is distinct from
     (old.empresa_id, old.caso_id, old.numero_visita, old.numero, old.tecnico_id, old.tecnico_adjunto_id,
      old.fecha_programada, old.hora_programada, old.programado_por, old.acompanante_id, old.motivo, old.hora_llegada, old.hora_salida,
      old.resultado, old.requerimiento, old.cerrado, old.cerrado_en, old.cerrado_por, old.pdf) then
    raise exception 'Estos datos del reporte solo cambian con las acciones del flujo';
  end if;
  return new;
end;
$function$;

-- Visita 2 en adelante: por defecto, lo que quedó pendiente en la anterior.
create or replace function public.reportes_motivo_inicial()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.motivo is null and new.numero_visita > 1 then
    select 'Se requiere: ' || r.requerimiento into new.motivo
    from public.reportes r
    where r.caso_id = new.caso_id and r.numero_visita = new.numero_visita - 1
      and coalesce(btrim(r.requerimiento), '') <> '';
  end if;
  return new;
end;
$$;

create trigger reportes_motivo_inicial
  before insert on public.reportes
  for each row execute function public.reportes_motivo_inicial();

-- Coordinador: escribe o corrige el motivo de una visita no cerrada.
-- Vacío deja la visita sin motivo propio (se muestra la incidencia).
create or replace function public.asignar_motivo(p_reporte uuid, p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r public.reportes;
begin
  select * into v_r from public.reportes where id = p_reporte for update;
  if not found or not public.es_coordinador_de(v_r.empresa_id) then
    raise exception 'Solo el Coordinador escribe el motivo de la visita' using errcode = '42501';
  end if;
  if v_r.cerrado then
    raise exception 'El reporte está cerrado';
  end if;
  if char_length(btrim(coalesce(p_motivo, ''))) > 500 then
    raise exception 'El motivo es muy largo (máximo 500 caracteres)';
  end if;

  perform public.flujo(true, 'Motivo de la visita ' || v_r.numero_visita);
  update public.reportes set motivo = nullif(btrim(p_motivo), '') where id = p_reporte;
  perform public.flujo(false);
end;
$$;

revoke execute on function public.asignar_motivo(uuid, text) from public, anon;
grant execute on function public.asignar_motivo(uuid, text) to authenticated;
