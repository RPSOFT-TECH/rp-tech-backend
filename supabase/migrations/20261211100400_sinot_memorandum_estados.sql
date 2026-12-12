-- =========================================================
-- SINOT-S1-T10: memorándum en PDF y estados del memorándum.
--
-- Esta migración SOLO agrega objetos sinot_* y el bucket privado
-- sinot-documentos. No modifica tablas de RP-TECH ni del núcleo
-- asistencia_*.
--
-- Qué resuelve:
--   1. Los helpers de acceso de T06 leían un claim "role_app" que el
--      JWT de RP-TECH no trae; se apoyan en las funciones del núcleo
--      (empresa_actual, tiene_rol y es_superadmin) para que la app y
--      las políticas RLS funcionen igual que en SIMON.
--   2. Bucket privado sinot-documentos para los PDF (y la foto del
--      cargo firmado). Ruta: <empresa_id>/<numero>.pdf
--   3. sinot_memorandum_datos: datos completos que llena la plantilla
--      del PDF (tardanzas del memorándum, avisos enviados, acumulado).
--   4. sinot_memorandum_por_imprimir: el Gerente Técnico valida,
--      guarda ruta y SHA-256 del PDF ya subido y prepara el mensaje
--      de memorándum. Ningún memorándum se imprime sin este paso
--      (artículo 29.6).
--   5. Estados: anular (antes de imprimir), entregar (con foto del
--      cargo o testigo) y resultado (firme o sin efecto). Cada cambio
--      queda en sinot_eventos con usuario y fecha.
--
-- La generación del PDF vive en la Edge Function sinot-memorandum-pdf
-- (mismo método que reporte-pdf: pdf-lib, Storage y SHA-256).
-- =========================================================

-- ---------------------------------------------------------
-- 1. Acceso del módulo: los helpers de T06 se apoyan en el núcleo
-- ---------------------------------------------------------
create or replace function public.sinot_rol_actual()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when public.es_superadmin() then 'superadmin'
    when public.tiene_rol('gerente') then 'gerente'
    when public.tiene_rol('coordinador') then 'coordinador'
    else 'sin_rol'
  end
$$;

create or replace function public.sinot_empresa_actual()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select public.empresa_actual()
$$;

create or replace function public.sinot_tiene_acceso_lectura()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.sinot_rol_actual() in ('superadmin', 'gerente', 'coordinador')
$$;

create or replace function public.sinot_es_gerencia()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.sinot_rol_actual() in ('superadmin', 'gerente')
$$;

revoke execute on function public.sinot_rol_actual()          from public, anon;
revoke execute on function public.sinot_empresa_actual()      from public, anon;
revoke execute on function public.sinot_tiene_acceso_lectura() from public, anon;
revoke execute on function public.sinot_es_gerencia()          from public, anon;
grant execute on function public.sinot_rol_actual()          to authenticated;
grant execute on function public.sinot_empresa_actual()      to authenticated;
grant execute on function public.sinot_tiene_acceso_lectura() to authenticated;
grant execute on function public.sinot_es_gerencia()          to authenticated;

-- ---------------------------------------------------------
-- 2. Columnas nuevas del memorándum (solo tabla sinot_*)
--    explicacion_ruta: foto o PDF con la explicación del trabajador.
-- ---------------------------------------------------------
alter table public.sinot_memorandums
  add column if not exists explicacion_ruta text;

-- ---------------------------------------------------------
-- 3. Bucket privado de documentos SINOT
-- ---------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('sinot-documentos', 'sinot-documentos', false)
on conflict (id) do nothing;

-- Los PDF y las fotos del cargo quedan bajo <empresa_id>/...
drop policy if exists sinot_documentos_leer on storage.objects;
create policy sinot_documentos_leer on storage.objects
  for select to authenticated
  using (
    bucket_id = 'sinot-documentos'
    and public.sinot_tiene_acceso_lectura()
    and (
      public.es_superadmin()
      or (storage.foldername(name))[1] = public.sinot_empresa_actual()::text
    )
  );

