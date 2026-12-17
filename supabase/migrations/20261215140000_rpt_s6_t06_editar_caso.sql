-- =========================================================
-- RPT-S6-T06: editar el caso con historial.
--
-- Mientras el caso no esté cerrado ni anulado, el Coordinador (y el
-- superadmin) cambia contacto, teléfono, incidencia, prioridad, equipo y
-- servicio con editar_caso(caso, cambios, motivo). Cada campo que cambia
-- queda en historial_cambios_caso con quién, cuándo, el valor de antes, el
-- nuevo y el motivo. Técnico, acompañante, fecha y hora se cambian con las
-- funciones de siempre (reprogramar_visita y asignar_acompanante), que ya
-- dejan su registro en el historial de estados.
-- Solo agrega una tabla y una función.
-- =========================================================

create table public.historial_cambios_caso (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  caso_id         uuid not null references public.casos (id),
  campo           text not null check (campo in ('contacto', 'telefono', 'incidencia', 'prioridad', 'equipo', 'servicio')),
  anterior        text,
  nuevo           text,
  motivo          text not null check (char_length(btrim(motivo)) between 5 and 300),
  usuario_id      uuid references public.perfiles (id),
  fecha           timestamptz not null default now(),
  creado_en       timestamptz not null default now()
);
create index historial_cambios_caso_idx on public.historial_cambios_caso (caso_id, fecha desc);

alter table public.historial_cambios_caso enable row level security;
revoke all on public.historial_cambios_caso from anon;
-- Lo lee quien ve el caso. Nadie lo escribe directo: lo llena editar_caso.
create policy historial_cambios_caso_leer on public.historial_cambios_caso
  for select to authenticated
  using (exists (select 1 from public.casos c where c.id = caso_id));

