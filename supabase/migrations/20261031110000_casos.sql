-- =========================================================
-- Casos (especificación v1, "Registro del caso" y "Estados").
-- El número es correlativo por empresa con el formato de sus
-- parámetros. El estado solo cambia con las funciones del flujo
-- (migración de reportes); cada cambio queda en historial_estados.
-- =========================================================

-- ---------------------------------------------------------
-- Ayudas del flujo: marcan que un cambio viene de una función
-- autorizada, para que los triggers lo dejen pasar.
-- ---------------------------------------------------------
create or replace function public.flujo(p_activo boolean, p_motivo text default null)
returns void
language sql
set search_path = ''
as $$
  select set_config('rp.flujo', case when p_activo then 'on' else 'off' end, true),
         set_config('rp.motivo', coalesce(p_motivo, ''), true);
$$;

revoke execute on function public.flujo(boolean, text) from public, anon, authenticated;

create or replace function public.en_flujo()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce(current_setting('rp.flujo', true), '') = 'on'
$$;

-- Coordinador vigente de esa empresa (o superadmin).
create or replace function public.es_coordinador_de(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.es_superadmin()
      or (p_empresa = public.empresa_actual() and public.tiene_rol('coordinador'))
$$;

-- El perfil tiene hoy el rol técnico vigente en esa empresa.
create or replace function public.es_tecnico_vigente(p_perfil uuid, p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.perfiles p
    join public.usuario_roles ur on ur.perfil_id = p.id
    join public.roles r on r.id = ur.rol_id
    where p.id = p_perfil
      and p.empresa_id = p_empresa
      and p.activo and r.activo and r.codigo = 'tecnico'
      and ur.desde <= (now() at time zone 'America/Lima')::date
      and (ur.hasta is null or ur.hasta >= (now() at time zone 'America/Lima')::date)
  )
$$;

revoke execute on function public.es_coordinador_de(uuid) from public, anon;
revoke execute on function public.es_tecnico_vigente(uuid, uuid) from public, anon;
grant execute on function public.es_coordinador_de(uuid) to authenticated;
grant execute on function public.es_tecnico_vigente(uuid, uuid) to authenticated;

-- ---------------------------------------------------------
-- Modo de servicio sugerido según la garantía del equipo:
--   dentro de la garantía (parámetro garantia_meses, por defecto 12) -> Garantía del equipo
--   si no, cliente con soporte vigente                               -> Garantía de soporte técnico
--   si no                                                            -> Facturado
-- ---------------------------------------------------------
create or replace function public.sugerir_modo_servicio(p_equipo uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid;
  v_inst     date;
  v_soporte  boolean;
  v_meses    integer;
  v_nombre   text;
begin
  select e.empresa_id, e.fecha_instalacion, c.soporte_vigente
    into v_empresa, v_inst, v_soporte
  from public.equipos e
  join public.clientes c on c.id = e.cliente_id
  where e.id = p_equipo;

  v_meses := (public.parametro(v_empresa, 'garantia_meses') #>> '{}')::integer;

  if v_inst is not null
     and v_inst > ((now() at time zone 'America/Lima')::date - make_interval(months => v_meses)) then
    v_nombre := 'Garantía del equipo';
  elsif v_soporte then
    v_nombre := 'Garantía de soporte técnico';
  else
    v_nombre := 'Facturado';
  end if;

  return (select m.id from public.modos_servicio m where m.empresa_id = v_empresa and m.nombre = v_nombre);
end;
$$;

revoke execute on function public.sugerir_modo_servicio(uuid) from public, anon;
grant execute on function public.sugerir_modo_servicio(uuid) to authenticated;

-- ---------------------------------------------------------
-- Tabla casos
-- ---------------------------------------------------------
create table public.casos (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null default public.empresa_actual() references public.empresas (id),
  numero              text not null,
  canal_id            uuid not null references public.canales (id),
  cliente_id          uuid not null references public.clientes (id),
  sede_id             uuid not null references public.sedes (id),
  contacto_id         uuid not null references public.contactos (id),
  -- Copia del teléfono usado ese día: no cambia si el contacto cambia de número.
  telefono            text not null check (length(btrim(telefono)) >= 6),
  equipo_id           uuid not null references public.equipos (id),
  incidencia          text not null check (length(btrim(incidencia)) > 0),
  tipo_servicio_id    uuid not null references public.tipos_servicio (id),
  modalidad_id        uuid not null references public.modalidades (id),
  modo_sugerido_id    uuid references public.modos_servicio (id),
  modo_servicio_id    uuid not null references public.modos_servicio (id),
  motivo_cambio_modo  text,
  estado              text not null default 'por_programar',
  motivo_espera_id    uuid references public.motivos_espera (id),
  -- Caso anterior cuando es otra falla o se venció el plazo de misma falla.
  caso_origen_id      uuid references public.casos (id),
  reaperturas         integer not null default 0,
  creado_por          uuid references public.perfiles (id) default auth.uid(),
  cerrado_por         uuid references public.perfiles (id),
  cerrado_en          timestamptz,
  anulado_por         uuid references public.perfiles (id),
  anulado_en          timestamptz,
  motivo_anulacion    text,
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint casos_empresa_numero_key unique (empresa_id, numero),
  constraint casos_estado_valido check (
    estado in ('por_programar', 'programado', 'en_atencion', 'en_espera', 'atendido', 'cerrado', 'anulado')
  ),
  -- Si el modo elegido no es el sugerido, el motivo es obligatorio.
  constraint casos_motivo_cambio_modo check (
    modo_sugerido_id is null
    or modo_servicio_id = modo_sugerido_id
    or length(btrim(coalesce(motivo_cambio_modo, ''))) > 0
  ),
  constraint casos_espera_con_motivo check (estado <> 'en_espera' or motivo_espera_id is not null),
  constraint casos_anulado_con_motivo check (estado <> 'anulado' or length(btrim(coalesce(motivo_anulacion, ''))) > 0)
);

create index casos_empresa_id_idx on public.casos (empresa_id);
create index casos_estado_idx     on public.casos (empresa_id, estado);
create index casos_cliente_id_idx on public.casos (cliente_id);
create index casos_equipo_id_idx  on public.casos (equipo_id);
create index casos_creado_en_idx  on public.casos (creado_en);

create trigger casos_actualizado_en
  before update on public.casos
  for each row execute function public.tocar_actualizado_en();

-- Prepara y valida el caso antes de guardarlo.
create or replace function public.casos_preparar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    -- La empresa es siempre la del cliente.
    new.empresa_id := coalesce((select c.empresa_id from public.clientes c where c.id = new.cliente_id), new.empresa_id);
    new.creado_por := coalesce(auth.uid(), new.creado_por);
    new.estado     := 'por_programar';
    new.motivo_espera_id := null;
    new.reaperturas := 0;
    new.cerrado_por := null; new.cerrado_en := null;
    new.anulado_por := null; new.anulado_en := null; new.motivo_anulacion := null;
  else
    -- Estos datos no cambian después de crear el caso.
    new.empresa_id     := old.empresa_id;
    new.numero         := old.numero;
    new.creado_por     := old.creado_por;
    new.creado_en      := old.creado_en;
    new.cliente_id     := old.cliente_id;
    new.caso_origen_id := old.caso_origen_id;
  end if;

  if not exists (select 1 from public.sedes s where s.id = new.sede_id and s.cliente_id = new.cliente_id) then
    raise exception 'La sede no pertenece al cliente';
  end if;
  if not exists (select 1 from public.contactos c where c.id = new.contacto_id and c.cliente_id = new.cliente_id) then
    raise exception 'El contacto no pertenece al cliente';
  end if;
  if not exists (select 1 from public.equipos e where e.id = new.equipo_id and e.cliente_id = new.cliente_id) then
    raise exception 'El equipo no pertenece al cliente';
  end if;
  if not exists (select 1 from public.canales x where x.id = new.canal_id and x.empresa_id = new.empresa_id)
     or not exists (select 1 from public.tipos_servicio x where x.id = new.tipo_servicio_id and x.empresa_id = new.empresa_id)
     or not exists (select 1 from public.modalidades x where x.id = new.modalidad_id and x.empresa_id = new.empresa_id)
     or not exists (select 1 from public.modos_servicio x where x.id = new.modo_servicio_id and x.empresa_id = new.empresa_id) then
    raise exception 'Hay valores de catálogo que no pertenecen a la empresa';
  end if;
  if tg_op = 'INSERT' and new.caso_origen_id is not null and not exists (
    select 1 from public.casos o
    where o.id = new.caso_origen_id and o.empresa_id = new.empresa_id and o.cliente_id = new.cliente_id
  ) then
    raise exception 'El caso de origen debe ser del mismo cliente';
  end if;

  if tg_op = 'INSERT' or new.equipo_id is distinct from old.equipo_id then
    new.modo_sugerido_id := public.sugerir_modo_servicio(new.equipo_id);
  else
    new.modo_sugerido_id := old.modo_sugerido_id;
  end if;

  if tg_op = 'INSERT' then
    new.numero := public.siguiente_numero(new.empresa_id, 'caso');
  end if;

  return new;
end;
$$;

-- El nombre empieza con "a_" para que corra antes que la protección del flujo.
create trigger a_casos_preparar
  before insert or update on public.casos
  for each row execute function public.casos_preparar();

-- El estado y los datos del flujo solo cambian con las funciones.
-- Un caso cerrado o anulado ya no se edita.
create or replace function public.casos_proteger_flujo()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if public.en_flujo() then
    return new;
  end if;
  if old.estado in ('cerrado', 'anulado') then
    raise exception 'El caso está %: ya no se modifica', case old.estado when 'cerrado' then 'cerrado' else 'anulado' end;
  end if;
  if (new.estado, new.motivo_espera_id, new.reaperturas, new.cerrado_por, new.cerrado_en,
      new.anulado_por, new.anulado_en, new.motivo_anulacion)
     is distinct from
     (old.estado, old.motivo_espera_id, old.reaperturas, old.cerrado_por, old.cerrado_en,
      old.anulado_por, old.anulado_en, old.motivo_anulacion) then
    raise exception 'El estado del caso solo cambia con las acciones del flujo';
  end if;
  return new;
end;
$$;

create trigger b_casos_proteger_flujo
  before update on public.casos
  for each row execute function public.casos_proteger_flujo();

-- ---------------------------------------------------------
-- Historial de estados (solo inserción)
-- ---------------------------------------------------------
create table public.historial_estados (
  id               uuid primary key default gen_random_uuid(),
  empresa_id       uuid not null references public.empresas (id),
  caso_id          uuid not null references public.casos (id),
  estado_anterior  text,
  estado_nuevo     text not null,
  usuario_id       uuid references public.perfiles (id),
  motivo           text,
  fecha            timestamptz not null default now(),
  creado_en        timestamptz not null default now(),
  actualizado_en   timestamptz not null default now()
);
create index historial_estados_caso_idx on public.historial_estados (caso_id, fecha);

create or replace function public.casos_registrar_historial()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.estado is distinct from old.estado then
    insert into public.historial_estados (empresa_id, caso_id, estado_anterior, estado_nuevo, usuario_id, motivo)
    values (
      new.empresa_id, new.id,
      case when tg_op = 'INSERT' then null else old.estado end,
      new.estado,
      auth.uid(),
      nullif(coalesce(current_setting('rp.motivo', true), ''), '')
    );
  end if;
  return new;
end;
$$;

create trigger casos_historial
  after insert or update of estado on public.casos
  for each row execute function public.casos_registrar_historial();

-- Tablas de solo inserción: nadie las edita ni las borra.
create or replace function public.solo_insercion()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Este registro no se puede modificar ni borrar' using errcode = '42501';
end;
$$;

create trigger historial_estados_solo_insercion
  before update or delete on public.historial_estados
  for each row execute function public.solo_insercion();

-- ---------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------
alter table public.casos enable row level security;
alter table public.historial_estados enable row level security;

-- Oficina: los casos de su empresa. El técnico ve los suyos
-- (política en la migración de reportes).
-- TODO(especificación v1): el superadmin definirá qué ve el rol consulta.
create policy casos_leer on public.casos
  for select to authenticated
  using (
    public.puede_ver_empresa(empresa_id)
    and (public.es_superadmin() or public.tiene_rol('gerente')
         or public.tiene_rol('coordinador') or public.tiene_rol('consulta'))
  );

create policy casos_crear on public.casos
  for insert to authenticated
  with check (public.es_coordinador_de(empresa_id));

create policy casos_editar on public.casos
  for update to authenticated
  using (public.es_coordinador_de(empresa_id))
  with check (public.es_coordinador_de(empresa_id));
-- Sin política de borrado: los casos no se borran (se anulan).

-- El historial lo ve quien puede ver el caso. Se escribe solo con el trigger.
create policy historial_estados_leer on public.historial_estados
  for select to authenticated
  using (exists (select 1 from public.casos c where c.id = caso_id));

-- ---------------------------------------------------------
-- Técnicos con rol vigente, para asignar y filtrar.
-- ---------------------------------------------------------
create view public.tecnicos with (security_invoker = true) as
select p.id, p.empresa_id, p.nombre_completo
from public.perfiles p
where public.es_tecnico_vigente(p.id, p.empresa_id);
