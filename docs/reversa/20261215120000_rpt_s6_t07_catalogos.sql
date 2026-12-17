-- Reversa de 20261215120000_rpt_s6_t07_catalogos.sql.
-- Los cuatro servicios vuelven a sus nombres del Sprint 4. Reparación,
-- Activación, Horno, Mini DTF y Otro se desactivan (no se borran: puede
-- haber casos o equipos que los usan). Alias y lleva_cabezal se conservan.
begin;
drop trigger empresas_s6_catalogos on public.empresas;
drop function public.empresas_s6_catalogos_trg();
drop function public.aplicar_catalogos_s6(uuid);
update public.tipos_servicio t set nombre = x.viejo
from (values ('Diagnóstico', 'Inspección y diagnóstico'), ('Mantenimiento', 'Mantenimiento general'),
             ('Capacitación', 'Entrenamiento técnico'), ('Perfilación', 'Perfilación de color'))
       as x(nuevo, viejo)
where t.nombre = x.nuevo
  and not exists (select 1 from public.tipos_servicio o where o.empresa_id = t.empresa_id and o.nombre = x.viejo);
update public.tipos_servicio set activo = false where nombre in ('Reparación', 'Activación');
update public.lineas_maquina set activo = false where nombre in ('Horno', 'Mini DTF', 'Otro');
do $$ begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261215120000';
  end if;
end $$;
commit;
