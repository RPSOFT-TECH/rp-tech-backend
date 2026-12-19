-- =========================================================
-- SINOT-S1: correcciones para que el módulo cumpla el documento
-- "SINOT: Sprint 1, avisos y memorándum por tardanzas".
--
-- Solo agrega o reemplaza objetos sinot_* (y referencias desde tablas
-- sinot_* hacia RP-TECH). No modifica tablas de RP-TECH ni del núcleo.
--
--  1. Referencias: las tablas sinot_* apuntan a empresas, personas y
--     usuarios (antes aceptaban ids sueltos).
--  2. Configuración por empresa: sinot_preparar_empresa crea la
--     configuración, las reglas por vez y las plantillas del documento.
--     sinot_procesar la llama, así que una empresa nueva funciona sola.
--  3. sinot_procesar usa el cálculo del núcleo (asistencia_calcular, la
--     misma regla de asistencia_dia y de SIMON) en vez de uno propio:
--       - leve, grave y muy grave cuentan como tardanza;
--       - solo "fuera de hora" queda Por decidir;
--       - solo se guardan tardanzas (no los "a tiempo");
--       - si después se justifica el día (permiso, ingreso en cliente a
--         tiempo), la tardanza se anula, el conteo se recalcula y, si ya
--         se había enviado el aviso, se prepara el mensaje de corrección;
--       - el mensaje del memorándum sale al validarlo, no antes.
--  4. El conteo cuenta las tardanzas vigentes (leve, grave, muy grave)
--     y las fuera de hora autorizadas.
--  5. sinot_decidir: la coordinación decide Autorizado (cuenta como muy
--     grave) o No autorizado (inasistencia).
--  6. sinot_reprocesar: la app recalcula un día después de registrar o
--     borrar una novedad.
--  7. Textos con las variables del documento ({nombre}, {fecha},
--     {hora}, {minutos}, {tramo}, {vez}, {periodo}, {numero}, {motivo},
--     {conteo}); también acepta {{variable}}.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Referencias
-- ---------------------------------------------------------
alter table public.sinot_configuracion
  add constraint sinot_configuracion_empresa_fk foreign key (empresa_id) references public.empresas (id);
alter table public.sinot_reglas
  add constraint sinot_reglas_empresa_fk foreign key (empresa_id) references public.empresas (id);
alter table public.sinot_plantillas
  add constraint sinot_plantillas_empresa_fk foreign key (empresa_id) references public.empresas (id);
alter table public.sinot_tardanzas
  add constraint sinot_tardanzas_empresa_fk foreign key (empresa_id) references public.empresas (id),
  add constraint sinot_tardanzas_persona_fk foreign key (persona_id) references public.asistencia_personas (id),
  add constraint sinot_tardanzas_decidido_por_fk foreign key (decidido_por) references public.perfiles (id);
alter table public.sinot_memorandums
  add constraint sinot_memorandums_empresa_fk foreign key (empresa_id) references public.empresas (id),
  add constraint sinot_memorandums_persona_fk foreign key (persona_id) references public.asistencia_personas (id),
  add constraint sinot_memorandums_validado_por_fk foreign key (validado_por) references public.perfiles (id),
  add constraint sinot_memorandums_resultado_por_fk foreign key (resultado_por) references public.perfiles (id);
alter table public.sinot_mensajes
  add constraint sinot_mensajes_empresa_fk foreign key (empresa_id) references public.empresas (id),
  add constraint sinot_mensajes_persona_fk foreign key (persona_id) references public.asistencia_personas (id),
  add constraint sinot_mensajes_enviado_por_fk foreign key (enviado_por) references public.perfiles (id);
alter table public.sinot_memorandum_detalle
  add constraint sinot_memorandum_detalle_empresa_fk foreign key (empresa_id) references public.empresas (id);
alter table public.sinot_eventos
  add constraint sinot_eventos_empresa_fk foreign key (empresa_id) references public.empresas (id);

create index if not exists sinot_tardanzas_persona_periodo_idx
  on public.sinot_tardanzas (empresa_id, persona_id, periodo, fecha);
create index if not exists sinot_mensajes_tardanza_idx on public.sinot_mensajes (tardanza_id);
create index if not exists sinot_detalle_tardanza_idx on public.sinot_memorandum_detalle (tardanza_id);

