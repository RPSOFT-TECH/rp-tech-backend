-- =========================================================
-- Rol del usuario actual. Devuelve null si el perfil
-- o el rol están inactivos: en las políticas, null = sin acceso.
-- =========================================================
create or replace function public.rol_actual()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select r.codigo
  from public.perfiles p
  join public.roles r on r.id = p.rol_id
  where p.id = auth.uid()
    and p.activo
    and r.activo
$$;

revoke execute on function public.rol_actual() from public, anon;
grant execute on function public.rol_actual() to authenticated;

-- =========================================================
-- RLS de roles y perfiles
-- =========================================================
alter table public.roles    enable row level security;
alter table public.perfiles enable row level security;

create policy roles_leer on public.roles
  for select to authenticated
  using (public.rol_actual() is not null);

create policy roles_admin on public.roles
  for all to authenticated
  using (public.rol_actual() = 'administrador')
  with check (public.rol_actual() = 'administrador');

-- Cada quien ve su perfil; la oficina ve todos (para asignar técnicos).
create policy perfiles_leer on public.perfiles
  for select to authenticated
  using (
    (id = auth.uid() and public.rol_actual() is not null)
    or public.rol_actual() in ('administrador', 'coordinadora', 'jefe_tecnico')
  );

create policy perfiles_admin on public.perfiles
  for all to authenticated
  using (public.rol_actual() = 'administrador')
  with check (public.rol_actual() = 'administrador');

-- =========================================================
-- Regla de catálogos reutilizable (la usa Edwin):
-- todos los roles activos leen, solo el administrador escribe.
-- Uso en una migración: select public.aplicar_rls_catalogo('tipos_servicio');
-- =========================================================
create or replace function public.aplicar_rls_catalogo(tabla text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  execute format('alter table public.%I enable row level security', tabla);
  execute format(
    'create policy %I on public.%I for select to authenticated using (public.rol_actual() is not null)',
    tabla || '_leer', tabla);
  execute format(
    'create policy %I on public.%I for all to authenticated '
    'using (public.rol_actual() = ''administrador'') with check (public.rol_actual() = ''administrador'')',
    tabla || '_admin', tabla);
end;
$$;

revoke execute on function public.aplicar_rls_catalogo(text) from public, anon, authenticated;