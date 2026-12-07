-- =========================================================
-- SIMON v1.1: lo que el front de SIMON ya usa y RP-TECH no guardaba.
--
-- Hasta ahora estos datos vivían en el Supabase propio de SIMON
-- (simon-admin) o en el navegador. Con esto todo queda en RP-TECH y el
-- front puede dejar su base propia (ver docs/simon/guia-front-v11.md).
--
--   1. Vistas nuevas de la TV: proximos_servicios, anuncios, meta y
--      actividades (además de las cuatro del contrato v1).
--   2. Tema y música de cada pantalla (en simon_pantalla_estado, que la
--      TV ya escucha por Realtime) y simon_ajustar_pantalla para
--      cambiarlos.
--   3. Configuración: mes fijado para la vista mensual y la actividad
--      "disponible para tomar".
--   4. Anuncios, cinta de texto (ticker), meta mensual y actividades
--      internas con su bitácora.
--   5. Notas de "sin registro": el motivo que la coordinación escribe
--      para un día sin marcación. Se muestra en las vistas.
--
-- SOLO AGREGA tablas y columnas. Cambia tres funciones de SIMON para usar lo
-- nuevo, sin cambiar lo que ya devolvían:
--   asistencia_calcular      motivo de "sin registro" y "pendiente"
--   simon_vista_puntualidad_semana  ese motivo también en sus celdas
--   simon_vista_puntualidad_mes     sin año ni mes, usa el mes fijado
--
-- Lectura: quien lee el módulo y la TV de la empresa
-- (simon_puede_ver_vistas). Escritura: superadmin, gerente y coordinador
-- (simon_puede_escribir). La pantalla nunca escribe.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Vistas nuevas
-- ---------------------------------------------------------
alter table public.simon_pantalla_vistas drop constraint simon_pantalla_vistas_vista_check;
alter table public.simon_pantalla_vistas add constraint simon_pantalla_vistas_vista_check
  check (vista in ('programacion', 'proximos_servicios', 'puntualidad_dia', 'puntualidad_semana',
                   'puntualidad_mes', 'anuncios', 'meta', 'actividades'));

alter table public.simon_pantalla_estado drop constraint simon_pantalla_estado_vista_actual_check;
alter table public.simon_pantalla_estado add constraint simon_pantalla_estado_vista_actual_check
  check (vista_actual is null or vista_actual in ('programacion', 'proximos_servicios', 'puntualidad_dia',
                   'puntualidad_semana', 'puntualidad_mes', 'anuncios', 'meta', 'actividades'));

alter table public.simon_ordenes drop constraint simon_ordenes_vista_check;
alter table public.simon_ordenes add constraint simon_ordenes_vista_check
  check (vista is null or vista in ('programacion', 'proximos_servicios', 'puntualidad_dia',
                   'puntualidad_semana', 'puntualidad_mes', 'anuncios', 'meta', 'actividades'));

-- ---------------------------------------------------------
-- 2. Tema y música de la pantalla
-- ---------------------------------------------------------
alter table public.simon_pantalla_estado
  add column tema             text not null default 'claro' check (tema in ('claro', 'oscuro')),
  add column musica_lista     text check (musica_lista is null or char_length(musica_lista) <= 200),
  add column musica_sonando   boolean not null default false,
  -- La TV salta de canción cuando este valor cambia.
  add column musica_saltar_en timestamptz;

