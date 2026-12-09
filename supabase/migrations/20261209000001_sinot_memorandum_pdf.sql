-- Migración SINOT Sprint 1 (T10): bucket privado sinot-documentos y RPCs de validación PDF
-- Reglas:
--   - SECURITY DEFINER + SET search_path = ''
--   - No modifica tablas core ni permisos de asistencia_*
--   - Sin acceso para tecnico, consulta, ventas, pantalla ni anon

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('sinot-documentos', 'sinot-documentos', false, 10485760, array['application/pdf'])
on conflict (id) do nothing;

drop policy if exists sinot_documentos_leer on storage.objects;
create policy sinot_documentos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'sinot-documentos'
    and (storage.foldername(name))[1] = public.sinot_empresa_actual()::text
    and public.sinot_tiene_acceso_lectura()
  );

drop policy if exists sinot_documentos_escribir on storage.objects;
create policy sinot_documentos_escribir on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'sinot-documentos'
    and (storage.foldername(name))[1] = public.sinot_empresa_actual()::text
    and public.sinot_es_gerencia()
  );

create or replace function public.sinot_memorandum_datos_pdf(
  p_empresa_id    uuid,
  p_memorandum_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_mem         record;
  v_emp         record;
  v_per         record;
  v_cfg         record;
  v_gerente     text;
  v_tardanzas   jsonb;
  v_avisos      jsonb;
  v_numero      text;
  v_correlativo integer;
begin
  if p_empresa_id is null or p_memorandum_id is null then
    raise exception 'p_empresa_id y p_memorandum_id son obligatorios'
      using errcode = '22023';
  end if;

  select m.*
    into v_mem
    from public.sinot_memorandums m
   where m.id = p_memorandum_id
     and m.empresa_id = p_empresa_id;

  if not found then
    raise exception 'Memorándum no encontrado para la empresa indicada'
      using errcode = 'P0002';
  end if;

  select e.nombre, e.ruc, e.parametros
    into v_emp
    from public.empresas e
   where e.id = p_empresa_id;

  select p.nombre_mostrar, p.nombre_corto, p.cargo, p.area
    into v_per
    from public.asistencia_personas p
   where p.id = v_mem.persona_id
     and p.empresa_id = p_empresa_id;

  select c.formato_numeracion
    into v_cfg
    from public.sinot_configuracion c
   where c.empresa_id = p_empresa_id;

  v_numero := nullif(btrim(coalesce(v_mem.numero, '')), '');
  if v_numero is null then
    select coalesce(max((regexp_match(numero, '(\d+)$'))[1]::integer), 0) + 1
      into v_correlativo
      from public.sinot_memorandums
     where empresa_id = p_empresa_id
       and left(periodo, 4) = left(v_mem.periodo, 4);

    v_numero := replace(
      replace(coalesce(v_cfg.formato_numeracion, 'MEM-{AAAA}-{NNNN}'), '{AAAA}', left(v_mem.periodo, 4)),
      '{NNNN}',
      lpad(v_correlativo::text, 4, '0')
    );
  end if;

  if v_mem.validado_por is not null then
    select pf.nombre_completo
      into v_gerente
      from public.perfiles pf
     where pf.id = v_mem.validado_por;
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'fecha', t.fecha,
        'hora_ingreso', to_char(t.hora_ingreso, 'HH24:MI'),
        'minutos', t.minutos,
        'tramo', t.tramo,
        'vez', t.vez,
        'estado', t.estado,
        'en_cliente', t.en_cliente
      )
      order by t.fecha asc
    ),
    '[]'::jsonb
  )
    into v_tardanzas
    from public.sinot_tardanzas t
   where t.empresa_id = p_empresa_id
     and (
       exists (
         select 1
           from public.sinot_memorandum_detalle d
          where d.empresa_id = p_empresa_id
            and d.memorandum_id = v_mem.id
            and d.tardanza_id = t.id
       )
       or (
         t.persona_id = v_mem.persona_id
         and t.periodo = v_mem.periodo
         and t.estado = 'vigente'
         and t.tramo in ('leve', 'grave', 'muy_grave', 'fuera_de_hora')
       )
     );

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'tipo', m.tipo,
        'estado', m.estado,
        'proveedor', m.proveedor,
        'enviado_en', m.enviado_en,
        'texto', left(m.texto, 160)
      )
      order by coalesce(m.enviado_en, m.creado_en) asc
    ),
    '[]'::jsonb
  )
    into v_avisos
    from public.sinot_mensajes m
   where m.empresa_id = p_empresa_id
     and m.estado = 'enviado'
     and (
       m.memorandum_id = v_mem.id
       or exists (
         select 1
           from public.sinot_memorandum_detalle d
          where d.empresa_id = p_empresa_id
            and d.memorandum_id = v_mem.id
            and d.mensaje_id = m.id
       )
       or (
         m.persona_id = v_mem.persona_id
         and m.tardanza_id in (
           select t.id
             from public.sinot_tardanzas t
            where t.empresa_id = p_empresa_id
              and t.persona_id = v_mem.persona_id
              and t.periodo = v_mem.periodo
         )
       )
     );

  return jsonb_build_object(
    'memorandum', jsonb_build_object(
      'id', v_mem.id,
      'empresa_id', v_mem.empresa_id,
      'numero', v_numero,
      'persona_id', v_mem.persona_id,
      'periodo', v_mem.periodo,
      'numero_acumulado', v_mem.numero_acumulado,
      'estado', v_mem.estado,
      'validado_por', v_mem.validado_por,
      'validado_en', v_mem.validado_en,
      'pdf_ruta', v_mem.pdf_ruta,
      'pdf_sha256', v_mem.pdf_sha256,
      'creado_en', v_mem.creado_en
    ),
    'empresa', jsonb_build_object(
      'nombre', coalesce(v_emp.nombre, 'Empresa'),
      'ruc', v_emp.ruc,
      'parametros', coalesce(v_emp.parametros, '{}'::jsonb)
    ),
    'trabajador', jsonb_build_object(
      'nombre_mostrar', coalesce(v_per.nombre_mostrar, 'Trabajador'),
      'nombre_corto', coalesce(v_per.nombre_corto, 'Trabajador'),
      'cargo', coalesce(v_per.cargo, 'No especificado'),
      'area', coalesce(v_per.area, 'No especificada')
    ),
    'gerente_nombre', v_gerente,
    'tardanzas', v_tardanzas,
    'avisos', v_avisos
  );
