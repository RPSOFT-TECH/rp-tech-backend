-- =========================================================
-- RPT-S5-T06 y T07: prioridad del caso, ciudad y distrito.
-- Y SIMON v1.2: la vista "Servicios de hoy" con prioridad real,
-- ubicación y el estado "cotizar".
--
-- T06. casos.prioridad: normal (por defecto) o urgente. Se elige al
--      crear el caso (coordinador, como hoy) y se cambia con
--      cambiar_prioridad (coordinador, gerente o superadmin). Cada
--      cambio queda en historial_prioridad (solo inserción), que el
--      detalle muestra en el historial del caso.
-- T07. Catálogo ciudades (el Gerente lo amplía), con Lima por defecto.
--      La dirección (sedes) suma ciudad_id; el distrito es obligatorio
--      solo en las ciudades que lo piden (pide_distrito: Lima). Las
--      direcciones que ya existen quedan en Lima.
--      ubicacion_sede(sede): el distrito si la ciudad lo pide, si no la
--      ciudad. "Estampados Lucero (La Victoria)", "Dávila (Ica)".
-- SIMON. Un caso en espera por el motivo de cotización
--      (simon_configuracion.motivo_cotizacion_id, "Aprobación de
--      cotización" por defecto) se muestra como "cotizar".
--
-- Cambios en tablas de RP-TECH (decisión en
-- docs/decisiones/2026-12-10-prioridad-y-ubicacion.md): columnas
-- nuevas en casos, sedes y simon_configuracion, y sedes.distrito deja
-- de ser obligatorio fuera de Lima. No se borra ni cambia ningún dato.
-- =========================================================

-- ---------------------------------------------------------
-- T06. Prioridad
-- ---------------------------------------------------------
alter table public.casos
  add column prioridad text not null default 'normal' check (prioridad in ('normal', 'urgente'));

create index casos_prioridad_idx on public.casos (empresa_id, prioridad) where prioridad = 'urgente';

create table public.historial_prioridad (
  id          uuid primary key default gen_random_uuid(),
  empresa_id  uuid not null references public.empresas (id),
  caso_id     uuid not null references public.casos (id),
  anterior    text not null,
  nueva       text not null,
  usuario_id  uuid references public.perfiles (id),
  fecha       timestamptz not null default now(),
  creado_en   timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
create index historial_prioridad_caso_idx on public.historial_prioridad (caso_id, fecha desc);

alter table public.historial_prioridad enable row level security;
revoke all on public.historial_prioridad from anon;
-- Lo lee quien ve el caso. Nadie lo escribe directo: lo llena el trigger.
create policy historial_prioridad_leer on public.historial_prioridad
  for select to authenticated
  using (exists (select 1 from public.casos c where c.id = caso_id));

-- Cualquier cambio de prioridad queda registrado, venga de donde venga.
create or replace function public.casos_registrar_prioridad()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.prioridad is distinct from old.prioridad then
    insert into public.historial_prioridad (empresa_id, caso_id, anterior, nueva, usuario_id)
    values (new.empresa_id, new.id, old.prioridad, new.prioridad, auth.uid());
  end if;
  return new;
end;
$$;
revoke execute on function public.casos_registrar_prioridad() from public, anon, authenticated;

create trigger casos_registrar_prioridad
  after update of prioridad on public.casos
  for each row execute function public.casos_registrar_prioridad();

-- El gerente no edita casos, pero sí cambia la prioridad (decisión del 10/12).
create or replace function public.cambiar_prioridad(p_caso uuid, p_prioridad text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caso public.casos%rowtype;
begin
  if p_prioridad is null or p_prioridad not in ('normal', 'urgente') then
    raise exception 'La prioridad es normal o urgente' using errcode = '22023';
  end if;
  select * into v_caso from public.casos where id = p_caso;
  if not found or not public.puede_ver_empresa(v_caso.empresa_id) then
    raise exception 'No existe el caso' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin()
          or (v_caso.empresa_id = public.empresa_actual()
              and (public.tiene_rol('coordinador') or public.tiene_rol('gerente')))) then
    raise exception 'Solo el coordinador o el gerente cambian la prioridad' using errcode = '42501';
  end if;
  if v_caso.estado in ('cerrado', 'anulado') then
    raise exception 'El caso está %: ya no se modifica', v_caso.estado using errcode = '22023';
  end if;
  update public.casos set prioridad = p_prioridad where id = p_caso;
  return p_prioridad;
end;
$$;
revoke execute on function public.cambiar_prioridad(uuid, text) from public, anon;
grant execute on function public.cambiar_prioridad(uuid, text) to authenticated;

-- ---------------------------------------------------------
-- T07. Ciudades
-- ---------------------------------------------------------
create table public.ciudades (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre          text not null check (char_length(btrim(nombre)) between 2 and 60),
  -- En estas ciudades se pide el distrito y la ubicación lo muestra (Lima).
  pide_distrito   boolean not null default false,
  orden           integer not null default 100,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint ciudades_empresa_nombre_key unique (empresa_id, nombre)
);

create trigger ciudades_actualizado_en
  before update on public.ciudades
  for each row execute function public.tocar_actualizado_en();

-- Leen todos los de la empresa; el Gerente (y el superadmin) la amplían.
select public.aplicar_rls_catalogo('ciudades');

-- Lima en cada empresa, la que existe y las que se creen.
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

create or replace function public.empresas_crear_ciudades_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_ciudades_iniciales(new.id);
  return new;
end;
$$;
revoke execute on function public.empresas_crear_ciudades_trg() from public, anon, authenticated;

create trigger empresas_crear_ciudades
  after insert on public.empresas
  for each row execute function public.empresas_crear_ciudades_trg();

select public.crear_ciudades_iniciales(id) from public.empresas;

-- ---------------------------------------------------------
-- T07. Ciudad en la dirección
-- ---------------------------------------------------------
alter table public.sedes add column ciudad_id uuid references public.ciudades (id);

update public.sedes s
set ciudad_id = (select c.id from public.ciudades c where c.empresa_id = s.empresa_id and c.nombre = 'Lima')
where s.ciudad_id is null;

alter table public.sedes alter column distrito drop not null;

-- Sin ciudad, Lima. La ciudad es de la misma empresa. En las ciudades que
-- lo piden, el distrito es obligatorio; en las otras se guarda si viene.
create or replace function public.sedes_validar_ubicacion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ciudad public.ciudades%rowtype;
begin
  if new.ciudad_id is null then
    select * into v_ciudad from public.ciudades
    where empresa_id = new.empresa_id and pide_distrito
    order by orden, nombre limit 1;
    new.ciudad_id := v_ciudad.id;
  else
    select * into v_ciudad from public.ciudades where id = new.ciudad_id;
    if not found or v_ciudad.empresa_id <> new.empresa_id then
      raise exception 'La ciudad no es de la empresa' using errcode = '23514';
    end if;
  end if;
  new.distrito := nullif(btrim(coalesce(new.distrito, '')), '');
  if v_ciudad.pide_distrito and new.distrito is null then
    raise exception 'En % el distrito es obligatorio', v_ciudad.nombre using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke execute on function public.sedes_validar_ubicacion() from public, anon, authenticated;

create trigger sedes_validar_ubicacion
  before insert or update of ciudad_id, distrito, empresa_id on public.sedes
  for each row execute function public.sedes_validar_ubicacion();

alter table public.sedes alter column ciudad_id set not null;

-- Texto corto de la ubicación: el distrito si la ciudad lo pide, si no la ciudad.
create or replace function public.ubicacion_sede(p_sede uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case when c.pide_distrito then coalesce(s.distrito, c.nombre) else c.nombre end
  from public.sedes s
  join public.ciudades c on c.id = s.ciudad_id
  where s.id = p_sede
    and public.puede_ver_empresa(s.empresa_id) is not false
$$;
revoke execute on function public.ubicacion_sede(uuid) from public, anon;
grant execute on function public.ubicacion_sede(uuid) to authenticated;

-- ---------------------------------------------------------
-- SIMON v1.2: motivo de espera que se muestra como "cotizar"
-- ---------------------------------------------------------
alter table public.simon_configuracion
  add column motivo_cotizacion_id uuid references public.motivos_espera (id);

-- Las configuraciones nuevas también lo toman (si la empresa tiene ese motivo).
create or replace function public.simon_configuracion_motivo_cotizacion()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.motivo_cotizacion_id is null then
    select m.id into new.motivo_cotizacion_id from public.motivos_espera m
    where m.empresa_id = new.empresa_id and m.nombre = 'Aprobación de cotización';
  end if;
  return new;
end;
$$;
revoke execute on function public.simon_configuracion_motivo_cotizacion() from public, anon, authenticated;

create trigger simon_configuracion_motivo_cotizacion
  before insert on public.simon_configuracion
  for each row execute function public.simon_configuracion_motivo_cotizacion();

update public.simon_configuracion sc
set motivo_cotizacion_id = (select m.id from public.motivos_espera m
                            where m.empresa_id = sc.empresa_id and m.nombre = 'Aprobación de cotización')
where sc.motivo_cotizacion_id is null;

-- SIMON v1.2: misma función de 20261205120000, con prioridad, ubicación y cotizar.
create or replace function public.simon_vista_programacion(p_pantalla text, p_fecha date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_fecha    date := coalesce(p_fecha, (now() at time zone 'America/Lima')::date);
  v_pantalla uuid;
  v_fuente   text;
  v_nombres  jsonb;
  v_cotizacion uuid;
  v_res      jsonb;
begin
  select p.id into v_pantalla
  from public.simon_pantallas p
  where p.empresa_id = v_empresa and p.codigo = p_pantalla;

  if v_pantalla is null then
    if public.tiene_rol('pantalla') or public.simon_puede_leer(v_empresa) then
      raise exception 'No existe la pantalla %', p_pantalla using errcode = 'P0002';
    end if;
    raise exception 'No tienes permiso para ver esta pantalla' using errcode = '42501';
  end if;
  if not (public.simon_es_mi_pantalla(v_pantalla) or public.simon_puede_leer(v_empresa)) then
    raise exception 'No tienes permiso para ver esta pantalla' using errcode = '42501';
  end if;

  select c.fuente_servicios, c.nombres_servicio, c.motivo_cotizacion_id into v_fuente, v_nombres, v_cotizacion
  from public.simon_configuracion c where c.empresa_id = v_empresa;
  v_fuente  := coalesce(v_fuente, 'ambas');
  v_nombres := coalesce(v_nombres, '{}'::jsonb);

  with rptech as (
    select 'rptech'::text                                         as origen,
           c.numero                                               as numero_orden,
           cl.razon_social                                        as cliente,
           m.nombre                                               as modalidad,
           coalesce(m.remota, false)                              as remota,
           ts.nombre                                              as tipo_servicio,
           l.nombre                                               as maquina,
           case when c.estado = 'por_programar' then null else u.tecnico_id end as tecnico_perfil,
           case when c.estado = 'por_programar' then null else u.acompanante_id end as acompanante_perfil,
           coalesce(u.fecha_programada, (c.creado_en at time zone 'America/Lima')::date) as fecha,
           -- Sin técnico y en espera van sin hora (se ordenan por fecha).
           case when c.estado in ('por_programar', 'en_espera') then null else u.hora_programada end as hora,
           c.prioridad                                            as prioridad,
           case c.estado
             when 'por_programar' then 'sin_tecnico'
             when 'programado'    then 'programado'
             when 'en_atencion'   then 'atendiendo'
             -- v1.2: en espera por la cotización -> cotizar.
             when 'en_espera'     then case when v_cotizacion is not null and c.motivo_espera_id = v_cotizacion
                                         then 'cotizar' else 'en_espera' end
             when 'atendido'      then 'terminado'
           end                                                    as estado,
           case when c.estado = 'en_espera' then me.nombre end    as motivo_espera,
           public.ubicacion_sede(c.sede_id)                       as ubicacion
    from public.casos c
    left join lateral (
      select r.fecha_programada, r.hora_programada, r.tecnico_id,
             coalesce(r.acompanante_id, r.tecnico_adjunto_id) as acompanante_id
      from public.reportes r
      where r.caso_id = c.id
      order by r.numero_visita desc
      limit 1
    ) u on true
    left join public.clientes cl       on cl.id = c.cliente_id and cl.empresa_id = c.empresa_id
    left join public.modalidades m     on m.id = c.modalidad_id
    left join public.tipos_servicio ts on ts.id = c.tipo_servicio_id
    left join public.equipos e         on e.id = c.equipo_id
    left join public.lineas_maquina l  on l.id = e.linea_id
    left join public.motivos_espera me on me.id = c.motivo_espera_id
    where v_fuente in ('rptech', 'ambas')
      and c.empresa_id = v_empresa
      and (c.estado in ('por_programar', 'en_espera')
           or (c.estado in ('programado', 'en_atencion', 'atendido') and u.fecha_programada = v_fecha))
  ),
  manuales as (
    select 'manual'::text                                         as origen,
           null::text                                             as numero_orden,
           coalesce(cl.razon_social, s.cliente_texto)             as cliente,
           m.nombre                                               as modalidad,
           coalesce(m.remota, false)                              as remota,
           ts.nombre                                              as tipo_servicio,
           l.nombre                                               as maquina,
           s.tecnico_id                                           as tecnico_persona,
           s.acompanante_id                                       as acompanante_persona,
           s.fecha,
           case when s.tecnico_id is null or s.estado = 'en_espera' then null else s.hora end as hora,
           s.prioridad,
           case when s.tecnico_id is null and s.estado = 'programado' then 'sin_tecnico'
                when s.estado = 'en_espera' and v_cotizacion is not null and s.motivo_espera_id = v_cotizacion then 'cotizar'
                else s.estado end as estado,
           case when s.estado = 'en_espera' then me.nombre end    as motivo_espera,
           -- Manual: la ubicación de la dirección principal del cliente, si lo hay.
           (select public.ubicacion_sede(sd.id) from public.sedes sd
             where sd.cliente_id = s.cliente_id and sd.principal limit 1) as ubicacion
    from public.simon_servicios_manuales s
    left join public.clientes cl       on cl.id = s.cliente_id and cl.empresa_id = s.empresa_id
    left join public.modalidades m     on m.id = s.modalidad_id
    left join public.tipos_servicio ts on ts.id = s.tipo_servicio_id
    left join public.lineas_maquina l  on l.id = s.linea_id
    left join public.motivos_espera me on me.id = s.motivo_espera_id
    where v_fuente in ('manual', 'ambas')
      and s.empresa_id = v_empresa
      and (s.estado = 'en_espera'
           or (s.tecnico_id is null and s.estado = 'programado')
           or s.fecha = v_fecha)
  ),
  todos as (
    select r.origen, r.numero_orden, r.cliente, r.modalidad, r.remota, r.tipo_servicio, r.maquina,
           coalesce(pt.nombre_corto, nullif(split_part(btrim(tp.nombre_completo), ' ', 1), '')) as tecnico,
           coalesce(pa.nombre_corto, nullif(split_part(btrim(ap.nombre_completo), ' ', 1), '')) as acompanante,
           r.fecha, r.hora, r.prioridad, r.estado, r.motivo_espera, r.ubicacion
    from rptech r
    left join public.perfiles tp            on tp.id = r.tecnico_perfil
    left join public.asistencia_personas pt on pt.perfil_id = r.tecnico_perfil and pt.empresa_id = v_empresa
    left join public.perfiles ap            on ap.id = r.acompanante_perfil
    left join public.asistencia_personas pa on pa.perfil_id = r.acompanante_perfil and pa.empresa_id = v_empresa
    union all
    select s.origen, s.numero_orden, s.cliente, s.modalidad, s.remota, s.tipo_servicio, s.maquina,
           pt.nombre_corto, pa.nombre_corto,
           s.fecha, s.hora, s.prioridad, s.estado, s.motivo_espera, s.ubicacion
    from manuales s
    left join public.asistencia_personas pt on pt.id = s.tecnico_persona
    left join public.asistencia_personas pa on pa.id = s.acompanante_persona
  ),
  lista as (
    select t.*,
           row_number() over (
             order by (t.estado = 'terminado'),
                      (t.prioridad = 'urgente') desc,
                      (t.hora is null),
                      t.hora,
                      t.fecha,
                      t.cliente,
                      t.numero_orden
           ) as n
    from todos t
  ),
  indicadores as (
    select jsonb_build_object(
             'servicios_hoy', count(*) filter (where estado = 'sin_tecnico' or (fecha = v_fecha and estado not in ('en_espera', 'cotizar'))),
             'urgentes',      count(*) filter (where prioridad = 'urgente' and estado <> 'terminado'),
             'atendiendo',    count(*) filter (where estado = 'atendiendo'),
             'sin_tecnico',   count(*) filter (where estado = 'sin_tecnico'),
             'por_cotizar',   count(*) filter (where estado = 'cotizar'),
             'por_llamar',
               (case when v_fuente in ('rptech', 'ambas')
                     then (select count(*) from public.casos c where c.empresa_id = v_empresa and c.estado = 'atendido')
                     else 0 end)
               + (case when v_fuente in ('manual', 'ambas')
                       then (select count(*) from public.simon_servicios_manuales s
                             where s.empresa_id = v_empresa and s.posventa_pendiente)
                       else 0 end)
           ) as datos
    from lista
  )
  select jsonb_build_object(
           'fecha', v_fecha,
           'fuente', v_fuente,
           'indicadores', (select datos from indicadores),
           'servicios', coalesce((
             select jsonb_agg(jsonb_build_object(
                      'n', l.n,
                      'origen', l.origen,
                      'numero_orden', l.numero_orden,
                      'cliente', l.cliente,
                      'ubicacion', l.ubicacion,
                      'atencion', case
                                    when l.remota then 'remoto'
                                    when l.modalidad ilike '%nuestro local%' then 'local'
                                    else 'visita'
                                  end,
                      'servicio', coalesce(v_nombres ->> l.tipo_servicio, l.tipo_servicio),
                      'maquina', l.maquina,
                      'tecnico', l.tecnico,
                      'acompanante', l.acompanante,
                      'fecha', l.fecha,
                      'hora', to_char(l.hora, 'HH24:MI'),
                      'prioridad', l.prioridad,
                      'estado', l.estado,
                      'motivo_espera', l.motivo_espera
                    ) order by l.n)
             from lista l), '[]'::jsonb)
         )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_programacion(text, date) from public, anon;
grant execute on function public.simon_vista_programacion(text, date) to authenticated;