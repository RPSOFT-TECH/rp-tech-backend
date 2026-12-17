-- =========================================================
-- RPT-S6-T07: servicios y líneas de equipo de las decisiones del Sprint 6.
--
--   Servicios (alias): Diagnóstico (Diag.), Mantenimiento (Mant.),
--   Capacitación (Capac.), Perfilación (Perfil.), Reparación (Repar.),
--   Instalación (Inst.) y Activación (Activ.). Los cuatro que tenían otro
--   nombre se renombran (sus casos siguen apuntando al mismo registro).
--
--   Líneas (alias): IMP SUBLIM., DTF, DTF-UV, C-PLANA, CALANDRA, LASER TEX.,
--   LASER CORTE, IMP SOLVENT, HORNO, MINI DTF y OTRO. Las existentes
--   conservan su nombre y reciben el alias; se agregan Horno, Mini DTF y Otro.
--   lleva_cabezal (T05): sublimación, DTF, DTF-UV, cama plana, solvente y
--   mini DTF sí; calandra, láser textil, láser de corte y horno no.
--
-- El motivo de espera "Respuesta del cliente" ya está desde 20261214120000.
-- Solo agrega columnas y filas, y renombra cuatro servicios.
-- =========================================================

alter table public.lineas_maquina
  add column alias text check (alias is null or char_length(btrim(alias)) between 1 and 14),
  add column lleva_cabezal boolean not null default true;

create or replace function public.aplicar_catalogos_s6(p_empresa uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Servicios: renombrar los de antes (si no existe ya el nombre nuevo).
  update public.tipos_servicio t set nombre = x.nuevo
  from (values ('Inspección y diagnóstico', 'Diagnóstico'),
               ('Mantenimiento general',    'Mantenimiento'),
               ('Entrenamiento técnico',    'Capacitación'),
               ('Perfilación de color',     'Perfilación')) as x(viejo, nuevo)
  where t.empresa_id = p_empresa and t.nombre = x.viejo
    and not exists (select 1 from public.tipos_servicio o where o.empresa_id = p_empresa and o.nombre = x.nuevo);

  insert into public.tipos_servicio (empresa_id, nombre, orden, alias)
  select p_empresa, x.nombre, x.orden, x.alias
  from (values ('Diagnóstico', 1, 'Diag.'), ('Mantenimiento', 2, 'Mant.'), ('Capacitación', 3, 'Capac.'),
               ('Perfilación', 4, 'Perfil.'), ('Reparación', 5, 'Repar.'), ('Instalación', 6, 'Inst.'),
               ('Activación', 7, 'Activ.')) as x(nombre, orden, alias)
  on conflict (empresa_id, nombre) do update set orden = excluded.orden, alias = excluded.alias;

  -- Líneas: alias y cabezal de las existentes; agregar las que faltan.
  update public.lineas_maquina l set alias = x.alias, lleva_cabezal = x.cabezal
  from (values ('Sublimación', 'IMP SUBLIM.', true), ('DTF', 'DTF', true), ('DTF UV', 'DTF-UV', true),
               ('UV cama plana', 'C-PLANA', true), ('Calandra', 'CALANDRA', false),
               ('Láser textil', 'LASER TEX.', false), ('Láser', 'LASER CORTE', false),
               ('Ecosolvente', 'IMP SOLVENT', true)) as x(nombre, alias, cabezal)
  where l.empresa_id = p_empresa and l.nombre = x.nombre;

  insert into public.lineas_maquina (empresa_id, nombre, orden, alias, lleva_cabezal)
  select p_empresa, x.nombre, x.orden, x.alias, x.cabezal
  from (values ('Horno', 9, 'HORNO', false), ('Mini DTF', 10, 'MINI DTF', true), ('Otro', 11, 'OTRO', true))
         as x(nombre, orden, alias, cabezal)
  on conflict (empresa_id, nombre) do nothing;
end;
$$;
revoke execute on function public.aplicar_catalogos_s6(uuid) from public, anon, authenticated;

-- Empresas nuevas: después de crear sus catálogos y modelos (los triggers corren por nombre).
create or replace function public.empresas_s6_catalogos_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.aplicar_catalogos_s6(new.id);
  return new;
end;
$$;
revoke execute on function public.empresas_s6_catalogos_trg() from public, anon, authenticated;

create trigger empresas_s6_catalogos
  after insert on public.empresas
  for each row execute function public.empresas_s6_catalogos_trg();

select public.aplicar_catalogos_s6(id) from public.empresas;
