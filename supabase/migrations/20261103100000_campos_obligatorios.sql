-- =========================================================
-- Campos obligatorios del reporte (revisión con los reportes
-- reales en papel: los técnicos dejan casi todo en blanco).
--
-- Al cerrar un reporte se exige:
--   Siempre:     estado del equipo, estado de cabezales, tinta,
--                procedimiento (mínimo 20 caracteres) y conclusión.
--   Presencial:  además limpieza, sistema de protección (y cuál, si
--   (y taller)   es "otro"), los 3 voltajes, una foto de ingreso,
--                una de salida y las dos firmas.
--   Remoto:      sin fotos, firmas, limpieza, protección ni voltajes.
--
-- Qué modalidad es remota lo dice la nueva columna
-- modalidades.remota (no el nombre), así el Gerente puede
-- renombrar el catálogo sin romper la regla.
-- =========================================================

-- 1. Modalidad remota
alter table public.modalidades add column remota boolean not null default false;
comment on column public.modalidades.remota is
  'Visita sin presencia en el equipo: el reporte no exige fotos, firmas, voltajes, limpieza ni protección.';

update public.modalidades set remota = true where lower(btrim(nombre)) = 'remoto';

-- Las empresas nuevas nacen con "Remoto" marcado como remota.
create or replace function public.modalidades_marcar_remota()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if lower(btrim(new.nombre)) = 'remoto' then
    new.remota := true;
  end if;
  return new;
end;
$$;

create trigger a_modalidades_marcar_remota
  before insert on public.modalidades
  for each row execute function public.modalidades_marcar_remota();

-- 2. Cierre del reporte con los campos obligatorios
create or replace function public.cerrar_reporte(
  p_reporte uuid, p_resultado text, p_requerimiento text default null, p_hora_salida timestamptz default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r       public.reportes;
  v_salida  timestamptz;
  v_remota  boolean;
  v_faltan  text[] := '{}';
begin
  select * into v_r from public.reportes where id = p_reporte for update;
  if not found or v_r.tecnico_id <> auth.uid() or not public.tiene_rol('tecnico') then
    raise exception 'Solo el técnico asignado puede cerrar el reporte' using errcode = '42501';
  end if;
  if v_r.cerrado then
    raise exception 'El reporte ya está cerrado';
  end if;
  if v_r.hora_llegada is null then
    raise exception 'Registra tu llegada antes de cerrar el reporte';
  end if;
  if coalesce(btrim(v_r.procedimiento), '') = '' or coalesce(btrim(v_r.conclusion), '') = '' then
    raise exception 'Completa el procedimiento y la conclusión';
  end if;
  if length(btrim(v_r.procedimiento)) < 20 then
    raise exception 'Describe el procedimiento con más detalle (mínimo 20 caracteres)';
  end if;
  if p_resultado is null or p_resultado not in ('resuelto', 'pendiente') then
    raise exception 'El resultado debe ser Resuelto o Pendiente';
  end if;
  if p_resultado = 'pendiente' and coalesce(btrim(p_requerimiento), '') = '' then
    raise exception 'Indica qué se requiere para continuar';
  end if;

  select coalesce(m.remota, false) into v_remota
  from public.casos c left join public.modalidades m on m.id = c.modalidad_id
  where c.id = v_r.caso_id;

  -- Revisión inicial: se juntan todos los que faltan en un solo mensaje.
  if v_r.estado_equipo is null then v_faltan := array_append(v_faltan, 'estado del equipo'); end if;
  if v_r.estado_cabezales is null then v_faltan := array_append(v_faltan, 'estado de los cabezales'); end if;
  if coalesce(btrim(v_r.tinta), '') = '' then v_faltan := array_append(v_faltan, 'tinta'); end if;
  if not v_remota then
    if v_r.limpieza is null then v_faltan := array_append(v_faltan, 'limpieza del equipo'); end if;
    if v_r.sistema_proteccion is null then
      v_faltan := array_append(v_faltan, 'sistema de protección');
    elsif v_r.sistema_proteccion = 'otro' and coalesce(btrim(v_r.sistema_proteccion_otro), '') = '' then
      v_faltan := array_append(v_faltan, 'cuál sistema de protección');
    end if;
    if v_r.voltaje_ln is null or v_r.voltaje_lt is null or v_r.voltaje_nt is null then
      v_faltan := array_append(v_faltan, 'voltajes L+N, L+T y N+T');
    end if;
  end if;
  if cardinality(v_faltan) > 0 then
    raise exception 'Completa la revisión inicial: %', array_to_string(v_faltan, ', ');
  end if;

  if not v_remota then
    if not exists (select 1 from public.adjuntos a where a.reporte_id = p_reporte and a.tipo = 'foto_ingreso')
       or not exists (select 1 from public.adjuntos a where a.reporte_id = p_reporte and a.tipo = 'foto_salida') then
      raise exception 'Falta al menos una foto de ingreso y una de salida';
    end if;
    if coalesce(btrim(v_r.nombre_operador_firma), '') = '' or v_r.firma_operador is null
       or coalesce(btrim(v_r.nombre_cliente_firma), '') = '' or v_r.firma_cliente is null then
      raise exception 'Faltan las firmas del operador y del cliente';
    end if;
  end if;

  v_salida := coalesce(p_hora_salida, now());
  if v_salida < v_r.hora_llegada or v_salida > now() then
    raise exception 'La hora de salida debe estar entre la llegada y ahora';
  end if;

  perform public.flujo(true, format('Reporte %s cerrado: %s%s', v_r.numero,
                                    case p_resultado when 'resuelto' then 'Resuelto' else 'Pendiente' end,
                                    case when p_resultado = 'pendiente' then '. Se requiere: ' || btrim(p_requerimiento) else '' end));
  update public.reportes
  set resultado     = p_resultado,
      requerimiento = nullif(btrim(p_requerimiento), ''),
      hora_salida   = v_salida,
      cerrado       = true,
      cerrado_en    = now(),
      cerrado_por   = auth.uid()
  where id = p_reporte;
  update public.casos
  set estado = case p_resultado when 'resuelto' then 'atendido' else 'por_programar' end
  where id = v_r.caso_id;
  perform public.flujo(false);
end;
$$;
