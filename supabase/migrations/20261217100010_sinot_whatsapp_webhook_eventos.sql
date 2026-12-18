-- ============================================================================
-- SINOT-WA-T04: tabla sinot_whatsapp_webhook_eventos y reconciliación
-- idempotente de eventos de webhook de WhatsApp Cloud API.
--
-- Reglas:
--   - Solo agrega objetos sinot_*; no modifica migraciones 00..09 ni tablas core.
--   - RLS habilitado y cerrado (sin políticas para anon ni authenticated; solo
--     service_role puede acceder a la tabla y a las RPCs de procesamiento).
--   - Nunca almacena teléfonos completos, Authorization ni cabeceras sensibles.
--   - Idempotencia estricta por clave_evento (hash determinístico del evento).
--   - Nunca retrocede estado_meta (ej. leido -> entregado o entregado -> fallido).
--   - Eventos que lleguen antes de guardar id_externo en sinot_mensajes quedan
--     en estado_proceso = 'pendiente' y se reconcilian automáticamente cuando
--     id_externo se persiste en sinot_mensajes (o vía RPC de reconciliación).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Tabla sinot_whatsapp_webhook_eventos (RLS cerrado, solo service_role)
-- ----------------------------------------------------------------------------
create table if not exists public.sinot_whatsapp_webhook_eventos (
  id             uuid primary key default gen_random_uuid(),
  clave_evento   text not null,
  id_externo     text not null,
  estado_meta    text not null
    check (estado_meta in ('aceptado', 'enviado', 'entregado', 'leido', 'fallido')),
  evento_en      timestamptz not null,
  error_meta     text,
  estado_proceso text not null default 'pendiente'
    check (estado_proceso in ('pendiente', 'aplicado', 'ignorado')),
  mensaje_id     uuid references public.sinot_mensajes (id),
  empresa_id     uuid references public.empresas (id),
  aplicado_en    timestamptz,
  recibido_en    timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);

create unique index if not exists uq_sinot_wa_webhook_eventos_clave
  on public.sinot_whatsapp_webhook_eventos (clave_evento);

create index if not exists idx_sinot_wa_webhook_eventos_pendientes
  on public.sinot_whatsapp_webhook_eventos (id_externo, evento_en, recibido_en)
  where estado_proceso = 'pendiente';

create index if not exists idx_sinot_wa_webhook_eventos_id_externo
  on public.sinot_whatsapp_webhook_eventos (id_externo);

alter table public.sinot_whatsapp_webhook_eventos enable row level security;

revoke all on table public.sinot_whatsapp_webhook_eventos from public, anon, authenticated;
grant all on table public.sinot_whatsapp_webhook_eventos to service_role;

-- ----------------------------------------------------------------------------
-- 2. Helper de orden de estados Meta (nunca retrocede estados)
-- ----------------------------------------------------------------------------
create or replace function public.sinot_whatsapp_puede_transicionar_estado_meta(
  p_actual text,
  p_nuevo  text
)
returns boolean
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_prio_actual integer;
  v_prio_nuevo  integer;
begin
  if p_nuevo is null or p_nuevo not in ('aceptado', 'enviado', 'entregado', 'leido', 'fallido') then
    return false;
  end if;

  if p_actual is null or p_actual not in ('aceptado', 'enviado', 'entregado', 'leido', 'fallido') then
    return true;
  end if;

  -- Nunca retroceder un estado positivo terminal (entregado/leido) a fallido
  if p_nuevo = 'fallido' then
    return p_actual not in ('entregado', 'leido', 'fallido');
  end if;

  -- Si estaba fallido y luego Meta confirma avance positivo, permitirlo
  if p_actual = 'fallido' then
    return p_nuevo in ('enviado', 'entregado', 'leido');
  end if;

  v_prio_actual := case p_actual
    when 'aceptado'  then 1
    when 'enviado'   then 2
    when 'entregado' then 3
    when 'leido'     then 4
    else 0
  end;

  v_prio_nuevo := case p_nuevo
    when 'aceptado'  then 1
    when 'enviado'   then 2
    when 'entregado' then 3
    when 'leido'     then 4
    else 0
  end;

  return v_prio_nuevo > v_prio_actual;
end;
$$;

revoke all on function public.sinot_whatsapp_puede_transicionar_estado_meta(text, text) from public, anon, authenticated;
grant execute on function public.sinot_whatsapp_puede_transicionar_estado_meta(text, text) to service_role;