-- Cambia tema y música. Claves de p_ajustes (todas opcionales):
--   tema: 'claro' | 'oscuro'; musica_lista: texto o null;
--   musica_sonando: boolean; saltar: true (pide la siguiente canción).
create or replace function public.simon_ajustar_pantalla(p_pantalla text, p_ajustes jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_pantalla uuid;
  v_estado   public.simon_pantalla_estado%rowtype;
  v_clave    text;
begin
  select p.id into v_pantalla
  from public.simon_pantallas p
  where p.empresa_id = v_empresa and p.codigo = p_pantalla;

  if v_pantalla is null then
    if public.simon_puede_escribir(v_empresa) then
      raise exception 'No existe la pantalla %', p_pantalla using errcode = 'P0002';
    end if;
    raise exception 'No tienes permiso para ajustar esta pantalla' using errcode = '42501';
  end if;
  if not public.simon_puede_escribir(v_empresa) then
    raise exception 'No tienes permiso para ajustar esta pantalla' using errcode = '42501';
  end if;

  if p_ajustes is null or jsonb_typeof(p_ajustes) <> 'object' then
    raise exception 'Los ajustes deben ser un objeto' using errcode = '22023';
  end if;
  for v_clave in select jsonb_object_keys(p_ajustes) loop
    if v_clave not in ('tema', 'musica_lista', 'musica_sonando', 'saltar') then
      raise exception 'Ajuste desconocido: %', v_clave using errcode = '22023';
    end if;
  end loop;
  if p_ajustes ? 'tema' and coalesce(p_ajustes ->> 'tema', '') not in ('claro', 'oscuro') then
    raise exception 'El tema debe ser claro u oscuro' using errcode = '22023';
  end if;
  if p_ajustes ? 'musica_sonando' and jsonb_typeof(p_ajustes -> 'musica_sonando') <> 'boolean' then
    raise exception 'musica_sonando debe ser true o false' using errcode = '22023';
  end if;
  if p_ajustes ? 'saltar' and jsonb_typeof(p_ajustes -> 'saltar') <> 'boolean' then
    raise exception 'saltar debe ser true o false' using errcode = '22023';
  end if;
  if p_ajustes ? 'musica_lista' and jsonb_typeof(p_ajustes -> 'musica_lista') not in ('string', 'null') then
    raise exception 'musica_lista debe ser texto' using errcode = '22023';
  end if;

  update public.simon_pantalla_estado e
  set tema             = coalesce(p_ajustes ->> 'tema', e.tema),
      musica_lista     = case when p_ajustes ? 'musica_lista'
                              then nullif(btrim(p_ajustes ->> 'musica_lista'), '') else e.musica_lista end,
      musica_sonando   = coalesce((p_ajustes ->> 'musica_sonando')::boolean, e.musica_sonando),
      musica_saltar_en = case when (p_ajustes ->> 'saltar')::boolean then now() else e.musica_saltar_en end,
      actualizado_por  = auth.uid()
  where e.pantalla_id = v_pantalla
  returning * into v_estado;

  if not found then
    raise exception 'La pantalla % no tiene estado; dale una orden primero', p_pantalla using errcode = 'P0002';
  end if;

  return jsonb_build_object(
    'tema', v_estado.tema,
    'musica_lista', v_estado.musica_lista,
    'musica_sonando', v_estado.musica_sonando,
    'musica_saltar_en', v_estado.musica_saltar_en
  );
end;
$$;

revoke execute on function public.simon_ajustar_pantalla(text, jsonb) from public, anon;
grant execute on function public.simon_ajustar_pantalla(text, jsonb) to authenticated;

-- ---------------------------------------------------------
-- 3. Configuración
-- ---------------------------------------------------------
alter table public.simon_configuracion
  add column mes_tv_anio          integer,
  add column mes_tv_mes           integer,
  add column disponible_titulo    text check (disponible_titulo is null or char_length(disponible_titulo) <= 120),
  add column disponible_requisito text check (disponible_requisito is null or char_length(disponible_requisito) <= 200),
  add constraint simon_configuracion_mes_tv check (
    (mes_tv_anio is null and mes_tv_mes is null)
    -- "is not null" explícito: con un solo valor vacío, between da null y el check lo dejaría pasar.
    or (mes_tv_anio is not null and mes_tv_mes is not null
        and mes_tv_anio between 2020 and 2100 and mes_tv_mes between 1 and 12));

-- ---------------------------------------------------------
-- 4. Anuncios, cinta, meta y actividades
-- ---------------------------------------------------------
create table public.simon_anuncios (
  id             uuid primary key default gen_random_uuid(),
  empresa_id     uuid not null references public.empresas (id) default public.empresa_actual(),
  etiqueta       text not null default '' check (char_length(etiqueta) <= 40),
  titulo         text not null check (char_length(btrim(titulo)) between 2 and 120),
  descripcion    text not null default '' check (char_length(descripcion) <= 500),
  responsables   text[] not null default '{}' check (cardinality(responsables) <= 10),
  desde          timestamptz,
  hasta          timestamptz,
  activo         boolean not null default true,
  orden          integer not null default 0 check (orden >= 0),
  registrado_por uuid references public.perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint simon_anuncios_fechas check (hasta is null or desde is null or hasta > desde)
);
create index simon_anuncios_empresa_idx on public.simon_anuncios (empresa_id, activo, orden);

-- Mensajes de la cinta escritos a mano. Los automáticos los arma el front.
create table public.simon_cinta (
  id             uuid primary key default gen_random_uuid(),
  empresa_id     uuid not null references public.empresas (id) default public.empresa_actual(),
  tipo           text not null check (tipo in ('urgente', 'alerta', 'anuncio', 'por_mejorar', 'logro')),
  texto          text not null check (char_length(btrim(texto)) between 1 and 200),
  desde          timestamptz,
  hasta          timestamptz,
  activo         boolean not null default true,
  orden          integer not null default 0 check (orden >= 0),
  registrado_por uuid references public.perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint simon_cinta_fechas check (hasta is null or desde is null or hasta > desde)
);
create index simon_cinta_empresa_idx on public.simon_cinta (empresa_id, activo, orden);

-- Avance de la meta del mes (los hitos 25/50/75/100 los calcula el front).
create table public.simon_metas (
  id             uuid primary key default gen_random_uuid(),
  empresa_id     uuid not null references public.empresas (id) default public.empresa_actual(),
  anio           integer not null check (anio between 2020 and 2100),
  mes            integer not null check (mes between 1 and 12),
  porcentaje     integer not null default 0 check (porcentaje between 0 and 100),
  registrado_por uuid references public.perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  constraint simon_metas_mes_key unique (empresa_id, anio, mes)
);

-- Actividades internas del equipo (lo que se hace entre servicios).
create table public.simon_actividades (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  persona_id      uuid references public.asistencia_personas (id),
  titulo          text not null check (char_length(btrim(titulo)) between 2 and 120),
  estado          text not null default 'asignada' check (estado in
                    ('asignada', 'en_curso', 'pausada_por_servicio', 'bloqueada', 'lista_para_revision', 'validada')),
  siguiente_paso  text not null default '' check (char_length(siguiente_paso) <= 200),
  registrado_por  uuid references public.perfiles (id) default auth.uid(),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index simon_actividades_empresa_idx on public.simon_actividades (empresa_id, estado);

-- Bitácora de cada actividad. Solo se agregan entradas: es el historial.
create table public.simon_actividades_bitacora (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  actividad_id    uuid not null references public.simon_actividades (id) on delete cascade,
  autor_nombre    text not null check (char_length(btrim(autor_nombre)) between 1 and 80),
  accion          text not null check (accion in ('inicio', 'avance', 'pausa', 'retoma', 'bloqueo', 'entrega', 'validacion')),
  que_hizo        text not null check (char_length(btrim(que_hizo)) between 1 and 500),
  pendiente       text not null default '' check (char_length(pendiente) <= 500),
  motivo          text check (motivo is null or char_length(motivo) <= 200),
  siguiente_paso  text not null default '' check (char_length(siguiente_paso) <= 200),
  registrado_por  uuid references public.perfiles (id) default auth.uid(),
  creado_en       timestamptz not null default now()
);
create index simon_actividades_bitacora_idx on public.simon_actividades_bitacora (actividad_id, creado_en desc);

-- La entrada toma la empresa de su actividad.
create or replace function public.simon_bitacora_empresa()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  select empresa_id into new.empresa_id from public.simon_actividades where id = new.actividad_id;
  return new;
end;
$$;
revoke execute on function public.simon_bitacora_empresa() from public, anon, authenticated;

create trigger simon_actividades_bitacora_empresa
  before insert on public.simon_actividades_bitacora
  for each row execute function public.simon_bitacora_empresa();

-- ---------------------------------------------------------
-- 5. Notas de "sin registro"
-- ---------------------------------------------------------
create table public.asistencia_notas_dia (
  persona_id     uuid not null references public.asistencia_personas (id) on delete cascade,
  fecha          date not null,
  empresa_id     uuid not null references public.empresas (id) default public.empresa_actual(),
  motivo         text not null check (char_length(btrim(motivo)) between 1 and 120),
  registrado_por uuid references public.perfiles (id) default auth.uid(),
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  primary key (persona_id, fecha)
);

create trigger asistencia_notas_dia_empresa
  before insert or update on public.asistencia_notas_dia
  for each row execute function public.asistencia_empresa_de_persona();

-- ---------------------------------------------------------
-- 6. actualizado_en, empresa de las referencias y RLS
-- ---------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array['simon_anuncios', 'simon_cinta', 'simon_metas', 'simon_actividades', 'asistencia_notas_dia'] loop
    execute format(
      'create trigger %I before update on public.%I for each row execute function public.tocar_actualizado_en()',
      t || '_actualizado_en', t);
  end loop;
end;
$$;

create trigger simon_actividades_validar_empresa
  before insert or update on public.simon_actividades
  for each row execute function public.simon_validar_empresa();

alter table public.simon_anuncios             enable row level security;
alter table public.simon_cinta                enable row level security;
alter table public.simon_metas                enable row level security;
alter table public.simon_actividades          enable row level security;
alter table public.simon_actividades_bitacora enable row level security;
alter table public.asistencia_notas_dia       enable row level security;

revoke all on public.simon_anuncios, public.simon_cinta, public.simon_metas, public.simon_actividades,
  public.simon_actividades_bitacora, public.asistencia_notas_dia from anon;

-- Lo que la TV muestra: lo leen la TV de la empresa y quien lee el módulo;
-- lo escriben superadmin, gerente y coordinador.
do $$
declare t text;
begin
  foreach t in array array['simon_anuncios', 'simon_cinta', 'simon_metas', 'simon_actividades'] loop
    execute format('create policy %I on public.%I for select to authenticated using (public.simon_puede_ver_vistas(empresa_id))', t || '_leer', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.simon_puede_escribir(empresa_id))', t || '_crear', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.simon_puede_escribir(empresa_id)) with check (public.simon_puede_escribir(empresa_id))', t || '_cambiar', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.simon_puede_escribir(empresa_id))', t || '_borrar', t);
  end loop;
end;
$$;

create policy simon_actividades_bitacora_leer on public.simon_actividades_bitacora
  for select to authenticated using (public.simon_puede_ver_vistas(empresa_id));
create policy simon_actividades_bitacora_crear on public.simon_actividades_bitacora
  for insert to authenticated with check (public.simon_puede_escribir(empresa_id));

-- La TV necesita saber qué vistas rotan y cuánto dura cada una (las suyas),
-- y leer la configuración de la pantalla ("disponible para tomar", meta).
create policy simon_pantalla_vistas_leer_tv on public.simon_pantalla_vistas
  for select to authenticated using (public.simon_es_mi_pantalla(pantalla_id));
create policy simon_configuracion_leer_tv on public.simon_configuracion
  for select to authenticated using (public.simon_puede_ver_vistas(empresa_id));

-- Las notas son datos de asistencia: como las novedades. La TV las ve en
-- las vistas, no en la tabla.
create policy asistencia_notas_dia_leer on public.asistencia_notas_dia
  for select to authenticated using (public.simon_puede_leer(empresa_id));
create policy asistencia_notas_dia_crear on public.asistencia_notas_dia
  for insert to authenticated with check (public.simon_puede_escribir(empresa_id));
create policy asistencia_notas_dia_cambiar on public.asistencia_notas_dia
  for update to authenticated using (public.simon_puede_escribir(empresa_id))
  with check (public.simon_puede_escribir(empresa_id));
create policy asistencia_notas_dia_borrar on public.asistencia_notas_dia
  for delete to authenticated using (public.simon_puede_escribir(empresa_id));

-- La TV recibe al instante los cambios de anuncios y cinta.
do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['simon_anuncios', 'simon_cinta'] loop
      if not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end;
$$;

-- ---------------------------------------------------------
-- 7. Funciones que usan lo nuevo
--    Mismo texto que en 20261205110000 y 20261205130000, salvo lo
--    marcado con "v1.1".
-- ---------------------------------------------------------

create or replace function public.asistencia_calcular(
  p_empresa uuid, p_desde date, p_hasta date, p_ahora timestamptz default now())
returns table (
  persona_id   uuid,
  fecha        date,
  estado       text,
  hora_ingreso time,
  minutos      integer,
  en_cliente   boolean,
  motivo       text,
  tramo        text
)
language sql
stable
security definer
set search_path = ''
as $$
  with ahora as (
    select (p_ahora at time zone 'America/Lima')::date as hoy,
           (p_ahora at time zone 'America/Lima')::time as hora
  ),
  base as (
    select p.id as persona_id,
           d::date as fecha,
           p.desde,
           p.hasta,
           coalesce(p.hora_entrada, c.hora_entrada)             as entrada,
           coalesce(p.tolerancia_minutos, c.tolerancia_minutos) as tolerancia,
           c.ingreso_hasta,
           c.limite_en_cliente,
           c.leve_hasta,
           c.grave_hasta,
           c.muy_grave_hasta
    from public.asistencia_personas p
    join public.asistencia_configuracion c on c.empresa_id = p.empresa_id
    cross join generate_series(p_desde, p_hasta, interval '1 day') as d
    where p.empresa_id = p_empresa
      and p.estado = 'activa'
      and extract(isodow from d)::smallint = any (coalesce(p.dias_laborables, c.dias_laborables))
  ),
  dia as (
    select b.*,
           -- Primera marcación del día hasta ingreso_hasta (inclusive el minuto).
           (select min(m.hora)
              from public.asistencia_marcaciones m
             where m.persona_id = b.persona_id
               and m.fecha = b.fecha
               and m.hora - b.ingreso_hasta < interval '1 minute') as marcacion,
           -- Ausencia justificada (manda sobre la marcación).
           (select n.tipo
              from public.asistencia_novedades n
             where n.empresa_id = p_empresa
               and (n.persona_id = b.persona_id or (n.persona_id is null and n.tipo = 'feriado'))
               and b.fecha between n.desde and n.hasta
               and n.tipo in ('feriado', 'licencia', 'vacaciones', 'permiso')
             order by case n.tipo when 'feriado' then 1 when 'licencia' then 2 when 'vacaciones' then 3 else 4 end
             limit 1) as ausencia,
           cli.hora_llegada as cliente_llegada,
           cli.hora_limite  as cliente_limite,
           exists (select 1
                     from public.asistencia_novedades n
                    where n.persona_id = b.persona_id
                      and n.tipo = 'falta'
                      and b.fecha between n.desde and n.hasta) as falta,
           -- Nota de la coordinación para un día sin marcación (v1.1).
           (select nd.motivo
              from public.asistencia_notas_dia nd
             where nd.persona_id = b.persona_id
               and nd.fecha = b.fecha) as nota
    from base b
    left join lateral (
      select n.hora_llegada, coalesce(n.hora_limite, b.limite_en_cliente) as hora_limite
        from public.asistencia_novedades n
       where n.persona_id = b.persona_id
         and n.tipo = 'ingreso_en_cliente'
         and b.fecha between n.desde and n.hasta
       order by n.creado_en desc
       limit 1
    ) cli on true
  ),
  calculo as (
    select d.*,
           case
             when d.cliente_llegada is not null
               then floor(extract(epoch from (d.cliente_llegada - d.cliente_limite)) / 60)::integer
             when d.marcacion is not null
               then floor(extract(epoch from (d.marcacion - d.entrada)) / 60)::integer
           end as minutos_calc,
           case when d.cliente_llegada is not null then 0 else d.tolerancia end as tolerancia_calc
    from dia d
  )
  select c.persona_id,
         c.fecha,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)        then 'no_aplica'
           when c.ausencia is not null                            then 'no_aplica'
           when c.minutos_calc is not null and c.minutos_calc <= c.tolerancia_calc then 'a_tiempo'
           when c.minutos_calc is not null                        then 'tardanza'
           when c.falta                                           then 'falta'
           when c.fecha > a.hoy
             or (c.fecha = a.hoy
                 and a.hora - c.entrada < make_interval(mins => c.tolerancia + 1)) then 'pendiente'
           else 'sin_registro'
         end as estado,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)
             or c.ausencia is not null then null
           else coalesce(c.cliente_llegada, c.marcacion)
         end as hora_ingreso,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)
             or c.ausencia is not null then null
           when c.minutos_calc > c.tolerancia_calc then c.minutos_calc
         end as minutos,
         c.cliente_llegada is not null
           and c.ausencia is null
           and (c.desde is null or c.fecha >= c.desde)
           and (c.hasta is null or c.fecha <= c.hasta) as en_cliente,
         case
           when c.desde is not null and c.fecha < c.desde then 'Antes de su ingreso'
           when c.hasta is not null and c.fecha > c.hasta then 'Después de su cese'
           when c.ausencia is not null then initcap(c.ausencia)
           -- v1.1: nota del día; mismas condiciones que 'sin_registro' y 'pendiente'.
           when c.minutos_calc is null and not c.falta then c.nota
         end as motivo,
         case
           when (c.desde is not null and c.fecha < c.desde)
             or (c.hasta is not null and c.fecha > c.hasta)
             or c.ausencia is not null then null
           else public.asistencia_tramo(c.minutos_calc, c.tolerancia_calc,
                                        c.leve_hasta, c.grave_hasta, c.muy_grave_hasta)
         end as tramo
  from calculo c
  cross join ahora a
  order by c.fecha, c.persona_id