-- La foto del cargo y la explicación las sube gerencia o coordinación.
-- Los PDF los sube la Edge Function con la clave de servicio.
drop policy if exists sinot_documentos_subir on storage.objects;
create policy sinot_documentos_subir on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'sinot-documentos'
    and public.sinot_tiene_acceso_lectura()
    and (
      public.es_superadmin()
      or (storage.foldername(name))[1] = public.sinot_empresa_actual()::text
    )
  );

-- Escritura directa sobre memorándums y su detalle restringida a gerencia;
-- coordinación opera entrega y explicación mediante funciones con auditoría.
drop policy if exists sinot_memorandums_operacion_write on public.sinot_memorandums;
drop policy if exists sinot_memorandums_gerencia_write on public.sinot_memorandums;
create policy sinot_memorandums_gerencia_write on public.sinot_memorandums
  for all to authenticated
  using (
    public.sinot_es_gerencia()
    and (public.es_superadmin() or empresa_id = public.sinot_empresa_actual())
  )
  with check (
    public.sinot_es_gerencia()
    and (public.es_superadmin() or empresa_id = public.sinot_empresa_actual())
  );

drop policy if exists sinot_memorandum_detalle_write on public.sinot_memorandum_detalle;
drop policy if exists sinot_memorandum_detalle_gerencia_write on public.sinot_memorandum_detalle;
create policy sinot_memorandum_detalle_gerencia_write on public.sinot_memorandum_detalle
  for all to authenticated
  using (
    public.sinot_es_gerencia()
    and (public.es_superadmin() or empresa_id = public.sinot_empresa_actual())
  )
  with check (
    public.sinot_es_gerencia()
    and (public.es_superadmin() or empresa_id = public.sinot_empresa_actual())
  );

