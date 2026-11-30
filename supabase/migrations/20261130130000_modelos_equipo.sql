-- =========================================================
-- RPT-S4-T02: catálogo de modelos de equipo.
--
-- El equipo de un cliente se elige de este catálogo en lugar de
-- escribir el modelo a mano. Cada modelo trae su línea, marca,
-- cabezal y N° de cabezales por defecto, que el equipo toma al
-- registrarse.
--
-- Carga inicial: los 9 modelos que vende la empresa. La marca, el
-- cabezal y el N° de cabezales de cada uno los entrega el
-- coordinador; mientras tanto quedan vacíos y el Gerente los
-- completa desde la pantalla de catálogos.
--
-- Los equipos ya registrados tienen el modelo como texto libre. Se
-- vinculan solos los que coinciden exactamente con un modelo (sin
-- tildes ni mayúsculas); los demás aparecen en la vista
-- equipos_modelo_por_revisar para revisarlos uno por uno.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Catálogo
-- ---------------------------------------------------------
create table public.modelos_equipo (
  id                 uuid primary key default gen_random_uuid(),
  empresa_id         uuid not null references public.empresas (id) default public.empresa_actual(),
  linea_id           uuid not null references public.lineas_maquina (id),
  marca              text,
  modelo             text not null,
  modelo_cabezal_id  uuid references public.modelos_cabezal (id),
  cabezal_cantidad   integer check (cabezal_cantidad in (1, 2, 3, 4, 6, 8)),
  orden              integer not null default 100,
  activo             boolean not null default true,
  creado_en          timestamptz not null default now(),
  actualizado_en     timestamptz not null default now(),
  constraint modelos_equipo_empresa_modelo_key unique (empresa_id, modelo)
);

create index modelos_equipo_empresa_id_idx on public.modelos_equipo (empresa_id);

create trigger modelos_equipo_actualizado_en
  before update on public.modelos_equipo
  for each row execute function public.tocar_actualizado_en();

-- Mismas reglas que los demás catálogos: todos leen los de su empresa,
-- solo el Gerente o el Superadministrador los cambian.
select public.aplicar_rls_catalogo('modelos_equipo');

-- La línea y el cabezal deben ser de la misma empresa que el modelo.
create or replace function public.modelos_equipo_validar()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if not exists (select 1 from public.lineas_maquina l where l.id = new.linea_id and l.empresa_id = new.empresa_id)
     or (new.modelo_cabezal_id is not null and not exists (
           select 1 from public.modelos_cabezal c where c.id = new.modelo_cabezal_id and c.empresa_id = new.empresa_id)) then
    raise exception 'La línea o el cabezal no pertenecen a la empresa';
  end if;
  return new;
end;
$$;

create trigger modelos_equipo_validar
  before insert or update on public.modelos_equipo
  for each row execute function public.modelos_equipo_validar();

-- ---------------------------------------------------------
-- 2. Carga inicial por empresa (las existentes y las nuevas)
-- ---------------------------------------------------------
create or replace function public.crear_modelos_equipo_iniciales(p_empresa_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.modelos_equipo (empresa_id, linea_id, modelo, orden)
  select p_empresa_id, l.id, v.modelo, v.orden
  from (values
    ('Subli 1804',          'Sublimación',   1),
    ('Subli 2008',          'Sublimación',   2),
    ('DTF FK-0604',         'DTF',           3),
    ('DTF All in One',      'DTF',           4),
    ('DTF UV RTR',          'DTF UV',        5),
    ('UV cama plana 6090',  'UV cama plana', 6),
    ('Ecosolvente 3204',    'Ecosolvente',   7),
    ('Calandra 1842',       'Calandra',      8),
    ('Láser Textil 1925',   'Láser textil',  9)
  ) as v(modelo, linea, orden)
  join public.lineas_maquina l on l.empresa_id = p_empresa_id and l.nombre = v.linea
  on conflict (empresa_id, modelo) do nothing;

  -- El modelo se une con su línea por nombre. Si una empresa renombró
  -- una línea, ese modelo no se crea: se avisa para agregarlo a mano.
  if (select count(*) from public.modelos_equipo where empresa_id = p_empresa_id) < 9 then
    raise warning 'La empresa % no recibió los 9 modelos de equipo: revisar los nombres de sus líneas', p_empresa_id;
  end if;
end;
$$;

revoke execute on function public.crear_modelos_equipo_iniciales(uuid) from public, anon, authenticated;

select public.crear_modelos_equipo_iniciales(e.id) from public.empresas e;

-- Se ejecuta después de empresas_crear_catalogos (orden alfabético de
-- los triggers), cuando la empresa ya tiene sus líneas de máquina.
create or replace function public.empresas_crear_modelos_equipo_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_modelos_equipo_iniciales(new.id);
  return new;
end;
$$;

create trigger empresas_crear_modelos_equipo
  after insert on public.empresas
  for each row execute function public.empresas_crear_modelos_equipo_trg();

-- ---------------------------------------------------------
-- 3. Equipos vinculados a un modelo
-- ---------------------------------------------------------
alter table public.equipos
  add column modelo_equipo_id uuid references public.modelos_equipo (id);

create index equipos_modelo_equipo_id_idx on public.equipos (modelo_equipo_id);

-- Al elegir un modelo, el equipo toma su nombre y, si no se indicaron,
-- su cabezal y su N° de cabezales. Corre después de a_equipos_empresa
-- (que fija la empresa) y antes de equipos_validar_referencias.
create or replace function public.equipos_tomar_modelo()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  m public.modelos_equipo%rowtype;
begin
  if new.modelo_equipo_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.modelo_equipo_id is not distinct from old.modelo_equipo_id then
    return new;
  end if;

  select * into m from public.modelos_equipo where id = new.modelo_equipo_id;
  if not found or m.empresa_id <> new.empresa_id then
    raise exception 'El modelo de equipo no pertenece a la empresa';
  end if;

  new.modelo            := m.modelo;
  new.linea_id          := m.linea_id;
  new.cabezal_modelo_id := coalesce(new.cabezal_modelo_id, m.modelo_cabezal_id);
  new.cabezal_cantidad  := coalesce(new.cabezal_cantidad, m.cabezal_cantidad);
  return new;
end;
$$;

create trigger b_equipos_tomar_modelo
  before insert or update on public.equipos
  for each row execute function public.equipos_tomar_modelo();

-- Vincula los equipos cuyo texto coincide exactamente con un modelo y
-- que ya están en la misma línea. Si la línea no coincide, el equipo
-- queda para revisar: vincularlo cambiaría su línea sin que nadie lo
-- decida (el trigger copia la línea del modelo).
update public.equipos e
set modelo_equipo_id = m.id
from public.modelos_equipo m
where e.modelo_equipo_id is null
  and m.empresa_id = e.empresa_id
  and m.linea_id = e.linea_id
  and public.normalizar_texto(m.modelo) = public.normalizar_texto(e.modelo);

-- Lo que queda por vincular, agrupado por texto, para revisarlo.
create view public.equipos_modelo_por_revisar with (security_invoker = true) as
select e.empresa_id, e.modelo as texto, count(*)::int as equipos
from public.equipos e
where e.modelo_equipo_id is null
group by e.empresa_id, e.modelo;
