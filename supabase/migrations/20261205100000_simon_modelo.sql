-- =========================================================
-- SIMON-S2-T02: modelo de datos del módulo SIMON.
--
-- SIMON (pantalla de Soporte Técnico) es un módulo de RP-TECH. Esta
-- migración SOLO AGREGA: no cambia tablas ni funciones existentes.
-- La única excepción es el alta del rol "pantalla" en public.roles.
--
-- Dos grupos de tablas:
--   asistencia_*  núcleo de asistencia compartido con SINOT (personas,
--                 marcaciones, novedades, importaciones y horario).
--   simon_*       lo propio de la pantalla (configuración, servicios
--                 manuales, pantallas, vistas, estado y órdenes).
--
-- Permisos (documento del Sprint 2, sección Permisos):
--   superadmin y gerente  leen todo el módulo de su empresa y configuran.
--   coordinador           lee todo y escribe personas, marcaciones,
--                         importaciones, novedades y servicios manuales.
--   pantalla              solo el estado de su propia pantalla; las vistas
--                         se leen con funciones (T04 y T05).
--   tecnico, consulta y ventas: nada del módulo.
--
-- Ver docs/contrato-vistas-simon.md y docs/decisiones/.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Rol de la pantalla (única fila que se agrega a una tabla existente)
-- ---------------------------------------------------------
insert into public.roles (codigo, nombre, activo)
values ('pantalla', 'Pantalla SIMON', true)
on conflict (codigo) do nothing;

