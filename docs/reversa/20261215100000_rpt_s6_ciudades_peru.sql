-- Reversa de 20261215100000_rpt_s6_ciudades_peru.sql.
-- Las empresas nuevas vuelven a nacer solo con Lima. Las provincias
-- cargadas se desactivan salvo las que ya usa alguna dirección (no se
-- borran: las direcciones apuntan a ellas). La columna departamento queda.
begin;
create or replace function public.crear_ciudades_iniciales(p_empresa uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.ciudades (empresa_id, nombre, pide_distrito, orden)
  values (p_empresa, 'Lima', true, 1)
  on conflict (empresa_id, nombre) do nothing;
$$;
revoke execute on function public.crear_ciudades_iniciales(uuid) from public, anon, authenticated;
update public.ciudades c set activo = false
where c.departamento is not null and c.nombre <> 'Lima'
  and not exists (select 1 from public.sedes s where s.ciudad_id = c.id);
do $$ begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261215100000';
  end if;
end $$;
commit;