-- ---------------------------------------------------------
-- 4. Datos que llena la plantilla del memorándum
--    La Edge Function la llama con la sesión del Gerente; también
--    acepta service_role para trabajos internos.
-- ---------------------------------------------------------
create or replace function public.sinot_memorandum_datos(p_memorandum_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_m         public.sinot_memorandums;
  v_persona   public.asistencia_personas;
  v_empresa   public.empresas;
  v_cfg       public.sinot_configuracion;
  v_validador text;
  v_uid       uuid := auth.uid();
  v_limite    date;
  v_tardanzas jsonb;
  v_avisos    jsonb;
  v_acumulado integer;
  v_vez       integer;
begin
  if p_memorandum_id is null then
    raise exception 'p_memorandum_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_m
    from public.sinot_memorandums
   where id = p_memorandum_id;

  if not found then
    return null;
  end if;

  -- Con usuario de la app solo la gerencia de la empresa puede generar
  -- el PDF; la clave de servicio (sin uid) pasa sin este filtro.
  if v_uid is not null
     and not (public.es_superadmin()
              or (v_m.empresa_id = public.empresa_actual()
                  and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Gerente Técnico genera el PDF del memorándum'
      using errcode = '42501';
  end if;

  select * into v_persona
    from public.asistencia_personas
   where id = v_m.persona_id;

  select * into v_empresa
    from public.empresas
   where id = v_m.empresa_id;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = v_m.empresa_id;

  select max(t.fecha)
    into v_limite
    from public.sinot_memorandum_detalle d
    join public.sinot_tardanzas t on t.id = d.tardanza_id
   where d.memorandum_id = v_m.id;

  v_limite := coalesce(v_limite, (v_m.creado_en at time zone 'America/Lima')::date);

  -- Tardanzas que este memorándum imprime: las acumuladas del periodo
  -- hasta la fecha del memorándum (leve, grave, muy_grave vigentes y
  -- fuera de hora autorizadas que cuentan como tardanza).
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'fecha',        to_char(t.fecha, 'DD/MM/YYYY'),
               'hora_ingreso', to_char(t.hora_ingreso, 'HH24:MI'),
               'minutos',      t.minutos,
               'tramo',        t.tramo,
               'en_cliente',   t.en_cliente,
               'vez',          t.vez
             ) order by t.fecha
           ),
           '[]'::jsonb
         )
    into v_tardanzas
    from public.sinot_tardanzas t
   where t.empresa_id = v_m.empresa_id
     and t.persona_id = v_m.persona_id
     and t.periodo = v_m.periodo
     and t.fecha <= v_limite
     and (
       (t.estado = 'vigente' and t.tramo in ('leve', 'grave', 'muy_grave'))
       or (t.estado = 'autorizada' and coalesce(t.accion, '') not in ('ninguna', ''))
     );

  if jsonb_array_length(v_tardanzas) = 0 then
    -- Compatibilidad: memorándums viejos o cargados a mano sin el
    -- periodo de la tardanza; se muestran las de su detalle.
    select coalesce(
             jsonb_agg(
               jsonb_build_object(
                 'fecha',        to_char(t.fecha, 'DD/MM/YYYY'),
                 'hora_ingreso', to_char(t.hora_ingreso, 'HH24:MI'),
                 'minutos',      t.minutos,
                 'tramo',        t.tramo,
                 'en_cliente',   t.en_cliente,
                 'vez',          t.vez
               ) order by t.fecha
             ),
             '[]'::jsonb
           )
      into v_tardanzas
      from public.sinot_memorandum_detalle d
      join public.sinot_tardanzas t on t.id = d.tardanza_id
     where d.memorandum_id = v_m.id;
  end if;

  select max(t.vez)
    into v_vez
    from public.sinot_memorandum_detalle d
    join public.sinot_tardanzas t on t.id = d.tardanza_id
   where d.memorandum_id = v_m.id;

  -- Avisos y advertencias enviados a la persona en el periodo.
  select coalesce(
           jsonb_agg(
             jsonb_build_object(
               'fecha_hora', to_char(
                 coalesce(ms.enviado_en, ms.creado_en) at time zone 'America/Lima',
                 'DD/MM/YYYY HH24:MI'),
               'medio', case ms.proveedor
                          when 'manual' then 'WhatsApp (manual)'
                          when 'api_meta' then 'WhatsApp (API)'
                          else 'WhatsApp'
                        end,
               'tipo', ms.tipo
             ) order by coalesce(ms.enviado_en, ms.creado_en)
           ),
           '[]'::jsonb
         )
    into v_avisos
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
          and t.fecha <= v_limite
     );

  -- Memorándums acumulados durante la vigencia del reglamento:
  -- cuentan los emitidos hasta este, salvo anulados y sin efecto.
  select count(*)::integer
    into v_acumulado
    from public.sinot_memorandums x
   where x.empresa_id = v_m.empresa_id
     and x.persona_id = v_m.persona_id
     and x.estado not in ('anulado', 'sin_efecto')
     and x.creado_en <= v_m.creado_en;

  select p.nombre_completo
    into v_validador
    from public.perfiles p
   where p.id = coalesce(v_uid, v_m.validado_por);

  return jsonb_build_object(
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'empresa', jsonb_build_object(
      'id', v_empresa.id,
      'nombre', v_empresa.nombre,
      'ruc', v_empresa.ruc
    ),
    'persona', jsonb_build_object(
      'id', v_persona.id,
      'nombre', v_persona.nombre_mostrar,
      'nombre_corto', v_persona.nombre_corto,
      'cargo', v_persona.cargo,
      'area', v_persona.area
    ),
    'periodo', v_m.periodo,
    'periodo_conteo', coalesce(v_cfg.periodo_conteo, 'mes'),
    'vez_periodo', coalesce(v_vez, v_m.numero_acumulado),
    'numero_acumulado', v_acumulado,
    'fecha_emision', to_char((v_m.creado_en at time zone 'America/Lima')::date, 'DD/MM/YYYY'),
    'validado_por_nombre', v_validador,
    'validado_en', v_m.validado_en,
    'entregado_en', v_m.entregado_en,
    'explicacion', v_m.explicacion,
    'explicacion_ruta', v_m.explicacion_ruta,
    'foto_cargo_ruta', v_m.foto_cargo_ruta,
    'testigo', v_m.testigo,
    'tardanzas', v_tardanzas,
    'avisos', v_avisos,
    'total_tardanzas', jsonb_array_length(v_tardanzas),
    'total_avisos', jsonb_array_length(v_avisos)
  );
end;
$$;

