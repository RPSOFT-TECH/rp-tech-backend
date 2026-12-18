-- SINOT-S1-T09: cola manual de WhatsApp y auditoría de transiciones.

create index if not exists sinot_eventos_mensajes_historial_idx
  on public.sinot_eventos (empresa_id, tabla, registro_id, creado_en);

create trigger sinot_plantillas_actualizado_en
before update on public.sinot_plantillas
for each row execute function public.tocar_actualizado_en();

create or replace function public.sinot_auditar_mensaje()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor_nombre text;
  v_accion text;
begin
  select p.nombre_completo
    into v_actor_nombre
    from public.perfiles p
   where p.id = auth.uid();
  v_actor_nombre := coalesce(v_actor_nombre, 'Sistema');

  if tg_op = 'INSERT' then
    v_accion := 'mensaje_creado';
    insert into public.sinot_eventos (
      empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
    ) values (
      new.empresa_id,
      'sinot_mensajes',
      new.id,
      v_accion,
      null,
      jsonb_build_object(
        'estado', new.estado,
        'tipo', new.tipo,
        'actor_nombre', v_actor_nombre
      ),
      auth.uid()
    );
    return new;
  end if;

  if old.estado is distinct from new.estado
     or old.error is distinct from new.error
     or old.enviado_en is distinct from new.enviado_en
     or old.enviado_por is distinct from new.enviado_por then
    v_accion := 'mensaje_estado_actualizado';
    insert into public.sinot_eventos (
      empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
    ) values (
      new.empresa_id,
      'sinot_mensajes',
      new.id,
      v_accion,
      jsonb_build_object(
        'estado', old.estado,
        'error', old.error,
        'enviado_en', old.enviado_en
      ),
      jsonb_build_object(
        'estado', new.estado,
        'error', new.error,
        'enviado_en', new.enviado_en,
        'actor_nombre', v_actor_nombre
      ),
      auth.uid()
    );
  end if;

  return new;
end;
$$;

revoke all on function public.sinot_auditar_mensaje() from public, anon, authenticated;

create trigger sinot_mensajes_auditar
after insert or update of estado, error, enviado_en, enviado_por
on public.sinot_mensajes
for each row execute function public.sinot_auditar_mensaje();

create or replace function public.sinot_mensaje_accion(
  p_mensaje_id uuid,
  p_accion text,
  p_error text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.sinot_empresa_actual();
  v_mensaje public.sinot_mensajes;
  v_modo text;
  v_proveedor text;
  v_error text := nullif(btrim(coalesce(p_error, '')), '');
begin
  if auth.uid() is null or v_empresa is null
     or not public.sinot_tiene_acceso_lectura() then
    raise exception 'Solo coordinación o gerencia pueden actualizar mensajes'
      using errcode = '42501';
  end if;

  if p_mensaje_id is null or p_accion is null
     or p_accion not in ('aprobar', 'enviado', 'fallido') then
    raise exception 'La acción del mensaje no es válida'
      using errcode = '22023';
  end if;

  select c.modo_envio, c.proveedor_whatsapp
    into v_modo, v_proveedor
    from public.sinot_configuracion c
   where c.empresa_id = v_empresa;

  if not found or v_modo <> 'revision' or v_proveedor <> 'manual' then
    raise exception 'Las acciones manuales requieren modo revisión y proveedor manual'
      using errcode = '42501';
  end if;

  select m.*
    into v_mensaje
    from public.sinot_mensajes m
   where m.id = p_mensaje_id
     and m.empresa_id = v_empresa
   for update;

  if not found then
    raise exception 'No existe el mensaje solicitado'
      using errcode = 'P0002';
  end if;

  if p_accion = 'aprobar' then
    if v_mensaje.estado not in ('por_aprobar', 'fallido') then
      raise exception 'Solo se puede aprobar un mensaje pendiente o fallido'
        using errcode = '22023';
    end if;
    if v_mensaje.telefono is null
       or v_mensaje.telefono !~ '^\+?[0-9]{9,15}$' then
      raise exception 'La persona no tiene un teléfono válido registrado'
        using errcode = '22023';
    end if;

    update public.sinot_mensajes
       set estado = 'por_enviar',
           error = null,
           enviado_en = null,
           enviado_por = null,
           actualizado_en = now()
     where id = v_mensaje.id
     returning * into v_mensaje;
  elsif p_accion = 'enviado' then
    if v_mensaje.estado <> 'por_enviar' then
      raise exception 'Solo se puede registrar como enviado un mensaje aprobado'
        using errcode = '22023';
    end if;

    update public.sinot_mensajes
       set estado = 'enviado',
           error = null,
           enviado_en = now(),
           enviado_por = auth.uid(),
           actualizado_en = now()
     where id = v_mensaje.id
     returning * into v_mensaje;
  else
    if v_mensaje.estado <> 'por_enviar' then
      raise exception 'Solo se puede registrar un fallo para un mensaje aprobado'
        using errcode = '22023';
    end if;
    if v_error is null or char_length(v_error) > 500 then
      raise exception 'Describe el fallo en un máximo de 500 caracteres'
        using errcode = '22023';
    end if;

    update public.sinot_mensajes
       set estado = 'fallido',
           error = v_error,
           actualizado_en = now()
     where id = v_mensaje.id
     returning * into v_mensaje;
  end if;

  return jsonb_build_object(
    'id', v_mensaje.id,
    'estado', v_mensaje.estado,
    'enviado_en', v_mensaje.enviado_en,
    'error', v_mensaje.error
  );
end;
$$;

revoke all on function public.sinot_mensaje_accion(uuid, text, text) from public, anon;
grant execute on function public.sinot_mensaje_accion(uuid, text, text) to authenticated;
