create table public.sinot_motivos (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references public.empresas (id) on delete cascade,
  tipo text not null check (tipo in ('decision', 'novedad', 'anulacion')),
  nombre text not null check (char_length(btrim(nombre)) between 1 and 200),
  orden integer not null default 0,
  activo boolean not null default true,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint sinot_motivos_empresa_tipo_nombre_key unique (empresa_id, tipo, nombre)
);

create index sinot_motivos_empresa_tipo_activo_orden_idx
  on public.sinot_motivos (empresa_id, tipo, activo, orden, nombre);

create trigger sinot_motivos_actualizado_en
  before update on public.sinot_motivos
  for each row execute function public.tocar_actualizado_en();

alter table public.sinot_motivos enable row level security;

grant select, insert, update on public.sinot_motivos to authenticated;
revoke all on public.sinot_motivos from anon, public;
revoke delete, truncate, references, trigger on public.sinot_motivos from authenticated;

create policy sinot_motivos_select
  on public.sinot_motivos
  for select
  using (
    empresa_id = public.sinot_empresa_actual()
    and public.sinot_tiene_acceso_lectura()
  );

create policy sinot_motivos_gerencia_insert
  on public.sinot_motivos
  for insert
  with check (
    empresa_id = public.sinot_empresa_actual()
    and public.sinot_es_gerencia()
  );

create policy sinot_motivos_gerencia_update
  on public.sinot_motivos
  for update
  using (
    empresa_id = public.sinot_empresa_actual()
    and public.sinot_es_gerencia()
  )
  with check (
    empresa_id = public.sinot_empresa_actual()
    and public.sinot_es_gerencia()
  );
