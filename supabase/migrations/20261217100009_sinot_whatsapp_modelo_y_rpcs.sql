-- ============================================================================
-- SINOT-WA-T01 (Etapa A): modelo, configuración de pruebas, RLS y RPCs de
-- mensajería WhatsApp (proveedores manual y api_meta).
--
-- Reglas:
--   - Solo agrega/reemplaza objetos sinot_*; no modifica tablas core ni asistencia_*.
--   - No modifica migraciones 00..08.
--   - Todas las funciones usan SECURITY DEFINER y SET search_path = ''.
--   - Las RPCs internas de envío (reclamar/finalizar) son exclusivas de service_role.
--   - Nunca se guardan teléfonos completos en sinot_eventos (enmascarados).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Configuración de lista blanca de pruebas en sinot_configuracion
-- ----------------------------------------------------------------------------
alter table public.sinot_configuracion
  add column if not exists whatsapp_modo_prueba boolean not null default true;

alter table public.sinot_configuracion
  add column if not exists whatsapp_destinos_prueba text[] not null default '{}';

alter table public.sinot_configuracion
  drop constraint if exists chk_sinot_configuracion_destinos_prueba;

alter table public.sinot_configuracion
  add constraint chk_sinot_configuracion_destinos_prueba
  check (cardinality(whatsapp_destinos_prueba) <= 5);

-- ----------------------------------------------------------------------------
-- 2. Idioma y orden de variables Meta en sinot_plantillas
-- ----------------------------------------------------------------------------
alter table public.sinot_plantillas
  add column if not exists plantilla_meta_idioma text not null default 'es_PE';

alter table public.sinot_plantillas
  add column if not exists plantilla_meta_variables text[] not null default '{}';

update public.sinot_plantillas
   set plantilla_meta_variables = case tipo
     when 'aviso'       then array['nombre', 'fecha', 'hora', 'minutos', 'tramo', 'vez', 'periodo']
     when 'advertencia' then array['nombre', 'fecha', 'hora', 'minutos', 'tramo', 'vez', 'periodo']
     when 'memorandum'  then array['nombre', 'numero', 'fecha', 'vez', 'periodo']
     when 'correccion'  then array['nombre', 'fecha', 'motivo', 'periodo', 'conteo']
     else plantilla_meta_variables
   end
 where cardinality(plantilla_meta_variables) = 0;

-- ----------------------------------------------------------------------------
-- 3. Estados ampliados, trazabilidad, idempotencia y estado_meta en sinot_mensajes
-- ----------------------------------------------------------------------------
alter table public.sinot_mensajes
  drop constraint if exists sinot_mensajes_estado_check;

alter table public.sinot_mensajes
  drop constraint if exists chk_sinot_mensajes_estado;

alter table public.sinot_mensajes
  add constraint chk_sinot_mensajes_estado
  check (estado in ('por_aprobar', 'por_enviar', 'enviando', 'enviado', 'fallido', 'incierto', 'anulado'));

alter table public.sinot_mensajes
  add column if not exists aprobado_por uuid references public.perfiles (id),
  add column if not exists aprobado_en timestamptz,
  add column if not exists intentos integer not null default 0 check (intentos >= 0),
  add column if not exists reclamado_en timestamptz,
  add column if not exists clave_idempotencia text,
  add column if not exists parametros_meta jsonb not null default '{}'::jsonb,
  add column if not exists estado_meta text
    check (estado_meta is null or estado_meta in ('aceptado', 'enviado', 'entregado', 'leido', 'fallido')),
  add column if not exists entregado_en timestamptz,
  add column if not exists leido_en timestamptz,
  add column if not exists error_meta text;

create unique index if not exists uq_sinot_mensajes_idempotencia
  on public.sinot_mensajes (empresa_id, clave_idempotencia)
  where clave_idempotencia is not null;

create index if not exists sinot_mensajes_id_externo_idx
  on public.sinot_mensajes (id_externo)
  where id_externo is not null;

-- ----------------------------------------------------------------------------
-- 4. RLS en sinot_mensajes: solo lectura directa; transiciones vía RPCs auditadas
-- ----------------------------------------------------------------------------
drop policy if exists sinot_mensajes_operacion_write on public.sinot_mensajes;

-- ----------------------------------------------------------------------------
-- 5. Helpers de normalización y enmascaramiento de teléfonos
-- ----------------------------------------------------------------------------
create or replace function public.sinot_normalizar_telefono(p_raw text)
returns text
language sql
immutable
set search_path = ''
as $$
  with d as (
    select regexp_replace(coalesce(p_raw, ''), '[^0-9]', '', 'g') as digitos
  )
  select case
    when digitos = '' then null
    when length(digitos) = 9 and left(digitos, 1) = '9' then '51' || digitos
    when length(digitos) between 10 and 15 then digitos
    else null
  end
  from d;
$$;

create or replace function public.sinot_enmascarar_telefono(p_raw text)
returns text
language sql
immutable
set search_path = ''
as $$
  with d as (
    select regexp_replace(coalesce(p_raw, ''), '[^0-9]', '', 'g') as digitos
  )
  select case
    when digitos = '' then null
    when length(digitos) <= 4 then repeat('*', length(digitos))
    else '+' || repeat('*', greatest(length(digitos) - 4, 2)) || right(digitos, 4)
  end
  from d;
$$;

revoke all on function public.sinot_normalizar_telefono(text) from public, anon;
grant execute on function public.sinot_normalizar_telefono(text) to authenticated, service_role;

revoke all on function public.sinot_enmascarar_telefono(text) from public, anon;
grant execute on function public.sinot_enmascarar_telefono(text) to authenticated, service_role;

-- ----------------------------------------------------------------------------
-- 6. RPCs operativas de Coordinación / Gerencia (authenticated)
-- ----------------------------------------------------------------------------

