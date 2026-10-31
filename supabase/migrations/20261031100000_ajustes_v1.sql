-- =========================================================
-- Ajustes de la especificación v1 sobre lo que ya está en main:
--   1. RUC opcional en clientes.
--   2. Catálogo de cabezales: "Otros" pasa a "Otro".
--   3. Parámetros configurables por empresa.
--   4. Catálogo de repuestos.
--   5. Contactos, sedes y equipos toman la empresa de su cliente.
--   6. Asignaciones de rol: quién la hizo y quién la cambió.
-- =========================================================

-- ---------------------------------------------------------
-- 1. RUC opcional (sigue siendo de 11 dígitos y único por empresa
--    cuando se escribe).
-- ---------------------------------------------------------
alter table public.clientes alter column ruc drop not null;

-- Un RUC vacío se guarda como nulo, para que no choque con el único.
create or replace function public.clientes_limpiar_ruc()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.ruc := nullif(btrim(new.ruc), '');
  return new;
end;
$$;

create trigger clientes_a_limpiar_ruc
  before insert or update of ruc on public.clientes
  for each row execute function public.clientes_limpiar_ruc();

-- ---------------------------------------------------------
-- 2. "Otros" pasa a "Otro" en modelos de cabezal
-- ---------------------------------------------------------
update public.modelos_cabezal m
set nombre = 'Otro'
where m.nombre = 'Otros'
  and not exists (
    select 1 from public.modelos_cabezal x where x.empresa_id = m.empresa_id and x.nombre = 'Otro'
  );

-- La función de catálogos iniciales queda igual, con "Otro" y sin
-- fallar si se vuelve a ejecutar para la misma empresa.
create or replace function public.crear_catalogos_iniciales(p_empresa_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.tipos_servicio (empresa_id, nombre, orden) values
    (p_empresa_id, 'Inspección y diagnóstico', 1),
    (p_empresa_id, 'Instalación', 2),
    (p_empresa_id, 'Mantenimiento', 3),
    (p_empresa_id, 'Capacitación', 4),
    (p_empresa_id, 'Perfilación de color', 5)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.modos_servicio (empresa_id, nombre, orden) values
    (p_empresa_id, 'Garantía del equipo', 1),
    (p_empresa_id, 'Garantía de soporte técnico', 2),
    (p_empresa_id, 'Facturado', 3)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.modalidades (empresa_id, nombre, orden) values
    (p_empresa_id, 'Presencial', 1),
    (p_empresa_id, 'Remoto', 2),
    (p_empresa_id, 'En taller', 3)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.canales (empresa_id, nombre, orden) values
    (p_empresa_id, 'Llamada', 1),
    (p_empresa_id, 'WhatsApp', 2)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.lineas_maquina (empresa_id, nombre, orden) values
    (p_empresa_id, 'Sublimación', 1),
    (p_empresa_id, 'DTF', 2),
    (p_empresa_id, 'DTF UV', 3),
    (p_empresa_id, 'Calandra', 4),
    (p_empresa_id, 'UV cama plana', 5),
    (p_empresa_id, 'Ecosolvente', 6),
    (p_empresa_id, 'Láser', 7),
    (p_empresa_id, 'Láser textil', 8)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.modelos_cabezal (empresa_id, nombre, orden) values
    (p_empresa_id, 'Epson i3200', 1),
    (p_empresa_id, 'Epson i1600', 2),
    (p_empresa_id, 'Epson 4720', 3),
    (p_empresa_id, 'Epson DX5', 4),
    (p_empresa_id, 'Epson DX7', 5),
    (p_empresa_id, 'Epson XP600', 6),
    (p_empresa_id, 'Epson TX800', 7),
    (p_empresa_id, 'Konica 512i', 8),
    (p_empresa_id, 'Otro', 9)
  on conflict (empresa_id, nombre) do nothing;

  insert into public.motivos_espera (empresa_id, nombre, orden) values
    (p_empresa_id, 'Pieza o repuesto', 1),
    (p_empresa_id, 'Aprobación de cotización', 2),
    (p_empresa_id, 'Reprogramación del cliente', 3),
    (p_empresa_id, 'Continúa otro día', 4),
    (p_empresa_id, 'Otro', 5)
  on conflict (empresa_id, nombre) do nothing;

  perform public.crear_repuestos_iniciales(p_empresa_id);
end;
$$;

-- ---------------------------------------------------------
-- 3. Parámetros por empresa
-- ---------------------------------------------------------
create or replace function public.parametros_por_defecto()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    -- TODO(pendiente de la especificación): confirmar el formato de numeración.
    -- {AAAA} = año, {N} = correlativo; la cantidad de N son los dígitos.
    'formato_caso',            'OS-{AAAA}-{NNNNN}',
    'formato_reporte',         'RT-{AAAA}-{NNNNN}',
    'garantia_meses',          12,
    'plazo_misma_falla_horas', 24,
    'tarifa_no_cubierta',      'USD 40 + IGV la hora o fracción',
    'texto_conformidad',       'Con el VB° doy la conformidad de que el servicio se realizó tal como indica este informe',
    'texto_legal',             'El cliente acepta la carta de garantía y la tarifa de servicios no cubiertos: USD 40 + IGV la hora o fracción.',
    'pdf',                     jsonb_build_object('logo', null, 'direccion', null, 'telefonos', null, 'correos', null, 'redes', null)
  )