-- ----------------------------------------------------------------------------
-- 3. RPC de registro idempotente y aplicación inmediata / cola de huérfanos
--    Exclusiva de service_role (invocada por sinot-whatsapp-webhook tras HMAC)
-- ----------------------------------------------------------------------------
create or replace function public.sinot_whatsapp_webhook_registrar(
  p_clave_evento text,
  p_id_externo   text,
  p_estado_meta  text,
  p_evento_en    timestamptz,
  p_error_meta   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_clave   text := nullif(btrim(coalesce(p_clave_evento, '')), '');
  v_ext     text := nullif(btrim(coalesce(p_id_externo, '')), '');
  v_estado  text := lower(btrim(coalesce(p_estado_meta, '')));
  v_err     text := nullif(left(btrim(coalesce(p_error_meta, '')), 500), '');
  v_ts      timestamptz := coalesce(p_evento_en, now());
  v_ev      public.sinot_whatsapp_webhook_eventos;
  v_msg     public.sinot_mensajes;
  v_antes   text;
begin
  if v_clave is null or v_ext is null or v_estado not in ('aceptado', 'enviado', 'entregado', 'leido', 'fallido') then
    raise exception 'Parámetros inválidos en sinot_whatsapp_webhook_registrar' using errcode = '22023';
  end if;

  -- Idempotencia estricta por clave_evento: si ya existe, no duplica ni altera nada
  insert into public.sinot_whatsapp_webhook_eventos (
    clave_evento, id_externo, estado_meta, evento_en, error_meta, estado_proceso
  ) values (
    v_clave, v_ext, v_estado, v_ts, v_err, 'pendiente'
  )
  on conflict (clave_evento) do nothing
  returning * into v_ev;

  if not found then
    return jsonb_build_object(
      'ok', true,
      'duplicado', true,
      'estado_proceso', 'duplicado',
      'id_externo', v_ext
    );
  end if;

  -- Buscar mensaje correspondiente (si aún no tiene id_externo, queda pendiente para reconciliación)
  select * into v_msg
    from public.sinot_mensajes
   where id_externo = v_ext
   limit 1
   for update;

  if not found then
    return jsonb_build_object(
      'ok', true,
      'duplicado', false,
      'evento_id', v_ev.id,
      'estado_proceso', 'pendiente',
      'id_externo', v_ext
    );
  end if;

  v_antes := v_msg.estado_meta;

  if not public.sinot_whatsapp_puede_transicionar_estado_meta(v_antes, v_estado) then
    update public.sinot_whatsapp_webhook_eventos
       set estado_proceso = 'ignorado',
           mensaje_id     = v_msg.id,
           empresa_id     = v_msg.empresa_id,
           aplicado_en    = now(),
           actualizado_en = now()
     where id = v_ev.id;

    return jsonb_build_object(
      'ok', true,
      'duplicado', false,
      'evento_id', v_ev.id,
      'mensaje_id', v_msg.id,
      'estado_proceso', 'ignorado',
      'estado_meta_actual', v_antes
    );
  end if;

  update public.sinot_mensajes
     set estado_meta    = v_estado,
         entregado_en   = case
                            when v_estado in ('entregado', 'leido') then coalesce(entregado_en, v_ts)
                            else entregado_en
                          end,
         leido_en       = case
                            when v_estado = 'leido' then coalesce(leido_en, v_ts)
                            else leido_en
                          end,
         error_meta     = case
                            when v_estado = 'fallido' then coalesce(v_err, 'meta_failed')
                            when v_estado in ('entregado', 'leido') then null
                            else error_meta
                          end,
         actualizado_en = now()
   where id = v_msg.id
   returning * into v_msg;

  update public.sinot_whatsapp_webhook_eventos
     set estado_proceso = 'aplicado',
         mensaje_id     = v_msg.id,
         empresa_id     = v_msg.empresa_id,
         aplicado_en    = now(),
         actualizado_en = now()
   where id = v_ev.id;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_msg.empresa_id,
    'sinot_mensajes',
    v_msg.id,
    'whatsapp_webhook_estado',
    jsonb_build_object('estado_meta', v_antes),
    jsonb_build_object(
      'estado_meta', v_msg.estado_meta,
      'id_externo', v_ext,
      'error_meta', v_msg.error_meta
    ),
    null
  );

  return jsonb_build_object(
    'ok', true,
    'duplicado', false,
    'evento_id', v_ev.id,
    'mensaje_id', v_msg.id,
    'estado_proceso', 'aplicado',
    'estado_meta', v_msg.estado_meta
  );
end;
$$;