-- 6.1 Aprobar mensaje en modo revisión (por_aprobar -> por_enviar)
create or replace function public.sinot_mensaje_aprobar(p_mensaje_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m   public.sinot_mensajes;
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes permiso para aprobar mensajes SINOT' using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
   for update;

  if not found then
    raise exception 'Mensaje no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin() or v_m.empresa_id = public.sinot_empresa_actual()) then
    raise exception 'El mensaje no pertenece a tu empresa' using errcode = '42501';
  end if;

  if v_m.estado = 'por_enviar' then
    return jsonb_build_object(
      'ok', true,
      'mensaje_id', v_m.id,
      'estado', v_m.estado,
      'aprobado_en', v_m.aprobado_en,
      'ya_procesado', true
    );
  end if;

  if v_m.estado <> 'por_aprobar' then
    raise exception 'Solo se puede aprobar un mensaje en estado por_aprobar (actual: %)', v_m.estado
      using errcode = 'P0001';
  end if;

  update public.sinot_mensajes
     set estado         = 'por_enviar',
         aprobado_por   = v_uid,
         aprobado_en    = now(),
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_aprobado',
    jsonb_build_object('estado', 'por_aprobar'),
    jsonb_build_object('estado', 'por_enviar', 'aprobado_por', v_uid),
    v_uid
  );

  return jsonb_build_object(
    'ok', true,
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'aprobado_en', v_m.aprobado_en,
    'ya_procesado', false
  );
end;
$$;

revoke all on function public.sinot_mensaje_aprobar(uuid) from public, anon;
grant execute on function public.sinot_mensaje_aprobar(uuid) to authenticated;

-- 6.2 Preparar envío manual (valida teléfono y devuelve datos para wa.me; NO marca enviado)
create or replace function public.sinot_mensaje_preparar_manual(p_mensaje_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m         public.sinot_mensajes;
  v_cfg       public.sinot_configuracion;
  v_uid       uuid := auth.uid();
  v_tel_raw   text;
  v_tel_norm  text;
  v_proveedor text;
begin
  if v_uid is null or not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes permiso para preparar mensajes SINOT' using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
   for update;

  if not found then
    raise exception 'Mensaje no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin() or v_m.empresa_id = public.sinot_empresa_actual()) then
    raise exception 'El mensaje no pertenece a tu empresa' using errcode = '42501';
  end if;

  if v_m.estado = 'por_aprobar' then
    raise exception 'requiere_aprobacion' using errcode = 'P0001';
  end if;
  if v_m.estado <> 'por_enviar' then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = v_m.empresa_id;

  v_proveedor := coalesce(v_m.proveedor, v_cfg.proveedor_whatsapp, 'manual');
  if v_proveedor <> 'manual' then
    raise exception 'proveedor_incompatible:%', v_proveedor using errcode = 'P0001';
  end if;

  v_tel_raw := nullif(btrim(coalesce(v_m.telefono, '')), '');
  if v_tel_raw is null then
    select nullif(btrim(pc.telefono_whatsapp), '')
      into v_tel_raw
      from public.asistencia_personas_contacto pc
     where pc.persona_id = v_m.persona_id
       and pc.empresa_id = v_m.empresa_id;
  end if;

  if v_tel_raw is null then
    raise exception 'telefono_faltante' using errcode = '22023';
  end if;

  v_tel_norm := public.sinot_normalizar_telefono(v_tel_raw);
  if v_tel_norm is null then
    raise exception 'telefono_invalido' using errcode = '22023';
  end if;

  if v_m.telefono is distinct from ('+' || v_tel_norm) or v_m.proveedor is null then
    update public.sinot_mensajes
       set telefono       = '+' || v_tel_norm,
           proveedor      = 'manual',
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  end if;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_enlace_preparado',
    jsonb_build_object('estado', v_m.estado),
    jsonb_build_object(
      'estado', v_m.estado,
      'proveedor', 'manual',
      'telefono_enmascarado', public.sinot_enmascarar_telefono(v_tel_norm),
      'marcado_enviado', false
    ),
    v_uid
  );

  return jsonb_build_object(
    'ok', true,
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'proveedor', 'manual',
    'telefono_digitos', v_tel_norm,
    'telefono_enmascarado', public.sinot_enmascarar_telefono(v_tel_norm),
    'texto', v_m.texto,
    'marcado_enviado', false
  );
end;
$$;

revoke all on function public.sinot_mensaje_preparar_manual(uuid) from public, anon;
grant execute on function public.sinot_mensaje_preparar_manual(uuid) to authenticated;

-- 6.3 Confirmar envío manual explícitamente (por_enviar -> enviado)
create or replace function public.sinot_mensaje_confirmar_manual(
  p_mensaje_id uuid,
  p_id_externo text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m         public.sinot_mensajes;
  v_cfg       public.sinot_configuracion;
  v_uid       uuid := auth.uid();
  v_ext       text := nullif(btrim(coalesce(p_id_externo, '')), '');
  v_proveedor text;
begin
  if v_uid is null or not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes permiso para confirmar envíos SINOT' using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
   for update;

  if not found then
    raise exception 'Mensaje no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin() or v_m.empresa_id = public.sinot_empresa_actual()) then
    raise exception 'El mensaje no pertenece a tu empresa' using errcode = '42501';
  end if;

  if v_m.estado = 'enviado' then
    return jsonb_build_object(
      'ok', true,
      'mensaje_id', v_m.id,
      'estado', v_m.estado,
      'estado_meta', v_m.estado_meta,
      'proveedor', v_m.proveedor,
      'id_externo', v_m.id_externo,
      'enviado_en', v_m.enviado_en,
      'ya_procesado', true
    );
  end if;

  if v_m.estado = 'por_aprobar' then
    raise exception 'requiere_aprobacion' using errcode = 'P0001';
  end if;
  if v_m.estado <> 'por_enviar' then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = v_m.empresa_id;

  v_proveedor := coalesce(v_m.proveedor, v_cfg.proveedor_whatsapp, 'manual');
  if v_proveedor <> 'manual' then
    raise exception 'proveedor_incompatible:%', v_proveedor using errcode = 'P0001';
  end if;

  if v_ext is null then
    v_ext := 'manual:' || v_m.id::text;
  end if;

  update public.sinot_mensajes
     set estado         = 'enviado',
         proveedor      = 'manual',
         id_externo     = v_ext,
         enviado_en     = now(),
         enviado_por    = v_uid,
         intentos       = intentos + 1,
         error          = null,
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_confirmado_manual',
    jsonb_build_object('estado', 'por_enviar'),
    jsonb_build_object(
      'estado', 'enviado',
      'proveedor', 'manual',
      'id_externo', v_m.id_externo,
      'telefono_enmascarado', public.sinot_enmascarar_telefono(v_m.telefono)
    ),
    v_uid
  );

  return jsonb_build_object(
    'ok', true,
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'estado_meta', null,
    'proveedor', v_m.proveedor,
    'id_externo', v_m.id_externo,
    'enviado_en', v_m.enviado_en,
    'ya_procesado', false
  );
