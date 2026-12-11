-- =========================================================
-- SINOT-S1-T09: mensajes de WhatsApp.
--
-- Esta migración SOLO agrega funciones con prefijo sinot_. No crea
-- triggers ni modifica tablas del núcleo asistencia_* ni de RP-TECH.
-- Los estados y columnas de sinot_mensajes ya existen desde T06.
--
-- Qué resuelve:
--   1. sinot_mensajes_bandeja: cola de trabajo (por aprobar, por
--      enviar y fallidos) con el aviso "Sin teléfono".
--   2. sinot_mensaje_aprobar: pasa un mensaje de por_aprobar a
--      por_enviar. Es el paso obligatorio del modo revisión.
--   3. sinot_mensaje_anular: anula mientras no se haya enviado.
--   4. sinot_mensaje_marcar: confirma el envío (manual o API) y
--      registra el fallo. Un mensaje enviado no se vuelve a marcar.
--   5. sinot_mensaje_texto: texto resuelto para el enlace manual.
--   6. sinot_cola_preparada: mensajes por_enviar para el modo
--      automático.
--
-- El envío externo vive en la Edge Function sinot-whatsapp. Estas
-- funciones solo administran estado y trazabilidad; no llaman a Meta.
--
-- Todas son SECURITY DEFINER con search_path = '' y comprueban la
-- empresa (sinot_empresa_actual) y el rol del usuario.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Bandeja de mensajes
--    Orden: primero por aprobar, después por enviar y al final los
--    fallidos; dentro de cada grupo, por la fecha de la tardanza (o
--    la de creación) y por antigüedad.
-- ---------------------------------------------------------
create or replace function public.sinot_mensajes_bandeja(
  p_empresa_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actual  uuid := public.sinot_empresa_actual();
  v_empresa uuid := coalesce(p_empresa_id, public.sinot_empresa_actual());
begin
  if not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes acceso a la bandeja de mensajes'
      using errcode = '42501';
  end if;
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  -- La gerencia y la coordinación solo ven su empresa. El superadmin
  -- puede pedir una empresa concreta porque no tiene empresa actual.
  if v_actual is not null and v_empresa <> v_actual then
    raise exception 'La bandeja solo muestra mensajes de la empresa actual'
      using errcode = '42501';
  end if;

  return coalesce(
    (
      select jsonb_agg(
               jsonb_build_object(
                 'id',                m.id,
                 'persona_id',        m.persona_id,
                 'nombre',            coalesce(ap.nombre_corto, ap.nombre_mostrar),
                 'tipo',              m.tipo,
                 'texto',             m.texto,
                 'telefono',          m.telefono,
                 'estado',            m.estado,
                 'proveedor',         m.proveedor,
                 'tardanza_fecha',    t.fecha,
                 'memorandum_numero', mem.numero,
                 'sin_telefono',      m.telefono is null,
                 'plantilla_meta',    pl.plantilla_meta_nombre
               ) order by
                 case m.estado
                   when 'por_aprobar' then 1
                   when 'por_enviar'  then 2
                   else 3
                 end,
                 coalesce(t.fecha, (m.creado_en at time zone 'America/Lima')::date),
                 m.creado_en,
                 m.id
             )
        from public.sinot_mensajes m
        left join public.asistencia_personas ap
          on ap.id = m.persona_id
        left join public.sinot_tardanzas t
          on t.id = m.tardanza_id
        left join public.sinot_memorandums mem
          on mem.id = m.memorandum_id
        left join public.sinot_plantillas pl
          on pl.empresa_id = m.empresa_id
         and pl.tipo = m.tipo
       where m.empresa_id = v_empresa
         and m.estado in ('por_aprobar', 'por_enviar', 'fallido')
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.sinot_mensajes_bandeja(uuid) from public, anon;
grant execute on function public.sinot_mensajes_bandeja(uuid) to authenticated;

-- ---------------------------------------------------------
-- 2. Aprobar un mensaje (modo revisión)
--    Solo se aprueba lo que está por_aprobar. Aprobar dos veces es
--    un error de estado: la función no es idempotente a propósito,
--    para que la app no repita la acción sin darse cuenta.
-- ---------------------------------------------------------
create or replace function public.sinot_mensaje_aprobar(p_mensaje_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.sinot_empresa_actual();
  v_m       public.sinot_mensajes;
begin
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if not public.sinot_puede_operar() then
    raise exception 'Solo gerencia o coordinación aprueba mensajes'
      using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
     and empresa_id = v_empresa
   for update;

  if not found then
    raise exception 'Mensaje no encontrado en la empresa actual'
      using errcode = 'P0002';
  end if;
  if v_m.estado <> 'por_aprobar' then
    raise exception 'Solo se aprueba un mensaje por aprobar (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;

  update public.sinot_mensajes
     set estado         = 'por_enviar',
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'mensaje_aprobado',
    jsonb_build_object('estado', 'por_aprobar'),
    jsonb_build_object('estado', v_m.estado),
    auth.uid()
  );

  return jsonb_build_object(
    'ok',     true,
    'id',     v_m.id,
    'estado', v_m.estado
  );
end;
$$;

revoke all on function public.sinot_mensaje_aprobar(uuid) from public, anon;
grant execute on function public.sinot_mensaje_aprobar(uuid) to authenticated;

-- ---------------------------------------------------------
-- 3. Anular un mensaje
--    Solo mientras no salió: por_aprobar o por_enviar. Un mensaje
--    enviado no se anula; el motivo queda guardado en error.
-- ---------------------------------------------------------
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
  v_empresa    uuid := public.sinot_empresa_actual();
  v_m          public.sinot_mensajes;
  v_motivo     text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_estado_ant text;
begin
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if not public.sinot_puede_operar() then
    raise exception 'Solo gerencia o coordinación anula mensajes'
      using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
     and empresa_id = v_empresa
   for update;

  if not found then
    raise exception 'Mensaje no encontrado en la empresa actual'
      using errcode = 'P0002';
  end if;
  if v_m.estado = 'enviado' then
    raise exception 'Un mensaje enviado no se puede anular'
      using errcode = 'P0001';
  end if;
  if v_m.estado not in ('por_aprobar', 'por_enviar') then
    raise exception 'Solo se anula un mensaje sin enviar (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;

  v_estado_ant := v_m.estado;

  update public.sinot_mensajes
     set estado         = 'anulado',
         error          = v_motivo,
         actualizado_en = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_mensajes',
    v_m.id,
    'mensaje_anulado',
    jsonb_build_object('estado', v_estado_ant),
    jsonb_build_object('estado', v_m.estado, 'motivo', v_motivo),
    auth.uid()
  );

  return jsonb_build_object(
    'ok',     true,
    'id',     v_m.id,
    'estado', v_m.estado,
    'motivo', v_motivo
  );
end;
$$;

revoke all on function public.sinot_mensaje_anular(uuid, text) from public, anon;
grant execute on function public.sinot_mensaje_anular(uuid, text) to authenticated;

-- ---------------------------------------------------------
-- 4. Marcar el resultado del envío
--    p_resultado: enviado | fallido.
--    Regla dura: un mensaje enviado no se vuelve a marcar. Devuelve
--    ok:false, motivo:'ya_enviado' sin tocar enviado_en ni enviado_por.
--    Un mensaje anulado tampoco se marca.
-- ---------------------------------------------------------
create or replace function public.sinot_mensaje_marcar(
  p_mensaje_id uuid,
  p_resultado  text,
  p_id_externo text default null,
  p_detalle    text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.sinot_empresa_actual();
  v_m        public.sinot_mensajes;
  v_res      text := btrim(coalesce(p_resultado, ''));
  v_externo  text := nullif(btrim(coalesce(p_id_externo, '')), '');
  v_detalle  text := nullif(btrim(coalesce(p_detalle, '')), '');
  v_estado_ant text;
begin
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if not public.sinot_puede_operar() then
    raise exception 'Solo gerencia o coordinación marca el envío'
      using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;
  if v_res not in ('enviado', 'fallido') then
    raise exception 'El resultado debe ser enviado o fallido'
      using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_mensajes
   where id = p_mensaje_id
     and empresa_id = v_empresa
   for update;

  if not found then
    raise exception 'Mensaje no encontrado en la empresa actual'
      using errcode = 'P0002';
  end if;

  -- Regla dura: no se duplica el envío ni se pisa la marca original.
  if v_m.estado = 'enviado' then
    return jsonb_build_object(
      'ok',          false,
      'motivo',      'ya_enviado',
      'id',          v_m.id,
      'estado',      v_m.estado,
      'enviado_en',  v_m.enviado_en,
      'enviado_por', v_m.enviado_por
    );
  end if;
  if v_m.estado = 'anulado' then
    return jsonb_build_object(
      'ok',     false,
      'motivo', 'anulado',
      'id',     v_m.id,
      'estado', v_m.estado
    );
  end if;

  v_estado_ant := v_m.estado;

  if v_res = 'enviado' then
    update public.sinot_mensajes
       set estado         = 'enviado',
           enviado_en     = now(),
           enviado_por    = auth.uid(),
           id_externo     = coalesce(v_externo, id_externo),
           error          = null,
           actualizado_en = now()
     where id = v_m.id
     returning * into v_m;
  else
    update public.sinot_mensajes
       set estado         = 'fallido',
           id_externo     = coalesce(v_externo, id_externo),
           error          = v_detalle,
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
    case v_res when 'enviado' then 'mensaje_enviado' else 'mensaje_fallido' end,
    jsonb_build_object('estado', v_estado_ant),
    jsonb_build_object(
      'estado',     v_m.estado,
      'id_externo', v_m.id_externo,
      'error',      v_m.error
    ),
    auth.uid()
  );

  return jsonb_build_object(
    'ok',          true,
    'id',          v_m.id,
    'estado',      v_m.estado,
    'enviado_en',  v_m.enviado_en,
    'enviado_por', v_m.enviado_por,
    'id_externo',  v_m.id_externo,
    'error',       v_m.error
  );
end;
$$;

revoke all on function public.sinot_mensaje_marcar(uuid, text, text, text)
  from public, anon;
grant execute on function public.sinot_mensaje_marcar(uuid, text, text, text)
  to authenticated;

-- ---------------------------------------------------------
-- 5. Texto resuelto del mensaje
--    Lo usa la Edge Function para armar el enlace de wa.me.
-- ---------------------------------------------------------
create or replace function public.sinot_mensaje_texto(p_mensaje_id uuid)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actual  uuid := public.sinot_empresa_actual();
  v_texto   text;
begin
  if not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes acceso a los mensajes'
      using errcode = '42501';
  end if;
  if p_mensaje_id is null then
    raise exception 'p_mensaje_id es obligatorio' using errcode = '22023';
  end if;

  select m.texto
    into v_texto
    from public.sinot_mensajes m
   where m.id = p_mensaje_id
     and (v_actual is null or m.empresa_id = v_actual);

  return v_texto;
end;
$$;

revoke all on function public.sinot_mensaje_texto(uuid) from public, anon;
grant execute on function public.sinot_mensaje_texto(uuid) to authenticated;

-- ---------------------------------------------------------
-- 6. Cola del modo automático
--    Mensajes ya preparados (por_enviar) que la función puede
--    intentar enviar sin aprobación previa.
-- ---------------------------------------------------------
create or replace function public.sinot_cola_preparada(
  p_empresa_id uuid default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actual  uuid := public.sinot_empresa_actual();
  v_empresa uuid := coalesce(p_empresa_id, public.sinot_empresa_actual());
begin
  if not public.sinot_tiene_acceso_lectura() then
    raise exception 'No tienes acceso a la cola de mensajes'
      using errcode = '42501';
  end if;
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if v_actual is not null and v_empresa <> v_actual then
    raise exception 'La cola solo muestra mensajes de la empresa actual'
      using errcode = '42501';
  end if;

  return coalesce(
    (
      select jsonb_agg(
               jsonb_build_object(
                 'id',             m.id,
                 'persona_id',     m.persona_id,
                 'nombre',         coalesce(ap.nombre_corto, ap.nombre_mostrar),
                 'tipo',           m.tipo,
                 'texto',          m.texto,
                 'telefono',       m.telefono,
                 'sin_telefono',   m.telefono is null,
                 'plantilla_meta', pl.plantilla_meta_nombre
               ) order by m.creado_en, m.id
             )
        from public.sinot_mensajes m
        left join public.asistencia_personas ap
          on ap.id = m.persona_id
        left join public.sinot_plantillas pl
          on pl.empresa_id = m.empresa_id
         and pl.tipo = m.tipo
       where m.empresa_id = v_empresa
         and m.estado = 'por_enviar'
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.sinot_cola_preparada(uuid) from public, anon;
grant execute on function public.sinot_cola_preparada(uuid) to authenticated;
