-- =========================================================
-- Histórico de reportes en papel (RPT-S3-T03, T04 y T05)
--
-- Los reportes físicos que digitaliza SIREP entran en una tabla
-- propia, reportes_historicos, y no en reportes. Por qué:
--   - un reporte en papel no tiene caso, ni técnico con usuario,
--     ni fecha programada, que reportes exige;
--   - reportes bloquea cualquier cambio fuera del flujo, y así no
--     se toca lo que ya está en producción.
-- Los campos comunes usan los mismos nombres y valores que
-- reportes, para consultar y exportar juntos el historial.
--
-- Contrato con SIREP: docs/contrato-historico.md (versión 1).
-- Esta migración solo agrega: no cambia ni borra nada existente.
-- =========================================================

create extension if not exists pg_trgm with schema extensions;

-- =========================================================
-- 1. Tablas
-- =========================================================
create table public.reportes_historicos (
  id                       uuid primary key default gen_random_uuid(),
  empresa_id               uuid not null references public.empresas (id),

  -- Identificación. sirep_id hace la importación idempotente;
  -- el talonario puede faltar en el papel (contrato, sección 9).
  sirep_id                 text not null,
  numero_talonario         text,
  fecha                    date,

  -- Lo que se leyó del papel, tal cual. Nunca se crean clientes
  -- a partir de estos textos: el vínculo lo confirma el coordinador.
  cliente_texto            text,
  equipo_texto             text,
  tecnico_texto            text,
  direccion_texto          text,
  contacto_texto           text,
  telefono_texto           text,
  motivo                   text,

  -- Vínculos opcionales con los registros de RP-TECH.
  -- Solo se completan con public.vincular_historico.
  cliente_id               uuid references public.clientes (id) on delete set null,
  equipo_id                uuid references public.equipos (id) on delete set null,
  tecnico_id               uuid references public.perfiles (id) on delete set null,
  sede_id                  uuid references public.sedes (id) on delete set null,
  vinculado_por            uuid references public.perfiles (id) on delete set null,
  vinculado_en             timestamptz,

  -- Revisión inicial: mismos nombres y valores que reportes.
  estado_equipo            text check (estado_equipo in ('operativo', 'inoperativo')),
  ultimo_mantenimiento     date,
  limpieza                 text check (limpieza in ('limpio', 'sucio')),
  estado_cabezales         text check (estado_cabezales in ('bueno', 'regular', 'malo')),
  sistema_proteccion       text check (sistema_proteccion in ('estabilizador', 'ups', 'otro')),
  sistema_proteccion_otro  text,
  tinta                    text,
  voltaje_ln               numeric(6, 1) check (voltaje_ln between 0 and 1000),
  voltaje_lt               numeric(6, 1) check (voltaje_lt between 0 and 1000),
  voltaje_nt               numeric(6, 1) check (voltaje_nt between 0 and 1000),
  operador                 text,

  -- Labor
  procedimiento            text,
  conclusion               text,
  recomendaciones          text,
  resultado                text check (resultado in ('resuelto', 'pendiente')),
  requerimiento            text,
  hora_llegada             time,
  hora_salida              time,
  horas                    numeric(5, 2) check (horas >= 0),
  garantia                 text not null default 'sin_dato' check (garantia in ('si', 'no', 'sin_dato')),
  facturado                text not null default 'sin_dato' check (facturado in ('si', 'no', 'sin_dato')),
  firma_operador_presente  boolean,
  firma_cliente_presente   boolean,

  -- Calidad de la lectura y todo lo que no tiene columna.
  revision_campos          jsonb not null default '{}'::jsonb,
  datos_originales         jsonb not null default '{}'::jsonb,
  revisado_por             text,
  revisado_en              timestamptz,

  -- Escaneo en el bucket privado "historicos".
  escaneo_ruta             text not null,
  escaneo_sha256           text not null check (escaneo_sha256 ~ '^[0-9a-f]{64}$'),
  escaneo_tipo             text not null check (escaneo_tipo in ('application/pdf', 'image/jpeg', 'image/png')),
  escaneo_paginas          integer check (escaneo_paginas between 1 and 20),

  importado_en             timestamptz not null default now(),
  creado_en                timestamptz not null default now(),
  actualizado_en           timestamptz not null default now(),

  constraint reportes_historicos_sirep_key unique (empresa_id, sirep_id)
);

