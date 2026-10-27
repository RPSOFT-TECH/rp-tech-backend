-- =========================================================
-- Funciones de acceso para las políticas RLS.
-- Corren con permisos del dueño para no depender del RLS
-- de las mismas tablas que consultan.
-- =========================================================

-- Empresa del usuario actual (solo si su perfil está activo).
create or replace function public.empresa_actual()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select p.empresa_id
  from public.perfiles p
  where p.id = auth.uid()
    and p.activo
$$;

-- ¿El usuario actual tiene este rol vigente hoy (hora de Lima)?
create or replace function public.tiene_rol(p_codigo text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.usuario_roles ur
    join public.roles r    on r.id = ur.rol_id
    join public.perfiles p on p.id = ur.perfil_id
    where ur.perfil_id = auth.uid()
      and r.codigo = p_codigo
      and r.activo
      and p.activo
      and ur.desde <= (now() at time zone 'America/Lima')::date
      and (ur.hasta is null or ur.hasta >= (now() at time zone 'America/Lima')::date)
  )
$$;

-- ¿Tiene al menos un rol vigente? Sin roles vigentes no hay acceso.
create or replace function public.tiene_algun_rol()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.usuario_roles ur
    join public.roles r    on r.id = ur.rol_id
    join public.perfiles p on p.id = ur.perfil_id
    where ur.perfil_id = auth.uid()
      and r.activo
      and p.activo
      and ur.desde <= (now() at time zone 'America/Lima')::date
      and (ur.hasta is null or ur.hasta >= (now() at time zone 'America/Lima')::date)
  )
$$;

create or replace function public.es_superadmin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.tiene_rol('superadmin')
$$;

-- ¿Puede ver los datos de esta empresa?
create or replace function public.puede_ver_empresa(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.es_superadmin()
      or (p_empresa = public.empresa_actual() and public.tiene_algun_rol())
$$;

revoke execute on function public.empresa_actual()        from public, anon;
revoke execute on function public.tiene_rol(text)         from public, anon;
revoke execute on function public.tiene_algun_rol()       from public, anon;
revoke execute on function public.es_superadmin()         from public, anon;
revoke execute on function public.puede_ver_empresa(uuid) from public, anon;
grant  execute on function public.empresa_actual()        to authenticated;
grant  execute on function public.tiene_rol(text)         to authenticated;
grant  execute on function public.tiene_algun_rol()       to authenticated;
grant  execute on function public.es_superadmin()         to authenticated;
grant  execute on function public.puede_ver_empresa(uuid) to authenticated;

-- =========================================================
-- RLS
-- =========================================================
alter table public.empresas      enable row level security;
alter table public.roles         enable row level security;
alter table public.perfiles      enable row level security;
alter table public.usuario_roles enable row level security;

-- Empresas: cada uno ve la suya; el superadmin, todas.
create policy empresas_leer on public.empresas
  for select to authenticated
  using (public.puede_ver_empresa(id));

create policy empresas_admin on public.empresas
  for all to authenticated
  using (public.es_superadmin())
  with check (public.es_superadmin());

-- Roles: los lee quien tiene algún rol vigente.
create policy roles_leer on public.roles
  for select to authenticated
  using (public.tiene_algun_rol());

create policy roles_admin on public.roles
  for all to authenticated
  using (public.es_superadmin())
  with check (public.es_superadmin());

-- Perfiles: el propio; la oficina, los de su empresa; el superadmin, todos.
create policy perfiles_leer on public.perfiles
  for select to authenticated
  using (
    public.es_superadmin()
    or (id = auth.uid() and public.tiene_algun_rol())
    or (
      empresa_id = public.empresa_actual()
      and (public.tiene_rol('gerente') or public.tiene_rol('coordinador') or public.tiene_rol('consulta'))
    )
  );

create policy perfiles_gestionar on public.perfiles
  for all to authenticated
  using (
    public.es_superadmin()
    or (empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))
  )
  with check (
    public.es_superadmin()
    or (empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))
  );

-- Asignaciones: las propias; gerente y coordinador, las de su empresa.
create policy usuario_roles_leer on public.usuario_roles
  for select to authenticated
  using (
    public.es_superadmin()
    or (perfil_id = auth.uid() and public.tiene_algun_rol())
    or (
      empresa_id = public.empresa_actual()
      and (public.tiene_rol('gerente') or public.tiene_rol('coordinador'))
    )
  );

-- El gerente asigna roles en su empresa, pero nunca superadmin.
create policy usuario_roles_gestionar on public.usuario_roles
  for all to authenticated
  using (
    public.es_superadmin()
    or (empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))
  )
  with check (
    public.es_superadmin()
    or (
      empresa_id = public.empresa_actual()
      and public.tiene_rol('gerente')
      and rol_id <> (select r.id from public.roles r where r.codigo = 'superadmin')
    )
  );

-- =========================================================
-- Regla de catálogos reutilizable (la usa Edwin).
-- Lee quien puede ver la empresa; gestiona el gerente de esa
-- empresa o el superadmin.
-- Uso en una migración: select public.aplicar_rls_catalogo('canales');
-- =========================================================
create or replace function public.aplicar_rls_catalogo(tabla text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  execute format('alter table public.%I enable row level security', tabla);
  execute format(
    'create policy %I on public.%I for select to authenticated '
    'using (public.puede_ver_empresa(empresa_id))',
    tabla || '_leer', tabla);
  execute format(
    'create policy %I on public.%I for all to authenticated '
    'using (public.es_superadmin() or (empresa_id = public.empresa_actual() and public.tiene_rol(''gerente''))) '
    'with check (public.es_superadmin() or (empresa_id = public.empresa_actual() and public.tiene_rol(''gerente'')))',
    tabla || '_gestionar', tabla);
end;
$$;

revoke execute on function public.aplicar_rls_catalogo(text) from public, anon, authenticated;