-- ---------------------------------------------------------
-- 2. Configuración, reglas y plantillas iniciales de una empresa
-- ---------------------------------------------------------
create or replace function public.sinot_preparar_empresa(p_empresa uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.sinot_configuracion (empresa_id)
  values (p_empresa)
  on conflict (empresa_id) do nothing;

  insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento)
  values (p_empresa, 'tardanza', 1, 'aviso', 0),
         (p_empresa, 'tardanza', 2, 'advertencia', 0),
         (p_empresa, 'tardanza', 3, 'memorandum', 0),
         (p_empresa, 'tardanza', 4, 'memorandum', 0)
  on conflict (empresa_id, conducta, vez) do nothing;

  insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
  values
    (p_empresa, 'aviso',
     'GO Service, control de asistencia. Hola, {nombre}. Hoy {fecha} tu ingreso se registró a las {hora}: {minutos} min de tardanza ({tramo}). Es tu 1.ª tardanza {periodo}. El ingreso es a las 8:45, con tolerancia hasta las 8:50. Si hubo un motivo (servicio en cliente o permiso), coméntalo hoy al coordinador.'),
    (p_empresa, 'advertencia',
     'GO Service, control de asistencia. Hola, {nombre}. Hoy {fecha} tu ingreso se registró a las {hora}: {minutos} min de tardanza ({tramo}). Es tu 2.ª tardanza {periodo}. Con la 3.ª se emite un memorándum por tardanzas, que queda en tu legajo. Si hubo un motivo, coméntalo hoy al coordinador.'),
    (p_empresa, 'memorandum',
     'GO Service, control de asistencia. Hola, {nombre}. Registraste tu {vez}.ª tardanza {periodo} el {fecha} a las {hora}. Se emitió el memorándum {numero}, que recibirás impreso para tu firma. Puedes presentar tu explicación por escrito o por este medio al coordinador hasta el final de tu siguiente día de trabajo después de recibirlo.'),
    (p_empresa, 'correccion',
     'GO Service, control de asistencia. Hola, {nombre}. Se anuló la tardanza del {fecha} por {motivo}. Tu conteo {periodo} queda en {conteo}.')
  on conflict (empresa_id, tipo) do nothing;
$$;
revoke execute on function public.sinot_preparar_empresa(uuid) from public, anon, authenticated;

select public.sinot_preparar_empresa(id) from public.empresas;

-- ---------------------------------------------------------
-- 7. Texto de un mensaje: {variable} o {{variable}}
-- ---------------------------------------------------------
create or replace function public.sinot_texto(p_plantilla text, p_vars jsonb)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_texto text := p_plantilla;
  v_clave text;
  v_valor text;
begin
  if v_texto is null then
    return null;
  end if;
  for v_clave, v_valor in select key, coalesce(value, '') from jsonb_each_text(p_vars) loop
    v_texto := replace(v_texto, '{{' || v_clave || '}}', v_valor);
    v_texto := replace(v_texto, '{' || v_clave || '}', v_valor);
  end loop;
  return v_texto;
end;
$$;