end;
$$;

create or replace function public.sinot_validar_memorandum_pdf(
  p_empresa_id    uuid,
  p_memorandum_id uuid,
  p_usuario_id    uuid,
  p_rol           text,
  p_pdf_ruta      text,
  p_pdf_sha256    text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_mem         record;
  v_cfg         record;
  v_numero      text;
  v_correlativo integer;
  v_validado_en timestamptz;
  v_sha256      text := lower(btrim(coalesce(p_pdf_sha256, '')));
  v_ruta        text := btrim(coalesce(p_pdf_ruta, ''));
begin
  if p_rol is null or p_rol not in ('superadmin', 'gerente') then
    raise exception 'Solo superadmin o gerente puede validar memorándums'
      using errcode = '42501';
  end if;

  if p_empresa_id is null or p_memorandum_id is null then
    raise exception 'p_empresa_id y p_memorandum_id son obligatorios'
      using errcode = '22023';
  end if;

  if v_ruta = '' then
    raise exception 'p_pdf_ruta es obligatorio'
      using errcode = '22023';
  end if;

  if v_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'p_pdf_sha256 debe ser un hash SHA-256 hexadecimal de 64 caracteres'
      using errcode = '22023';
  end if;

  select *
    into v_mem
    from public.sinot_memorandums
   where id = p_memorandum_id
     and empresa_id = p_empresa_id
   for update;

  if not found then
    raise exception 'Memorándum no encontrado para la empresa indicada'
      using errcode = 'P0002';
  end if;

  if v_mem.estado = 'por_imprimir' and v_mem.pdf_sha256 = v_sha256 and v_mem.pdf_ruta = v_ruta then
    return jsonb_build_object(
      'id', v_mem.id,
      'numero', v_mem.numero,
      'numero_acumulado', v_mem.numero_acumulado,
      'estado', v_mem.estado,
      'validado_por', v_mem.validado_por,
      'validado_en', v_mem.validado_en,
      'pdf_ruta', v_mem.pdf_ruta,
      'pdf_sha256', v_mem.pdf_sha256,
      'ya_procesado', true
    );
  end if;

  if v_mem.estado <> 'por_validar' then
    raise exception 'Solo se puede validar un memorándum en estado por_validar (actual: %)', v_mem.estado
      using errcode = '23514';
  end if;

  v_numero := nullif(btrim(coalesce(v_mem.numero, '')), '');
  if v_numero is null then
    select formato_numeracion
      into v_cfg
      from public.sinot_configuracion
     where empresa_id = p_empresa_id;

    perform pg_advisory_xact_lock(
      hashtext('sinot_mem_' || p_empresa_id::text || '_' || left(v_mem.periodo, 4))
    );

    select coalesce(max((regexp_match(numero, '(\d+)$'))[1]::integer), 0) + 1
      into v_correlativo
      from public.sinot_memorandums
     where empresa_id = p_empresa_id
       and left(periodo, 4) = left(v_mem.periodo, 4);

    v_numero := replace(
      replace(coalesce(v_cfg.formato_numeracion, 'MEM-{AAAA}-{NNNN}'), '{AAAA}', left(v_mem.periodo, 4)),
      '{NNNN}',
      lpad(v_correlativo::text, 4, '0')
    );
  end if;

  v_validado_en := coalesce(v_mem.validado_en, now());

  update public.sinot_memorandums
     set numero         = v_numero,
         estado         = 'por_imprimir',
         validado_por   = coalesce(p_usuario_id, validado_por),
         validado_en    = v_validado_en,
         pdf_ruta       = v_ruta,
         pdf_sha256     = v_sha256,
         actualizado_en = now()
   where id = v_mem.id
     and empresa_id = p_empresa_id;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    p_empresa_id,
    'sinot_memorandums',
    v_mem.id,
    'validar_memorandum_pdf',
    jsonb_build_object(
      'estado', v_mem.estado,
      'numero', v_mem.numero,
      'numero_acumulado', v_mem.numero_acumulado,
      'pdf_ruta', v_mem.pdf_ruta,
      'pdf_sha256', v_mem.pdf_sha256
    ),
    jsonb_build_object(
      'estado', 'por_imprimir',
      'numero', v_numero,
      'numero_acumulado', v_mem.numero_acumulado,
      'validado_por', p_usuario_id,
      'validado_en', v_validado_en,
      'pdf_ruta', v_ruta,
      'pdf_sha256', v_sha256
    ),
    p_usuario_id
  );

  return jsonb_build_object(
    'id', v_mem.id,
    'numero', v_numero,
    'numero_acumulado', v_mem.numero_acumulado,
    'estado', 'por_imprimir',
    'validado_por', p_usuario_id,
    'validado_en', v_validado_en,
    'pdf_ruta', v_ruta,
    'pdf_sha256', v_sha256,
    'ya_procesado', false
  );
end;
$$;

revoke all on function public.sinot_memorandum_datos_pdf(uuid, uuid) from public, anon, authenticated;
grant execute on function public.sinot_memorandum_datos_pdf(uuid, uuid) to service_role;

revoke all on function public.sinot_validar_memorandum_pdf(uuid, uuid, uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.sinot_validar_memorandum_pdf(uuid, uuid, uuid, text, text, text) to service_role;
