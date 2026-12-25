-- Reversa de 20261223100000_rpt_s7_t03_formulario_ordenado.sql (RPT-S7-T03).
-- Deja la base como estaba antes de T03:
--   - la serie y la fecha de instalación vuelven a ser obligatorias;
--   - la unicidad de la serie vuelve a ser por empresa (índice completo);
--   - el N° de cabezales vuelve a ser 1, 2, 3, 4, 6 u 8;
--   - el modo de servicio pierde la bandera requiere_pago;
--   - el caso pierde la condición y el monto estimado de pago.
--
-- Antes de aplicarla, los equipos sin serie y los casos con pago deben
-- tener ya la serie y el modelo puestos: si no, el "alter ... set not null"
-- falla y no se aplica nada.
begin;

-- ---------------------------------------------------------
-- 1. Pago del caso
-- ---------------------------------------------------------
drop trigger if exists c_casos_validar_pago on public.casos;
drop function if exists public.casos_validar_pago();

alter table public.casos drop column if exists pago_condicion;
alter table public.casos drop column if exists pago_monto_estimado;

-- ---------------------------------------------------------
-- 2. La sugerencia del modo
-- ---------------------------------------------------------
create or replace function public.sugerir_modo_servicio(p_equipo uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid;
  v_inst     date;
  v_soporte  boolean;
  v_meses    integer;
  v_nombre   text;
begin
  select e.empresa_id, e.fecha_instalacion, c.soporte_vigente
    into v_empresa, v_inst, v_soporte
  from public.equipos e
  join public.clientes c on c.id = e.cliente_id
  where e.id = p_equipo;

  v_meses := (public.parametro(v_empresa, 'garantia_meses') #>> '{}')::integer;

  if v_inst is not null
     and v_inst > ((now() at time zone 'America/Lima')::date - make_interval(months => v_meses)) then
    v_nombre := 'Garantía del equipo';
  elsif v_soporte then
    v_nombre := 'Garantía por insumos';
  else
    v_nombre := 'Facturado';
  end if;

  return (select m.id from public.modos_servicio m where m.empresa_id = v_empresa and m.nombre = v_nombre);
end;
$$;

revoke execute on function public.sugerir_modo_servicio(uuid) from public, anon;
grant execute on function public.sugerir_modo_servicio(uuid) to authenticated;

drop function if exists public.sugerir_modo_servicio_detalle(uuid);

-- ---------------------------------------------------------
-- 3. La bandera del modo de servicio
-- ---------------------------------------------------------
drop trigger if exists a_modos_servicio_requiere_pago on public.modos_servicio;
drop function if exists public.modos_servicio_marcar_requiere_pago();

alter table public.modos_servicio drop column if exists requiere_pago;

-- ---------------------------------------------------------
-- 4. N° de cabezales: solo 1, 2, 3, 4, 6 u 8
-- ---------------------------------------------------------
alter table public.equipos
  drop constraint if exists equipos_cabezal_cantidad_rango;
alter table public.equipos
  add constraint equipos_cabezal_cantidad_check
    check (cabezal_cantidad in (1, 2, 3, 4, 6, 8));

alter table public.modelos_equipo
  drop constraint if exists modelos_equipo_cabezal_cantidad_rango;
alter table public.modelos_equipo
  add constraint modelos_equipo_cabezal_cantidad_check
    check (cabezal_cantidad in (1, 2, 3, 4, 6, 8));

-- ---------------------------------------------------------
-- 5. La serie vuelve a ser obligatoria y única por empresa
-- ---------------------------------------------------------
drop index if exists public.equipos_empresa_id_numero_serie_unico;

update public.equipos
set numero_serie = 'SIN-SERIE-' || id::text
where numero_serie is null;

alter table public.equipos alter column numero_serie set not null;

alter table public.equipos
  add constraint equipos_empresa_id_numero_serie_key unique (empresa_id, numero_serie);

do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261223100000';
  end if;
end;
$$;

commit;