create or replace function public.editar_caso(p_caso uuid, p_cambios jsonb, p_motivo text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caso    public.casos%rowtype;
  v_clave   text;
  v_nuevo   public.casos%rowtype;
  v_cambios jsonb := '[]'::jsonb;
  v_ant     text;
  v_nue     text;
begin
  if p_cambios is null or jsonb_typeof(p_cambios) <> 'object' then
    raise exception 'Los cambios deben ser un objeto' using errcode = '22023';
  end if;
  if coalesce(char_length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Indica el motivo del cambio' using errcode = '22023';
  end if;
  for v_clave in select jsonb_object_keys(p_cambios) loop
    if v_clave not in ('contacto_id', 'telefono', 'incidencia', 'prioridad', 'equipo_id', 'tipo_servicio_id') then
      raise exception 'No se puede editar: %', v_clave using errcode = '22023';
    end if;
  end loop;

  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not public.puede_ver_empresa(v_caso.empresa_id) then
    raise exception 'No existe el caso' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin()
          or (v_caso.empresa_id = public.empresa_actual() and public.tiene_rol('coordinador'))) then
    raise exception 'Solo el Coordinador edita el caso' using errcode = '42501';
  end if;
  if v_caso.estado in ('cerrado', 'anulado') then
    raise exception 'El caso está %: ya no se modifica', v_caso.estado using errcode = '22023';
  end if;

  v_nuevo := v_caso;
  if p_cambios ? 'contacto_id' then
    v_nuevo.contacto_id := (p_cambios ->> 'contacto_id')::uuid;
    if not exists (select 1 from public.contactos k where k.id = v_nuevo.contacto_id and k.cliente_id = v_caso.cliente_id) then
      raise exception 'El contacto no es del cliente del caso' using errcode = '23514';
    end if;
  end if;
  if p_cambios ? 'telefono' then
    v_nuevo.telefono := btrim(p_cambios ->> 'telefono');
    if char_length(coalesce(v_nuevo.telefono, '')) < 6 then
      raise exception 'Ingresa un teléfono de al menos 6 caracteres' using errcode = '22023';
    end if;
  end if;
  if p_cambios ? 'incidencia' then
    v_nuevo.incidencia := btrim(p_cambios ->> 'incidencia');
    if char_length(coalesce(v_nuevo.incidencia, '')) < 5 then
      raise exception 'Describe la incidencia' using errcode = '22023';
    end if;
  end if;
  if p_cambios ? 'prioridad' then
    v_nuevo.prioridad := case p_cambios ->> 'prioridad' when 'urgente' then 'alta' when 'normal' then 'media'
                           else p_cambios ->> 'prioridad' end;
    if v_nuevo.prioridad not in ('critica', 'alta', 'media', 'programada') then
      raise exception 'La prioridad es crítica, alta, media o programada' using errcode = '22023';
    end if;
  end if;
  if p_cambios ? 'equipo_id' then
    v_nuevo.equipo_id := (p_cambios ->> 'equipo_id')::uuid;
    if not exists (select 1 from public.equipos e where e.id = v_nuevo.equipo_id and e.cliente_id = v_caso.cliente_id) then
      raise exception 'El equipo no es del cliente del caso' using errcode = '23514';
    end if;
  end if;
  if p_cambios ? 'tipo_servicio_id' then
    v_nuevo.tipo_servicio_id := (p_cambios ->> 'tipo_servicio_id')::uuid;
    if not exists (select 1 from public.tipos_servicio t where t.id = v_nuevo.tipo_servicio_id
                     and t.empresa_id = v_caso.empresa_id and t.activo) then
      raise exception 'El servicio no está en el catálogo' using errcode = '23514';
    end if;
  end if;

  -- Un registro por cada campo que de verdad cambia, con nombres legibles.
  if v_nuevo.contacto_id is distinct from v_caso.contacto_id then
    select nombre into v_ant from public.contactos where id = v_caso.contacto_id;
    select nombre into v_nue from public.contactos where id = v_nuevo.contacto_id;
    v_cambios := v_cambios || jsonb_build_array(jsonb_build_object('campo', 'contacto', 'anterior', v_ant, 'nuevo', v_nue));
  end if;
  if v_nuevo.telefono is distinct from v_caso.telefono then
    v_cambios := v_cambios || jsonb_build_array(jsonb_build_object('campo', 'telefono', 'anterior', v_caso.telefono, 'nuevo', v_nuevo.telefono));
  end if;
  if v_nuevo.incidencia is distinct from v_caso.incidencia then
    v_cambios := v_cambios || jsonb_build_array(jsonb_build_object('campo', 'incidencia', 'anterior', v_caso.incidencia, 'nuevo', v_nuevo.incidencia));
  end if;
  if v_nuevo.prioridad is distinct from v_caso.prioridad then
    v_cambios := v_cambios || jsonb_build_array(jsonb_build_object('campo', 'prioridad', 'anterior', v_caso.prioridad, 'nuevo', v_nuevo.prioridad));
  end if;
  if v_nuevo.equipo_id is distinct from v_caso.equipo_id then
    select numero_serie into v_ant from public.equipos where id = v_caso.equipo_id;
    select numero_serie into v_nue from public.equipos where id = v_nuevo.equipo_id;
    v_cambios := v_cambios || jsonb_build_array(jsonb_build_object('campo', 'equipo', 'anterior', v_ant, 'nuevo', v_nue));
  end if;
  if v_nuevo.tipo_servicio_id is distinct from v_caso.tipo_servicio_id then
    select nombre into v_ant from public.tipos_servicio where id = v_caso.tipo_servicio_id;
    select nombre into v_nue from public.tipos_servicio where id = v_nuevo.tipo_servicio_id;
    v_cambios := v_cambios || jsonb_build_array(jsonb_build_object('campo', 'servicio', 'anterior', v_ant, 'nuevo', v_nue));
  end if;

  if jsonb_array_length(v_cambios) = 0 then
    return v_cambios;
  end if;

  update public.casos
  set contacto_id = v_nuevo.contacto_id, telefono = v_nuevo.telefono, incidencia = v_nuevo.incidencia,
      prioridad = v_nuevo.prioridad, equipo_id = v_nuevo.equipo_id, tipo_servicio_id = v_nuevo.tipo_servicio_id
  where id = p_caso;

  insert into public.historial_cambios_caso (empresa_id, caso_id, campo, anterior, nuevo, motivo, usuario_id)
  select v_caso.empresa_id, p_caso, x ->> 'campo', x ->> 'anterior', x ->> 'nuevo', btrim(p_motivo), auth.uid()
  from jsonb_array_elements(v_cambios) x;

  return v_cambios;
end;
$$;
revoke execute on function public.editar_caso(uuid, jsonb, text) from public, anon;
grant execute on function public.editar_caso(uuid, jsonb, text) to authenticated;