revoke all on function public.sinot_memorandum_datos(uuid) from public, anon;
grant execute on function public.sinot_memorandum_datos(uuid) to authenticated, service_role;

-- ---------------------------------------------------------
-- 5. Validación del Gerente Técnico: pasa a Por imprimir
--    El PDF ya se subió a sinot-documentos con su SHA-256.
-- ---------------------------------------------------------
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

  select p.texto_plantilla
    into v_texto
    from public.sinot_plantillas p
   where p.empresa_id = v_m.empresa_id
     and p.tipo = 'memorandum';

  if v_texto is not null then
    -- Resuelve plantillas con llave doble {{...}} o simple {...}.
    v_texto := replace(replace(replace(replace(replace(replace(replace(replace(v_texto,
      '{{nombre}}',  coalesce(v_persona.nombre_corto, '')),
      '{{fecha}}',   coalesce(to_char(v_t.fecha, 'DD/MM/YYYY'), '')),
      '{{hora}}',    coalesce(to_char(v_t.hora_ingreso, 'HH24:MI'), '')),
      '{{minutos}}', coalesce(v_t.minutos::text, '')),
      '{{tramo}}',   coalesce(v_t.tramo, '')),
      '{{vez}}',     v_vez::text),
      '{{periodo}}', v_periodo),
      '{{numero}}',  v_m.numero);
    v_texto := replace(replace(replace(replace(replace(replace(replace(replace(v_texto,
      '{nombre}',  coalesce(v_persona.nombre_corto, '')),
      '{fecha}',   coalesce(to_char(v_t.fecha, 'DD/MM/YYYY'), '')),
      '{hora}',    coalesce(to_char(v_t.hora_ingreso, 'HH24:MI'), '')),
      '{minutos}', coalesce(v_t.minutos::text, '')),
      '{tramo}',   coalesce(v_t.tramo, '')),
      '{vez}',     v_vez::text),
      '{periodo}', v_periodo),
      '{numero}',  v_m.numero);
  end if;

  -- Congela en sinot_memorandum_detalle lo impreso en ambas tablas (tardanzas y avisos enviados).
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
        tipo, texto, telefono, estado, proveedor
      ) values (
        v_m.empresa_id, v_m.persona_id, v_t.id, v_m.id,
        'memorandum', v_texto, v_telefono, v_estado,
        v_cfg.proveedor_whatsapp
      );
    end if;
  elsif v_msg.estado <> 'enviado' then
    update public.sinot_mensajes
       set texto          = coalesce(v_texto, texto),
           telefono       = coalesce(v_telefono, telefono),
           estado         = v_estado,
           proveedor      = coalesce(v_cfg.proveedor_whatsapp, proveedor),
           actualizado_en = now()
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

revoke all on function public.sinot_memorandum_por_imprimir(uuid, text, text)
  from public, anon;
grant execute on function public.sinot_memorandum_por_imprimir(uuid, text, text)
  to authenticated;