-- Nombre del tramo para el mensaje: "leve", "grave", "muy grave".
create or replace function public.sinot_tramo_texto(p_tramo text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_tramo
    when 'muy_grave'     then 'muy grave'
    when 'fuera_de_hora' then 'fuera de hora'
    when 'a_tiempo'      then 'a tiempo'
    else p_tramo
  end
$$;

-- Periodo de conteo de una fecha y su texto para los mensajes.
create or replace function public.sinot_periodo(p_periodo_conteo text, p_fecha date)
returns text
language sql
immutable
set search_path = ''
as $$
  select case p_periodo_conteo
    when 'semana' then to_char(p_fecha, 'IYYY-"W"IW')
    else to_char(p_fecha, 'YYYY-MM')
  end
$$;

-- ---------------------------------------------------------
-- 4. Conteo del periodo: vez y acción de cada tardanza que cuenta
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
    select id, vez, accion
      from public.sinot_tardanzas
     where empresa_id = p_empresa_id
       and persona_id = p_persona_id
       and periodo = p_periodo
       and ((estado = 'vigente' and tramo in ('leve', 'grave', 'muy_grave'))
            or estado = 'autorizada')
     order by fecha, creado_en
  loop
    v_vez := v_vez + 1;
    select r.accion into v_accion
      from public.sinot_reglas r
     where r.empresa_id = p_empresa_id
       and r.conducta = 'tardanza'
       and r.vez = least(v_vez, 4);
    v_accion := coalesce(v_accion, 'memorandum');

    if v_rec.vez is distinct from v_vez or v_rec.accion is distinct from v_accion then
      update public.sinot_tardanzas
         set vez = v_vez, accion = v_accion, actualizado_en = now()
       where id = v_rec.id;
    end if;
  end loop;
end;
$$;
revoke all on function public.sinot_recalcular_conteo(uuid, uuid, text) from public, anon, authenticated;

-- Tardanzas que cuentan hoy en el periodo de una persona.
create or replace function public.sinot_conteo(p_empresa_id uuid, p_persona_id uuid, p_periodo text)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer
    from public.sinot_tardanzas
   where empresa_id = p_empresa_id
     and persona_id = p_persona_id
     and periodo = p_periodo
     and ((estado = 'vigente' and tramo in ('leve', 'grave', 'muy_grave'))
          or estado = 'autorizada')
$$;
revoke all on function public.sinot_conteo(uuid, uuid, text) from public, anon, authenticated;

-- ---------------------------------------------------------
-- Acciones de una tardanza que cuenta: memorándum (3.ª en adelante) o
-- mensaje de aviso / advertencia. No repite lo que ya existe.
-- El mensaje del memorándum lo prepara sinot_memorandum_por_imprimir,
-- después de la validación del Gerente Técnico.
-- ---------------------------------------------------------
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
  v_mem_id      uuid;
  v_numero      text;
  v_correlativo integer;
  v_acumulado   integer;
  v_plantilla   text;
  v_mem_nuevo   boolean := false;
  v_msg_nuevo   boolean := false;
begin
  select * into v_t from public.sinot_tardanzas where id = p_tardanza_id;
  if not found or v_t.vez is null
     or not (v_t.estado = 'autorizada' or (v_t.estado = 'vigente' and v_t.tramo in ('leve', 'grave', 'muy_grave'))) then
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

      -- Acumulado durante la vigencia del reglamento: no cuentan los anulados ni los sin efecto.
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
        insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor)
        values (
          v_t.empresa_id, v_t.persona_id, v_t.id, v_t.accion,
          public.sinot_texto(v_plantilla, jsonb_build_object(
            'nombre',  coalesce(v_persona.nombre_corto, v_persona.nombre_mostrar),
            'fecha',   to_char(v_t.fecha, 'DD/MM/YYYY'),
            'hora',    to_char(v_t.hora_ingreso, 'HH24:MI'),
            'minutos', v_t.minutos::text,
            'tramo',   public.sinot_tramo_texto(v_t.tramo),
            'vez',     v_t.vez::text,
            'periodo', case v_cfg.periodo_conteo when 'semana' then 'de la semana' else 'del mes' end)),
          v_telefono,
          case v_cfg.modo_envio when 'automatico' then 'por_enviar' else 'por_aprobar' end,
          v_cfg.proveedor_whatsapp
        );
        v_msg_nuevo := true;
      end if;
    end if;
  end if;

  return jsonb_build_object('memorandum', v_mem_nuevo, 'mensaje', v_msg_nuevo);