$$;

alter table public.empresas
  add column parametros jsonb not null default public.parametros_por_defecto();

-- Lee un parámetro de la empresa; si falta, usa el valor por defecto.
create or replace function public.parametro(p_empresa uuid, p_clave text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select e.parametros -> p_clave from public.empresas e where e.id = p_empresa),
    public.parametros_por_defecto() -> p_clave
  )
$$;

revoke execute on function public.parametro(uuid, text) from public, anon;
grant execute on function public.parametro(uuid, text) to authenticated;

-- El Gerente cambia los parámetros de su empresa (el superadmin, los de cualquiera).
-- Solo se aceptan las claves conocidas; las demás se ignoran.
create or replace function public.actualizar_parametros(p_empresa uuid, p_cambios jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_permitidas text[] := array(select jsonb_object_keys(public.parametros_por_defecto()));
  v_limpios    jsonb;
  v_meses      integer;
  v_horas      integer;
  v_resultado  jsonb;
begin
  if not (public.es_superadmin() or (p_empresa = public.empresa_actual() and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Gerente configura los parámetros de su empresa' using errcode = '42501';
  end if;

  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) into v_limpios
  from jsonb_each(coalesce(p_cambios, '{}'::jsonb)) as t(k, v)
  where k = any (v_permitidas);

  if v_limpios ? 'garantia_meses' then
    v_meses := (v_limpios ->> 'garantia_meses')::integer;
    if v_meses is null or v_meses < 1 then
      raise exception 'La garantía del equipo debe ser de al menos 1 mes';
    end if;
  end if;
  if v_limpios ? 'plazo_misma_falla_horas' then
    v_horas := (v_limpios ->> 'plazo_misma_falla_horas')::integer;
    if v_horas is null or v_horas < 0 then
      raise exception 'El plazo de misma falla no puede ser negativo';
    end if;
  end if;
  if (v_limpios ? 'formato_caso' and v_limpios ->> 'formato_caso' !~ '\{N+\}')
     or (v_limpios ? 'formato_reporte' and v_limpios ->> 'formato_reporte' !~ '\{N+\}') then
    raise exception 'El formato de numeración debe incluir el correlativo, por ejemplo {NNNNN}';
  end if;

  update public.empresas
  set parametros = parametros || v_limpios
  where id = p_empresa
  returning parametros into v_resultado;

  return v_resultado;
end;
$$;

revoke execute on function public.actualizar_parametros(uuid, jsonb) from public, anon;
grant execute on function public.actualizar_parametros(uuid, jsonb) to authenticated;

-- Correlativos por empresa, tipo de documento y año.
-- La fila se bloquea al actualizarla: dos documentos creados a la vez
-- nunca repiten número.
create table public.correlativos (
  empresa_id  uuid not null references public.empresas (id),
  tipo        text not null check (tipo in ('caso', 'reporte')),
  anio        integer not null,
  ultimo      integer not null default 0,
  primary key (empresa_id, tipo, anio)
);
alter table public.correlativos enable row level security;
-- Sin políticas: solo la usa la función siguiente.

create or replace function public.siguiente_numero(p_empresa uuid, p_tipo text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_anio     integer := extract(year from now() at time zone 'America/Lima')::integer;
  v_formato  text := public.parametro(p_empresa, 'formato_' || p_tipo) #>> '{}';
  v_n        integer;
  v_marca    text;
begin
  insert into public.correlativos (empresa_id, tipo, anio, ultimo)
  values (p_empresa, p_tipo, v_anio, 1)
  on conflict (empresa_id, tipo, anio)
  do update set ultimo = public.correlativos.ultimo + 1
  returning ultimo into v_n;

  v_marca := substring(v_formato from '\{N+\}');
  return replace(
    replace(v_formato, '{AAAA}', v_anio::text),
    v_marca,
    lpad(v_n::text, greatest(length(v_marca) - 2, 1), '0')
  );
end;
$$;

revoke execute on function public.siguiente_numero(uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------
-- 4. Catálogo de repuestos
--    codigo es opcional mientras no se carguen los códigos reales.
-- ---------------------------------------------------------
create table public.repuestos (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  codigo          text,
  descripcion     text not null,
  consumible      boolean not null,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint repuestos_empresa_codigo_key unique (empresa_id, codigo),
  constraint repuestos_empresa_descripcion_key unique (empresa_id, descripcion)
);

create index repuestos_empresa_id_idx on public.repuestos (empresa_id);

create trigger repuestos_actualizado_en
  before update on public.repuestos
  for each row execute function public.tocar_actualizado_en();

select public.aplicar_rls_catalogo('repuestos');

-- Valores iniciales: las listas de la sección de garantías.
-- TODO(pendiente de la especificación): confirmar la clasificación y cargar los códigos.
create or replace function public.crear_repuestos_iniciales(p_empresa_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.repuestos (empresa_id, descripcion, consumible)
  select p_empresa_id, v.descripcion, v.consumible
  from (values
    ('Cabezal', true), ('Cap', true), ('Filtro', true), ('Damper', true), ('Flex', true),
    ('Bomba (ink pump)', true), ('Tanque', true), ('Cartucho', true), ('Wiper', true),
    ('Fan', true), ('Vacuum', true), ('Resistencia', true), ('Belt', true),
    ('Capping station', false), ('Servomotor X', false), ('Servomotor Y', false),
    ('Mainboard', false), ('Carriage board', false), ('Printhead board', false),
    ('Power supply', false), ('Converter board', false), ('Sensor', false),
    ('Encoder', false), ('Fibra', false), ('USB', false), ('Polea', false)
  ) as v(descripcion, consumible)
  on conflict (empresa_id, descripcion) do nothing;
end;
$$;

revoke execute on function public.crear_repuestos_iniciales(uuid) from public, anon, authenticated;
revoke execute on function public.crear_catalogos_iniciales(uuid) from public, anon, authenticated;

-- Empresas que ya existen
select public.crear_repuestos_iniciales(id) from public.empresas;

-- ---------------------------------------------------------
-- 5. Contactos, sedes y equipos toman la empresa de su cliente.
--    Así el superadmin puede registrarlos para cualquier empresa sin
--    enviar empresa_id. El RLS sigue impidiendo escribir en otra
--    empresa a quien no es superadmin.
-- ---------------------------------------------------------
create or replace function public.fijar_empresa_desde_cliente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid;
begin
  select c.empresa_id into v_empresa from public.clientes c where c.id = new.cliente_id;
  if v_empresa is not null then
    new.empresa_id := v_empresa;
  end if;
  return new;
end;
$$;

-- El nombre empieza con "a_" para que corra antes que las demás validaciones.
create trigger a_contactos_empresa before insert on public.contactos
  for each row execute function public.fijar_empresa_desde_cliente();
create trigger a_sedes_empresa before insert on public.sedes
  for each row execute function public.fijar_empresa_desde_cliente();
create trigger a_equipos_empresa before insert on public.equipos
  for each row execute function public.fijar_empresa_desde_cliente();

-- ---------------------------------------------------------
-- 6. Asignaciones de rol: quién la hizo y quién la cambió.
-- ---------------------------------------------------------
alter table public.usuario_roles
  add column modificado_por uuid references public.perfiles (id);

create or replace function public.usuario_roles_auditar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.asignado_por := coalesce(auth.uid(), new.asignado_por);
  else
    new.asignado_por   := old.asignado_por;
    new.modificado_por := coalesce(auth.uid(), new.modificado_por);
  end if;
  return new;
end;
$$;

create trigger usuario_roles_auditar
  before insert or update on public.usuario_roles
  for each row execute function public.usuario_roles_auditar();