-- ---------------------------------------------------------
-- 6. Recalcular la vez en el periodo cuando se anula una tardanza
-- ---------------------------------------------------------
create or replace function public.sinot_recalcular_conteo(
  p_empresa_id uuid,
  p_persona_id uuid,
  p_periodo    text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_rec    record;
  v_vez    integer := 0;
  v_accion text;
begin
  for v_rec in
    select id
      from public.sinot_tardanzas
     where empresa_id = p_empresa_id
       and persona_id = p_persona_id
       and periodo = p_periodo
       and (
         (estado = 'vigente' and tramo in ('leve', 'grave', 'muy_grave'))
         or (estado = 'autorizada' and coalesce(accion, '') not in ('ninguna', ''))
       )
     order by fecha, creado_en
  loop
    v_vez := v_vez + 1;

    select r.accion
      into v_accion
      from public.sinot_reglas r
     where r.empresa_id = p_empresa_id
       and r.conducta = 'tardanza'
       and r.vez = least(v_vez, 4);

    update public.sinot_tardanzas
       set vez            = v_vez,
           accion         = coalesce(v_accion, 'memorandum'),
           actualizado_en = now()
     where id = v_rec.id;
  end loop;
end;
$$;

revoke all on function public.sinot_recalcular_conteo(uuid, uuid, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------
-- 7. Anular un memorándum antes de imprimir
-- ---------------------------------------------------------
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
  v_m           public.sinot_memorandums;
  v_motivo      text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_estado_antes text;
  v_det         record;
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

  -- Anula únicamente la tardanza que originó este memorándum (la más reciente de su detalle).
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
     and estado <> 'anulado';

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

-- ---------------------------------------------------------
-- 8. Registrar la entrega (con foto del cargo o testigo)
-- ---------------------------------------------------------
create or replace function public.sinot_memorandum_entregar(
  p_memorandum_id  uuid,
  p_foto_cargo_ruta text default null,
  p_testigo         text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m       public.sinot_memorandums;
  v_foto    text := nullif(btrim(coalesce(p_foto_cargo_ruta, '')), '');
  v_testigo text := nullif(btrim(coalesce(p_testigo, '')), '');
begin
  if p_memorandum_id is null then
    raise exception 'p_memorandum_id es obligatorio' using errcode = '22023';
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
              and (public.tiene_rol('gerente') or public.tiene_rol('coordinador')))) then
    raise exception 'Solo coordinación o secretaría registra la entrega' using errcode = '42501';
  end if;
  if v_m.estado <> 'impreso' then
    raise exception 'El memorándum todavía no está impreso (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;
  if v_foto is null and v_testigo is null then
    raise exception 'Adjunta la foto del cargo firmado o registra el testigo'
      using errcode = '22023';
  end if;
  if v_foto is not null then
    if v_foto not like v_m.empresa_id::text || '/%' then
      raise exception 'La foto del cargo no corresponde a la empresa del memorándum'
        using errcode = '22023';
    end if;
    if not exists (
      select 1 from storage.objects o
       where o.bucket_id = 'sinot-documentos' and o.name = v_foto
    ) then
      raise exception 'La foto del cargo no está en el bucket sinot-documentos'
        using errcode = '22023';
    end if;
  end if;
  if v_testigo is not null and char_length(v_testigo) > 120 then
    raise exception 'El nombre del testigo no puede pasar de 120 caracteres'
      using errcode = '22023';
  end if;

  update public.sinot_memorandums
     set estado          = 'entregado',
         entregado_en    = now(),
         foto_cargo_ruta = v_foto,
         testigo         = v_testigo,
         actualizado_en  = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_memorandums',
    v_m.id,
    'memorandum_entregado',
    jsonb_build_object('estado', 'impreso'),
    jsonb_build_object(
      'estado', 'entregado',
      'foto_cargo_ruta', v_foto,
      'testigo', v_testigo
    ),
    auth.uid()
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'entregado_en', v_m.entregado_en
  );
end;
$$;

revoke all on function public.sinot_memorandum_entregar(uuid, text, text) from public, anon;
grant execute on function public.sinot_memorandum_entregar(uuid, text, text) to authenticated;

-- ---------------------------------------------------------
-- 8b. Registrar explicación del trabajador (coordinación o gerencia)
-- ---------------------------------------------------------
create or replace function public.sinot_memorandum_explicacion(
  p_memorandum_id    uuid,
  p_explicacion      text default null,
  p_explicacion_ruta text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m    public.sinot_memorandums;
  v_expl text := nullif(btrim(coalesce(p_explicacion, '')), '');
  v_ruta text := nullif(btrim(coalesce(p_explicacion_ruta, '')), '');
begin
  if p_memorandum_id is null then
    raise exception 'p_memorandum_id es obligatorio' using errcode = '22023';
  end if;
  if v_expl is null and v_ruta is null then
    raise exception 'Ingresa el texto o adjunta el archivo de la explicación'
      using errcode = '22023';
  end if;
  if v_expl is not null and char_length(v_expl) > 2000 then
    raise exception 'La explicación no puede pasar de 2000 caracteres'
      using errcode = '22023';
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
              and (public.tiene_rol('gerente') or public.tiene_rol('coordinador')))) then
    raise exception 'Solo coordinación o gerencia registra la explicación'
      using errcode = '42501';
  end if;
  if v_m.estado <> 'entregado' then
    raise exception 'La explicación se registra sobre un memorándum entregado (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;

  if v_ruta is not null then
    if v_ruta not like v_m.empresa_id::text || '/%' then
      raise exception 'La explicación adjunta no corresponde a la empresa del memorándum'
        using errcode = '22023';
    end if;
    if not exists (
      select 1 from storage.objects o
       where o.bucket_id = 'sinot-documentos' and o.name = v_ruta
    ) then
      raise exception 'La explicación adjunta no está en el bucket sinot-documentos'
        using errcode = '22023';
    end if;
  end if;

  update public.sinot_memorandums
     set explicacion      = coalesce(v_expl, explicacion),
         explicacion_ruta = coalesce(v_ruta, explicacion_ruta),
         actualizado_en   = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_memorandums',
    v_m.id,
    'memorandum_explicacion',
    jsonb_build_object('estado', v_m.estado),
    jsonb_build_object(
      'estado', v_m.estado,
      'explicacion', v_m.explicacion,
      'explicacion_ruta', v_m.explicacion_ruta
    ),
    auth.uid()
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'explicacion', v_m.explicacion,
    'explicacion_ruta', v_m.explicacion_ruta
  );