comment on table public.reportes_historicos is
  'Reportes en papel digitalizados por SIREP. Entran cerrados; solo se completa el vínculo con cliente, equipo, técnico y sede.';

-- El talonario es único por empresa solo cuando viene escrito.
create unique index reportes_historicos_talonario_key
  on public.reportes_historicos (empresa_id, numero_talonario)
  where numero_talonario is not null;
create index reportes_historicos_empresa_fecha_idx on public.reportes_historicos (empresa_id, fecha desc);
create index reportes_historicos_cliente_idx on public.reportes_historicos (cliente_id);
create index reportes_historicos_equipo_idx on public.reportes_historicos (equipo_id);
create index reportes_historicos_tecnico_idx on public.reportes_historicos (tecnico_id);

create table public.repuestos_historicos (
  id                    uuid primary key default gen_random_uuid(),
  empresa_id            uuid not null references public.empresas (id),
  reporte_historico_id  uuid not null references public.reportes_historicos (id) on delete cascade,
  orden                 integer not null,
  codigo                text,
  descripcion           text not null,
  cantidad              numeric not null check (cantidad > 0),
  tipo                  text not null check (tipo in ('venta', 'descarte', 'garantia')),
  creado_en             timestamptz not null default now()
);

create index repuestos_historicos_reporte_idx on public.repuestos_historicos (reporte_historico_id);

-- =========================================================
-- 2. El reporte histórico no se modifica
-- Además del RLS (la app no tiene permiso de escritura), este
-- trigger impide cambiar los datos leídos incluso desde el
-- servidor: solo pueden cambiar los vínculos.
-- =========================================================
create or replace function public.historico_solo_vinculos()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_libres text[] := array['cliente_id', 'equipo_id', 'tecnico_id', 'sede_id',
                           'vinculado_por', 'vinculado_en', 'actualizado_en'];
begin
  if (to_jsonb(new) - v_libres) is distinct from (to_jsonb(old) - v_libres) then
    raise exception 'El reporte histórico está cerrado: solo se puede cambiar su vínculo'
      using errcode = '42501';
  end if;
  new.actualizado_en := now();
  return new;
end;
$$;

create trigger reportes_historicos_solo_vinculos
  before update on public.reportes_historicos
  for each row execute function public.historico_solo_vinculos();

create or replace function public.historico_repuestos_cerrados()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  -- Los repuestos solo se escriben dentro de importar_historico,
  -- que marca la transacción con rptech.importando_historico.
  if tg_op = 'INSERT' and current_setting('rptech.importando_historico', true) = 'si' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    raise exception 'El reporte histórico está cerrado: no se agregan repuestos' using errcode = '42501';
  end if;
  raise exception 'El reporte histórico está cerrado: sus repuestos no cambian' using errcode = '42501';
end;
$$;

create trigger repuestos_historicos_cerrados
  before insert or update on public.repuestos_historicos
  for each row execute function public.historico_repuestos_cerrados();

-- =========================================================
-- 3. Permisos de lectura
-- Gerente, Coordinador y superadmin; Consulta si el superadmin
-- le habilitó "reportes". Técnico y Ventas no lo ven.
-- Nadie escribe desde la app: solo el servidor (importar) y la
-- función de vínculo.
-- =========================================================
alter table public.reportes_historicos enable row level security;
alter table public.repuestos_historicos enable row level security;

revoke all on public.reportes_historicos, public.repuestos_historicos from anon;
revoke insert, update, delete, truncate on public.reportes_historicos, public.repuestos_historicos from authenticated;
grant select on public.reportes_historicos, public.repuestos_historicos to authenticated;

create or replace function public.puede_ver_historico(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.puede_ver_empresa(p_empresa)
    and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador')
         or (public.tiene_rol('consulta') and public.consulta_puede(p_empresa, 'reportes')))
$$;

