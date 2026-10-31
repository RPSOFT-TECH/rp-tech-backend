-- =========================================================
-- Clientes, contactos, sedes y equipos (multiempresa)
-- El RUC y el numero de serie son unicos por empresa.
-- Catálogos de líneas y cabezales: los de la Tarea 1.
-- =========================================================

-- =========================================================
-- 1. Tabla clientes
-- =========================================================
create table public.clientes (
  id                    uuid primary key default gen_random_uuid(),
  empresa_id            uuid not null references public.empresas (id) default public.empresa_actual(),
  razon_social          text not null,
  ruc                   text not null check (ruc ~ '^[0-9]{11}$'),
  telefono              text,
  email                 text,
  soporte_vigente       boolean not null default false,
  soporte_verificado_en timestamptz,
  soporte_verificado_por uuid references public.perfiles (id) on delete set null,
  activo                boolean not null default true,
  creado_en             timestamptz not null default now(),
  actualizado_en        timestamptz not null default now(),
  constraint clientes_empresa_id_ruc_key unique (empresa_id, ruc),
  -- Permite referenciar al cliente junto con su empresa
  -- (llaves foráneas compuestas de contactos, sedes y equipos).
  constraint clientes_empresa_id_id_key unique (empresa_id, id)
);

create index clientes_empresa_id_idx on public.clientes (empresa_id);

create trigger clientes_actualizado_en
  before update on public.clientes
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- 2. Tabla contactos
-- =========================================================
create table public.contactos (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  cliente_id      uuid not null,
  nombre          text not null,
  cargo           text,
  telefono        text,
  email           text,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  -- on delete restrict: no se puede borrar un cliente con contactos.
  constraint contactos_cliente_fk foreign key (empresa_id, cliente_id)
    references public.clientes (empresa_id, id) on delete restrict
);

create index contactos_empresa_id_idx on public.contactos (empresa_id);
create index contactos_cliente_id_idx on public.contactos (cliente_id);

create trigger contactos_actualizado_en
  before update on public.contactos
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- 3. Tabla sedes
-- =========================================================
create table public.sedes (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  cliente_id      uuid not null,
  nombre          text not null,
  direccion       text not null,
  distrito        text not null,
  referencia      text,
  principal       boolean not null default false,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  -- on delete restrict: no se puede borrar un cliente con sedes.
  constraint sedes_cliente_fk foreign key (empresa_id, cliente_id)
    references public.clientes (empresa_id, id) on delete restrict,
  constraint sedes_empresa_id_id_key unique (empresa_id, id)
);

create index sedes_empresa_id_idx on public.sedes (empresa_id);
create index sedes_cliente_id_idx on public.sedes (cliente_id);

-- Solo una sede principal por cliente.
create unique index sedes_cliente_principal_unico
  on public.sedes (cliente_id) where principal;

create trigger sedes_actualizado_en
  before update on public.sedes
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- 4. Tabla equipos
-- =========================================================
create table public.equipos (
  id                uuid primary key default gen_random_uuid(),
  empresa_id        uuid not null references public.empresas (id) default public.empresa_actual(),
  cliente_id        uuid not null,
  sede_id           uuid,
  linea_id          uuid not null references public.lineas_maquina (id),
  modelo            text not null,
  numero_serie      text not null,
  cabezal_modelo_id uuid references public.modelos_cabezal (id),
  cabezal_cantidad  integer check (cabezal_cantidad in (1, 2, 3, 4, 6, 8)),
  fecha_instalacion date,
  activo            boolean not null default true,
  creado_en         timestamptz not null default now(),
  actualizado_en    timestamptz not null default now(),
  -- on delete restrict: no se puede borrar un cliente con equipos.
  constraint equipos_cliente_fk foreign key (empresa_id, cliente_id)
    references public.clientes (empresa_id, id) on delete restrict,
  -- La sede del equipo pertenece a la misma empresa que el equipo.
  constraint equipos_sede_fk foreign key (empresa_id, sede_id)
    references public.sedes (empresa_id, id) on delete restrict,
  constraint equipos_empresa_id_numero_serie_key unique (empresa_id, numero_serie)
);

create index equipos_empresa_id_idx on public.equipos (empresa_id);
create index equipos_cliente_id_idx on public.equipos (cliente_id);
create index equipos_sede_id_idx on public.equipos (sede_id);

create trigger equipos_actualizado_en
  before update on public.equipos
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- 5. Triggers de negocio
-- =========================================================