end;
$$;

revoke all on function public.sinot_mensaje_confirmar_manual(uuid, text) from public, anon;
grant execute on function public.sinot_mensaje_confirmar_manual(uuid, text) to authenticated;

-- 6.4 Habilitar reintento (máximo 1 reintento adicional: intentos < 2; nunca incierto ni con id_externo)
create or replace function public.sinot_mensaje_reintentar(p_mensaje_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m   public.sinot_mensajes;
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes permiso para reintentar mensajes SINOT' using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
   for update;

  if not found then
    raise exception 'Mensaje no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin() or v_m.empresa_id = public.sinot_empresa_actual()) then
    raise exception 'El mensaje no pertenece a tu empresa' using errcode = '42501';
  end if;

  if v_m.estado = 'incierto' then
    raise exception 'envio_incierto_requiere_verificacion' using errcode = 'P0001';
  end if;
  if v_m.id_externo is not null then
    raise exception 'ya_tiene_id_externo' using errcode = 'P0001';
  end if;
  if v_m.estado <> 'fallido' then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;
  if v_m.intentos >= 2 then
    raise exception 'limite_reintentos_alcanzado' using errcode = 'P0001';
  end if;

  update public.sinot_mensajes
     set estado             = 'por_enviar',
         clave_idempotencia = null,
         reclamado_en       = null,
         error              = null,
         actualizado_en     = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_reintento_habilitado',
    jsonb_build_object('estado', 'fallido', 'intentos', v_m.intentos),
    jsonb_build_object('estado', 'por_enviar', 'intentos', v_m.intentos),
    v_uid
  );

  return jsonb_build_object(
    'ok', true,
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'intentos', v_m.intentos,
    'max_intentos', 2
  );
end;
$$;

revoke all on function public.sinot_mensaje_reintentar(uuid) from public, anon;
grant execute on function public.sinot_mensaje_reintentar(uuid) to authenticated;

-- 6.5 Conciliar un resultado incierto (incierto -> enviado | fallido)
create or replace function public.sinot_mensaje_resolver_incierto(
  p_mensaje_id uuid,
  p_resolucion text,
  p_motivo     text,
  p_id_externo text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m      public.sinot_mensajes;
  v_uid    uuid := auth.uid();
  v_res    text := btrim(coalesce(p_resolucion, ''));
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_ext    text := nullif(btrim(coalesce(p_id_externo, '')), '');
begin
  if v_uid is null or not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes permiso para conciliar mensajes SINOT' using errcode = '42501';
  end if;
  if p_mensaje_id is null or v_res not in ('enviado', 'fallido') then
    raise exception 'p_mensaje_id y resolucion (enviado|fallido) son obligatorios' using errcode = '22023';
  end if;
  if v_motivo is null then
    raise exception 'Indica el motivo de la conciliación' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
   for update;

  if not found then
    raise exception 'Mensaje no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin() or v_m.empresa_id = public.sinot_empresa_actual()) then
    raise exception 'El mensaje no pertenece a tu empresa' using errcode = '42501';
  end if;
  if v_m.estado <> 'incierto' then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;

  if v_res = 'enviado' then
    update public.sinot_mensajes
       set estado         = 'enviado',
           id_externo     = coalesce(v_ext, id_externo),
           enviado_en     = coalesce(enviado_en, now()),
           enviado_por    = coalesce(enviado_por, v_uid),
           error          = null,
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  else
    update public.sinot_mensajes
       set estado         = 'fallido',
           error          = left(v_motivo, 500),
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  end if;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_incierto_resuelto',
    jsonb_build_object('estado', 'incierto'),
    jsonb_build_object('estado', v_m.estado, 'motivo', left(v_motivo, 300), 'id_externo', v_m.id_externo),
    v_uid
  );

  return jsonb_build_object(
    'ok', true,
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'id_externo', v_m.id_externo,
    'resuelto_en', v_m.actualizado_en
  );
end;
$$;

revoke all on function public.sinot_mensaje_resolver_incierto(uuid, text, text, text) from public, anon;
grant execute on function public.sinot_mensaje_resolver_incierto(uuid, text, text, text) to authenticated;

-- 6.6 Anular mensaje pendiente (por_aprobar | por_enviar | fallido sin id_externo)
create or replace function public.sinot_mensaje_anular(
  p_mensaje_id uuid,
  p_motivo     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m      public.sinot_mensajes;
  v_uid    uuid := auth.uid();
  v_antes  text;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if v_uid is null or not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes permiso para anular mensajes SINOT' using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
   for update;

  if not found then
    raise exception 'Mensaje no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin() or v_m.empresa_id = public.sinot_empresa_actual()) then
    raise exception 'El mensaje no pertenece a tu empresa' using errcode = '42501';
  end if;

  if v_m.estado = 'anulado' then
    return jsonb_build_object('ok', true, 'mensaje_id', v_m.id, 'estado', 'anulado', 'ya_procesado', true);
  end if;
  if v_m.estado not in ('por_aprobar', 'por_enviar', 'fallido') or v_m.id_externo is not null then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;

  v_antes := v_m.estado;

  update public.sinot_mensajes
     set estado         = 'anulado',
         error          = coalesce(left(v_motivo, 300), error),
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_anulado',
    jsonb_build_object('estado', v_antes),
    jsonb_build_object('estado', 'anulado', 'motivo', left(coalesce(v_motivo, ''), 300)),
    v_uid
  );

  return jsonb_build_object('ok', true, 'mensaje_id', v_m.id, 'estado', 'anulado', 'ya_procesado', false);
end;
$$;

revoke all on function public.sinot_mensaje_anular(uuid, text) from public, anon;
grant execute on function public.sinot_mensaje_anular(uuid, text) to authenticated;

