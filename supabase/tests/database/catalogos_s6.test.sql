-- =========================================================
-- RPT-S6-T07: servicios y líneas de equipo del Sprint 6, con su alias.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

create temp table d on commit drop as
select id as rp from public.empresas where nombre = 'RP Tech Demo';

select is((select array_agg(nombre || '=' || alias order by orden) from public.tipos_servicio where empresa_id = (select rp from d) and activo),
  array['Diagnóstico=Diag.','Mantenimiento=Mant.','Capacitación=Capac.','Perfilación=Perfil.','Reparación=Repar.','Instalación=Inst.','Activación=Activ.'],
  '1. Los siete servicios con su alias, en el orden de las decisiones');
select ok((select count(*) from public.casos c join public.tipos_servicio t on t.id = c.tipo_servicio_id
            where t.nombre = 'Mantenimiento') > 0, '2. Los casos de "Mantenimiento general" siguen con su servicio, ahora Mantenimiento');
select is((select array_agg(alias order by orden) from public.lineas_maquina where empresa_id = (select rp from d)),
  array['IMP SUBLIM.','DTF','DTF-UV','CALANDRA','C-PLANA','IMP SOLVENT','LASER CORTE','LASER TEX.','HORNO','MINI DTF','OTRO'],
  '3. Las once líneas con su alias');
select is((select array_agg(alias order by alias) from public.lineas_maquina where empresa_id = (select rp from d) and not lleva_cabezal),
  array['CALANDRA','HORNO','LASER CORTE','LASER TEX.'], '4. Calandra, láser textil, láser de corte y horno no llevan cabezal');
select is((select count(*)::int from public.lineas_maquina where empresa_id = (select rp from d) and lleva_cabezal), 7,
  '5. Las demás llevan cabezal');
select ok((select count(*) from public.motivos_espera where empresa_id = (select rp from d) and nombre = 'Respuesta del cliente') = 1,
  '6. Motivo de espera Respuesta del cliente');

insert into public.empresas (nombre) values ('ZZ Empresa S6');
select is((select array_agg(nombre order by orden) from public.tipos_servicio
            where empresa_id = (select id from public.empresas where nombre = 'ZZ Empresa S6')),
  array['Diagnóstico','Mantenimiento','Capacitación','Perfilación','Reparación','Instalación','Activación'],
  '7. Una empresa nueva nace con los servicios del Sprint 6');
select is((select count(*)::int from public.lineas_maquina
            where empresa_id = (select id from public.empresas where nombre = 'ZZ Empresa S6') and alias is not null), 11,
  '8. ...y con las once líneas con alias');
select ok((select count(*) from public.modelos_equipo m join public.empresas e on e.id = m.empresa_id
            where e.nombre = 'ZZ Empresa S6') > 0, '9. ...y sus modelos de equipo siguen creándose');

select * from finish();
rollback;