revoke execute on function public.puede_ver_historico(uuid) from public, anon;
grant execute on function public.puede_ver_historico(uuid) to authenticated;

create policy reportes_historicos_leer on public.reportes_historicos
  for select to authenticated
  using (public.puede_ver_historico(empresa_id));

create policy repuestos_historicos_leer on public.repuestos_historicos
  for select to authenticated
  using (public.puede_ver_historico(empresa_id));

-- =========================================================
-- 4. Bucket privado de escaneos
-- Ruta: <empresa_id>/<sha256>.<pdf|jpg|png>. Solo lo sube el
-- servidor (la Edge Function usa la clave de servicio). Se lee
-- con enlace firmado si el usuario puede ver ese reporte.
-- =========================================================
insert into storage.buckets (id, name, public)
values ('historicos', 'historicos', false)
on conflict (id) do nothing;

create policy historicos_escaneos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'historicos'
    and exists (select 1 from public.reportes_historicos h where h.escaneo_ruta = name)
  );

-- =========================================================
-- 5. Historial unificado (sistema + papel)
-- security_invoker: cada parte respeta el RLS de su tabla, así
-- que un técnico ve sus reportes del sistema y ningún histórico.
-- =========================================================
create view public.historial_unificado
with (security_invoker = true)
as
  select
    'sistema'::text                         as origen,
    r.id,
    r.empresa_id,
    r.numero                                as numero,
    coalesce((r.hora_llegada at time zone 'America/Lima')::date, r.fecha_programada) as fecha,
    c.cliente_id,
    cl.razon_social                         as cliente,
    c.equipo_id,
    nullif(concat_ws(' ', e.modelo, e.numero_serie), '') as equipo,
    r.tecnico_id,
    p.nombre_completo                       as tecnico,
    c.incidencia                            as motivo,
    r.procedimiento,
    r.conclusion,
    r.resultado,
    r.requerimiento,
    r.cerrado
  from public.reportes r
  join public.casos c         on c.id = r.caso_id
  left join public.clientes cl on cl.id = c.cliente_id
  left join public.equipos e   on e.id = c.equipo_id
  left join public.perfiles p  on p.id = r.tecnico_id
  where r.numero is not null
  union all
  select
    'historico'::text,
    h.id,
    h.empresa_id,
    h.numero_talonario,
    h.fecha,
    h.cliente_id,
    coalesce(cl.razon_social, h.cliente_texto),
    h.equipo_id,
    coalesce(nullif(concat_ws(' ', e.modelo, e.numero_serie), ''), h.equipo_texto),
    h.tecnico_id,
    coalesce(p.nombre_completo, h.tecnico_texto),
    h.motivo,
    h.procedimiento,
    h.conclusion,
    h.resultado,
    h.requerimiento,
    true
  from public.reportes_historicos h
  left join public.clientes cl on cl.id = h.cliente_id
  left join public.equipos e   on e.id = h.equipo_id
  left join public.perfiles p  on p.id = h.tecnico_id;

comment on view public.historial_unificado is
  'Reportes del sistema y reportes en papel juntos, por cliente, equipo y técnico.';

revoke all on public.historial_unificado from anon;
grant select on public.historial_unificado to authenticated;

