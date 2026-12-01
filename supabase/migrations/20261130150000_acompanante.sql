-- =========================================================
-- RPT-S4-T05: acompañante en capacitación de la visita.
--
-- Una persona que va a aprender con el técnico. Es opcional y se
-- elige de la lista de técnicos vigentes de la empresa, como el
-- técnico y el adjunto: no se escribe a mano.
--
-- Se asigna con asignar_acompanante(reporte, perfil), que solo usa
-- el Coordinador, igual que programar_visita. Se hizo como función
-- aparte para no cambiar la firma de programar_visita, que ya usa el
-- frontend. Pasar null quita el acompañante.
-- =========================================================

alter table public.reportes
  add column acompanante_id uuid references public.perfiles (id);

-- El acompañante, como el técnico, solo cambia con las acciones del flujo.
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
      new.fecha_programada, new.hora_programada, new.programado_por, new.acompanante_id, new.hora_llegada, new.hora_salida,
      new.resultado, new.requerimiento, new.cerrado, new.cerrado_en, new.cerrado_por, new.pdf)
     is distinct from
     (old.empresa_id, old.caso_id, old.numero_visita, old.numero, old.tecnico_id, old.tecnico_adjunto_id,
      old.fecha_programada, old.hora_programada, old.programado_por, old.acompanante_id, old.hora_llegada, old.hora_salida,
      old.resultado, old.requerimiento, old.cerrado, old.cerrado_en, old.cerrado_por, old.pdf) then
    raise exception 'Estos datos del reporte solo cambian con las acciones del flujo';
  end if;
  return new;
end;
$function$;

create or replace function public.asignar_acompanante(p_reporte uuid, p_acompanante uuid)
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
    raise exception 'Solo el Coordinador asigna el acompañante' using errcode = '42501';
  end if;
  if v_r.cerrado then
    raise exception 'El reporte está cerrado';
  end if;
  if p_acompanante is not null then
    if p_acompanante in (v_r.tecnico_id, v_r.tecnico_adjunto_id) then
      raise exception 'El acompañante debe ser otra persona';
    end if;
    if not public.es_tecnico_vigente(p_acompanante, v_r.empresa_id) then
      raise exception 'El acompañante no es un técnico vigente de la empresa';
    end if;
  end if;

  perform public.flujo(true, 'Acompañante de la visita ' || v_r.numero_visita);
  update public.reportes set acompanante_id = p_acompanante where id = p_reporte;
  perform public.flujo(false);
end;
$$;

revoke execute on function public.asignar_acompanante(uuid, uuid) from public, anon;
grant execute on function public.asignar_acompanante(uuid, uuid) to authenticated;
