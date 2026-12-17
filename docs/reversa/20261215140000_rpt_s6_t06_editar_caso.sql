-- Reversa de 20261215140000_rpt_s6_t06_editar_caso.sql. No borra datos: el
-- historial queda como historial_cambios_caso_respaldo.
begin;
drop function public.editar_caso(uuid, jsonb, text);
alter table public.historial_cambios_caso rename to historial_cambios_caso_respaldo;
do $$ begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261215140000';
  end if;
end $$;
commit;
