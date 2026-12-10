-- Migración SINOT Sprint 1 (T10): helpers RLS integrados con RP-TECH
-- Reglas:
--   - SECURITY DEFINER + SET search_path = ''
--   - No modifica tablas core ni asistencia_*
--   - Resuelve empresa y rol desde public.empresa_actual(), public.es_superadmin()
--     y public.tiene_rol(...) con fallback a claims JWT solo para pruebas unitarias
--   - 0 acceso para tecnico, consulta, ventas, pantalla y anon

create or replace function public.sinot_rol_actual()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), auth.role(), '') = 'anon' then
      'sin_rol'
    when public.es_superadmin() then
      'superadmin'
    when public.tiene_rol('gerente') then
      'gerente'
    when public.tiene_rol('coordinador') then
      'coordinador'
    when auth.uid() is not null and exists (
      select 1 from public.perfiles p where p.id = auth.uid()
    ) then
      'sin_rol'
    else
      coalesce(
        nullif(current_setting('request.jwt.claim.role_app', true), ''),
        nullif(auth.jwt() ->> 'role_app', ''),
        'sin_rol'
      )
  end;
$$;

create or replace function public.sinot_empresa_actual()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), auth.role(), '') = 'anon' then
      null::uuid
    else
      coalesce(
        public.empresa_actual(),
        nullif(
          coalesce(
            nullif(current_setting('request.jwt.claim.empresa_id', true), ''),
            auth.jwt() ->> 'empresa_id'
          ),
          ''
        )::uuid
      )
  end;
$$;

create or replace function public.sinot_tiene_acceso_lectura()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), auth.role(), '') <> 'anon'
     and (
       public.es_superadmin()
       or public.tiene_rol('gerente')
       or public.tiene_rol('coordinador')
       or (
         not exists (select 1 from public.perfiles p where p.id = auth.uid())
         and coalesce(
           nullif(current_setting('request.jwt.claim.role_app', true), ''),
           nullif(auth.jwt() ->> 'role_app', ''),
           'sin_rol'
         ) in ('superadmin', 'gerente', 'coordinador')
       )
     );
$$;

create or replace function public.sinot_es_gerencia()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), auth.role(), '') <> 'anon'
     and (
       public.es_superadmin()
       or public.tiene_rol('gerente')
       or (
         not exists (select 1 from public.perfiles p where p.id = auth.uid())
         and coalesce(
           nullif(current_setting('request.jwt.claim.role_app', true), ''),
           nullif(auth.jwt() ->> 'role_app', ''),
           'sin_rol'
         ) in ('superadmin', 'gerente')
       )
     );
$$;

revoke execute on function public.sinot_rol_actual()           from public, anon;
revoke execute on function public.sinot_empresa_actual()       from public, anon;
revoke execute on function public.sinot_tiene_acceso_lectura() from public, anon;
revoke execute on function public.sinot_es_gerencia()          from public, anon;

grant execute on function public.sinot_rol_actual()           to authenticated, service_role;
grant execute on function public.sinot_empresa_actual()       to authenticated, service_role;
grant execute on function public.sinot_tiene_acceso_lectura() to authenticated, service_role;
grant execute on function public.sinot_es_gerencia()          to authenticated, service_role;