-- ---------------------------------------------------------
-- 2. Funciones de acceso del módulo
-- ---------------------------------------------------------
-- Lee el módulo: superadmin, o gerente/coordinador de esa empresa.
create or replace function public.simon_puede_leer(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.es_superadmin()
      or (p_empresa = public.empresa_actual()
          and (public.tiene_rol('gerente') or public.tiene_rol('coordinador')))
$$;

-- Escribe los datos del día a día (personas, marcaciones, novedades,
-- importaciones, servicios manuales): los mismos que leen.
create or replace function public.simon_puede_escribir(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.simon_puede_leer(p_empresa)
$$;

-- Configura (horario, pantallas, vistas, configuración): superadmin o gerente.
create or replace function public.simon_puede_configurar(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.es_superadmin()
      or (p_empresa = public.empresa_actual() and public.tiene_rol('gerente'))
$$;

revoke execute on function public.simon_puede_leer(uuid)       from public, anon;
revoke execute on function public.simon_puede_escribir(uuid)   from public, anon;
revoke execute on function public.simon_puede_configurar(uuid) from public, anon;
grant execute on function public.simon_puede_leer(uuid)        to authenticated;
grant execute on function public.simon_puede_escribir(uuid)    to authenticated;
grant execute on function public.simon_puede_configurar(uuid)  to authenticated;

-- ---------------------------------------------------------
-- 3. Núcleo de asistencia (compartido con SINOT)
-- ---------------------------------------------------------

-- Horario de la empresa. Los minutos de tardanza se cuentan desde
-- hora_entrada; la tolerancia y los tramos son minutos.
create table public.asistencia_configuracion (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null unique references public.empresas (id) default public.empresa_actual(),
  hora_entrada        time not null default '08:45',
  tolerancia_minutos  integer not null default 5  check (tolerancia_minutos between 0 and 59),
  ingreso_hasta       time not null default '12:00',
  -- Días ISO: 1 = lunes ... 7 = domingo.
  dias_laborables     smallint[] not null default '{1,2,3,4,5,6}'
                        check (cardinality(dias_laborables) > 0 and dias_laborables <@ '{1,2,3,4,5,6,7}'),
  limite_en_cliente   time not null default '09:30',
  leve_hasta          integer not null default 15,
  grave_hasta         integer not null default 45,
  muy_grave_hasta     integer not null default 60,
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint asistencia_configuracion_tramos
    check (tolerancia_minutos < leve_hasta and leve_hasta < grave_hasta and grave_hasta < muy_grave_hasta),
  constraint asistencia_configuracion_ingreso
    check (hora_entrada < ingreso_hasta)
);

-- Personal. Se identifica por su registro (código del huellero o perfil de
-- RP-TECH), nunca por cómo está escrito su nombre.
create table public.asistencia_personas (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  nombre_mostrar      text not null check (char_length(btrim(nombre_mostrar)) between 2 and 80 and position('/' in nombre_mostrar) = 0),
  nombre_corto        text not null check (char_length(btrim(nombre_corto)) between 1 and 30 and position('/' in nombre_corto) = 0),
  nombre_huellero     text,
  codigo_huellero     text check (codigo_huellero is null or char_length(btrim(codigo_huellero)) between 1 and 20),
  perfil_id           uuid unique references public.perfiles (id),
  area                text not null default 'por_confirmar'
                        check (area in ('soporte_tecnico', 'administracion', 'ventas', 'otra', 'por_confirmar')),
  cargo               text,
  equipo_tecnico      boolean not null default false,
  aplica_reglamento   boolean not null default true,
  -- Horario propio (opcional). Sin valor, rige el de la empresa.
  hora_entrada        time,
  tolerancia_minutos  integer check (tolerancia_minutos is null or tolerancia_minutos between 0 and 59),
  dias_laborables     smallint[] check (dias_laborables is null or (cardinality(dias_laborables) > 0 and dias_laborables <@ '{1,2,3,4,5,6,7}')),
  desde               date,
  hasta               date,
  estado              text not null default 'activa' check (estado in ('activa', 'por_revisar', 'inactiva')),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint asistencia_personas_fechas check (hasta is null or desde is null or hasta >= desde),
  constraint asistencia_personas_codigo_key unique (empresa_id, codigo_huellero)
);

create index asistencia_personas_empresa_idx on public.asistencia_personas (empresa_id, estado);

-- Teléfono de WhatsApp (para los avisos de SINOT). Va en una tabla aparte
-- porque el RLS de Postgres limita filas, no columnas: así solo lo leen
-- superadmin, gerente y coordinador, y nunca la pantalla.
create table public.asistencia_personas_contacto (
  persona_id          uuid primary key references public.asistencia_personas (id) on delete cascade,
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  telefono_whatsapp   text not null check (telefono_whatsapp ~ '^\+?[0-9]{9,15}$'),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now()
);

-- Lotes importados del archivo del huellero.
create table public.asistencia_importaciones (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  archivo             text not null check (char_length(btrim(archivo)) > 0),
  filas               integer not null default 0 check (filas >= 0),
  insertadas          integer not null default 0 check (insertadas >= 0),
  repetidas           integer not null default 0 check (repetidas >= 0),
  personas_nuevas     integer not null default 0 check (personas_nuevas >= 0),
  registrado_por      uuid references public.perfiles (id) default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now()
);

-- Marcaciones: datos de origen, nunca resultados calculados.
create table public.asistencia_marcaciones (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  persona_id          uuid not null references public.asistencia_personas (id),
  fecha               date not null,
  hora                time(0) not null,
  origen              text not null check (origen in ('huellero', 'manual', 'sinot')),
  importacion_id      uuid references public.asistencia_importaciones (id),
  -- Del agente de recepción (BioTime): id de la marcación, punch_state sin
  -- interpretar y terminal.
  id_externo          text,
  tipo_original       text,
  terminal            text,
  registrado_por      uuid references public.perfiles (id) default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint asistencia_marcaciones_unica unique (persona_id, fecha, hora),
  constraint asistencia_marcaciones_externo_key unique (empresa_id, id_externo)
);

create index asistencia_marcaciones_empresa_fecha_idx on public.asistencia_marcaciones (empresa_id, fecha);

-- Novedades que registra la coordinación.
create table public.asistencia_novedades (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  persona_id          uuid references public.asistencia_personas (id),
  tipo                text not null check (tipo in ('falta', 'permiso', 'vacaciones', 'licencia', 'feriado', 'ingreso_en_cliente')),
  desde               date not null,
  hasta               date not null,
  -- Solo ingreso en cliente: hora de llegada reportada y hora límite
  -- (sin hora límite rige asistencia_configuracion.limite_en_cliente).
  hora_llegada        time(0),
  hora_limite         time(0),
  detalle             text check (detalle is null or char_length(detalle) <= 200),
  registrado_por      uuid references public.perfiles (id) default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint asistencia_novedades_fechas check (hasta >= desde),
  -- Sin persona solo el feriado de toda la empresa.
  constraint asistencia_novedades_persona check (persona_id is not null or tipo = 'feriado'),
  constraint asistencia_novedades_en_cliente check (
    (tipo = 'ingreso_en_cliente' and hora_llegada is not null)
    or (tipo <> 'ingreso_en_cliente' and hora_llegada is null and hora_limite is null))
);

create index asistencia_novedades_empresa_fechas_idx on public.asistencia_novedades (empresa_id, desde, hasta);

-- ---------------------------------------------------------
-- 4. Tablas de la pantalla
-- ---------------------------------------------------------

create table public.simon_configuracion (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null unique references public.empresas (id) default public.empresa_actual(),
  fuente_servicios    text not null default 'ambas' check (fuente_servicios in ('rptech', 'manual', 'ambas')),
  -- Nombre completo del tipo de servicio -> nombre corto para la pantalla.
  nombres_servicio    jsonb not null default jsonb_build_object(
                        'Inspección y diagnóstico', 'Inspección',
                        'Instalación', 'Instalación',
                        'Mantenimiento general', 'Mantenimiento',
                        'Entrenamiento técnico', 'Entrenamiento',
                        'Perfilación de color', 'Perfilación')
                        check (jsonb_typeof(nombres_servicio) = 'object'),
  meta_texto          text not null default 'Meta de mañana: 0 tardanzas' check (char_length(meta_texto) <= 120),
  minutos_pausa       integer not null default 10 check (minutos_pausa between 1 and 240),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now()
);

-- Servicios que carga la coordinación mientras la programación diaria no
-- esté completa en RP-TECH. Catálogos de RP-TECH; personas del núcleo.
create table public.simon_servicios_manuales (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  fecha               date not null,
  hora                time(0),
  cliente_id          uuid references public.clientes (id),
  cliente_texto       text check (cliente_texto is null or char_length(btrim(cliente_texto)) between 2 and 120),
  tipo_servicio_id    uuid references public.tipos_servicio (id),
  linea_id            uuid references public.lineas_maquina (id),
  modalidad_id        uuid references public.modalidades (id),
  tecnico_id          uuid references public.asistencia_personas (id),
  acompanante_id      uuid references public.asistencia_personas (id),
  prioridad           text not null default 'normal' check (prioridad in ('normal', 'urgente')),
  -- "Sin técnico" no se guarda: se deduce de tecnico_id vacío.
  estado              text not null default 'programado' check (estado in ('programado', 'atendiendo', 'en_espera', 'terminado')),
  motivo_espera_id    uuid references public.motivos_espera (id),
  posventa_pendiente  boolean not null default false,
  registrado_por      uuid references public.perfiles (id) default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint simon_servicios_manuales_cliente check (cliente_id is not null or cliente_texto is not null),
  constraint simon_servicios_manuales_acompanante check (acompanante_id is null or acompanante_id <> tecnico_id),
  constraint simon_servicios_manuales_espera check (motivo_espera_id is null or estado = 'en_espera')
);

create index simon_servicios_manuales_fecha_idx on public.simon_servicios_manuales (empresa_id, fecha);

-- Pantallas. usuario_id es el perfil de la TV (rol pantalla): así la
-- pantalla solo ve y ordena a la suya.
create table public.simon_pantallas (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  codigo              text not null check (codigo ~ '^[A-Z0-9-]{3,30}$'),
  nombre              text not null check (char_length(btrim(nombre)) between 2 and 80),
  activa              boolean not null default true,
  usuario_id          uuid unique references public.perfiles (id),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint simon_pantallas_codigo_key unique (empresa_id, codigo)
);

create table public.simon_pantalla_vistas (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  pantalla_id         uuid not null references public.simon_pantallas (id) on delete cascade,
  vista               text not null check (vista in ('programacion', 'puntualidad_dia', 'puntualidad_semana', 'puntualidad_mes')),
  orden               integer not null check (orden > 0),
  segundos            integer not null default 10 check (segundos between 3 and 600),
  activa              boolean not null default true,
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint simon_pantalla_vistas_unica unique (pantalla_id, vista)
);

create table public.simon_pantalla_estado (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id) default public.empresa_actual(),
  pantalla_id         uuid not null unique references public.simon_pantallas (id) on delete cascade,
  vista_actual        text check (vista_actual is null or vista_actual in ('programacion', 'puntualidad_dia', 'puntualidad_semana', 'puntualidad_mes')),
  en_pausa            boolean not null default false,
  -- Vencida esta hora, la pausa se considera levantada (sin tareas programadas).
  pausa_hasta         timestamptz,
  actualizado_por     uuid references public.perfiles (id),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now()
);

-- Órdenes del control remoto o del administrador. Solo inserción, y solo
-- con simon_orden (T07): nadie las escribe directo.
create table public.simon_ordenes (
  id                  uuid primary key default gen_random_uuid(),
  empresa_id          uuid not null references public.empresas (id),
  pantalla_id         uuid not null references public.simon_pantallas (id) on delete cascade,
  accion              text not null check (accion in ('anterior', 'siguiente', 'pausa', 'play', 'ir_a')),
  vista               text check (vista is null or vista in ('programacion', 'puntualidad_dia', 'puntualidad_semana', 'puntualidad_mes')),
  origen              text not null check (origen in ('tv', 'admin')),
  usuario_id          uuid references public.perfiles (id),
  creado_en           timestamptz not null default now(),
  constraint simon_ordenes_ir_a check (accion <> 'ir_a' or vista is not null)
);

create index simon_ordenes_pantalla_idx on public.simon_ordenes (pantalla_id, creado_en desc);

-- ---------------------------------------------------------
-- 5. actualizado_en y validación de referencias entre empresas
-- ---------------------------------------------------------
do $$
declare t text;
begin
  foreach t in array array[
    'asistencia_configuracion', 'asistencia_personas', 'asistencia_personas_contacto',
    'asistencia_importaciones', 'asistencia_marcaciones', 'asistencia_novedades',
    'simon_configuracion', 'simon_servicios_manuales', 'simon_pantallas',
    'simon_pantalla_vistas', 'simon_pantalla_estado'
  ] loop
    execute format(
      'create trigger %I before update on public.%I for each row execute function public.tocar_actualizado_en()',
      t || '_actualizado_en', t);
  end loop;
end;
$$;

-- Toda fila apunta a registros de su misma empresa (persona, perfil,
-- cliente, catálogos y pantalla). Se valida con permisos del dueño.
create or replace function public.simon_validar_empresa()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v jsonb := to_jsonb(new);
  -- columna -> tabla (con empresa_id) a la que apunta
  refs constant jsonb := jsonb_build_object(
    'persona_id', 'asistencia_personas', 'tecnico_id', 'asistencia_personas',
    'acompanante_id', 'asistencia_personas', 'importacion_id', 'asistencia_importaciones',
    'cliente_id', 'clientes', 'tipo_servicio_id', 'tipos_servicio', 'linea_id', 'lineas_maquina',
    'modalidad_id', 'modalidades', 'motivo_espera_id', 'motivos_espera',
    'pantalla_id', 'simon_pantallas', 'perfil_id', 'perfiles', 'usuario_id', 'perfiles');
  k text;
  ok boolean;
begin
  for k in select jsonb_object_keys(refs) loop
    if v ? k and v ->> k is not null then
      execute format('select exists (select 1 from public.%I where id = $1 and empresa_id = $2)', refs ->> k)
        into ok using (v ->> k)::uuid, new.empresa_id;
      if not ok then
        raise exception 'El registro de % no es de la misma empresa', k using errcode = '23514';
      end if;
    end if;
  end loop;
  return new;
end;
$$;

revoke execute on function public.simon_validar_empresa() from public, anon, authenticated;

do $$
declare t text;
begin
  foreach t in array array[
    'asistencia_personas', 'asistencia_personas_contacto', 'asistencia_marcaciones',
    'asistencia_novedades', 'simon_servicios_manuales', 'simon_pantallas',
    'simon_pantalla_vistas', 'simon_pantalla_estado', 'simon_ordenes'
  ] loop
    execute format(
      'create trigger %I before insert or update on public.%I for each row execute function public.simon_validar_empresa()',
      t || '_validar_empresa', t);
  end loop;
end;
$$;

-- El contacto y la marcación toman la empresa de la persona.
create or replace function public.asistencia_empresa_de_persona()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.persona_id is not null then
    select empresa_id into new.empresa_id from public.asistencia_personas where id = new.persona_id;
  end if;
  return new;
end;
$$;

revoke execute on function public.asistencia_empresa_de_persona() from public, anon, authenticated;

create trigger asistencia_personas_contacto_empresa
  before insert or update on public.asistencia_personas_contacto
  for each row execute function public.asistencia_empresa_de_persona();
create trigger asistencia_marcaciones_empresa
  before insert or update on public.asistencia_marcaciones
  for each row execute function public.asistencia_empresa_de_persona();

-- Una marcación importada (huellero o SINOT) no se edita: se corrige con
-- una marcación manual o una novedad.
create or replace function public.asistencia_marcaciones_proteger()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.origen <> 'manual' then
    raise exception 'Una marcación importada no se modifica: registra una marcación manual o una novedad'
      using errcode = '42501';
  end if;
  return coalesce(new, old);
end;
$$;

create trigger asistencia_marcaciones_proteger
  before update or delete on public.asistencia_marcaciones
  for each row execute function public.asistencia_marcaciones_proteger();

-- ---------------------------------------------------------
-- 6. RLS
-- ---------------------------------------------------------
-- ¿El usuario actual es la TV (rol pantalla) de esta pantalla activa?
create or replace function public.simon_es_mi_pantalla(p_pantalla uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.tiene_rol('pantalla')
     and exists (select 1 from public.simon_pantallas p
                 where p.id = p_pantalla and p.usuario_id = auth.uid() and p.activa
                   and p.empresa_id = public.empresa_actual())
$$;

revoke execute on function public.simon_es_mi_pantalla(uuid)   from public, anon;
grant execute on function public.simon_es_mi_pantalla(uuid)    to authenticated;
alter table public.asistencia_configuracion      enable row level security;
alter table public.asistencia_personas           enable row level security;
alter table public.asistencia_personas_contacto  enable row level security;
alter table public.asistencia_importaciones      enable row level security;
alter table public.asistencia_marcaciones        enable row level security;
alter table public.asistencia_novedades          enable row level security;
alter table public.simon_configuracion           enable row level security;
alter table public.simon_servicios_manuales      enable row level security;
alter table public.simon_pantallas               enable row level security;
alter table public.simon_pantalla_vistas         enable row level security;
alter table public.simon_pantalla_estado         enable row level security;
alter table public.simon_ordenes                 enable row level security;

revoke all on
  public.asistencia_configuracion, public.asistencia_personas, public.asistencia_personas_contacto,
  public.asistencia_importaciones, public.asistencia_marcaciones, public.asistencia_novedades,
  public.simon_configuracion, public.simon_servicios_manuales, public.simon_pantallas,
  public.simon_pantalla_vistas, public.simon_pantalla_estado, public.simon_ordenes
from anon;

-- Configuración: la leen gerente y coordinador; la cambian gerente o superadmin.
create policy asistencia_configuracion_leer on public.asistencia_configuracion
  for select to authenticated using (public.simon_puede_leer(empresa_id));
create policy asistencia_configuracion_crear on public.asistencia_configuracion
  for insert to authenticated with check (public.simon_puede_configurar(empresa_id));
create policy asistencia_configuracion_cambiar on public.asistencia_configuracion
  for update to authenticated using (public.simon_puede_configurar(empresa_id))
  with check (public.simon_puede_configurar(empresa_id));

create policy simon_configuracion_leer on public.simon_configuracion
  for select to authenticated using (public.simon_puede_leer(empresa_id));
create policy simon_configuracion_crear on public.simon_configuracion
  for insert to authenticated with check (public.simon_puede_configurar(empresa_id));
create policy simon_configuracion_cambiar on public.simon_configuracion
  for update to authenticated using (public.simon_puede_configurar(empresa_id))
  with check (public.simon_puede_configurar(empresa_id));

-- Datos del día a día: leen y escriben gerente, coordinador y superadmin.
do $$
declare t text;
begin
  foreach t in array array[
    'asistencia_personas', 'asistencia_personas_contacto', 'asistencia_novedades', 'simon_servicios_manuales'
  ] loop
    execute format('create policy %I on public.%I for select to authenticated using (public.simon_puede_leer(empresa_id))', t || '_leer', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.simon_puede_escribir(empresa_id))', t || '_crear', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.simon_puede_escribir(empresa_id)) with check (public.simon_puede_escribir(empresa_id))', t || '_cambiar', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.simon_puede_escribir(empresa_id))', t || '_borrar', t);
  end loop;
end;
$$;

-- Importaciones: se leen y se registran (la importación la hace T06).
create policy asistencia_importaciones_leer on public.asistencia_importaciones
  for select to authenticated using (public.simon_puede_leer(empresa_id));
create policy asistencia_importaciones_crear on public.asistencia_importaciones
  for insert to authenticated with check (public.simon_puede_escribir(empresa_id));

-- Marcaciones: la manual se crea, corrige o borra; la importada solo se lee.
create policy asistencia_marcaciones_leer on public.asistencia_marcaciones
  for select to authenticated using (public.simon_puede_leer(empresa_id));
create policy asistencia_marcaciones_crear on public.asistencia_marcaciones
  for insert to authenticated with check (public.simon_puede_escribir(empresa_id) and origen = 'manual');
create policy asistencia_marcaciones_cambiar on public.asistencia_marcaciones
  for update to authenticated using (public.simon_puede_escribir(empresa_id) and origen = 'manual')
  with check (public.simon_puede_escribir(empresa_id) and origen = 'manual');
create policy asistencia_marcaciones_borrar on public.asistencia_marcaciones
  for delete to authenticated using (public.simon_puede_escribir(empresa_id) and origen = 'manual');

-- Pantallas y vistas: las leen gerente y coordinador; las configura el gerente.
do $$
declare t text;
begin
  foreach t in array array['simon_pantallas', 'simon_pantalla_vistas'] loop
    execute format('create policy %I on public.%I for select to authenticated using (public.simon_puede_leer(empresa_id))', t || '_leer', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.simon_puede_configurar(empresa_id))', t || '_crear', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.simon_puede_configurar(empresa_id)) with check (public.simon_puede_configurar(empresa_id))', t || '_cambiar', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.simon_puede_configurar(empresa_id))', t || '_borrar', t);
  end loop;
end;
$$;

-- Estado de la pantalla: lo leen gerente y coordinador, y la TV solo el de
-- su pantalla (también por Realtime). Se cambia con simon_orden (T07).
create policy simon_pantalla_estado_leer on public.simon_pantalla_estado
  for select to authenticated using (public.simon_puede_leer(empresa_id) or public.simon_es_mi_pantalla(pantalla_id));

-- Órdenes: solo lectura para gerente y coordinador.
create policy simon_ordenes_leer on public.simon_ordenes
  for select to authenticated using (public.simon_puede_leer(empresa_id));

-- ---------------------------------------------------------
-- 7. Realtime del estado de la pantalla
-- ---------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'simon_pantalla_estado') then
    alter publication supabase_realtime add table public.simon_pantalla_estado;
  end if;