end;
$$;
revoke all on function public.sinot_acciones_tardanza(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------
-- Anular una tardanza porque el día quedó justificado o a tiempo.
-- Anula los mensajes que no salieron, prepara la corrección si ya se
-- envió uno y anula el memorándum si todavía estaba por validar.
-- ---------------------------------------------------------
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
   where tardanza_id = v_t.id and estado in ('por_aprobar', 'por_enviar');

  for v_mem in
    select m.id, m.estado
      from public.sinot_memorandum_detalle d
      join public.sinot_memorandums m on m.id = d.memorandum_id
     where d.tardanza_id = v_t.id and m.estado = 'por_validar'
  loop
    update public.sinot_memorandums set estado = 'anulado', actualizado_en = now() where id = v_mem.id;
    update public.sinot_mensajes set estado = 'anulado', actualizado_en = now()
     where memorandum_id = v_mem.id and estado in ('por_aprobar', 'por_enviar');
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
      insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor)
      values (
        v_t.empresa_id, v_t.persona_id, v_t.id, 'correccion',
        public.sinot_texto(v_plantilla, jsonb_build_object(
          'nombre',  coalesce(v_persona.nombre_corto, v_persona.nombre_mostrar),
          'fecha',   to_char(v_t.fecha, 'DD/MM/YYYY'),
          'motivo',  lower(p_motivo),
          'conteo',  public.sinot_conteo(v_t.empresa_id, v_t.persona_id, v_t.periodo)::text,
          'periodo', case v_cfg.periodo_conteo when 'semana' then 'de la semana' else 'del mes' end)),
        v_telefono,
        case v_cfg.modo_envio when 'automatico' then 'por_enviar' else 'por_aprobar' end,
        v_cfg.proveedor_whatsapp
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

-- ---------------------------------------------------------
-- 3. Procesar un día con la regla del núcleo
-- ---------------------------------------------------------
create or replace function public.sinot_procesar(
  p_empresa_id uuid,
  p_fecha      date
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cfg         public.sinot_configuracion;
  v_periodo     text;
  v_rec         record;
  v_id          uuid;
  v_acc         jsonb;
  v_personas    uuid[] := '{}';
  v_persona     uuid;
  v_procesadas  integer := 0;
  v_vigentes    integer := 0;
  v_decidir     integer := 0;
  v_omitidas    integer := 0;
  v_anuladas    integer := 0;
  v_mems        integer := 0;
  v_mensajes    integer := 0;
begin
  if p_empresa_id is null or p_fecha is null then
    raise exception 'p_empresa_id y p_fecha son obligatorios' using errcode = '22023';
  end if;

  perform public.sinot_preparar_empresa(p_empresa_id);
  select * into v_cfg from public.sinot_configuracion where empresa_id = p_empresa_id;
  v_periodo := public.sinot_periodo(v_cfg.periodo_conteo, p_fecha);

  -- Asistencia del día con la regla única (la misma de asistencia_dia y SIMON).
  if to_regclass('pg_temp.sinot_dia') is null then
    create temp table sinot_dia (
      persona_id uuid primary key, estado text, hora_ingreso time, minutos integer,
      en_cliente boolean, motivo text, tramo text
    ) on commit drop;
  else
    truncate pg_temp.sinot_dia;
  end if;

  insert into pg_temp.sinot_dia
  select a.persona_id, a.estado, a.hora_ingreso, a.minutos, a.en_cliente, a.motivo, a.tramo
    from public.asistencia_calcular(p_empresa_id, p_fecha, p_fecha) a
    join public.asistencia_personas p on p.id = a.persona_id
   where p.aplica_reglamento;   -- "aplica reglamento" en no: se ve en SIMON, no genera tardanzas

  -- Tardanzas del día (leve, grave, muy grave y fuera de hora).
  for v_rec in select * from pg_temp.sinot_dia where estado = 'tardanza' loop
    v_id := null;
    insert into public.sinot_tardanzas (
      empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo, en_cliente, periodo, accion, estado
    ) values (
      p_empresa_id, v_rec.persona_id, p_fecha, v_rec.hora_ingreso, v_rec.minutos, v_rec.tramo,
      v_rec.en_cliente, v_periodo,
      case when v_rec.tramo = 'fuera_de_hora' then 'por_decidir' end,
      case when v_rec.tramo = 'fuera_de_hora' then 'por_decidir' else 'vigente' end
    )
    on conflict (empresa_id, persona_id, fecha) do update
      set hora_ingreso   = excluded.hora_ingreso,
          minutos        = excluded.minutos,
          tramo          = excluded.tramo,
          en_cliente     = excluded.en_cliente,
          periodo        = excluded.periodo,
          accion         = case when excluded.tramo = 'fuera_de_hora' then 'por_decidir'
                                else public.sinot_tardanzas.accion end,
          vez            = case when excluded.tramo = 'fuera_de_hora' then null
                                else public.sinot_tardanzas.vez end,
          estado         = excluded.estado,
          motivo         = null,
          actualizado_en = now()
      -- Respeta lo que decidió una persona; revive solo lo que anuló el sistema
      -- porque el día estaba justificado (por ejemplo, si se borró el permiso).
      where public.sinot_tardanzas.estado in ('vigente', 'por_decidir')
         or (public.sinot_tardanzas.estado = 'anulada' and public.sinot_tardanzas.motivo like 'Justificada: %')
    returning id into v_id;

    if v_id is null then
      v_omitidas := v_omitidas + 1;
      continue;
    end if;
    v_procesadas := v_procesadas + 1;
    if v_rec.tramo = 'fuera_de_hora' then v_decidir := v_decidir + 1; else v_vigentes := v_vigentes + 1; end if;
    v_personas := array_append(v_personas, v_rec.persona_id);
  end loop;

  -- Tardanzas de ese día que ya no lo son (permiso, ingreso en cliente a tiempo,
  -- marcación corregida): se anulan, con mensaje de corrección si ya se avisó.
  for v_rec in
    select t.id, t.persona_id,
           coalesce(d.motivo,
                    case d.estado when 'a_tiempo' then 'ingreso a tiempo'
                                  when 'no_aplica' then 'día no laborable para la persona'
                                  else 'registro corregido' end) as motivo
      from public.sinot_tardanzas t
      left join pg_temp.sinot_dia d on d.persona_id = t.persona_id
     where t.empresa_id = p_empresa_id
       and t.fecha = p_fecha
       and t.estado in ('vigente', 'por_decidir', 'autorizada')
       and (d.persona_id is null or d.estado <> 'tardanza')
  loop
    if public.sinot_anular_tardanza(v_rec.id, v_rec.motivo) then
      v_anuladas := v_anuladas + 1;
    end if;
  end loop;

  -- Conteo del periodo y acciones de la tardanza del día.
  foreach v_persona in array v_personas loop
    perform public.sinot_recalcular_conteo(p_empresa_id, v_persona, v_periodo);
    select public.sinot_acciones_tardanza(t.id) into v_acc
      from public.sinot_tardanzas t
     where t.empresa_id = p_empresa_id and t.persona_id = v_persona and t.fecha = p_fecha;
    if (v_acc ->> 'memorandum')::boolean then v_mems := v_mems + 1; end if;
    if (v_acc ->> 'mensaje')::boolean then v_mensajes := v_mensajes + 1; end if;
  end loop;

  insert into public.sinot_eventos (empresa_id, tabla, registro_id, accion, antes, despues)
  values (p_empresa_id, 'sinot_tardanzas', p_empresa_id, 'sinot_procesar', null,
          jsonb_build_object('fecha', p_fecha, 'periodo', v_periodo, 'procesadas', v_procesadas,
                             'vigentes', v_vigentes, 'por_decidir', v_decidir, 'anuladas', v_anuladas,
                             'omitidas_decididas', v_omitidas, 'memorandums_creados', v_mems,
                             'mensajes_creados', v_mensajes));

  return jsonb_build_object(
    'empresa_id', p_empresa_id, 'fecha', p_fecha, 'periodo', v_periodo,
    'procesadas', v_procesadas, 'vigentes', v_vigentes, 'por_decidir', v_decidir,
    'anuladas', v_anuladas, 'omitidas_decididas', v_omitidas,
    'memorandums_creados', v_mems, 'mensajes_creados', v_mensajes);
end;
$$;
revoke all on function public.sinot_procesar(uuid, date) from public, anon, authenticated;
grant execute on function public.sinot_procesar(uuid, date) to service_role;

-- ---------------------------------------------------------
-- 5. Decidir un "fuera de hora": Autorizado o No autorizado
-- ---------------------------------------------------------
create or replace function public.sinot_decidir(p_tardanza_id uuid, p_autorizado boolean, p_motivo text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t      public.sinot_tardanzas;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if p_tardanza_id is null or p_autorizado is null then
    raise exception 'Indica la tardanza y la decisión' using errcode = '22023';
  end if;
  if v_motivo is not null and char_length(v_motivo) > 300 then
    raise exception 'El motivo no puede pasar de 300 caracteres' using errcode = '22023';
  end if;

  select * into v_t from public.sinot_tardanzas where id = p_tardanza_id for update;
  if not found or v_t.empresa_id is distinct from public.sinot_empresa_actual() and not public.es_superadmin() then
    raise exception 'No existe la tardanza' using errcode = 'P0002';
  end if;
  if not public.sinot_tiene_acceso_lectura() then
    raise exception 'Solo coordinación o gerencia deciden' using errcode = '42501';
  end if;
  if v_t.estado <> 'por_decidir' then
    raise exception 'Esta tardanza ya no está por decidir (estado: %)', v_t.estado using errcode = '22023';
  end if;

  if p_autorizado then
    -- Autorizado: cuenta como tardanza muy grave.
    update public.sinot_tardanzas
       set estado = 'autorizada', tramo = 'muy_grave', accion = null,
           motivo = v_motivo, decidido_por = auth.uid(), actualizado_en = now()
     where id = v_t.id;
    perform public.sinot_recalcular_conteo(v_t.empresa_id, v_t.persona_id, v_t.periodo);
    perform public.sinot_acciones_tardanza(v_t.id);
  else
    -- No autorizado: queda como inasistencia (su memorándum es del siguiente sprint).
    update public.sinot_tardanzas
       set estado = 'no_autorizada', accion = 'inasistencia', vez = null,
           motivo = v_motivo, decidido_por = auth.uid(), actualizado_en = now()
     where id = v_t.id;
  end if;

  insert into public.sinot_eventos (empresa_id, tabla, registro_id, accion, antes, despues, usuario_id)
  values (v_t.empresa_id, 'sinot_tardanzas', v_t.id, 'fuera_de_hora_decidido',
          jsonb_build_object('estado', v_t.estado),
          jsonb_build_object('estado', case when p_autorizado then 'autorizada' else 'no_autorizada' end,
                             'motivo', v_motivo), auth.uid());

  return (select jsonb_build_object('id', id, 'estado', estado, 'tramo', tramo, 'vez', vez, 'accion', accion)
            from public.sinot_tardanzas where id = v_t.id);
end;
$$;
revoke execute on function public.sinot_decidir(uuid, boolean, text) from public, anon;
grant execute on function public.sinot_decidir(uuid, boolean, text) to authenticated;

-- ---------------------------------------------------------
-- 6. Recalcular un día desde la app (después de una novedad)
-- ---------------------------------------------------------
create or replace function public.sinot_reprocesar(p_fecha date default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/Lima')::date);
begin
  if not public.sinot_tiene_acceso_lectura() or public.sinot_empresa_actual() is null then
    raise exception 'Solo coordinación o gerencia recalculan la asistencia' using errcode = '42501';
  end if;
  if v_fecha > (now() at time zone 'America/Lima')::date then
    raise exception 'No se procesan fechas futuras' using errcode = '22023';
  end if;
  return public.sinot_procesar(public.sinot_empresa_actual(), v_fecha);
end;
$$;
revoke execute on function public.sinot_reprocesar(date) from public, anon;
grant execute on function public.sinot_reprocesar(date) to authenticated;

-- ---------------------------------------------------------
-- 8. Memorándum acumulado: con el número como desempate. Antes, los
--    memorándums creados en la misma transacción (un lote o un
--    reproceso) se contaban todos y el primero salía como "3".
--    Misma función de 20261211100400, con ese cambio y la lectura
--    abierta a coordinación (antes solo gerencia).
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

  -- Con usuario de la app la leen gerencia y coordinación de la empresa
  -- (coordinación registra la entrega y la explicación). Generar el PDF
  -- sigue siendo de gerencia: lo comprueban sinot-memorandum-pdf y
  -- sinot_memorandum_por_imprimir. La clave de servicio (sin uid) pasa.
  if v_uid is not null
     and not (public.es_superadmin()
              or (v_m.empresa_id = public.empresa_actual()
                  and (public.tiene_rol('gerente') or public.tiene_rol('coordinador')))) then
    raise exception 'Solo coordinación o gerencia ven el memorándum'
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
     and (x.creado_en, x.numero) <= (v_m.creado_en, v_m.numero);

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
