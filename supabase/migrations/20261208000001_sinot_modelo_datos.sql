-- Migración SINOT Sprint 1 (T06): tablas sinot_* y RLS
-- Regla: no modifica tablas existentes ni del núcleo asistencia_*

create extension if not exists pgcrypto;

create or replace function public.sinot_rol_actual()
returns text
language sql
stable
set search_path = ''
as $$
select coalesce(
nullif(current_setting('request.jwt.claim.role_app', true), ''),
nullif(auth.jwt() ->> 'role_app', ''),
'sin_rol'
);
$$;

create or replace function public.sinot_empresa_actual()
returns uuid
language sql
stable
set search_path = ''
as $$
select nullif(
coalesce(
  nullif(current_setting('request.jwt.claim.empresa_id', true), ''),
  auth.jwt() ->> 'empresa_id'
),
''
)::uuid;
$$;

create or replace function public.sinot_tiene_acceso_lectura()
returns boolean
language sql
stable
set search_path = ''
as $$
select public.sinot_rol_actual() in ('superadmin', 'gerente', 'coordinador');
$$;

create or replace function public.sinot_es_gerencia()
returns boolean
language sql
stable
set search_path = ''
as $$
select public.sinot_rol_actual() in ('superadmin', 'gerente');
$$;

create table if not exists public.sinot_configuracion (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
periodo_conteo text not null default 'mes' check (periodo_conteo in ('mes', 'semana')),
hora_envio time not null default '10:30:00',
modo_envio text not null default 'revision' check (modo_envio in ('revision', 'automatico')),
proveedor_whatsapp text not null default 'manual' check (proveedor_whatsapp in ('manual', 'api_meta')),
formato_numeracion text not null default 'MEM-{AAAA}-{NNNN}',
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now(),
constraint uq_sinot_configuracion_empresa unique (empresa_id)
);

create table if not exists public.sinot_reglas (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
conducta text not null default 'tardanza' check (conducta in ('tardanza')),
vez integer not null check (vez between 1 and 4),
accion text not null check (accion in ('aviso', 'advertencia', 'memorandum')),
dias_descuento integer not null default 0 check (dias_descuento >= 0),
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now(),
constraint uq_sinot_reglas_empresa_conducta_vez unique (empresa_id, conducta, vez)
);

create table if not exists public.sinot_tardanzas (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
persona_id uuid not null,
fecha date not null,
hora_ingreso time,
minutos integer not null default 0 check (minutos >= 0),
tramo text not null check (tramo in ('a_tiempo', 'leve', 'grave', 'muy_grave', 'fuera_de_hora')),
en_cliente boolean not null default false,
periodo text not null,
vez integer check (vez is null or vez >= 1),
accion text check (accion is null or accion in ('ninguna', 'aviso', 'advertencia', 'memorandum', 'por_decidir', 'inasistencia')),
estado text not null default 'vigente' check (estado in ('vigente', 'por_decidir', 'autorizada', 'no_autorizada', 'anulada')),
motivo text,
decidido_por uuid,
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now(),
constraint uq_sinot_tardanzas_empresa_persona_fecha unique (empresa_id, persona_id, fecha)
);

create table if not exists public.sinot_memorandums (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
numero text not null,
persona_id uuid not null,
periodo text not null,
numero_acumulado integer not null check (numero_acumulado >= 1),
estado text not null default 'por_validar' check (
estado in ('por_validar', 'por_imprimir', 'impreso', 'entregado', 'firme', 'sin_efecto', 'anulado')
),
validado_por uuid,
validado_en timestamptz,
pdf_ruta text,
pdf_sha256 text,
impreso_en timestamptz,
entregado_en timestamptz,
foto_cargo_ruta text,
testigo text,
explicacion text,
resultado_por uuid,
resultado_en timestamptz,
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now(),
constraint uq_sinot_memorandums_empresa_numero unique (empresa_id, numero)
);

create table if not exists public.sinot_mensajes (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
persona_id uuid not null,
tardanza_id uuid references public.sinot_tardanzas(id) on delete set null,
memorandum_id uuid references public.sinot_memorandums(id) on delete set null,
tipo text not null check (tipo in ('aviso', 'advertencia', 'memorandum', 'correccion')),
texto text not null,
telefono text,
estado text not null default 'por_aprobar' check (
estado in ('por_aprobar', 'por_enviar', 'enviado', 'fallido', 'anulado')
),
proveedor text check (proveedor is null or proveedor in ('manual', 'api_meta')),
id_externo text,
enviado_en timestamptz,
enviado_por uuid,
error text,
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now()
);

create table if not exists public.sinot_plantillas (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
tipo text not null check (tipo in ('aviso', 'advertencia', 'memorandum', 'correccion')),
texto_plantilla text not null,
plantilla_meta_nombre text,
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now(),
constraint uq_sinot_plantillas_empresa_tipo unique (empresa_id, tipo)
);

create table if not exists public.sinot_memorandum_detalle (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
memorandum_id uuid not null references public.sinot_memorandums(id) on delete cascade,
tardanza_id uuid references public.sinot_tardanzas(id) on delete set null,
mensaje_id uuid references public.sinot_mensajes(id) on delete set null,
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now(),
constraint chk_sinot_detalle_referencia check (tardanza_id is not null or mensaje_id is not null)
);

create table if not exists public.sinot_eventos (
id uuid primary key default gen_random_uuid(),
empresa_id uuid not null,
tabla text not null,
registro_id uuid not null,
accion text not null,
antes jsonb,
despues jsonb,
usuario_id uuid,
creado_en timestamptz not null default now(),
actualizado_en timestamptz not null default now()
);

alter table public.sinot_configuracion enable row level security;
alter table public.sinot_reglas enable row level security;
alter table public.sinot_tardanzas enable row level security;
alter table public.sinot_mensajes enable row level security;
alter table public.sinot_plantillas enable row level security;
alter table public.sinot_memorandums enable row level security;
alter table public.sinot_memorandum_detalle enable row level security;
alter table public.sinot_eventos enable row level security;

create policy sinot_configuracion_select on public.sinot_configuracion
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_configuracion_gerencia_write on public.sinot_configuracion
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_es_gerencia())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_es_gerencia());

create policy sinot_reglas_select on public.sinot_reglas
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_reglas_gerencia_write on public.sinot_reglas
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_es_gerencia())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_es_gerencia());

create policy sinot_tardanzas_select on public.sinot_tardanzas
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_tardanzas_operacion_write on public.sinot_tardanzas
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_mensajes_select on public.sinot_mensajes
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_mensajes_operacion_write on public.sinot_mensajes
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_plantillas_select on public.sinot_plantillas
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_plantillas_gerencia_write on public.sinot_plantillas
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_es_gerencia())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_es_gerencia());

create policy sinot_memorandums_select on public.sinot_memorandums
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_memorandums_operacion_write on public.sinot_memorandums
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_memorandum_detalle_select on public.sinot_memorandum_detalle
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_memorandum_detalle_write on public.sinot_memorandum_detalle
for all using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura())
with check (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_eventos_select on public.sinot_eventos
for select using (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());

create policy sinot_eventos_insert_only on public.sinot_eventos
for insert with check (empresa_id = public.sinot_empresa_actual() and public.sinot_tiene_acceso_lectura());
