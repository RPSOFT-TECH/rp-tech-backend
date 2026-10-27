-- =========================================================
-- Utilidad: actualiza "actualizado_en" al modificar una fila.
-- La usan todas las tablas del proyecto.
-- =========================================================
create or replace function public.tocar_actualizado_en()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.actualizado_en := now();
  return new;
end;
$$;

-- =========================================================
-- Empresas (el sistema es multiempresa)
-- =========================================================
create table public.empresas (
  id              uuid primary key default gen_random_uuid(),
  nombre          text not null,
  ruc             text unique check (ruc ~ '^[0-9]{11}$'),
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);

create trigger empresas_actualizado_en
  before update on public.empresas
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- Roles (globales: única tabla sin empresa_id)
-- =========================================================
create table public.roles (
  id              uuid primary key default gen_random_uuid(),
  codigo          text not null unique,
  nombre          text not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);

create trigger roles_actualizado_en
  before update on public.roles
  for each row execute function public.tocar_actualizado_en();

insert into public.roles (codigo, nombre, activo) values
  ('superadmin',  'Superadministrador',     true),
  ('gerente',     'Gerente',                true),
  ('coordinador', 'Coordinador de Soporte', true),
  ('tecnico',     'Técnico',                true),
  ('consulta',    'Consulta',               true),
  ('ventas',      'Ventas',                 false);

-- =========================================================
-- Perfiles (uno por usuario de Auth). Sin rol: los roles
-- van en usuario_roles.
-- =========================================================
create table public.perfiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  empresa_id       uuid not null references public.empresas (id),
  nombre_completo  text not null,
  email            text not null,
  telefono         text,
  activo           boolean not null default true,
  creado_en        timestamptz not null default now(),
  actualizado_en   timestamptz not null default now()
);

create index perfiles_empresa_id_idx on public.perfiles (empresa_id);

create trigger perfiles_actualizado_en
  before update on public.perfiles
  for each row execute function public.tocar_actualizado_en();

-- Crea el perfil al crear un usuario. La empresa sale de
-- raw_app_meta_data (solo el servidor la escribe), nunca de
-- raw_user_meta_data (la escribe el propio usuario).
create or replace function public.crear_perfil_nuevo_usuario()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := nullif(new.raw_app_meta_data ->> 'empresa_id', '')::uuid;
begin
  if v_empresa is null then
    raise exception 'El usuario debe tener empresa_id en raw_app_meta_data';
  end if;

  insert into public.perfiles (id, empresa_id, nombre_completo, email, telefono)
  values (
    new.id,
    v_empresa,
    coalesce(new.raw_user_meta_data ->> 'nombre_completo', new.email),
    new.email,
    new.raw_user_meta_data ->> 'telefono'
  );
  return new;
end;
$$;

create trigger al_crear_usuario
  after insert on auth.users
  for each row execute function public.crear_perfil_nuevo_usuario();

-- =========================================================
-- Asignaciones de roles con vigencia (desde / hasta).
-- Al rotar el Coordinador se pone "hasta" a la anterior y se
-- crea una nueva: no se borra el historial.
-- =========================================================
create table public.usuario_roles (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  perfil_id       uuid not null references public.perfiles (id) on delete cascade,
  rol_id          uuid not null references public.roles (id),
  desde           date not null default (now() at time zone 'America/Lima')::date,
  hasta           date,
  asignado_por    uuid references public.perfiles (id),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint usuario_roles_fechas check (hasta is null or hasta >= desde)
);

create index usuario_roles_perfil_id_idx  on public.usuario_roles (perfil_id);
create index usuario_roles_empresa_id_idx on public.usuario_roles (empresa_id);

create trigger usuario_roles_actualizado_en
  before update on public.usuario_roles
  for each row execute function public.tocar_actualizado_en();

-- La empresa de la asignación siempre es la del perfil.
create or replace function public.usuario_roles_fijar_empresa()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select p.empresa_id into new.empresa_id
  from public.perfiles p
  where p.id = new.perfil_id;
  return new;
end;
$$;

create trigger usuario_roles_empresa
  before insert or update of perfil_id on public.usuario_roles
  for each row execute function public.usuario_roles_fijar_empresa();