end;
$$;

revoke all on function public.sinot_memorandum_explicacion(uuid, text, text) from public, anon;
grant execute on function public.sinot_memorandum_explicacion(uuid, text, text) to authenticated;

-- ---------------------------------------------------------
-- 9. Resultado: firme o sin efecto
-- ---------------------------------------------------------
create or replace function public.sinot_memorandum_resultado(
  p_memorandum_id    uuid,
  p_resultado        text,
  p_explicacion      text default null,
  p_explicacion_ruta text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_m    public.sinot_memorandums;
  v_res  text := btrim(coalesce(p_resultado, ''));
  v_expl text := nullif(btrim(coalesce(p_explicacion, '')), '');
  v_ruta text := nullif(btrim(coalesce(p_explicacion_ruta, '')), '');
begin
  if p_memorandum_id is null then
    raise exception 'p_memorandum_id es obligatorio' using errcode = '22023';
  end if;
  if v_res not in ('firme', 'sin_efecto') then
    raise exception 'El resultado debe ser firme o sin_efecto' using errcode = '22023';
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
    raise exception 'Solo el Gerente Técnico registra el resultado' using errcode = '42501';
  end if;
  if v_m.estado <> 'entregado' then
    raise exception 'El memorándum todavía no fue entregado (estado: %)', v_m.estado
      using errcode = 'P0001';
  end if;

  if v_ruta is not null then
    if v_ruta not like v_m.empresa_id::text || '/%' then
      raise exception 'La explicación adjunta no corresponde a la empresa del memorándum'
        using errcode = '22023';
    end if;
    if not exists (
      select 1 from storage.objects o
       where o.bucket_id = 'sinot-documentos' and o.name = v_ruta
    ) then
      raise exception 'La explicación adjunta no está en el bucket sinot-documentos'
        using errcode = '22023';
    end if;
  end if;

  update public.sinot_memorandums
     set estado           = v_res,
         resultado_por    = auth.uid(),
         resultado_en     = now(),
         explicacion      = coalesce(v_expl, explicacion),
         explicacion_ruta = coalesce(v_ruta, explicacion_ruta),
         actualizado_en   = now()
   where id = v_m.id
   returning * into v_m;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_m.empresa_id,
    'sinot_memorandums',
    v_m.id,
    case v_res when 'firme' then 'memorandum_firme' else 'memorandum_sin_efecto' end,
    jsonb_build_object('estado', 'entregado'),
    jsonb_build_object(
      'estado', v_res,
      'explicacion', v_expl,
      'explicacion_ruta', v_ruta
    ),
    auth.uid()
  );

  return jsonb_build_object(
    'ok', true,
    'id', v_m.id,
    'numero', v_m.numero,
    'estado', v_m.estado,
    'resultado_en', v_m.resultado_en
  );
end;
$$;

revoke all on function public.sinot_memorandum_resultado(uuid, text, text, text)
  from public, anon;
grant execute on function public.sinot_memorandum_resultado(uuid, text, text, text)
  to authenticated;
