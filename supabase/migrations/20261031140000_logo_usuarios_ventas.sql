-- =========================================================
-- Especificación v1, últimos puntos del backend:
--   1. Logo y archivos de la empresa (bucket "empresas").
--   2. Rol ventas: consulta casos y garantías (cuando se active).
-- La creación de usuarios está en la Edge Function "usuarios".
-- =========================================================

-- ---------------------------------------------------------
-- 1. Bucket "empresas": logo para el PDF.
--    Ruta de cada archivo: <empresa_id>/<nombre>
-- ---------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('empresas', 'empresas', false)
on conflict (id) do nothing;

-- Convierte el nombre de la carpeta en uuid sin fallar si no lo es.
create or replace function public.uuid_o_nulo(p_texto text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select case when p_texto ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then p_texto::uuid end
$$;

-- Lo ve quien puede ver la empresa.
create policy empresas_archivos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'empresas'
    and public.puede_ver_empresa(public.uuid_o_nulo((storage.foldername(name))[1]))
  );

-- Lo sube y lo cambia el Gerente de esa empresa (o el superadmin).
create policy empresas_archivos_subir on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'empresas'
    and (public.es_superadmin()
         or ((storage.foldername(name))[1] = public.empresa_actual()::text and public.tiene_rol('gerente')))
  );

create policy empresas_archivos_cambiar on storage.objects
  for update to authenticated
  using (
    bucket_id = 'empresas'
    and (public.es_superadmin()
         or ((storage.foldername(name))[1] = public.empresa_actual()::text and public.tiene_rol('gerente')))
  );

create policy empresas_archivos_borrar on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'empresas'
    and (public.es_superadmin()
         or ((storage.foldername(name))[1] = public.empresa_actual()::text and public.tiene_rol('gerente')))
  );

-- ---------------------------------------------------------
-- 2. Rol ventas: "Consulta casos y garantías" (solo lectura).
--    El rol está inactivo: estas políticas no tienen efecto
--    hasta que el superadmin lo active.
-- ---------------------------------------------------------
drop policy casos_leer on public.casos;
create policy casos_leer on public.casos
  for select to authenticated
  using (
    public.puede_ver_empresa(empresa_id)
    and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador')
         or public.tiene_rol('ventas')
         or (public.tiene_rol('consulta') and public.consulta_puede(empresa_id, 'casos')))
  );

-- Clientes y equipos: ahí está la garantía (soporte vigente y fecha de instalación).
do $$
declare
  t text;
begin
  foreach t in array array['clientes', 'contactos', 'sedes', 'equipos'] loop
    execute format('drop policy %I on public.%I', t || '_leer', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using ('
      'public.puede_ver_empresa(empresa_id) and ('
      'public.es_superadmin() or public.tiene_rol(''gerente'') or public.tiene_rol(''coordinador'') '
      'or public.tiene_rol(''tecnico'') or public.tiene_rol(''ventas'') '
      'or (public.tiene_rol(''consulta'') and public.consulta_puede(empresa_id, ''clientes''))))',
      t || '_leer', t);
  end loop;
end;
$$;