$$;

revoke execute on function public.asistencia_calcular(uuid, date, date, timestamptz) from public, anon, authenticated;

create or replace function public.simon_vista_puntualidad_semana(p_pantalla text, p_lunes date default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_hoy     date := (now() at time zone 'America/Lima')::date;
  v_lunes   date;
  v_dias    smallint[];
  v_res     jsonb;
begin
  perform public.simon_pantalla_permitida(p_pantalla);

  v_lunes := public.simon_lunes(coalesce(p_lunes, v_hoy - 6));
  select dias_laborables into v_dias from public.asistencia_configuracion where empresa_id = v_empresa;

  with semana as (
    select a.*, p.nombre_mostrar, p.equipo_tecnico
    from public.asistencia_calcular(v_empresa, v_lunes, v_lunes + 5, now()) a
    join public.asistencia_personas p on p.id = a.persona_id
  ),
  dias as (
    select d::date as fecha,
           exists (select 1 from public.asistencia_novedades n
                   where n.empresa_id = v_empresa and n.persona_id is null and n.tipo = 'feriado'
                     and d::date between n.desde and n.hasta) as feriado
    from generate_series(v_lunes, v_lunes + 5, interval '1 day') as d
    where extract(isodow from d)::smallint = any (v_dias)
  ),
  personas as (
    select s.persona_id, s.nombre_mostrar, s.equipo_tecnico,
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
             'fecha', s.fecha,
             'estado', s.estado,
             'minutos', case when s.estado = 'tardanza' then s.minutos end,
             'motivo', case when s.estado in ('no_aplica', 'sin_registro', 'pendiente') then s.motivo end)) order by s.fecha) as celdas,
           count(*) filter (where s.estado = 'a_tiempo') as a_tiempo,
           count(*) filter (where s.estado in ('a_tiempo', 'tardanza')) as ingresos
    from semana s
    group by s.persona_id, s.nombre_mostrar, s.equipo_tecnico
  )
  select jsonb_build_object(
    'desde', v_lunes,
    'hasta', v_lunes + 5,
    'dias', coalesce((select jsonb_agg(jsonb_build_object('fecha', d.fecha, 'feriado', d.feriado) order by d.fecha) from dias d), '[]'::jsonb),
    'personas', coalesce((select jsonb_agg(jsonb_build_object(
                    'persona_id', p.persona_id,
                    'nombre', p.nombre_mostrar,
                    'equipo_tecnico', p.equipo_tecnico,
                    'celdas', p.celdas,
                    'a_tiempo', p.a_tiempo,
                    'ingresos', p.ingresos) order by p.equipo_tecnico desc, p.nombre_mostrar, p.persona_id)
                  from personas p), '[]'::jsonb)
  )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_puntualidad_semana(text, date) from public, anon;