-- El sello del soporte solo lo escribe este trigger: no se puede
-- atribuir la verificación a otro usuario ni cambiarle la fecha a mano.
create or replace function public.clientes_actualizar_soporte_verificado()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.soporte_vigente then
      new.soporte_verificado_en  := now();
      new.soporte_verificado_por := auth.uid();
    else
      new.soporte_verificado_en  := null;
      new.soporte_verificado_por := null;
    end if;
    return new;
  end if;

  if new.soporte_vigente is distinct from old.soporte_vigente then
    new.soporte_verificado_en  := now();
    new.soporte_verificado_por := auth.uid();
  else
    -- Sin cambio en soporte_vigente el sello se queda como estaba.
    new.soporte_verificado_en  := old.soporte_verificado_en;
    new.soporte_verificado_por := old.soporte_verificado_por;
  end if;

  return new;
end;
$$;

create trigger clientes_soporte_verificado
  before insert or update on public.clientes
  for each row execute function public.clientes_actualizar_soporte_verificado();

-- La sede de un equipo debe ser de su mismo cliente, y la línea y el
-- cabezal deben salir de los catálogos de su misma empresa.
create or replace function public.equipos_validar_referencias()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cliente uuid;
  v_empresa uuid;
begin
  if new.sede_id is not null then
    select s.cliente_id, s.empresa_id into v_cliente, v_empresa
    from public.sedes s
    where s.id = new.sede_id;

    if v_cliente is null then
      raise exception 'La sede % no existe', new.sede_id;
    end if;

    if v_cliente <> new.cliente_id then
      raise exception 'La sede % pertenece a otro cliente', new.sede_id;
    end if;

    if v_empresa <> new.empresa_id then
      raise exception 'La sede % pertenece a otra empresa', new.sede_id;
    end if;
  end if;

  select l.empresa_id into v_empresa
  from public.lineas_maquina l
  where l.id = new.linea_id;

  if v_empresa is null then
    raise exception 'La línea de máquina % no existe', new.linea_id;
  end if;

  if v_empresa <> new.empresa_id then
    raise exception 'La línea de máquina % pertenece a otra empresa', new.linea_id;
  end if;

  if new.cabezal_modelo_id is not null then
    select m.empresa_id into v_empresa
    from public.modelos_cabezal m
    where m.id = new.cabezal_modelo_id;

    if v_empresa is null then
      raise exception 'El modelo de cabezal % no existe', new.cabezal_modelo_id;
    end if;

    if v_empresa <> new.empresa_id then
      raise exception 'El modelo de cabezal % pertenece a otra empresa', new.cabezal_modelo_id;
    end if;
  end if;

  return new;
end;
$$;

create trigger equipos_validar_referencias
  before insert or update on public.equipos
  for each row execute function public.equipos_validar_referencias();

-- =========================================================
-- 6. RLS
-- Regla de las tablas de clientes, sedes, contactos y equipos:
-- lee quien puede ver la empresa; crea y edita el coordinador, el
-- gerente o el superadmin de esa empresa; borra el gerente o el
-- superadmin.
-- Uso en una migración: select public.aplicar_rls_operacion('clientes');
-- =========================================================
create or replace function public.aplicar_rls_operacion(p_tabla text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  execute format('alter table public.%I enable row level security', p_tabla);

  execute format(
    'create policy %I on public.%I for select to authenticated '
    'using (public.puede_ver_empresa(empresa_id))',
    p_tabla || '_leer', p_tabla);

  execute format(
    'create policy %I on public.%I for insert to authenticated '
    'with check (public.es_superadmin() or (empresa_id = public.empresa_actual() '
    'and (public.tiene_rol(''coordinador'') or public.tiene_rol(''gerente''))))',
    p_tabla || '_crear', p_tabla);

  execute format(
    'create policy %I on public.%I for update to authenticated '
    'using (public.es_superadmin() or (empresa_id = public.empresa_actual() '
    'and (public.tiene_rol(''coordinador'') or public.tiene_rol(''gerente'')))) '
    'with check (public.es_superadmin() or (empresa_id = public.empresa_actual() '
    'and (public.tiene_rol(''coordinador'') or public.tiene_rol(''gerente''))))',
    p_tabla || '_editar', p_tabla);

  execute format(
    'create policy %I on public.%I for delete to authenticated '
    'using (public.es_superadmin() or (empresa_id = public.empresa_actual() '
    'and public.tiene_rol(''gerente'')))',
    p_tabla || '_borrar', p_tabla);
end;
$$;

revoke execute on function public.aplicar_rls_operacion(text) from public, anon, authenticated;

select public.aplicar_rls_operacion('clientes');
select public.aplicar_rls_operacion('contactos');
select public.aplicar_rls_operacion('sedes');
select public.aplicar_rls_operacion('equipos');
