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
-- Roles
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
  ('administrador', 'Administrador',           true),
  ('coordinadora',  'Coordinadora de Soporte', true),
  ('jefe_tecnico',  'Jefe Técnico',            true),
  ('tecnico',       'Técnico',                 true),
  ('ventas',        'Ventas',                  false);

-- =========================================================
-- Perfiles (uno por usuario de Auth)
-- =========================================================
create table public.perfiles (
  id               uuid primary key references auth.users (id) on delete cascade,
  nombre_completo  text not null,
  email            text not null,
  telefono         text,
  rol_id           uuid references public.roles (id),
  activo           boolean not null default true,
  creado_en        timestamptz not null default now(),
  actualizado_en   timestamptz not null default now()
);

create index perfiles_rol_id_idx on public.perfiles (rol_id);

create trigger perfiles_actualizado_en
  before update on public.perfiles
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- Crea el perfil automáticamente al crear un usuario.
-- El rol sale de raw_app_meta_data (solo el servidor lo escribe),
-- nunca de raw_user_meta_data (lo escribe el propio usuario).
-- =========================================================
create or replace function public.crear_perfil_nuevo_usuario()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.perfiles (id, nombre_completo, email, telefono, rol_id)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'nombre_completo', new.email),
    new.email,
    new.raw_user_meta_data ->> 'telefono',
    (select r.id from public.roles r where r.codigo = new.raw_app_meta_data ->> 'rol')
  );
  return new;
end;
$$;

create trigger al_crear_usuario
  after insert on auth.users
  for each row execute function public.crear_perfil_nuevo_usuario();