grant execute on function public.simon_vista_puntualidad_semana(text, date) to authenticated;

create or replace function public.simon_vista_puntualidad_mes(p_anio integer default null, p_mes integer default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_hoy     date := (now() at time zone 'America/Lima')::date;
  v_mes     date;
  v_desde   date;
  v_hasta   date;
  v_parcial boolean;
  v_res     jsonb;
begin
  if not public.simon_puede_ver_vistas(v_empresa) then
    raise exception 'No tienes permiso para ver esta vista' using errcode = '42501';
  end if;
  if (p_anio is null) <> (p_mes is null) then
    raise exception 'Indica el año y el mes, o ninguno de los dos' using errcode = '22023';
  end if;
  if p_mes is not null and p_mes not between 1 and 12 then
    raise exception 'El mes debe estar entre 1 y 12' using errcode = '22023';
  end if;

  if p_anio is null then
    -- v1.1: mes fijado por el administrador para la TV.
    select make_date(c.mes_tv_anio, c.mes_tv_mes, 1) into v_mes
    from public.simon_configuracion c
    where c.empresa_id = v_empresa and c.mes_tv_anio is not null;
  end if;

  if p_anio is not null then
    v_mes := make_date(p_anio, p_mes, 1);
  elsif v_mes is not null then
    null;
  else
    -- El mes de la semana en curso (por su jueves).
    v_mes := date_trunc('month', public.simon_lunes(v_hoy) + 3)::date;
    if (select count(*) from public.simon_semanas_del_mes(extract(year from v_mes)::int, extract(month from v_mes)::int) s
        where s.sabado < v_hoy) < 2 then
      v_mes := (v_mes - interval '1 month')::date;
    end if;
  end if;

  select min(s.lunes), max(s.sabado), bool_or(s.sabado >= v_hoy)
    into v_desde, v_hasta, v_parcial
  from public.simon_semanas_del_mes(extract(year from v_mes)::int, extract(month from v_mes)::int) s;

  with semanas as (
    select row_number() over (order by s.lunes) as i, s.lunes, s.sabado, s.sabado < v_hoy as completa
    from public.simon_semanas_del_mes(extract(year from v_mes)::int, extract(month from v_mes)::int) s
  ),
  datos as (
    select a.*, p.nombre_mostrar, p.equipo_tecnico
    from public.asistencia_calcular(v_empresa, v_desde, least(v_hasta, v_hoy), now()) a
    join public.asistencia_personas p on p.id = a.persona_id
  ),
  personas as (
    select distinct d.persona_id, d.nombre_mostrar, d.equipo_tecnico from datos d
  ),
  celdas as (
    select p.persona_id, w.i, w.completa,
           count(d.*) filter (where d.estado = 'a_tiempo') as a_tiempo,
           count(d.*) filter (where d.estado in ('a_tiempo', 'tardanza')) as ingresos
    from personas p
    cross join semanas w
    left join datos d on d.persona_id = p.persona_id and d.fecha between w.lunes and w.sabado
    group by p.persona_id, w.i, w.completa
  ),
  evolucion as (
    -- Primera semana con datos y última semana completa con datos, sin redondear.
    select c.persona_id,
           (array_agg(c.a_tiempo::numeric / c.ingresos order by c.i))[1]       as primera,
           (array_agg(c.a_tiempo::numeric / c.ingresos order by c.i desc))[1]  as ultima,
           count(*)                                                             as semanas
    from celdas c
    where c.completa and c.ingresos > 0
    group by c.persona_id
  )
  select jsonb_build_object(
    'anio', extract(year from v_mes)::int,
    'mes', extract(month from v_mes)::int,
    'periodo', case when v_parcial then 'parcial' else 'cerrado' end,
    'al', case when v_parcial then v_hoy end,
    'semanas', (select jsonb_agg(jsonb_build_object('desde', w.lunes, 'hasta', w.sabado, 'completa', w.completa) order by w.i)
                from semanas w),
    'personas', coalesce((select jsonb_agg(jsonb_build_object(
                    'persona_id', p.persona_id,
                    'nombre', p.nombre_mostrar,
                    'equipo_tecnico', p.equipo_tecnico,
                    'porcentajes', (select jsonb_agg(public.simon_porcentaje(c.a_tiempo, c.ingresos) order by c.i)
                                    from celdas c where c.persona_id = p.persona_id),
                    'evolucion', (select case
                                           when e.semanas is null or e.semanas < 2 then jsonb_build_object('tipo', 'sin_datos', 'pp', null)
                                           else jsonb_build_object(
                                                  'tipo', case
                                                            when round((e.ultima - e.primera) * 100) >= 1 then 'mejoro'
                                                            when round((e.ultima - e.primera) * 100) <= -1 then 'empeoro'
                                                            else 'se_mantuvo'
                                                          end,
                                                  'pp', round((e.ultima - e.primera) * 100)::int)
                                         end
                                  from (select 1) x
                                  left join evolucion e on e.persona_id = p.persona_id))
                  order by p.equipo_tecnico desc, p.nombre_mostrar, p.persona_id)
                  from personas p), '[]'::jsonb)
  )
  into v_res;

  return v_res;
end;
$$;

revoke execute on function public.simon_vista_puntualidad_mes(integer, integer) from public, anon;
grant execute on function public.simon_vista_puntualidad_mes(integer, integer) to authenticated;