end;
$$;

-- ---------------------------------------------------------
-- 8. Configuración inicial de cada empresa
--    Horario del reglamento, pantalla TV-SALA-01 con las cuatro vistas
--    de 10 segundos. Se puede ejecutar de nuevo sin duplicar (empresas
--    nuevas: select public.simon_preparar_empresa('<id>');).
-- ---------------------------------------------------------
create or replace function public.simon_preparar_empresa(p_empresa uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pantalla uuid;
begin
  insert into public.asistencia_configuracion (empresa_id) values (p_empresa)
  on conflict (empresa_id) do nothing;
  insert into public.simon_configuracion (empresa_id) values (p_empresa)
  on conflict (empresa_id) do nothing;

  insert into public.simon_pantallas (empresa_id, codigo, nombre)
  values (p_empresa, 'TV-SALA-01', 'Televisor de la sala de Soporte Técnico')
  on conflict (empresa_id, codigo) do nothing;
  select id into v_pantalla from public.simon_pantallas where empresa_id = p_empresa and codigo = 'TV-SALA-01';

  insert into public.simon_pantalla_vistas (empresa_id, pantalla_id, vista, orden, segundos)
  values (p_empresa, v_pantalla, 'programacion', 1, 10),
         (p_empresa, v_pantalla, 'puntualidad_dia', 2, 10),
         (p_empresa, v_pantalla, 'puntualidad_semana', 3, 10),
         (p_empresa, v_pantalla, 'puntualidad_mes', 4, 10)
  on conflict (pantalla_id, vista) do nothing;

  insert into public.simon_pantalla_estado (empresa_id, pantalla_id, vista_actual)
  values (p_empresa, v_pantalla, 'programacion')
  on conflict (pantalla_id) do nothing;
end;
$$;

revoke execute on function public.simon_preparar_empresa(uuid) from public, anon, authenticated;

select public.simon_preparar_empresa(e.id) from public.empresas e;