-- ----------------------------------------------------------------------------
-- 7. RPCs internas exclusivas de service_role (claim y finalización de api_meta)
--    Ningún usuario autenticado puede invocarlas directamente.
-- ----------------------------------------------------------------------------

-- 7.1 Reclamo atómico anti-concurrencia (por_enviar -> enviando)
--     La transacción se confirma automáticamente al terminar esta RPC,
--     antes de que la Edge Function ejecute el I/O HTTP hacia Meta o mock.
create or replace function public.sinot_mensaje_reclamar_envio(
  p_empresa_id         uuid,
  p_mensaje_id         uuid,
  p_usuario_id         uuid,
  p_clave_idempotencia text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m             public.sinot_mensajes;
  v_cfg           public.sinot_configuracion;
  v_plt           public.sinot_plantillas;
  v_tel_raw       text;
  v_tel_norm      text;
  v_proveedor     text;
  v_clave         text := nullif(btrim(coalesce(p_clave_idempotencia, '')), '');
  v_destinos_norm text[];
  v_params_array  jsonb := '[]'::jsonb;
  v_var           text;
begin
  if p_empresa_id is null or p_mensaje_id is null then
    raise exception 'p_empresa_id y p_mensaje_id son obligatorios' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
     and empresa_id = p_empresa_id
   for update;

  if not found then
    raise exception 'mensaje_no_encontrado' using errcode = 'P0002';
  end if;

  -- Idempotencia: misma clave ya finalizada en enviado
  if v_clave is not null and v_m.clave_idempotencia = v_clave and v_m.estado = 'enviado' then
    return jsonb_build_object(
      'ok', true,
      'ya_procesado', true,
      'mensaje_id', v_m.id,
      'estado', v_m.estado,
      'estado_meta', v_m.estado_meta,
      'id_externo', v_m.id_externo,
      'enviado_en', v_m.enviado_en
    );
  end if;

  -- Si quedó colgado en enviando > 5 min, marcar incierto y bloquear reintento ciego
  if v_m.estado = 'enviando' then
    if v_m.reclamado_en is not null and v_m.reclamado_en < now() - interval '5 minutes' then
      update public.sinot_mensajes
         set estado         = 'incierto',
             error          = 'reclamo_expirado_sin_confirmacion',
             actualizado_en = now()
       where id = v_m.id;
      raise exception 'envio_incierto_requiere_verificacion' using errcode = 'P0001';
    end if;
    raise exception 'envio_en_curso' using errcode = 'P0001';
  end if;

  if v_m.estado = 'por_aprobar' then
    raise exception 'requiere_aprobacion' using errcode = 'P0001';
  end if;
  if v_m.estado = 'incierto' then
    raise exception 'envio_incierto_requiere_verificacion' using errcode = 'P0001';
  end if;
  if v_m.estado = 'enviado' then
    return jsonb_build_object(
      'ok', true,
      'ya_procesado', true,
      'mensaje_id', v_m.id,
      'estado', v_m.estado,
      'estado_meta', v_m.estado_meta,
      'id_externo', v_m.id_externo,
      'enviado_en', v_m.enviado_en
    );
  end if;
  if v_m.id_externo is not null then
    raise exception 'ya_tiene_id_externo' using errcode = 'P0001';
  end if;
  if v_m.estado <> 'por_enviar' then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;
  if v_m.intentos >= 2 then
    raise exception 'limite_reintentos_alcanzado' using errcode = 'P0001';
  end if;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = p_empresa_id;

  v_proveedor := coalesce(v_m.proveedor, v_cfg.proveedor_whatsapp, 'manual');
  if v_proveedor <> 'api_meta' then
    raise exception 'proveedor_incompatible:%', v_proveedor using errcode = 'P0001';
  end if;

  -- Resolver y validar teléfono (faltante vs inválido)
  v_tel_raw := nullif(btrim(coalesce(v_m.telefono, '')), '');
  if v_tel_raw is null then
    select nullif(btrim(pc.telefono_whatsapp), '')
      into v_tel_raw
      from public.asistencia_personas_contacto pc
     where pc.persona_id = v_m.persona_id
       and pc.empresa_id = p_empresa_id;
  end if;
  if v_tel_raw is null then
    raise exception 'telefono_faltante' using errcode = '22023';
  end if;

  v_tel_norm := public.sinot_normalizar_telefono(v_tel_raw);
  if v_tel_norm is null then
    raise exception 'telefono_invalido' using errcode = '22023';
  end if;

  -- Lista blanca de pruebas (máx. 5 destinos, fail-closed si falta o es inválida)
  if coalesce(v_cfg.whatsapp_modo_prueba, true) then
    if v_cfg.whatsapp_destinos_prueba is null
       or cardinality(v_cfg.whatsapp_destinos_prueba) = 0
       or cardinality(v_cfg.whatsapp_destinos_prueba) > 5 then
      raise exception 'lista_pruebas_no_configurada' using errcode = '42501';
    end if;

    select array_agg(norm)
      into v_destinos_norm
      from (
        select public.sinot_normalizar_telefono(x) as norm
          from unnest(v_cfg.whatsapp_destinos_prueba) as x
      ) s
     where norm is not null;

    if v_destinos_norm is null
       or cardinality(v_destinos_norm) <> cardinality(v_cfg.whatsapp_destinos_prueba) then
      raise exception 'lista_pruebas_no_configurada' using errcode = '42501';
    end if;

    if not (v_tel_norm = any(v_destinos_norm)) then
      raise exception 'destino_no_autorizado' using errcode = '42501';
    end if;
  end if;

  -- Plantilla Meta aprobada obligatoria (nunca texto libre en api_meta)
  select * into v_plt
    from public.sinot_plantillas
   where empresa_id = p_empresa_id
     and tipo = v_m.tipo;

  if not found or nullif(btrim(coalesce(v_plt.plantilla_meta_nombre, '')), '') is null then
    raise exception 'plantilla_meta_incompleta' using errcode = '22023';
  end if;

  if coalesce(cardinality(v_plt.plantilla_meta_variables), 0) > 0 then
    foreach v_var in array v_plt.plantilla_meta_variables loop
      v_params_array := v_params_array || jsonb_build_array(
        coalesce(v_m.parametros_meta ->> v_var, '')
      );
    end loop;
  end if;

  if v_clave is null then
    v_clave := 'auto:' || v_m.id::text || ':' || (v_m.intentos + 1)::text;
  end if;

  update public.sinot_mensajes
     set estado             = 'enviando',
         proveedor          = 'api_meta',
         telefono           = '+' || v_tel_norm,
         intentos           = intentos + 1,
         reclamado_en       = now(),
         clave_idempotencia = v_clave,
         enviado_por        = coalesce(p_usuario_id, enviado_por),
         error              = null,
         actualizado_en     = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'whatsapp_envio_reclamado',
    jsonb_build_object('estado', 'por_enviar'),
    jsonb_build_object(
      'estado', 'enviando',
      'intentos', v_m.intentos,
      'telefono_enmascarado', public.sinot_enmascarar_telefono(v_tel_norm),
      'plantilla_meta', v_plt.plantilla_meta_nombre
    ),
    p_usuario_id
  );

  return jsonb_build_object(
    'ok', true,
    'ya_procesado', false,
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'intentos', v_m.intentos,
    'clave_idempotencia', v_m.clave_idempotencia,
    'telefono_digitos', v_tel_norm,
    'telefono_enmascarado', public.sinot_enmascarar_telefono(v_tel_norm),
    'plantilla_meta_nombre', v_plt.plantilla_meta_nombre,
    'plantilla_meta_idioma', coalesce(nullif(btrim(v_plt.plantilla_meta_idioma), ''), 'es_PE'),
    'parametros_ordenados', v_params_array
  );
