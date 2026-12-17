-- Reversa de 20261215150000_restablecer_clave.sql. No borra datos: el
-- registro queda como restablecimientos_clave_respaldo. Antes, quitar la
-- función del servidor usuarios-clave (supabase functions delete usuarios-clave).
begin;
alter table public.restablecimientos_clave rename to restablecimientos_clave_respaldo;
do $$ begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261215150000';
  end if;
end $$;
commit;
