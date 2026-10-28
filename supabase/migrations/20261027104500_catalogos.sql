-- =========================================================
-- Catálogos multiempresa
-- Siete tablas con empresa_id, RLS via aplicar_rls_catalogo,
-- seed automático al crear empresa.
-- =========================================================

-- =========================================================
-- 1. Tablas de catálogos
-- =========================================================

-- tipos_servicio
create table public.tipos_servicio (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint tipos_servicio_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger tipos_servicio_actualizado_en
  before update on public.tipos_servicio
  for each row execute function public.tocar_actualizado_en();

-- modos_servicio
create table public.modos_servicio (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint modos_servicio_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger modos_servicio_actualizado_en
  before update on public.modos_servicio
  for each row execute function public.tocar_actualizado_en();

-- modalidades
create table public.modalidades (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint modalidades_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger modalidades_actualizado_en
  before update on public.modalidades
  for each row execute function public.tocar_actualizado_en();

-- canales
create table public.canales (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint canales_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger canales_actualizado_en
  before update on public.canales
  for each row execute function public.tocar_actualizado_en();

-- lineas_maquina
create table public.lineas_maquina (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint lineas_maquina_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger lineas_maquina_actualizado_en
  before update on public.lineas_maquina
  for each row execute function public.tocar_actualizado_en();

-- modelos_cabezal
create table public.modelos_cabezal (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint modelos_cabezal_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger modelos_cabezal_actualizado_en
  before update on public.modelos_cabezal
  for each row execute function public.tocar_actualizado_en();

-- motivos_espera
create table public.motivos_espera (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null,
  orden           integer not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint motivos_espera_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger motivos_espera_actualizado_en
  before update on public.motivos_espera
  for each row execute function public.tocar_actualizado_en();

-- =========================================================
-- 2. Función para crear catálogos iniciales por empresa
-- =========================================================
create or replace function public.crear_catalogos_iniciales(p_empresa_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- tipos_servicio (5)
  insert into public.tipos_servicio (empresa_id, nombre, orden) values
    (p_empresa_id, 'Inspección y diagnóstico', 1),
    (p_empresa_id, 'Instalación', 2),
    (p_empresa_id, 'Mantenimiento', 3),
    (p_empresa_id, 'Capacitación', 4),
    (p_empresa_id, 'Perfilación de color', 5);

  -- modos_servicio (3)
  insert into public.modos_servicio (empresa_id, nombre, orden) values
    (p_empresa_id, 'Garantía del equipo', 1),
    (p_empresa_id, 'Garantía de soporte técnico', 2),
    (p_empresa_id, 'Facturado', 3);

  -- modalidades (3)
  insert into public.modalidades (empresa_id, nombre, orden) values
    (p_empresa_id, 'Presencial', 1),
    (p_empresa_id, 'Remoto', 2),
    (p_empresa_id, 'En taller', 3);

  -- canales (2)
  insert into public.canales (empresa_id, nombre, orden) values
    (p_empresa_id, 'Llamada', 1),
    (p_empresa_id, 'WhatsApp', 2);

  -- lineas_maquina (8)
  insert into public.lineas_maquina (empresa_id, nombre, orden) values
    (p_empresa_id, 'Sublimación', 1),
    (p_empresa_id, 'DTF', 2),
    (p_empresa_id, 'DTF UV', 3),
    (p_empresa_id, 'Calandra', 4),
    (p_empresa_id, 'UV cama plana', 5),
    (p_empresa_id, 'Ecosolvente', 6),
    (p_empresa_id, 'Láser', 7),
    (p_empresa_id, 'Láser textil', 8);

  -- modelos_cabezal (9)
  insert into public.modelos_cabezal (empresa_id, nombre, orden) values
    (p_empresa_id, 'Epson i3200', 1),
    (p_empresa_id, 'Epson i1600', 2),
    (p_empresa_id, 'Epson 4720', 3),
    (p_empresa_id, 'Epson DX5', 4),
    (p_empresa_id, 'Epson DX7', 5),
    (p_empresa_id, 'Epson XP600', 6),
    (p_empresa_id, 'Epson TX800', 7),
    (p_empresa_id, 'Konica 512i', 8),
    (p_empresa_id, 'Otros', 9);

  -- motivos_espera (5)
  insert into public.motivos_espera (empresa_id, nombre, orden) values
    (p_empresa_id, 'Pieza o repuesto', 1),
    (p_empresa_id, 'Aprobación de cotización', 2),
    (p_empresa_id, 'Reprogramación del cliente', 3),
    (p_empresa_id, 'Continúa otro día', 4),
    (p_empresa_id, 'Otro', 5);
end;
$$;

-- =========================================================
-- 3. Trigger: al crear empresa, poblar sus catálogos
-- =========================================================
create or replace function public.empresas_crear_catalogos_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_catalogos_iniciales(new.id);
  return new;
end;
$$;

create trigger empresas_crear_catalogos
  after insert on public.empresas
  for each row execute function public.empresas_crear_catalogos_trg();

-- =========================================================
-- 4. Aplicar RLS a las siete tablas
-- =========================================================
select public.aplicar_rls_catalogo('tipos_servicio');
select public.aplicar_rls_catalogo('modos_servicio');
select public.aplicar_rls_catalogo('modalidades');
select public.aplicar_rls_catalogo('canales');
select public.aplicar_rls_catalogo('lineas_maquina');
select public.aplicar_rls_catalogo('modelos_cabezal');
select public.aplicar_rls_catalogo('motivos_espera');