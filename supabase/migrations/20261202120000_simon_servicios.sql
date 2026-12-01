-- =========================================================
-- Servicios para SIMON (pantalla informativa de Soporte Técnico).
--
-- SIMON copia los servicios de RP-TECH para la vista "Servicios de hoy".
-- Solo lee: nunca escribe en RP-TECH. Lo llama la función del servidor
-- "simon-servicios" con la clave de servicio; ningún usuario de la app
-- puede ejecutarla.
--
-- Para gastar poca transferencia (egress), SIMON pide solo lo que cambió
-- desde su última copia. Sin cursor devuelve la carga inicial: los
-- servicios abiertos y los cerrados o anulados en el último día.
--
-- Paginado: las filas salen ordenadas por (cambio, numero_orden) y como
-- mucho p_limite. El cursor es ese par: (p_cambios_desde, p_despues_de).
-- Así no se pierde ni se repite nada aunque muchas filas cambien en el
-- mismo instante (por ejemplo, una actualización masiva).
--
-- Se entregan los valores de RP-TECH tal cual (estado, modalidad): el
-- mapeo a los estados de SIMON lo hace su conector, como dice su contrato.
-- Sin datos de contacto ni teléfonos: solo lo que muestra la pantalla.
-- =========================================================

-- Para que cada consulta por cambios no recorra todo el historial.
create index if not exists casos_empresa_actualizado_idx    on public.casos (empresa_id, actualizado_en);
create index if not exists reportes_empresa_actualizado_idx on public.reportes (empresa_id, actualizado_en);
create index if not exists reportes_caso_visita_idx         on public.reportes (caso_id, numero_visita desc);

create or replace function public.simon_servicios(
  p_empresa       uuid,
  p_cambios_desde timestamptz default null,
  p_despues_de    text default null,
  p_limite        integer default 500
)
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
  with candidatos as (
    -- Con cursor: solo los casos que cambiaron o cuya visita cambió.
    -- Sin cursor: la carga inicial (abiertos y cerrados del último día).
    select c.id
    from public.casos c
    where c.empresa_id = p_empresa
      and (
        (p_cambios_desde is null
          and (c.estado not in ('cerrado', 'anulado') or c.actualizado_en > now() - interval '1 day'))
        or (p_cambios_desde is not null and c.actualizado_en >= p_cambios_desde)
      )
    union
    select r.caso_id
    from public.reportes r
    where r.empresa_id = p_empresa
      and r.actualizado_en >= coalesce(p_cambios_desde, now() - interval '1 day')
  ),
  filas as (
    select c.*, u.fecha_programada, u.hora_programada, u.tecnico_id,
           greatest(c.actualizado_en, coalesce(u.actualizado_en, c.actualizado_en)) as cambio
    from candidatos k
    join public.casos c on c.id = k.id
    -- Última visita de cada caso: da la fecha, la hora y el técnico.
    left join lateral (
      select r.fecha_programada, r.hora_programada, r.tecnico_id, r.actualizado_en
      from public.reportes r
      where r.caso_id = c.id
      order by r.numero_visita desc
      limit 1
    ) u on true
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
  left join public.perfiles p        on p.id = f.tecnico_id and p.empresa_id = p_empresa
  left join public.clientes cl       on cl.id = f.cliente_id and cl.empresa_id = p_empresa
  left join public.modalidades m     on m.id = f.modalidad_id
  left join public.tipos_servicio ts on ts.id = f.tipo_servicio_id
  left join public.equipos e         on e.id = f.equipo_id
  left join public.lineas_maquina l  on l.id = e.linea_id
  left join public.motivos_espera me on me.id = f.motivo_espera_id
  -- El cursor es el par (cambio, numero): se sigue justo después de la última fila entregada.
  where p_cambios_desde is null
     or (f.cambio, f.numero) > (p_cambios_desde, coalesce(p_despues_de, ''))
  order by f.cambio, f.numero
  limit least(greatest(coalesce(p_limite, 500), 1), 1000)
$$;

revoke execute on function public.simon_servicios(uuid, timestamptz, text, integer) from public, anon, authenticated;
grant execute on function public.simon_servicios(uuid, timestamptz, text, integer) to service_role;