-- =========================================================
-- 6. Importación (RPT-S3-T04)
-- Solo la ejecuta el servidor (service_role), desde la Edge
-- Function importar-historico, que ya validó la clave de SIREP,
-- el SHA-256 y subió el escaneo. La empresa la decide la Edge
-- Function a partir de la clave, nunca el JSON de SIREP.
--
-- Devuelve en vez de lanzar error, para que la Edge Function
-- responda al pie del contrato:
--   { resultado: 'creado' | 'ya_existia', id }
--   { resultado: 'error', codigo: 'talonario_duplicado' | 'datos_invalidos', motivo?, campos? }
-- =========================================================
-- ¿El valor JSON es un número dentro del rango? (sin convertir texto,
-- para que "220V" se rechace con su motivo y no rompa la función)
create or replace function public.historico_numero_en(p_valor jsonb, p_min numeric, p_max numeric)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_valor) = 'number' then (p_valor #>> '{}')::numeric between p_min and p_max else false end
$$;

revoke execute on function public.historico_numero_en(jsonb, numeric, numeric) from public, anon, authenticated;

create or replace function public.importar_historico(p_empresa uuid, p_datos jsonb, p_escaneo_ruta text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_err      jsonb := '{}'::jsonb;
  v_id       uuid;
  v_sirep    text := nullif(btrim(p_datos ->> 'sirep_id'), '');
  v_tal      text := nullif(btrim(p_datos ->> 'numero_talonario'), '');
  v_rep      jsonb;
  v_i        integer := 0;
  v_txt      text;
  c          text;
begin
  if p_empresa is null or not exists (select 1 from public.empresas where id = p_empresa) then
    return jsonb_build_object('resultado', 'error', 'codigo', 'empresa_invalida');
  end if;

  -- Idempotencia: el mismo sirep_id devuelve el reporte ya guardado.
  if v_sirep is not null then
    select id into v_id from public.reportes_historicos where empresa_id = p_empresa and sirep_id = v_sirep;
    if v_id is not null then
      return jsonb_build_object('resultado', 'ya_existia', 'id', v_id);
    end if;
  end if;

  -- ---- Validación campo por campo (motivo en español) ----
  if v_sirep is null then v_err := v_err || '{"sirep_id": "obligatorio"}'; end if;
  if coalesce((p_datos ->> 'version')::text, '1') <> '1' then
    v_err := v_err || '{"version": "solo se acepta la versión 1 del contrato"}';
  end if;

  -- Fechas AAAA-MM-DD
  foreach c in array array['fecha', 'ultimo_mantenimiento'] loop
    v_txt := nullif(p_datos ->> c, '');
    if v_txt is not null then
      if v_txt !~ '^\d{4}-\d{2}-\d{2}$' then
        v_err := v_err || jsonb_build_object(c, 'formato AAAA-MM-DD');
      else
        begin
          perform v_txt::date;
        exception when others then
          v_err := v_err || jsonb_build_object(c, 'fecha inexistente');
        end;
      end if;
    end if;
  end loop;

  -- Horas HH:MM
  foreach c in array array['hora_llegada', 'hora_salida'] loop
    v_txt := nullif(p_datos ->> c, '');
    if v_txt is not null and v_txt !~ '^([01]\d|2[0-3]):[0-5]\d$' then
      v_err := v_err || jsonb_build_object(c, 'formato HH:MM');
    end if;
  end loop;

  -- Números
  foreach c in array array['voltaje_ln', 'voltaje_lt', 'voltaje_nt'] loop
    if p_datos ? c and p_datos -> c <> 'null'::jsonb
       and not public.historico_numero_en(p_datos -> c, 0, 1000) then
      v_err := v_err || jsonb_build_object(c, 'debe ser un número entre 0 y 1000');
    end if;
  end loop;
  if p_datos ? 'horas' and p_datos -> 'horas' <> 'null'::jsonb
     and not public.historico_numero_en(p_datos -> 'horas', 0, 999) then
    v_err := v_err || '{"horas": "debe ser un número decimal mayor o igual a 0"}';
  end if;
  if p_datos ? 'escaneo_paginas' and p_datos -> 'escaneo_paginas' <> 'null'::jsonb
     and not public.historico_numero_en(p_datos -> 'escaneo_paginas', 1, 20) then
    v_err := v_err || '{"escaneo.paginas": "entre 1 y 20"}';
  end if;

  -- Fecha y hora de la revisión en SIREP (ISO 8601 con zona)
  if nullif(p_datos ->> 'revisado_en', '') is not null then
    begin
      perform (p_datos ->> 'revisado_en')::timestamptz;
    exception when others then
      v_err := v_err || '{"revisado_en": "fecha y hora ISO 8601 con zona"}';
    end;
  end if;

  -- Valores de lista (los mismos de reportes)
  if nullif(p_datos ->> 'estado_equipo', '') not in ('operativo', 'inoperativo') then
    v_err := v_err || '{"estado_equipo": "operativo o inoperativo"}'; end if;
  if nullif(p_datos ->> 'limpieza', '') not in ('limpio', 'sucio') then
    v_err := v_err || '{"limpieza": "limpio o sucio"}'; end if;
  if nullif(p_datos ->> 'estado_cabezales', '') not in ('bueno', 'regular', 'malo') then
    v_err := v_err || '{"estado_cabezales": "bueno, regular o malo"}'; end if;
  if nullif(p_datos ->> 'sistema_proteccion', '') not in ('estabilizador', 'ups', 'otro') then
    v_err := v_err || '{"sistema_proteccion": "estabilizador, ups u otro"}'; end if;
  if nullif(p_datos ->> 'resultado', '') not in ('resuelto', 'pendiente') then
    v_err := v_err || '{"resultado": "resuelto o pendiente"}'; end if;
  if coalesce(nullif(p_datos ->> 'garantia', ''), 'sin_dato') not in ('si', 'no', 'sin_dato') then
    v_err := v_err || '{"garantia": "si, no o sin_dato"}'; end if;
  if coalesce(nullif(p_datos ->> 'facturado', ''), 'sin_dato') not in ('si', 'no', 'sin_dato') then
    v_err := v_err || '{"facturado": "si, no o sin_dato"}'; end if;
  foreach c in array array['firma_operador_presente', 'firma_cliente_presente'] loop
    if p_datos ? c and jsonb_typeof(p_datos -> c) not in ('boolean', 'null') then
      v_err := v_err || jsonb_build_object(c, 'true o false');
    end if;
  end loop;
  foreach c in array array['revision_campos', 'datos_originales'] loop
    if p_datos ? c and jsonb_typeof(p_datos -> c) not in ('object', 'null') then
      v_err := v_err || jsonb_build_object(c, 'debe ser un objeto');
    end if;
  end loop;

  -- Repuestos
  if p_datos ? 'repuestos' and jsonb_typeof(p_datos -> 'repuestos') not in ('array', 'null') then
    v_err := v_err || '{"repuestos": "debe ser una lista"}';
  elsif jsonb_typeof(p_datos -> 'repuestos') = 'array' then
    for v_rep in select * from jsonb_array_elements(p_datos -> 'repuestos') loop
      if nullif(btrim(v_rep ->> 'descripcion'), '') is null then
        v_err := v_err || jsonb_build_object(format('repuestos[%s].descripcion', v_i), 'obligatorio');
      end if;
      if not public.historico_numero_en(v_rep -> 'cantidad', 0.001, 1000000) then
        v_err := v_err || jsonb_build_object(format('repuestos[%s].cantidad', v_i), 'número mayor que 0');
      end if;
      if coalesce(v_rep ->> 'tipo', '') not in ('venta', 'descarte', 'garantia') then
        v_err := v_err || jsonb_build_object(format('repuestos[%s].tipo', v_i), 'venta, descarte o garantia');
      end if;
      v_i := v_i + 1;
    end loop;
  end if;

  if v_err <> '{}'::jsonb then
    return jsonb_build_object('resultado', 'error', 'codigo', 'datos_invalidos', 'campos', v_err);
  end if;

  -- Talonario repetido con otro sirep_id: se rechaza con el motivo.
  if v_tal is not null and exists (
    select 1 from public.reportes_historicos where empresa_id = p_empresa and numero_talonario = v_tal
  ) then
    return jsonb_build_object('resultado', 'error', 'codigo', 'talonario_duplicado',
      'motivo', format('El talonario %s ya está cargado con otro sirep_id', v_tal));
  end if;

  insert into public.reportes_historicos (
    empresa_id, sirep_id, numero_talonario, fecha,
    cliente_texto, equipo_texto, tecnico_texto, direccion_texto, contacto_texto, telefono_texto, motivo,
    estado_equipo, ultimo_mantenimiento, limpieza, estado_cabezales, sistema_proteccion, sistema_proteccion_otro,
    tinta, voltaje_ln, voltaje_lt, voltaje_nt, operador,
    procedimiento, conclusion, recomendaciones, resultado, requerimiento,
    hora_llegada, hora_salida, horas, garantia, facturado,
    firma_operador_presente, firma_cliente_presente,
    revision_campos, datos_originales, revisado_por, revisado_en,
    escaneo_ruta, escaneo_sha256, escaneo_tipo, escaneo_paginas
  ) values (
    p_empresa, v_sirep, v_tal, nullif(p_datos ->> 'fecha', '')::date,
    nullif(btrim(p_datos ->> 'cliente_texto'), ''), nullif(btrim(p_datos ->> 'equipo_texto'), ''),
    nullif(btrim(p_datos ->> 'tecnico_texto'), ''), nullif(btrim(p_datos ->> 'direccion_texto'), ''),
    nullif(btrim(p_datos ->> 'contacto_texto'), ''), nullif(btrim(p_datos ->> 'telefono_texto'), ''),
    nullif(btrim(p_datos ->> 'motivo'), ''),
    nullif(p_datos ->> 'estado_equipo', ''), nullif(p_datos ->> 'ultimo_mantenimiento', '')::date,
    nullif(p_datos ->> 'limpieza', ''), nullif(p_datos ->> 'estado_cabezales', ''),
    nullif(p_datos ->> 'sistema_proteccion', ''), nullif(btrim(p_datos ->> 'sistema_proteccion_otro'), ''),
    nullif(btrim(p_datos ->> 'tinta'), ''),
    (p_datos ->> 'voltaje_ln')::numeric, (p_datos ->> 'voltaje_lt')::numeric, (p_datos ->> 'voltaje_nt')::numeric,
    nullif(btrim(p_datos ->> 'operador'), ''),
    nullif(btrim(p_datos ->> 'procedimiento'), ''), nullif(btrim(p_datos ->> 'conclusion'), ''),
    nullif(btrim(p_datos ->> 'recomendaciones'), ''), nullif(p_datos ->> 'resultado', ''),
    nullif(btrim(p_datos ->> 'requerimiento'), ''),
    nullif(p_datos ->> 'hora_llegada', '')::time, nullif(p_datos ->> 'hora_salida', '')::time,
    -- Si SIREP no manda las horas, se calculan con la llegada y la salida.
    coalesce(
      (p_datos ->> 'horas')::numeric,
      case when nullif(p_datos ->> 'hora_llegada', '') is not null and nullif(p_datos ->> 'hora_salida', '') is not null
                and (p_datos ->> 'hora_salida')::time >= (p_datos ->> 'hora_llegada')::time
           then round(extract(epoch from ((p_datos ->> 'hora_salida')::time - (p_datos ->> 'hora_llegada')::time)) / 3600.0, 2)
      end),
    coalesce(nullif(p_datos ->> 'garantia', ''), 'sin_dato'), coalesce(nullif(p_datos ->> 'facturado', ''), 'sin_dato'),
    (p_datos ->> 'firma_operador_presente')::boolean, (p_datos ->> 'firma_cliente_presente')::boolean,
    coalesce(nullif(p_datos -> 'revision_campos', 'null'::jsonb), '{}'::jsonb),
    coalesce(nullif(p_datos -> 'datos_originales', 'null'::jsonb), '{}'::jsonb),
    nullif(btrim(p_datos ->> 'revisado_por'), ''), nullif(p_datos ->> 'revisado_en', '')::timestamptz,
    p_escaneo_ruta, lower(p_datos ->> 'escaneo_sha256'), p_datos ->> 'escaneo_tipo',
    (p_datos ->> 'escaneo_paginas')::integer
  )
  returning id into v_id;

  perform set_config('rptech.importando_historico', 'si', true);
  insert into public.repuestos_historicos (empresa_id, reporte_historico_id, orden, codigo, descripcion, cantidad, tipo)
  select p_empresa, v_id, x.n::integer, nullif(btrim(x.r ->> 'codigo'), ''), btrim(x.r ->> 'descripcion'),
         (x.r ->> 'cantidad')::numeric, x.r ->> 'tipo'
  from jsonb_array_elements(coalesce(nullif(p_datos -> 'repuestos', 'null'::jsonb), '[]'::jsonb))
       with ordinality as x(r, n);
  perform set_config('rptech.importando_historico', '', true);

  return jsonb_build_object('resultado', 'creado', 'id', v_id);
exception
  -- Dos envíos simultáneos del mismo reporte: el segundo ve el primero.
  when unique_violation then
    select id into v_id from public.reportes_historicos where empresa_id = p_empresa and sirep_id = v_sirep;
    if v_id is not null then
      return jsonb_build_object('resultado', 'ya_existia', 'id', v_id);
    end if;
    return jsonb_build_object('resultado', 'error', 'codigo', 'talonario_duplicado',
      'motivo', format('El talonario %s ya está cargado con otro sirep_id', v_tal));
end;
$$;

comment on function public.importar_historico(uuid, jsonb, text) is
  'Importa un reporte en papel de SIREP (contrato v1). Solo la llama el servidor.';

revoke execute on function public.importar_historico(uuid, jsonb, text) from public, anon, authenticated;
grant execute on function public.importar_historico(uuid, jsonb, text) to service_role;

-- =========================================================
-- 7. Sugerencia de vínculo por similitud (RPT-S3-T05)
-- Tolera errores de escritura (pg_trgm) y no distingue tildes
-- ni mayúsculas. Busca:
--   cliente: razón social y RUC;
--   equipo:  serie, y modelo + serie (en el papel "equipo" suele
--            ser el modelo y la marca, no la serie);
--   tecnico: personas con rol técnico vigente o pasado;
--   sede:    nombre y dirección.
-- Dos entradas:
--   _sugerir_vinculo(empresa, ...) para el servidor (SIREP);
--   sugerir_vinculo(...) para la app, con la empresa del usuario.
-- =========================================================
create or replace function public._sugerir_vinculo(
  p_empresa uuid, p_tipo text, p_texto text, p_limite integer default 5
)
returns table (id uuid, etiqueta text, puntaje real)
language sql
stable
security definer
set search_path = ''
as $$
  with t as (select public.normalizar_texto(p_texto) as q),
  candidatos as (
    select c.id, c.razon_social || coalesce(' · RUC ' || c.ruc, '') as etiqueta,
           greatest(
             extensions.similarity(public.normalizar_texto(c.razon_social), t.q),
             extensions.word_similarity(t.q, public.normalizar_texto(c.razon_social)),
             case when c.ruc is not null and starts_with(c.ruc, t.q) then 1 else 0 end
           ) as puntaje
    from public.clientes c, t
    where p_tipo = 'cliente' and c.empresa_id = p_empresa and c.activo
    union all
    select e.id, concat_ws(' · ', e.modelo, 'S/N ' || e.numero_serie, cl.razon_social),
           greatest(
             extensions.similarity(public.normalizar_texto(e.numero_serie), t.q),
             extensions.word_similarity(public.normalizar_texto(e.numero_serie), t.q),
             extensions.similarity(public.normalizar_texto(e.modelo || ' ' || e.numero_serie), t.q),
             extensions.word_similarity(public.normalizar_texto(e.modelo), t.q) * 0.8
           )
    from public.equipos e
    join public.clientes cl on cl.id = e.cliente_id, t
    where p_tipo = 'equipo' and e.empresa_id = p_empresa
    union all
    select p.id, p.nombre_completo,
           greatest(
             extensions.similarity(public.normalizar_texto(p.nombre_completo), t.q),
             extensions.word_similarity(t.q, public.normalizar_texto(p.nombre_completo))
           )
    from public.perfiles p, t
    where p_tipo = 'tecnico' and p.empresa_id = p_empresa
      and exists (select 1 from public.usuario_roles ur join public.roles r on r.id = ur.rol_id
                  where ur.perfil_id = p.id and r.codigo = 'tecnico')
    union all
    select s.id, concat_ws(' · ', s.nombre, s.direccion, cl.razon_social),
           greatest(
             extensions.similarity(public.normalizar_texto(coalesce(s.direccion, '')), t.q),
             extensions.similarity(public.normalizar_texto(s.nombre), t.q),
             extensions.word_similarity(t.q, public.normalizar_texto(coalesce(s.direccion, '') || ' ' || s.nombre))
           )
    from public.sedes s
    join public.clientes cl on cl.id = s.cliente_id, t
    where p_tipo = 'sede' and s.empresa_id = p_empresa
  )
  select id, etiqueta, puntaje::real
  from candidatos, t
  where t.q <> '' and puntaje >= 0.3
  order by puntaje desc, etiqueta
  limit least(greatest(coalesce(p_limite, 5), 1), 20)
$$;

revoke execute on function public._sugerir_vinculo(uuid, text, text, integer) from public, anon, authenticated;
grant execute on function public._sugerir_vinculo(uuid, text, text, integer) to service_role;

create or replace function public.sugerir_vinculo(p_tipo text, p_texto text, p_limite integer default 5)
returns table (id uuid, etiqueta text, puntaje real)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador')) then
    raise exception 'Solo el Gerente o el Coordinador vinculan reportes históricos' using errcode = '42501';
  end if;
  if p_tipo not in ('cliente', 'equipo', 'tecnico', 'sede') then
    raise exception 'Tipo de vínculo no válido: %', p_tipo using errcode = '22023';
  end if;
  return query select * from public._sugerir_vinculo(public.empresa_actual(), p_tipo, p_texto, p_limite);
end;
$$;

revoke execute on function public.sugerir_vinculo(text, text, integer) from public, anon;
grant execute on function public.sugerir_vinculo(text, text, integer) to authenticated;

-- =========================================================
-- 8. Confirmar o cambiar el vínculo (RPT-S3-T05)
-- El coordinador (o el Gerente) fija cliente, equipo, técnico y
-- sede. null quita ese vínculo. Solo con registros de su empresa,
-- y el equipo y la sede deben ser del cliente elegido.
-- No crea clientes: solo apunta a los que ya existen.
-- =========================================================
create or replace function public.vincular_historico(
  p_reporte uuid, p_cliente uuid, p_equipo uuid, p_tecnico uuid, p_sede uuid
)
returns public.reportes_historicos
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_h public.reportes_historicos;
begin
  select * into v_h from public.reportes_historicos where id = p_reporte;
  if v_h.id is null then
    raise exception 'Reporte histórico no encontrado' using errcode = 'P0002';
  end if;
  if not (public.puede_ver_empresa(v_h.empresa_id)
          and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador'))) then
    raise exception 'Solo el Gerente o el Coordinador de la empresa vinculan reportes históricos' using errcode = '42501';
  end if;

  if p_cliente is not null and not exists (
    select 1 from public.clientes where id = p_cliente and empresa_id = v_h.empresa_id) then
    raise exception 'El cliente no es de la empresa del reporte' using errcode = '42501';
  end if;
  if p_equipo is not null and not exists (
    select 1 from public.equipos where id = p_equipo and empresa_id = v_h.empresa_id
      and (p_cliente is null or cliente_id = p_cliente)) then
    raise exception 'El equipo no es de la empresa del reporte o no es del cliente elegido' using errcode = '42501';
  end if;
  if p_sede is not null and not exists (
    select 1 from public.sedes where id = p_sede and empresa_id = v_h.empresa_id
      and (p_cliente is null or cliente_id = p_cliente)) then
    raise exception 'La sede no es de la empresa del reporte o no es del cliente elegido' using errcode = '42501';
  end if;
  if p_tecnico is not null and not exists (
    select 1 from public.perfiles where id = p_tecnico and empresa_id = v_h.empresa_id) then
    raise exception 'El técnico no es de la empresa del reporte' using errcode = '42501';
  end if;

  update public.reportes_historicos
  set cliente_id = p_cliente, equipo_id = p_equipo, tecnico_id = p_tecnico, sede_id = p_sede,
      vinculado_por = auth.uid(), vinculado_en = now()
  where id = p_reporte
  returning * into v_h;
  return v_h;
end;
$$;

revoke execute on function public.vincular_historico(uuid, uuid, uuid, uuid, uuid) from public, anon;
grant execute on function public.vincular_historico(uuid, uuid, uuid, uuid, uuid) to authenticated;