end;
$$;

revoke all on function public.sinot_mensaje_reclamar_envio(uuid, uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.sinot_mensaje_reclamar_envio(uuid, uuid, uuid, text) to service_role;

-- 7.2 Finalización del envío (enviando -> enviado | fallido | incierto)
create or replace function public.sinot_mensaje_finalizar_envio(
  p_empresa_id         uuid,
  p_mensaje_id         uuid,
  p_clave_idempotencia text,
  p_resultado          text,
  p_id_externo         text default null,
  p_error              text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m   public.sinot_mensajes;
  v_res text := btrim(coalesce(p_resultado, ''));
  v_ext text := nullif(btrim(coalesce(p_id_externo, '')), '');
  v_err text := nullif(btrim(coalesce(p_error, '')), '');
begin
  if p_empresa_id is null or p_mensaje_id is null or v_res not in ('enviado', 'fallido', 'incierto') then
    raise exception 'Parámetros inválidos en sinot_mensaje_finalizar_envio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
     and empresa_id = p_empresa_id
   for update;

  if not found then
    raise exception 'mensaje_no_encontrado' using errcode = 'P0002';
  end if;

  if v_m.estado <> 'enviando' then
    raise exception 'estado_incompatible:%', v_m.estado using errcode = 'P0001';
  end if;

  if p_clave_idempotencia is not null and v_m.clave_idempotencia is distinct from p_clave_idempotencia then
    raise exception 'clave_idempotencia_no_coincide' using errcode = 'P0001';
  end if;

  if v_res = 'enviado' then
    update public.sinot_mensajes
       set estado         = 'enviado',
           estado_meta    = coalesce(estado_meta, 'aceptado'),
           id_externo     = coalesce(v_ext, id_externo),
           enviado_en     = now(),
           error          = null,
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  elsif v_res = 'fallido' then
    update public.sinot_mensajes
       set estado         = 'fallido',
           error          = left(coalesce(v_err, 'error_envio'), 500),
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  else
    update public.sinot_mensajes
       set estado         = 'incierto',
           id_externo     = coalesce(v_ext, id_externo),
           error          = left(coalesce(v_err, 'resultado_incierto'), 500),
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  end if;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    case v_res
      when 'enviado'  then 'whatsapp_enviado_meta'
      when 'fallido'  then 'whatsapp_envio_fallido'
      else 'whatsapp_envio_incierto'
    end,
    jsonb_build_object('estado', 'enviando'),
    jsonb_build_object(
      'estado', v_m.estado,
      'estado_meta', v_m.estado_meta,
      'id_externo', v_m.id_externo,
      'intentos', v_m.intentos,
      'telefono_enmascarado', public.sinot_enmascarar_telefono(v_m.telefono),
      'error', left(coalesce(v_m.error, ''), 200)
    ),
    v_m.enviado_por
  );

  return jsonb_build_object(
    'ok', v_m.estado = 'enviado',
    'mensaje_id', v_m.id,
    'estado', v_m.estado,
    'estado_meta', v_m.estado_meta,
    'id_externo', v_m.id_externo,
    'enviado_en', v_m.enviado_en,
    'intentos', v_m.intentos,
    'reintentable', (v_m.estado = 'fallido' and v_m.intentos < 2 and v_m.id_externo is null),
    'requiere_verificacion', (v_m.estado = 'incierto')
  );
end;
$$;

revoke all on function public.sinot_mensaje_finalizar_envio(uuid, uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function public.sinot_mensaje_finalizar_envio(uuid, uuid, text, text, text, text) to service_role;

-- ----------------------------------------------------------------------------
-- 8. Compatibilidad en funciones existentes (sin alterar migraciones 00..08)
--    Protege estados enviando/incierto/id_externo y puebla parametros_meta.
-- ----------------------------------------------------------------------------

-- 8.1 sinot_acciones_tardanza: puebla parametros_meta al crear aviso/advertencia
create or replace function public.sinot_acciones_tardanza(p_tardanza_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t           public.sinot_tardanzas;
  v_cfg         public.sinot_configuracion;
  v_persona     public.asistencia_personas;
  v_telefono    text;
  v_plantilla   text;
  v_vars        jsonb;
  v_mem_id      uuid;
  v_numero      text;
  v_correlativo integer;
  v_acumulado   integer;
  v_mem_nuevo   boolean := false;
  v_msg_nuevo   boolean := false;
begin
  select * into v_t from public.sinot_tardanzas where id = p_tardanza_id;
  if not found then
    return jsonb_build_object('memorandum', false, 'mensaje', false);
  end if;
  if v_t.estado not in ('vigente', 'autorizada')
     or coalesce(v_t.accion, '') not in ('aviso', 'advertencia', 'memorandum') then
    return jsonb_build_object('memorandum', false, 'mensaje', false);
  end if;

  select * into v_cfg from public.sinot_configuracion where empresa_id = v_t.empresa_id;
  select * into v_persona from public.asistencia_personas where id = v_t.persona_id;
  select pc.telefono_whatsapp into v_telefono
    from public.asistencia_personas_contacto pc where pc.persona_id = v_t.persona_id;

  if v_t.accion = 'memorandum' then
    select d.memorandum_id into v_mem_id
      from public.sinot_memorandum_detalle d
      join public.sinot_memorandums m on m.id = d.memorandum_id
     where d.tardanza_id = v_t.id and m.estado <> 'anulado'
     limit 1;

    if v_mem_id is null then
      perform pg_advisory_xact_lock(hashtext('sinot_mem_' || v_t.empresa_id::text || '_' || to_char(v_t.fecha, 'YYYY')));

      select coalesce(max((regexp_match(numero, '(\d+)$'))[1]::integer), 0) + 1
        into v_correlativo
        from public.sinot_memorandums
       where empresa_id = v_t.empresa_id
         and left(periodo, 4) = to_char(v_t.fecha, 'YYYY');

      v_numero := replace(replace(coalesce(v_cfg.formato_numeracion, 'MEM-{AAAA}-{NNNN}'),
                                  '{AAAA}', to_char(v_t.fecha, 'YYYY')),
                          '{NNNN}', lpad(v_correlativo::text, 4, '0'));

      select count(*) + 1 into v_acumulado
        from public.sinot_memorandums
       where empresa_id = v_t.empresa_id
         and persona_id = v_t.persona_id
         and estado not in ('anulado', 'sin_efecto');

      insert into public.sinot_memorandums (empresa_id, numero, persona_id, periodo, numero_acumulado, estado)
      values (v_t.empresa_id, v_numero, v_t.persona_id, v_t.periodo, v_acumulado, 'por_validar')
      returning id into v_mem_id;

      insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
      values (v_t.empresa_id, v_mem_id, v_t.id);

      insert into public.sinot_eventos (empresa_id, tabla, registro_id, accion, antes, despues, usuario_id)
      values (v_t.empresa_id, 'sinot_memorandums', v_mem_id, 'memorandum_creado', null,
              jsonb_build_object('numero', v_numero, 'estado', 'por_validar', 'tardanza_id', v_t.id), auth.uid());
      v_mem_nuevo := true;
    end if;

  elsif v_t.accion in ('aviso', 'advertencia') then
    if not exists (select 1 from public.sinot_mensajes
                    where tardanza_id = v_t.id and tipo in ('aviso', 'advertencia') and estado <> 'anulado') then
      select texto_plantilla into v_plantilla
        from public.sinot_plantillas where empresa_id = v_t.empresa_id and tipo = v_t.accion;

      if v_plantilla is not null then
        v_vars := jsonb_build_object(
          'nombre',  coalesce(v_persona.nombre_corto, v_persona.nombre_mostrar),
          'fecha',   to_char(v_t.fecha, 'DD/MM/YYYY'),
          'hora',    to_char(v_t.hora_ingreso, 'HH24:MI'),
          'minutos', v_t.minutos::text,
          'tramo',   public.sinot_tramo_texto(v_t.tramo),
          'vez',     v_t.vez::text,
          'periodo', case v_cfg.periodo_conteo when 'semana' then 'de la semana' else 'del mes' end
        );

        insert into public.sinot_mensajes (
          empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor, parametros_meta
        ) values (
          v_t.empresa_id, v_t.persona_id, v_t.id, v_t.accion,
          public.sinot_texto(v_plantilla, v_vars),
          v_telefono,
          case v_cfg.modo_envio when 'automatico' then 'por_enviar' else 'por_aprobar' end,
          v_cfg.proveedor_whatsapp,
          v_vars
        );
        v_msg_nuevo := true;
      end if;
    end if;
  end if;

  return jsonb_build_object('memorandum', v_mem_nuevo, 'mensaje', v_msg_nuevo);
end;
$$;
revoke all on function public.sinot_acciones_tardanza(uuid) from public, anon, authenticated;

-- 8.2 sinot_anular_tardanza: no toca enviando/incierto/id_externo y puebla parametros_meta en correccion
create or replace function public.sinot_anular_tardanza(p_tardanza_id uuid, p_motivo text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t         public.sinot_tardanzas;
  v_cfg       public.sinot_configuracion;
  v_persona   public.asistencia_personas;
  v_telefono  text;
  v_plantilla text;
  v_vars      jsonb;
  v_mem       record;
  v_enviado   boolean;
begin
  select * into v_t from public.sinot_tardanzas where id = p_tardanza_id for update;
  if not found or v_t.estado not in ('vigente', 'por_decidir', 'autorizada') then
    return false;
  end if;

  update public.sinot_tardanzas
     set estado = 'anulada', vez = null, accion = 'ninguna',
         motivo = 'Justificada: ' || p_motivo, actualizado_en = now()
   where id = v_t.id;

  select exists (select 1 from public.sinot_mensajes
                  where tardanza_id = v_t.id and tipo in ('aviso', 'advertencia', 'memorandum') and estado = 'enviado')
    into v_enviado;

  update public.sinot_mensajes
     set estado = 'anulado', actualizado_en = now()
   where tardanza_id = v_t.id
     and estado in ('por_aprobar', 'por_enviar', 'fallido')
     and id_externo is null;

  for v_mem in
    select m.id, m.estado
      from public.sinot_memorandum_detalle d
      join public.sinot_memorandums m on m.id = d.memorandum_id
     where d.tardanza_id = v_t.id and m.estado = 'por_validar'
  loop
    update public.sinot_memorandums set estado = 'anulado', actualizado_en = now() where id = v_mem.id;
    update public.sinot_mensajes set estado = 'anulado', actualizado_en = now()
     where memorandum_id = v_mem.id
       and estado in ('por_aprobar', 'por_enviar', 'fallido')
       and id_externo is null;
    insert into public.sinot_eventos (empresa_id, tabla, registro_id, accion, antes, despues, usuario_id)
    values (v_t.empresa_id, 'sinot_memorandums', v_mem.id, 'memorandum_anulado',
            jsonb_build_object('estado', v_mem.estado),
            jsonb_build_object('estado', 'anulado', 'motivo', 'Tardanza justificada: ' || p_motivo), auth.uid());
  end loop;

  perform public.sinot_recalcular_conteo(v_t.empresa_id, v_t.persona_id, v_t.periodo);

  if v_enviado then
    select * into v_cfg from public.sinot_configuracion where empresa_id = v_t.empresa_id;
    select * into v_persona from public.asistencia_personas where id = v_t.persona_id;
    select pc.telefono_whatsapp into v_telefono
      from public.asistencia_personas_contacto pc where pc.persona_id = v_t.persona_id;
    select texto_plantilla into v_plantilla
      from public.sinot_plantillas where empresa_id = v_t.empresa_id and tipo = 'correccion';

    if v_plantilla is not null then
      v_vars := jsonb_build_object(
        'nombre',  coalesce(v_persona.nombre_corto, v_persona.nombre_mostrar),
        'fecha',   to_char(v_t.fecha, 'DD/MM/YYYY'),
        'motivo',  lower(p_motivo),
        'conteo',  public.sinot_conteo(v_t.empresa_id, v_t.persona_id, v_t.periodo)::text,
        'periodo', case v_cfg.periodo_conteo when 'semana' then 'de la semana' else 'del mes' end
      );

      insert into public.sinot_mensajes (
        empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor, parametros_meta
      ) values (
        v_t.empresa_id, v_t.persona_id, v_t.id, 'correccion',
        public.sinot_texto(v_plantilla, v_vars),
        v_telefono,
        case v_cfg.modo_envio when 'automatico' then 'por_enviar' else 'por_aprobar' end,
        v_cfg.proveedor_whatsapp,
        v_vars
      );
    end if;
  end if;

  insert into public.sinot_eventos (empresa_id, tabla, registro_id, accion, antes, despues, usuario_id)
  values (v_t.empresa_id, 'sinot_tardanzas', v_t.id, 'tardanza_anulada',
          jsonb_build_object('estado', v_t.estado, 'vez', v_t.vez),
          jsonb_build_object('estado', 'anulada', 'motivo', p_motivo, 'correccion', v_enviado), auth.uid());

  return true;
end;
$$;
revoke all on function public.sinot_anular_tardanza(uuid, text) from public, anon, authenticated;

-- 8.3 sinot_memorandum_por_imprimir: protege enviando/incierto/id_externo y puebla parametros_meta
create or replace function public.sinot_memorandum_por_imprimir(
  p_memorandum_id uuid,
  p_pdf_ruta      text,
  p_pdf_sha256    text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m        public.sinot_memorandums;
  v_cfg      public.sinot_configuracion;
  v_persona  public.asistencia_personas;
  v_t        public.sinot_tardanzas;
  v_msg      public.sinot_mensajes;
  v_uid      uuid := auth.uid();
  v_telefono text;
  v_texto    text;
  v_vars     jsonb;
  v_estado   text;
  v_periodo  text;
  v_vez      integer;
  v_sha      text := lower(btrim(coalesce(p_pdf_sha256, '')));
  v_ruta     text := btrim(coalesce(p_pdf_ruta, ''));
begin
  if v_uid is null then
    raise exception 'Esta función se llama con la sesión del Gerente Técnico'
      using errcode = '42501';
  end if;
  if p_memorandum_id is null or v_ruta = '' then
    raise exception 'p_memorandum_id y p_pdf_ruta son obligatorios'
      using errcode = '22023';
  end if;
  if v_sha !~ '^[0-9a-f]{64}$' then
    raise exception 'El SHA-256 del PDF no es válido' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_memorandums
   where id = p_memorandum_id
   for update;

  if not found then
    raise exception 'Memorándum no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin()
          or (v_m.empresa_id = public.empresa_actual()
              and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Gerente Técnico valida el memorándum'
      using errcode = '42501';
  end if;
  if v_m.estado <> 'por_validar' then
    raise exception 'El memorándum no está por validar (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;
  if v_ruta not like v_m.empresa_id::text || '/%' then
    raise exception 'La ruta del PDF no corresponde a la empresa del memorándum'
      using errcode = '22023';
  end if;
  if not exists (
    select 1 from storage.objects o
     where o.bucket_id = 'sinot-documentos' and o.name = v_ruta
  ) then
    raise exception 'El PDF no está en el bucket sinot-documentos'
      using errcode = '22023';
  end if;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = v_m.empresa_id;

  select * into v_persona
    from public.asistencia_personas
   where id = v_m.persona_id;

  select c.telefono_whatsapp
    into v_telefono
    from public.asistencia_personas_contacto c
   where c.persona_id = v_m.persona_id;

  select t.*
    into v_t
    from public.sinot_tardanzas t
    join public.sinot_memorandum_detalle d on d.tardanza_id = t.id
   where d.memorandum_id = v_m.id
   order by t.fecha desc
   limit 1;

  v_vez := coalesce(v_t.vez, v_m.numero_acumulado, 1);
  v_periodo := case coalesce(v_cfg.periodo_conteo, 'mes')
                 when 'semana' then 'de la semana'
                 else 'del mes'
               end;

  v_vars := jsonb_build_object(
    'nombre',  coalesce(v_persona.nombre_corto, ''),
    'fecha',   coalesce(to_char(v_t.fecha, 'DD/MM/YYYY'), ''),
    'hora',    coalesce(to_char(v_t.hora_ingreso, 'HH24:MI'), ''),
    'minutos', coalesce(v_t.minutos::text, ''),
    'tramo',   coalesce(v_t.tramo, ''),
    'vez',     v_vez::text,
    'periodo', v_periodo,
    'numero',  v_m.numero
  );

  select p.texto_plantilla
    into v_texto
    from public.sinot_plantillas p
   where p.empresa_id = v_m.empresa_id
     and p.tipo = 'memorandum';

  if v_texto is not null then
    v_texto := public.sinot_texto(v_texto, v_vars);
  end if;

  insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
  select v_m.empresa_id, v_m.id, t.id
    from public.sinot_tardanzas t
   where t.empresa_id = v_m.empresa_id
     and t.persona_id = v_m.persona_id
     and t.periodo = v_m.periodo
     and t.fecha <= coalesce(v_t.fecha, (v_m.creado_en at time zone 'America/Lima')::date)
     and (
       (t.estado = 'vigente' and t.tramo in ('leve', 'grave', 'muy_grave'))
       or (t.estado = 'autorizada' and coalesce(t.accion, '') not in ('ninguna', ''))
     )
     and not exists (
       select 1
         from public.sinot_memorandum_detalle d
        where d.memorandum_id = v_m.id
          and d.tardanza_id = t.id
     );

  insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, mensaje_id)
  select v_m.empresa_id, v_m.id, ms.id
    from public.sinot_mensajes ms
   where ms.empresa_id = v_m.empresa_id
     and ms.persona_id = v_m.persona_id
     and ms.tipo in ('aviso', 'advertencia')
     and ms.estado = 'enviado'
     and exists (
       select 1
         from public.sinot_tardanzas t
        where t.id = ms.tardanza_id
          and t.periodo = v_m.periodo
          and t.fecha <= coalesce(v_t.fecha, (v_m.creado_en at time zone 'America/Lima')::date)
     )
     and not exists (
       select 1
         from public.sinot_memorandum_detalle d
        where d.memorandum_id = v_m.id
          and d.mensaje_id = ms.id
     );

  v_estado := case coalesce(v_cfg.modo_envio, 'revision')
                when 'automatico' then 'por_enviar'
                else 'por_aprobar'
              end;

  select * into v_msg
    from public.sinot_mensajes
   where memorandum_id = v_m.id
     and tipo = 'memorandum'
     and estado <> 'anulado'
   order by creado_en desc
   limit 1
   for update;

  if v_msg.id is null then
    if v_texto is not null then
      insert into public.sinot_mensajes (
        empresa_id, persona_id, tardanza_id, memorandum_id,
        tipo, texto, telefono, estado, proveedor, parametros_meta
      ) values (
        v_m.empresa_id, v_m.persona_id, v_t.id, v_m.id,
        'memorandum', v_texto, v_telefono, v_estado,
        v_cfg.proveedor_whatsapp, v_vars
      );
    end if;
  elsif v_msg.estado in ('por_aprobar', 'por_enviar', 'fallido') and v_msg.id_externo is null then
    update public.sinot_mensajes
       set texto           = coalesce(v_texto, texto),
           telefono        = coalesce(v_telefono, telefono),
           estado          = v_estado,
           proveedor       = coalesce(v_cfg.proveedor_whatsapp, proveedor),
           parametros_meta = v_vars,
           actualizado_en  = now()
     where id = v_msg.id;
  end if;

  update public.sinot_memorandums
     set estado         = 'por_imprimir',
         validado_por   = v_uid,
         validado_en    = now(),
         pdf_ruta       = v_ruta,
         pdf_sha256     = v_sha,
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_memorandums',
    v_m.id,
    'memorandum_por_imprimir',
    jsonb_build_object('estado', 'por_validar'),
    jsonb_build_object('estado', 'por_imprimir', 'pdf_ruta', v_ruta, 'pdf_sha256', v_sha),
    v_uid
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'pdf_ruta', v_m.pdf_ruta,
    'pdf_sha256', v_m.pdf_sha256,
    'validado_por', v_m.validado_por,
    'validado_en', v_m.validado_en
  );
end;
$$;

revoke all on function public.sinot_memorandum_por_imprimir(uuid, text, text) from public, anon;
grant execute on function public.sinot_memorandum_por_imprimir(uuid, text, text) to authenticated;

-- 8.4 sinot_memorandum_anular: no anula mensajes enviados, enviando, inciertos ni con id_externo
create or replace function public.sinot_memorandum_anular(
  p_memorandum_id uuid,
  p_motivo        text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m            public.sinot_memorandums;
  v_motivo       text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_estado_antes text;
  v_det          record;
begin
  if p_memorandum_id is null then
    raise exception 'p_memorandum_id es obligatorio' using errcode = '22023';
  end if;
  if v_motivo is null then
    raise exception 'Indica el motivo de la anulación' using errcode = '22023';
  end if;
  if char_length(v_motivo) > 300 then
    raise exception 'El motivo no puede pasar de 300 caracteres' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_memorandums
   where id = p_memorandum_id
   for update;

  if not found then
    raise exception 'Memorándum no encontrado' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin()
          or (v_m.empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Gerente Técnico anula un memorándum' using errcode = '42501';
  end if;
  if v_m.estado not in ('por_validar', 'por_imprimir') then
    raise exception 'Solo se anula antes de imprimir (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;

  v_estado_antes := v_m.estado;

  for v_det in
    select d.tardanza_id
      from public.sinot_memorandum_detalle d
      join public.sinot_tardanzas t on t.id = d.tardanza_id
     where d.memorandum_id = v_m.id
       and d.tardanza_id is not null
     order by t.fecha desc, t.creado_en desc
     limit 1
  loop
    update public.sinot_tardanzas
       set estado         = 'anulada',
           vez            = null,
           accion         = 'ninguna',
           motivo         = coalesce(motivo, v_motivo),
           actualizado_en = now()
     where id = v_det.tardanza_id
       and estado in ('vigente', 'por_decidir', 'autorizada');
  end loop;

  update public.sinot_mensajes
     set estado         = 'anulado',
         actualizado_en = now()
   where memorandum_id = v_m.id
     and tipo = 'memorandum'
     and estado in ('por_aprobar', 'por_enviar', 'fallido')
     and id_externo is null;

  update public.sinot_memorandums
     set estado         = 'anulado',
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  perform public.sinot_recalcular_conteo(v_m.empresa_id, v_m.persona_id, v_m.periodo);

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_memorandums',
    v_m.id,
    'memorandum_anulado',
    jsonb_build_object('estado', v_estado_antes),
    jsonb_build_object('estado', 'anulado', 'motivo', v_motivo),
    auth.uid()
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'motivo', v_motivo
  );
end;
$$;

revoke all on function public.sinot_memorandum_anular(uuid, text) from public, anon;
grant execute on function public.sinot_memorandum_anular(uuid, text) to authenticated;
