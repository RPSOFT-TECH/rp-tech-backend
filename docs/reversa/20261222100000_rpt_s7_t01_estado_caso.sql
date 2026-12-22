-- Reversa de 20261222100000_rpt_s7_t01_estado_caso.sql (RPT-S7-T01).
-- Se pierden el estado elegido por la coordinadora y su historial.
-- casos.estado no se toca. El motivo Pago pendiente se quita solo si nadie lo
-- usa; si está en uso, se queda en el catálogo.
begin;

drop function public.cambiar_estado_caso(uuid, text, uuid, text);
drop trigger casos_registrar_estado_caso on public.casos;
drop function public.casos_registrar_estado_caso();
drop trigger c_casos_seguir_estado_caso on public.casos;
drop function public.casos_seguir_estado_caso();
drop table public.historial_estado_caso;

drop trigger empresas_crear_motivo_pago on public.empresas;
drop function public.empresas_crear_motivo_pago_trg();
drop function public.crear_motivo_pago_pendiente(uuid);

alter table public.casos drop column estado_caso;

do $$
declare
  m record;
begin
  for m in select id from public.motivos_espera where nombre = 'Pago pendiente' loop
    begin
      delete from public.motivos_espera where id = m.id;
    exception when foreign_key_violation then
      null;
    end;
  end loop;
end;
$$;

do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261222100000';
  end if;
end;
$$;

commit;