revoke all on function public.sinot_whatsapp_webhook_registrar(text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.sinot_whatsapp_webhook_registrar(text, text, text, timestamptz, text) to service_role;

-- ----------------------------------------------------------------------------
-- 4. RPC de reconciliación de eventos huérfanos pendientes
--    Exclusiva de service_role (y llamada por trigger cuando aparece id_externo)
-- ----------------------------------------------------------------------------
create or replace function public.sinot_whatsapp_reconciliar_pendientes(
  p_id_externo text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_filtro     text := nullif(btrim(coalesce(p_id_externo, '')), '');
  v_ev         public.sinot_whatsapp_webhook_eventos;
  v_msg        public.sinot_mensajes;
  v_antes      text;
  v_aplicados  integer := 0;
  v_ignorados  integer := 0;
begin
  for v_ev in
    select *
      from public.sinot_whatsapp_webhook_eventos
     where estado_proceso = 'pendiente'
       and (v_filtro is null or id_externo = v_filtro)
     order by evento_en asc, recibido_en asc
     for update skip locked
  loop
    select * into v_msg
      from public.sinot_mensajes
     where id_externo = v_ev.id_externo
     limit 1
     for update;

    if not found then
      continue;
    end if;

    v_antes := v_msg.estado_meta;

    if not public.sinot_whatsapp_puede_transicionar_estado_meta(v_antes, v_ev.estado_meta) then
      update public.sinot_whatsapp_webhook_eventos
         set estado_proceso = 'ignorado',
             mensaje_id     = v_msg.id,
             empresa_id     = v_msg.empresa_id,
             aplicado_en    = now(),
             actualizado_en = now()
       where id = v_ev.id;

      v_ignorados := v_ignorados + 1;
      continue;
    end if;

    update public.sinot_mensajes
       set estado_meta    = v_ev.estado_meta,
           entregado_en   = case
                              when v_ev.estado_meta in ('entregado', 'leido') then coalesce(entregado_en, v_ev.evento_en)
                              else entregado_en
                            end,
           leido_en       = case
                              when v_ev.estado_meta = 'leido' then coalesce(leido_en, v_ev.evento_en)
                              else leido_en
                            end,
           error_meta     = case
                              when v_ev.estado_meta = 'fallido' then coalesce(v_ev.error_meta, 'meta_failed')
                              when v_ev.estado_meta in ('entregado', 'leido') then null
                              else error_meta
                            end,
           actualizado_en = now()
     where id = v_msg.id
     returning * into v_msg;

    update public.sinot_whatsapp_webhook_eventos
       set estado_proceso = 'aplicado',
           mensaje_id     = v_msg.id,
           empresa_id     = v_msg.empresa_id,
           aplicado_en    = now(),
           actualizado_en = now()
     where id = v_ev.id;

    insert into public.sinot_eventos (
      empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
    ) values (
      v_msg.empresa_id,
      'sinot_mensajes',
      v_msg.id,
      'whatsapp_webhook_reconciliado',
      jsonb_build_object('estado_meta', v_antes),
      jsonb_build_object(
        'estado_meta', v_msg.estado_meta,
        'id_externo', v_ev.id_externo,
        'error_meta', v_msg.error_meta
      ),
      null
    );

    v_aplicados := v_aplicados + 1;
  end loop;

  return jsonb_build_object(
    'ok', true,
    'aplicados', v_aplicados,
    'ignorados', v_ignorados
  );
end;
$$;

revoke all on function public.sinot_whatsapp_reconciliar_pendientes(text) from public, anon, authenticated;
grant execute on function public.sinot_whatsapp_reconciliar_pendientes(text) to service_role;

-- ----------------------------------------------------------------------------
-- 5. Trigger de reconciliación automática al persistirse id_externo
-- ----------------------------------------------------------------------------
create or replace function public.sinot_mensajes_reconciliar_webhook_tg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.id_externo is not null
     and (tg_op = 'INSERT' or old.id_externo is distinct from new.id_externo) then
    perform public.sinot_whatsapp_reconciliar_pendientes(new.id_externo);
  end if;
  return new;
end;
$$;

revoke all on function public.sinot_mensajes_reconciliar_webhook_tg() from public, anon, authenticated;

drop trigger if exists trg_sinot_mensajes_reconciliar_webhook on public.sinot_mensajes;
create trigger trg_sinot_mensajes_reconciliar_webhook
  after insert or update of id_externo on public.sinot_mensajes
  for each row
  execute function public.sinot_mensajes_reconciliar_webhook_tg();
