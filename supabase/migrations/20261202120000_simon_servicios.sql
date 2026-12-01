-- =========================================================
-- Servicios para SIMON (pantalla informativa de Soporte Técnico).
--
-- SIMON copia los servicios de RP-TECH para la vista "Servicios de hoy".
-- Solo lee: nunca escribe en RP-TECH. Lo llama la función del servidor
-- "simon-servicios" con la clave de servicio; ningún usuario de la app
-- puede ejecutarla.
--
-- Para gastar poca transferencia (egress), SIMON pide solo lo que cambió
-- desde su última copia (p_cambios_desde). Sin cursor devuelve la carga
-- inicial: los servicios abiertos y los cerrados o anulados en el último día.
--
-- Se entregan los valores de RP-TECH tal cual (estado, modalidad): el
-- mapeo a los estados de SIMON lo hace su conector, como dice su contrato.
-- Sin datos de contacto ni teléfonos: solo lo que muestra la pantalla.
-- =========================================================

create or replace function public.simon_servicios(p_empresa uuid, p_cambios_desde timestamptz default null)
returns table (
  numero_orden       text,
  fecha              date,
  hora               time,
  tecnico_id         uuid,
  tecnico            text,
  cliente            text,
  modalidad          text,
  modalidad_remota   boolean,
  tipo_servicio      text,
  linea_maquina      text,
  estado             text,
  motivo_espera      text,
  posventa_pendiente boolean,
  actualizado_en     timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  with ultima as (
    -- Última visita de cada caso: da la fecha, la hora y el técnico.
    select distinct on (r.caso_id)
           r.caso_id, r.fecha_programada, r.hora_programada, r.tecnico_id, r.actualizado_en
    from public.reportes r
    where r.empresa_id = p_empresa
    order by r.caso_id, r.numero_visita desc
  ),
  filas as (
    select c.*, u.fecha_programada, u.hora_programada, u.tecnico_id,
           greatest(c.actualizado_en, coalesce(u.actualizado_en, c.actualizado_en)) as cambio
    from public.casos c
    left join ultima u on u.caso_id = c.id
    where c.empresa_id = p_empresa
  )
  select f.numero,
         coalesce(f.fecha_programada, (f.creado_en at time zone 'America/Lima')::date),
         f.hora_programada,
         f.tecnico_id,
         p.nombre_completo,
         cl.razon_social,
         m.nombre,
         coalesce(m.remota, false),
         ts.nombre,
         l.nombre,
         f.estado,
         me.nombre,
         f.estado = 'atendido',
         f.cambio
  from filas f
  left join public.perfiles p        on p.id = f.tecnico_id
  left join public.clientes cl       on cl.id = f.cliente_id
  left join public.modalidades m     on m.id = f.modalidad_id
  left join public.tipos_servicio ts on ts.id = f.tipo_servicio_id
  left join public.equipos e         on e.id = f.equipo_id
  left join public.lineas_maquina l  on l.id = e.linea_id
  left join public.motivos_espera me on me.id = f.motivo_espera_id
  where case
          when p_cambios_desde is null
            then f.estado not in ('cerrado', 'anulado') or f.cambio > now() - interval '1 day'
          else f.cambio > p_cambios_desde
        end
  order by f.cambio
  limit 2000
$$;

revoke execute on function public.simon_servicios(uuid, timestamptz) from public, anon, authenticated;
grant execute on function public.simon_servicios(uuid, timestamptz) to service_role;
