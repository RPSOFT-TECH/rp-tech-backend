-- =========================================================
-- SINOT-S1-T08: decisiones de "fuera de hora", novedades,
-- anulación por novedad y corrección.
--
-- Esta migración SOLO agrega o redefine funciones con prefijo sinot_.
-- No crea triggers ni modifica tablas del núcleo asistencia_* ni de
-- RP-TECH. Las novedades se escriben desde una función sinot_ que
-- envuelve el alta/baja existente y vuelve a llamar a sinot_procesar.
--
-- Es append-only: las versiones anteriores de sinot_procesar,
-- sinot_recalcular_conteo y sinot_memorandum_datos se redefinen acá
-- para que un entorno ya migrado reciba los cambios con un db push.
--
-- Orden del archivo (de dependencias a consumidores):
--   1. sinot_puede_operar
--   2. sinot_recalcular_conteo        (cuenta vigentes y autorizadas)
--   3. sinot_correccion_mensaje       (interna, usada por sinot_procesar)
--   4. sinot_generar_memorandum       (interna, usada por la decisión)
--   5. sinot_procesar                 (con pasada de anulación)
--   6. sinot_memorandum_datos         (lee vigentes y autorizadas)
--   7. sinot_decidir_fuera_de_hora
--   8. sinot_novedad_registrar / sinot_novedad_borrar
--
-- Todas son SECURITY DEFINER con search_path = '' y comprueban
-- empresa y rol desde el núcleo.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Acceso para operar (no alcanza con leer)
--    Gerencia y coordinación registran novedades y decisiones.
-- ---------------------------------------------------------
create or replace function public.sinot_puede_operar()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.sinot_rol_actual() in ('superadmin', 'gerente', 'coordinador')
$$;

revoke execute on function public.sinot_puede_operar() from public, anon;
grant execute on function public.sinot_puede_operar() to authenticated;

-- ---------------------------------------------------------
-- 2. Recalcular la vez en el periodo
--    Misma regla que sinot_procesar: solo leve, grave y muy grave
--    cuentan vez, estén vigentes o autorizadas.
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
       and estado in ('vigente', 'autorizada')
       and tramo in ('leve', 'grave', 'muy_grave')
     order by fecha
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
-- 3. Mensaje de corrección (interna)
--    Reemplaza nombre, fecha, motivo y conteo; no crea nada si falta
--    la plantilla o si ya hay una corrección vigente. Sin teléfono el
--    mensaje igual se crea y la bandeja lo muestra como "Sin teléfono".
-- ---------------------------------------------------------
create or replace function public.sinot_correccion_mensaje(
  p_empresa_id  uuid,
  p_persona_id  uuid,
  p_tardanza_id uuid,
  p_periodo     text,
  p_fecha       date,
  p_motivo      text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cfg       public.sinot_configuracion;
  v_plantilla text;
  v_nombre    text;
  v_telefono  text;
  v_conteo    integer;
  v_texto     text;
  v_estado    text;
begin
  if exists (
    select 1
      from public.sinot_mensajes m
     where m.tardanza_id = p_tardanza_id
       and m.tipo = 'correccion'
       and m.estado <> 'anulado'
  ) then
    return false;
  end if;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = p_empresa_id;

  select p.texto_plantilla
    into v_plantilla
    from public.sinot_plantillas p
   where p.empresa_id = p_empresa_id
     and p.tipo = 'correccion';

  select coalesce(ap.nombre_corto, ap.nombre_mostrar), apc.telefono_whatsapp
    into v_nombre, v_telefono
    from public.asistencia_personas ap
    left join public.asistencia_personas_contacto apc
      on apc.persona_id = ap.id
     and apc.empresa_id = ap.empresa_id
   where ap.id = p_persona_id;

  if v_plantilla is null then
    return false;
  end if;

  -- Conteo del periodo después del recálculo de quien llama.
  select count(*)::integer
    into v_conteo
    from public.sinot_tardanzas t
   where t.empresa_id = p_empresa_id
     and t.persona_id = p_persona_id
     and t.periodo = p_periodo
     and t.estado in ('vigente', 'autorizada')
     and t.tramo in ('leve', 'grave', 'muy_grave');

  v_texto := replace(
    replace(
      replace(
        replace(v_plantilla, '{{nombre}}', coalesce(v_nombre, '')),
        '{{fecha}}', to_char(p_fecha, 'DD/MM/YYYY')
      ),
      '{{motivo}}', coalesce(p_motivo, '')
    ),
    '{{conteo}}', v_conteo::text
  );

  v_estado := case coalesce(v_cfg.modo_envio, 'revision')
                when 'automatico' then 'por_enviar'
                else 'por_aprobar'
              end;

  insert into public.sinot_mensajes (
    empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor
  ) values (
    p_empresa_id, p_persona_id, p_tardanza_id, 'correccion',
    v_texto, v_telefono, v_estado, v_cfg.proveedor_whatsapp
  );

  return true;
end;
$$;

revoke all on function public.sinot_correccion_mensaje(uuid, uuid, uuid, text, date, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------
-- 4. Generar el memorándum de una tardanza (interna)
--    Mismo patrón que usa sinot_procesar: correlativo por empresa/año,
--    detalle y mensaje de memorándum. No duplica el memorándum de la
--    persona/periodo/vez ni el mensaje de la tardanza.
--    p_mensaje = false permite crear solo el documento.
-- ---------------------------------------------------------
create or replace function public.sinot_generar_memorandum(
  p_empresa_id  uuid,
  p_tardanza_id uuid,
  p_mensaje     boolean default true
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_t           public.sinot_tardanzas;
  v_cfg         public.sinot_configuracion;
  v_mem_id      uuid;
  v_mem_numero  text;
  v_correlativo integer;
  v_plantilla   text;
  v_msg_estado  text;
  v_nombre      text;
  v_telefono    text;
begin
  select * into v_t
    from public.sinot_tardanzas
   where id = p_tardanza_id
     and empresa_id = p_empresa_id;

  if not found or coalesce(v_t.vez, 0) < 1 then
    return null;
  end if;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = p_empresa_id;

  select m.id, m.numero
    into v_mem_id, v_mem_numero
    from public.sinot_memorandums m
   where m.empresa_id = p_empresa_id
     and m.persona_id = v_t.persona_id
     and m.periodo = v_t.periodo
     and m.numero_acumulado = v_t.vez;

  if v_mem_id is null then
    perform pg_advisory_xact_lock(
      hashtext('sinot_mem_' || p_empresa_id::text || '_' || to_char(v_t.fecha, 'YYYY'))
    );

    select coalesce(max((regexp_match(numero, '(\d+)$'))[1]::integer), 0) + 1
      into v_correlativo
      from public.sinot_memorandums
     where empresa_id = p_empresa_id
       and left(periodo, 4) = to_char(v_t.fecha, 'YYYY');

    v_mem_numero := replace(
      replace(
        coalesce(nullif(v_cfg.formato_numeracion, ''), 'MEM-{AAAA}-{NNNN}'),
        '{AAAA}',
        to_char(v_t.fecha, 'YYYY')
      ),
      '{NNNN}',
      lpad(v_correlativo::text, 4, '0')
    );

    insert into public.sinot_memorandums (
      empresa_id, numero, persona_id, periodo, numero_acumulado, estado
    ) values (
      p_empresa_id, v_mem_numero, v_t.persona_id, v_t.periodo, v_t.vez, 'por_validar'
    )
    returning id into v_mem_id;
  end if;

  insert into public.sinot_memorandum_detalle (
    empresa_id, memorandum_id, tardanza_id
  )
  select p_empresa_id, v_mem_id, v_t.id
   where not exists (
     select 1
       from public.sinot_memorandum_detalle d
      where d.memorandum_id = v_mem_id
        and d.tardanza_id = v_t.id
   );

  if coalesce(p_mensaje, true) then
    select p.texto_plantilla
      into v_plantilla
      from public.sinot_plantillas p
     where p.empresa_id = p_empresa_id
       and p.tipo = 'memorandum';

    select coalesce(ap.nombre_corto, ap.nombre_mostrar), apc.telefono_whatsapp
      into v_nombre, v_telefono
      from public.asistencia_personas ap
      left join public.asistencia_personas_contacto apc
        on apc.persona_id = ap.id
       and apc.empresa_id = ap.empresa_id
     where ap.id = v_t.persona_id;

    v_msg_estado := case coalesce(v_cfg.modo_envio, 'revision')
                      when 'automatico' then 'por_enviar'
                      else 'por_aprobar'
                    end;

    if v_plantilla is not null and not exists (
      select 1
        from public.sinot_mensajes m
       where m.empresa_id = p_empresa_id
         and m.tardanza_id = v_t.id
         and m.tipo = 'memorandum'
         and m.estado <> 'anulado'
    ) then
      insert into public.sinot_mensajes (
        empresa_id, persona_id, tardanza_id, memorandum_id,
        tipo, texto, telefono, estado, proveedor
      ) values (
        p_empresa_id,
        v_t.persona_id,
        v_t.id,
        v_mem_id,
        'memorandum',
        replace(
          replace(
            replace(
              replace(
                replace(
                  replace(
                    replace(v_plantilla, '{{nombre}}', coalesce(v_nombre, '')),
                    '{{fecha}}', v_t.fecha::text
                  ),
                  '{{hora}}', coalesce(to_char(v_t.hora_ingreso, 'HH24:MI'), '')
                ),
                '{{minutos}}', v_t.minutos::text
              ),
              '{{vez}}', coalesce(v_t.vez::text, '')
            ),
            '{{periodo}}', v_t.periodo
          ),
          '{{numero}}', coalesce(v_mem_numero, '')
        ),
        v_telefono,
        v_msg_estado,
        v_cfg.proveedor_whatsapp
      );
    end if;
  end if;

  return v_mem_id;
end;
$$;

revoke all on function public.sinot_generar_memorandum(uuid, uuid, boolean)
  from public, anon, authenticated;

-- ---------------------------------------------------------
-- 5. Procesar la asistencia de una fecha
--    Reglas:
--      - SECURITY DEFINER + SET search_path = ''
--      - Solo lectura sobre tablas de asistencia_*; escritura en sinot_*
--      - Respeta decisiones manuales (autorizada, no_autorizada, anulada)
--      - Los tramos leve, grave y muy grave cuentan como tardanza y
--        acumulan vez en el periodo; una autorizada también cuenta.
--      - Una segunda pasada anula las tardanzas de la fecha que ya no
--        corresponden (novedad que justifica el día o marcación borrada)
--        y avisa la corrección si ya había salido un mensaje.
--      - Una fila anulada por este proceso puede volver a vigente cuando
--        la novedad se borra; las decisiones manuales no se tocan.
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
  v_cfg              record;
  v_periodo          text;
  v_rec              record;
  v_vez              integer;
  v_accion           text;
  v_estado           text;
  v_tardanza_id      uuid;
  v_mem_id           uuid;
  v_mem_numero       text;
  v_correlativo      integer;
  v_plantilla_texto  text;
  v_msg_estado       text;
  v_total_procesadas integer := 0;
  v_total_vigentes   integer := 0;
  v_total_decidir    integer := 0;
  v_total_omitidas   integer := 0;
  v_total_mems       integer := 0;
  v_total_mensajes   integer := 0;
  v_total_anuladas   integer := 0;
  v_total_correct    integer := 0;
  v_personas         uuid[] := array[]::uuid[];
  v_anulada          record;
  v_motivo_novedad   text;
begin
  if p_empresa_id is null or p_fecha is null then
    raise exception 'p_empresa_id y p_fecha son obligatorios'
      using errcode = '22023';
  end if;

  select periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
    into v_cfg
    from public.sinot_configuracion
   where empresa_id = p_empresa_id;

  if not found then
    raise exception 'No existe sinot_configuracion para la empresa %', p_empresa_id
      using errcode = 'P0002';
  end if;

  v_periodo := case v_cfg.periodo_conteo
    when 'semana' then to_char(p_fecha, 'IYYY-"W"IW')
    else to_char(p_fecha, 'YYYY-MM')
  end;

  v_msg_estado := case v_cfg.modo_envio
    when 'automatico' then 'por_enviar'
    else 'por_aprobar'
  end;

  for v_rec in
    with horario as (
      select
        p.id                                                 as persona_id,
        p.nombre_corto                                       as nombre_corto,
        pc.telefono_whatsapp                                 as telefono_whatsapp,
        coalesce(p.hora_entrada, c.hora_entrada)             as hora_entrada,
        coalesce(p.tolerancia_minutos, c.tolerancia_minutos) as tolerancia_minutos,
        c.ingreso_hasta,
        c.limite_en_cliente,
        c.leve_hasta,
        c.grave_hasta,
        c.muy_grave_hasta
      from public.asistencia_personas p
      join public.asistencia_configuracion c
        on c.empresa_id = p.empresa_id
      left join public.asistencia_personas_contacto pc
        on pc.persona_id = p.id
       and pc.empresa_id = p.empresa_id
      where p.empresa_id = p_empresa_id
        and p.estado = 'activa'
        and p.aplica_reglamento = true
        and (p.desde is null or p_fecha >= p.desde)
        and (p.hasta is null or p_fecha <= p.hasta)
        and extract(isodow from p_fecha)::smallint = any (
              coalesce(p.dias_laborables, c.dias_laborables)
            )
    ),
    fuentes as (
      select
        h.*,
        (
          select min(m.hora)
            from public.asistencia_marcaciones m
           where m.empresa_id = p_empresa_id
             and m.persona_id = h.persona_id
             and m.fecha = p_fecha
             and m.hora - h.ingreso_hasta < interval '1 minute'
        ) as hora_marcacion,
        exists (
          select 1
            from public.asistencia_novedades n
           where n.empresa_id = p_empresa_id
             and (n.persona_id = h.persona_id or (n.persona_id is null and n.tipo = 'feriado'))
             and p_fecha between n.desde and n.hasta
             and n.tipo in ('feriado', 'licencia', 'vacaciones', 'permiso')
        ) as tiene_ausencia_justificada,
        cli.hora_llegada as cliente_llegada,
        cli.hora_limite  as cliente_limite
      from horario h
      left join lateral (
        select
          n.hora_llegada,
          coalesce(n.hora_limite, h.limite_en_cliente) as hora_limite
        from public.asistencia_novedades n
        where n.empresa_id = p_empresa_id
          and n.persona_id = h.persona_id
          and n.tipo = 'ingreso_en_cliente'
          and p_fecha between n.desde and n.hasta
        order by n.creado_en desc
        limit 1
      ) cli on true
    ),
    calculado as (
      select
        f.persona_id,
        f.nombre_corto,
        f.telefono_whatsapp,
        coalesce(f.cliente_llegada, f.hora_marcacion) as hora_ingreso,
        (f.cliente_llegada is not null)               as en_cliente,
        greatest(
          0,
          case
            when f.cliente_llegada is not null then
              floor(extract(epoch from (f.cliente_llegada - f.cliente_limite)) / 60)::integer
            when f.hora_marcacion is not null then
              floor(extract(epoch from (f.hora_marcacion - f.hora_entrada)) / 60)::integer
            else null
          end
        ) as minutos,
        case when f.cliente_llegada is not null then 0 else f.tolerancia_minutos end as tolerancia_eff,
        f.leve_hasta,
        f.grave_hasta,
        f.muy_grave_hasta
      from fuentes f
      where not f.tiene_ausencia_justificada
        and coalesce(f.cliente_llegada, f.hora_marcacion) is not null
    )
    select
      c.persona_id,
      c.nombre_corto,
      c.telefono_whatsapp,
      c.hora_ingreso,
      c.en_cliente,
      case when c.minutos <= c.tolerancia_eff then 0 else c.minutos end as minutos,
      case
        when c.minutos <= c.tolerancia_eff  then 'a_tiempo'
        when c.minutos <= c.leve_hasta      then 'leve'
        when c.minutos <= c.grave_hasta     then 'grave'
        when c.minutos <= c.muy_grave_hasta then 'muy_grave'
        else 'fuera_de_hora'
      end as tramo
    from calculado c
  loop
    v_vez         := null;
    v_accion      := 'ninguna';
    v_estado      := 'vigente';
    v_tardanza_id := null;
    v_mem_id      := null;
    v_mem_numero  := null;

    if v_rec.tramo = 'a_tiempo' then
      v_estado := 'vigente';
      v_accion := 'ninguna';
    elsif v_rec.tramo = 'fuera_de_hora' then
      v_estado := 'por_decidir';
      v_accion := 'inasistencia';
    else
      select count(*) + 1
        into v_vez
        from public.sinot_tardanzas t
       where t.empresa_id = p_empresa_id
         and t.persona_id = v_rec.persona_id
         and t.periodo = v_periodo
         and t.fecha < p_fecha
         and t.estado in ('vigente', 'autorizada')
         and t.tramo in ('leve', 'grave', 'muy_grave');

      select r.accion
        into v_accion
        from public.sinot_reglas r
       where r.empresa_id = p_empresa_id
         and r.conducta = 'tardanza'
         and r.vez = least(v_vez, 4);

      v_accion := coalesce(v_accion, 'memorandum');
      v_estado := 'vigente';
    end if;

    insert into public.sinot_tardanzas (
      empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo,
      en_cliente, periodo, vez, accion, estado
    ) values (
      p_empresa_id, v_rec.persona_id, p_fecha, v_rec.hora_ingreso, v_rec.minutos, v_rec.tramo,
      v_rec.en_cliente, v_periodo, v_vez, v_accion, v_estado
    )
    on conflict (empresa_id, persona_id, fecha) do update
      set hora_ingreso   = excluded.hora_ingreso,
          minutos        = excluded.minutos,
          tramo          = excluded.tramo,
          en_cliente     = excluded.en_cliente,
          periodo        = excluded.periodo,
          vez            = excluded.vez,
          accion         = excluded.accion,
          motivo         = null,
          decidido_por   = null,
          estado         = excluded.estado,
          actualizado_en = now()
      where public.sinot_tardanzas.estado in ('vigente', 'por_decidir')
         -- Una fila anulada por este mismo proceso se revive cuando la
         -- novedad se borra. Las anuladas a mano no coinciden.
         or (public.sinot_tardanzas.estado = 'anulada'
             and public.sinot_tardanzas.motivo = 'Anulada por novedad'
             and public.sinot_tardanzas.decidido_por is null)
    returning id into v_tardanza_id;

    if v_tardanza_id is null then
      v_total_omitidas := v_total_omitidas + 1;
      continue;
    end if;

    v_personas := array_append(v_personas, v_rec.persona_id);
    v_total_procesadas := v_total_procesadas + 1;
    if v_estado = 'por_decidir' then
      v_total_decidir := v_total_decidir + 1;
    else
      v_total_vigentes := v_total_vigentes + 1;
    end if;

    if v_estado = 'vigente' and v_accion = 'memorandum' then
      select id, numero
        into v_mem_id, v_mem_numero
        from public.sinot_memorandums
       where empresa_id = p_empresa_id
         and persona_id = v_rec.persona_id
         and periodo = v_periodo
         and numero_acumulado = v_vez;

      if v_mem_id is null then
        perform pg_advisory_xact_lock(
          hashtext('sinot_mem_' || p_empresa_id::text || '_' || to_char(p_fecha, 'YYYY'))
        );

        select coalesce(max((regexp_match(numero, '(\d+)$'))[1]::integer), 0) + 1
          into v_correlativo
          from public.sinot_memorandums
         where empresa_id = p_empresa_id
           and left(periodo, 4) = to_char(p_fecha, 'YYYY');

        v_mem_numero := replace(
          replace(v_cfg.formato_numeracion, '{AAAA}', to_char(p_fecha, 'YYYY')),
          '{NNNN}',
          lpad(v_correlativo::text, 4, '0')
        );

        insert into public.sinot_memorandums (
          empresa_id, numero, persona_id, periodo, numero_acumulado, estado
        ) values (
          p_empresa_id, v_mem_numero, v_rec.persona_id, v_periodo, v_vez, 'por_validar'
        )
        returning id into v_mem_id;

        v_total_mems := v_total_mems + 1;
      end if;

      insert into public.sinot_memorandum_detalle (
        empresa_id, memorandum_id, tardanza_id
      )
      select p_empresa_id, v_mem_id, v_tardanza_id
       where not exists (
         select 1
           from public.sinot_memorandum_detalle d
          where d.memorandum_id = v_mem_id
            and d.tardanza_id = v_tardanza_id
       );
    end if;

    if v_estado = 'vigente' and v_accion in ('aviso', 'advertencia', 'memorandum') then
      select p.texto_plantilla
        into v_plantilla_texto
        from public.sinot_plantillas p
       where p.empresa_id = p_empresa_id
         and p.tipo = v_accion;

      if v_plantilla_texto is not null and not exists (
        select 1
          from public.sinot_mensajes m
         where m.empresa_id = p_empresa_id
           and m.tardanza_id = v_tardanza_id
           and m.tipo = v_accion
           and m.estado <> 'anulado'
      ) then
        insert into public.sinot_mensajes (
          empresa_id, persona_id, tardanza_id, memorandum_id,
          tipo, texto, telefono, estado, proveedor
        ) values (
          p_empresa_id,
          v_rec.persona_id,
          v_tardanza_id,
          v_mem_id,
          v_accion,
          replace(
            replace(
              replace(
                replace(
                  replace(
                    replace(
                      replace(v_plantilla_texto, '{{nombre}}', coalesce(v_rec.nombre_corto, '')),
                      '{{fecha}}', p_fecha::text
                    ),
                    '{{hora}}', coalesce(to_char(v_rec.hora_ingreso, 'HH24:MI'), '')
                  ),
                  '{{minutos}}', v_rec.minutos::text
                ),
                '{{vez}}', coalesce(v_vez::text, '')
              ),
              '{{periodo}}', v_periodo
            ),
            '{{numero}}', coalesce(v_mem_numero, '')
          ),
          v_rec.telefono_whatsapp,
          v_msg_estado,
          v_cfg.proveedor_whatsapp
        );

        v_total_mensajes := v_total_mensajes + 1;
      end if;
    end if;
  end loop;

  -- ---------------------------------------------------------
  -- Segunda pasada: anular las tardanzas de p_fecha que ya no
  -- corresponden. Una novedad que justifica el día excluye a la
  -- persona del cálculo, y una marcación borrada también: en esos
  -- casos la fila vieja quedaría vigente para siempre.
  -- Solo se anulan filas vigentes o por decidir. Las decisiones
  -- manuales (autorizada, no_autorizada) y las ya anuladas no se
  -- tocan.
  -- ---------------------------------------------------------
  for v_anulada in
    select t.*
      from public.sinot_tardanzas t
     where t.empresa_id = p_empresa_id
       and t.fecha = p_fecha
       and t.estado in ('vigente', 'por_decidir')
       and not (t.persona_id = any (v_personas))
       -- Sin horario configurado no hay cálculo posible: no se anula
       -- nada para no vaciar el día por un problema de configuración.
       and exists (
         select 1
           from public.asistencia_configuracion c
          where c.empresa_id = p_empresa_id
       )
       for update
  loop
    v_motivo_novedad := null;

    select coalesce(nullif(btrim(n.detalle), ''), n.tipo)
      into v_motivo_novedad
      from public.asistencia_novedades n
     where n.empresa_id = p_empresa_id
       and (n.persona_id = v_anulada.persona_id
            or (n.persona_id is null and n.tipo = 'feriado'))
       and p_fecha between n.desde and n.hasta
     order by n.creado_en desc
     limit 1;

    v_motivo_novedad := coalesce(v_motivo_novedad, 'Anulada por novedad');

    update public.sinot_tardanzas
       set estado         = 'anulada',
           vez            = null,
           accion         = 'ninguna',
           motivo         = 'Anulada por novedad',
           decidido_por   = null,
           actualizado_en = now()
     where id = v_anulada.id;

    v_total_anuladas := v_total_anuladas + 1;

    perform public.sinot_recalcular_conteo(
      p_empresa_id, v_anulada.persona_id, v_anulada.periodo
    );

    -- Solo hay corrección si ya había salido un mensaje por esa tardanza.
    if exists (
      select 1
        from public.sinot_mensajes m
       where m.empresa_id = p_empresa_id
         and m.tardanza_id = v_anulada.id
         and m.estado in ('por_aprobar', 'por_enviar', 'enviado')
    ) then
      if public.sinot_correccion_mensaje(
        p_empresa_id,
        v_anulada.persona_id,
        v_anulada.id,
        v_anulada.periodo,
        p_fecha,
        v_motivo_novedad
      ) then
        v_total_correct := v_total_correct + 1;
      end if;
    end if;
  end loop;

  -- ---------------------------------------------------------
  -- Corrección cuando una novedad deja el día a tiempo (ingreso en
  -- cliente a tiempo): la fila queda en tramo a_tiempo, sin vez, pero
  -- si ya había salido un mensaje corresponde avisar la corrección.
  -- ---------------------------------------------------------
  for v_anulada in
    select t.*
      from public.sinot_tardanzas t
     where t.empresa_id = p_empresa_id
       and t.fecha = p_fecha
       and t.estado = 'vigente'
       and t.tramo = 'a_tiempo'
       and t.persona_id = any (v_personas)
       and exists (
         select 1
           from public.asistencia_novedades n
          where n.empresa_id = p_empresa_id
            and (n.persona_id = t.persona_id
                 or (n.persona_id is null and n.tipo = 'feriado'))
            and p_fecha between n.desde and n.hasta
       )
       and exists (
         select 1
           from public.sinot_mensajes m
          where m.empresa_id = p_empresa_id
            and m.tardanza_id = t.id
            and m.estado in ('por_aprobar', 'por_enviar', 'enviado')
       )
       and not exists (
         select 1
           from public.sinot_mensajes m
          where m.tardanza_id = t.id
            and m.tipo = 'correccion'
            and m.estado <> 'anulado'
       )
       for update
  loop
    v_motivo_novedad := null;

    select coalesce(nullif(btrim(n.detalle), ''), n.tipo)
      into v_motivo_novedad
      from public.asistencia_novedades n
     where n.empresa_id = p_empresa_id
       and n.persona_id = v_anulada.persona_id
       and p_fecha between n.desde and n.hasta
     order by n.creado_en desc
     limit 1;

    perform public.sinot_recalcular_conteo(
      p_empresa_id, v_anulada.persona_id, v_anulada.periodo
    );

    if public.sinot_correccion_mensaje(
      p_empresa_id,
      v_anulada.persona_id,
      v_anulada.id,
      v_anulada.periodo,
      p_fecha,
      coalesce(v_motivo_novedad, 'Anulada por novedad')
    ) then
      v_total_correct := v_total_correct + 1;
    end if;
  end loop;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues
  ) values (
    p_empresa_id,
    'sinot_tardanzas',
    p_empresa_id,
    'sinot_procesar',
    null,
    jsonb_build_object(
      'fecha', p_fecha,
      'periodo', v_periodo,
      'procesadas', v_total_procesadas,
      'vigentes', v_total_vigentes,
      'por_decidir', v_total_decidir,
      'omitidas_decididas', v_total_omitidas,
      'memorandums_creados', v_total_mems,
      'mensajes_creados', v_total_mensajes,
      'anuladas', v_total_anuladas,
      'correcciones', v_total_correct
    )
  );

  return jsonb_build_object(
    'empresa_id', p_empresa_id,
    'fecha', p_fecha,
    'periodo', v_periodo,
    'procesadas', v_total_procesadas,
    'vigentes', v_total_vigentes,
    'por_decidir', v_total_decidir,
    'omitidas_decididas', v_total_omitidas,
    'memorandums_creados', v_total_mems,
    'mensajes_creados', v_total_mensajes,
    'anuladas', v_total_anuladas,
    'correcciones', v_total_correct
  );
end;
$$;

revoke all on function public.sinot_procesar(uuid, date) from public, anon, authenticated;
grant execute on function public.sinot_procesar(uuid, date) to service_role;

-- ---------------------------------------------------------
-- 6. Datos que llena la plantilla del memorándum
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
  -- hasta la fecha del memorándum. Son las mismas que cuentan la vez en
  -- sinot_procesar (leve, grave y muy grave, vigentes o autorizadas),
  -- por eso la plantilla puede traer hasta 6 filas y entrar en una
  -- página A4.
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
     and t.estado in ('vigente', 'autorizada')
     and t.tramo in ('leve', 'grave', 'muy_grave');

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
-- 7. Decidir una tardanza fuera de hora
--    Autorizado: estado autorizada, tramo muy_grave, suma vez y emite
--    el aviso, la advertencia o el memorándum que corresponda.
--    No autorizado: estado no_autorizada, inasistencia y sin vez.
--    Después recalcula el periodo y completa los memorándums que la
--    autorización haya dejado pendientes para esa persona.
-- ---------------------------------------------------------
create or replace function public.sinot_decidir_fuera_de_hora(
  p_tardanza_id uuid,
  p_autorizado  boolean,
  p_motivo      text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa     uuid := public.sinot_empresa_actual();
  v_t           public.sinot_tardanzas;
  v_cfg         public.sinot_configuracion;
  v_antes       jsonb;
  v_motivo      text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_vez         integer;
  v_accion      text;
  v_mem_id      uuid;
  v_mem_numero  text;
  v_plantilla   text;
  v_msg_estado  text;
  v_nombre      text;
  v_telefono    text;
  v_pend        record;
begin
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if not public.sinot_es_gerencia() then
    raise exception 'Solo la gerencia decide las tardanzas fuera de hora'
      using errcode = '42501';
  end if;
  if p_tardanza_id is null then
    raise exception 'p_tardanza_id es obligatorio' using errcode = '22023';
  end if;
  if p_autorizado is null then
    raise exception 'p_autorizado es obligatorio' using errcode = '22023';
  end if;

  select * into v_t
    from public.sinot_tardanzas
   where id = p_tardanza_id
     and empresa_id = v_empresa
   for update;

  if not found then
    raise exception 'Tardanza no encontrada en la empresa actual'
      using errcode = 'P0002';
  end if;
  if v_t.estado <> 'por_decidir' then
    raise exception 'La tardanza ya fue decidida o no está pendiente (estado: %)',
      v_t.estado
      using errcode = 'P0001';
  end if;
  if v_t.tramo <> 'fuera_de_hora' then
    raise exception 'La tardanza no es fuera de hora (tramo: %)', v_t.tramo
      using errcode = 'P0001';
  end if;

  v_antes := jsonb_build_object(
    'estado', v_t.estado,
    'tramo',  v_t.tramo,
    'vez',    v_t.vez,
    'accion', v_t.accion
  );

  if p_autorizado then
    -- La vez sale del mismo conteo que sinot_procesar: leve, grave y
    -- muy grave, vigentes o autorizadas, de la misma persona y periodo.
    select count(*) + 1
      into v_vez
      from public.sinot_tardanzas t
     where t.empresa_id = v_empresa
       and t.persona_id = v_t.persona_id
       and t.periodo = v_t.periodo
       and t.id <> v_t.id
       and t.estado in ('vigente', 'autorizada')
       and t.tramo in ('leve', 'grave', 'muy_grave');

    select r.accion
      into v_accion
      from public.sinot_reglas r
     where r.empresa_id = v_empresa
       and r.conducta = 'tardanza'
       and r.vez = least(v_vez, 4);

    update public.sinot_tardanzas
       set estado         = 'autorizada',
           tramo          = 'muy_grave',
           vez            = v_vez,
           accion         = coalesce(v_accion, 'memorandum'),
           motivo         = v_motivo,
           decidido_por   = auth.uid(),
           actualizado_en = now()
     where id = v_t.id;
  else
    update public.sinot_tardanzas
       set estado         = 'no_autorizada',
           accion         = 'inasistencia',
           vez            = null,
           motivo         = v_motivo,
           decidido_por   = auth.uid(),
           actualizado_en = now()
     where id = v_t.id;
  end if;

  -- Reasigna vez y acción de todo el periodo (incluye la fila decidida).
  perform public.sinot_recalcular_conteo(
    v_empresa, v_t.persona_id, v_t.periodo
  );

  select * into v_t
    from public.sinot_tardanzas
   where id = p_tardanza_id;

  select * into v_cfg
    from public.sinot_configuracion
   where empresa_id = v_empresa;

  -- Memorándum de la fila decidida cuando llegó a la tercera vez.
  if v_t.estado = 'autorizada' and coalesce(v_t.vez, 0) >= 3 then
    v_mem_id := public.sinot_generar_memorandum(v_empresa, v_t.id, true);

    select m.numero
      into v_mem_numero
      from public.sinot_memorandums m
     where m.id = v_mem_id;
  end if;

  -- Backfill: otras filas de la persona que subieron a vez 3 o más con
  -- la autorización y todavía no tienen su memorándum.
  for v_pend in
    select t.id
      from public.sinot_tardanzas t
     where t.empresa_id = v_empresa
       and t.persona_id = v_t.persona_id
       and t.periodo = v_t.periodo
       and t.vez >= 3
       and t.estado in ('vigente', 'autorizada')
       and not exists (
         select 1
           from public.sinot_memorandums m
          where m.empresa_id = v_empresa
            and m.persona_id = t.persona_id
            and m.periodo = t.periodo
            and m.numero_acumulado = t.vez
       )
     order by t.fecha
  loop
    perform public.sinot_generar_memorandum(v_empresa, v_pend.id, true);
  end loop;

  -- Aviso o advertencia de la fila decidida (vez 1 o 2). En vez 3 o
  -- más el mensaje lo crea el memorándum.
  if v_t.estado = 'autorizada'
     and coalesce(v_t.vez, 0) < 3
     and v_t.accion in ('aviso', 'advertencia') then
    select p.texto_plantilla
      into v_plantilla
      from public.sinot_plantillas p
     where p.empresa_id = v_empresa
       and p.tipo = v_t.accion;

    select coalesce(ap.nombre_corto, ap.nombre_mostrar), apc.telefono_whatsapp
      into v_nombre, v_telefono
      from public.asistencia_personas ap
      left join public.asistencia_personas_contacto apc
        on apc.persona_id = ap.id
       and apc.empresa_id = ap.empresa_id
     where ap.id = v_t.persona_id;

    v_msg_estado := case coalesce(v_cfg.modo_envio, 'revision')
                      when 'automatico' then 'por_enviar'
                      else 'por_aprobar'
                    end;

    if v_plantilla is not null and not exists (
      select 1
        from public.sinot_mensajes m
       where m.empresa_id = v_empresa
         and m.tardanza_id = v_t.id
         and m.tipo = v_t.accion
         and m.estado <> 'anulado'
    ) then
      insert into public.sinot_mensajes (
        empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor
      ) values (
        v_empresa,
        v_t.persona_id,
        v_t.id,
        v_t.accion,
        replace(
          replace(
            replace(
              replace(
                replace(
                  replace(
                    replace(v_plantilla, '{{nombre}}', coalesce(v_nombre, '')),
                    '{{fecha}}', v_t.fecha::text
                  ),
                  '{{hora}}', coalesce(to_char(v_t.hora_ingreso, 'HH24:MI'), '')
                ),
                '{{minutos}}', v_t.minutos::text
              ),
              '{{vez}}', coalesce(v_t.vez::text, '')
            ),
            '{{periodo}}', v_t.periodo
          ),
          '{{numero}}', ''
        ),
        v_telefono,
        v_msg_estado,
        v_cfg.proveedor_whatsapp
      );
    end if;
  end if;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_empresa,
    'sinot_tardanzas',
    v_t.id,
    'decidir_fuera_de_hora',
    v_antes,
    jsonb_build_object(
      'estado',        v_t.estado,
      'tramo',         v_t.tramo,
      'vez',           v_t.vez,
      'accion',        v_t.accion,
      'motivo',        v_t.motivo,
      'autorizado',    p_autorizado,
      'memorandum_id', v_mem_id
    ),
    auth.uid()
  );

  return jsonb_build_object(
    'ok',            true,
    'id',            v_t.id,
    'autorizado',    p_autorizado,
    'estado',        v_t.estado,
    'tramo',         v_t.tramo,
    'vez',           v_t.vez,
    'accion',        v_t.accion,
    'memorandum_id', v_mem_id,
    'numero',        v_mem_numero
  );
end;
$$;

revoke all on function public.sinot_decidir_fuera_de_hora(uuid, boolean, text)
  from public, anon;
grant execute on function public.sinot_decidir_fuera_de_hora(uuid, boolean, text)
  to authenticated;

-- ---------------------------------------------------------
-- 8. Registrar una novedad y reprocesar los días afectados
--    El alta va a asistencia_novedades (núcleo) desde una función
--    sinot_, sin triggers. Los CHECK de la tabla hacen la validación.
-- ---------------------------------------------------------
create or replace function public.sinot_novedad_registrar(
  p_persona_id   uuid,
  p_tipo         text,
  p_desde        date,
  p_hasta        date,
  p_hora_llegada time default null,
  p_hora_limite  time default null,
  p_detalle      text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa    uuid := public.sinot_empresa_actual();
  v_persona    public.asistencia_personas;
  v_dias       smallint[];
  v_detalle    text := nullif(btrim(coalesce(p_detalle, '')), '');
  v_novedad_id uuid;
  v_fecha      date;
  v_fechas     date[] := array[]::date[];
begin
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if not public.sinot_puede_operar() then
    raise exception 'Solo gerencia o coordinación registra novedades'
      using errcode = '42501';
  end if;
  if p_tipo is null or p_desde is null or p_hasta is null then
    raise exception 'p_tipo, p_desde y p_hasta son obligatorios'
      using errcode = '22023';
  end if;
  if p_hasta < p_desde then
    raise exception 'p_hasta no puede ser anterior a p_desde'
      using errcode = '22023';
  end if;
  if p_hasta - p_desde > 366 then
    raise exception 'El rango de la novedad no puede pasar de 366 días'
      using errcode = '22023';
  end if;

  if p_persona_id is not null then
    select * into v_persona
      from public.asistencia_personas
     where id = p_persona_id
       and empresa_id = v_empresa;

    if not found then
      raise exception 'La persona no pertenece a la empresa actual'
        using errcode = 'P0002';
    end if;
  end if;

  insert into public.asistencia_novedades (
    empresa_id, persona_id, tipo, desde, hasta,
    hora_llegada, hora_limite, detalle
  ) values (
    v_empresa, p_persona_id, p_tipo, p_desde, p_hasta,
    p_hora_llegada, p_hora_limite, v_detalle
  )
  returning id into v_novedad_id;

  -- Días laborables de la persona; para un feriado, los de la empresa.
  select coalesce(p.dias_laborables, c.dias_laborables)
    into v_dias
    from public.asistencia_personas p
    join public.asistencia_configuracion c
      on c.empresa_id = p.empresa_id
   where p.id = p_persona_id
     and p.empresa_id = v_empresa;

  if v_dias is null then
    select dias_laborables
      into v_dias
      from public.asistencia_configuracion
     where empresa_id = v_empresa;
  end if;
  v_dias := coalesce(v_dias, '{1,2,3,4,5,6}'::smallint[]);

  for v_fecha in
    select d::date
      from generate_series(
             p_desde::timestamp, p_hasta::timestamp, interval '1 day'
           ) as g(d)
     where extract(isodow from d)::smallint = any (v_dias)
     order by 1
  loop
    perform public.sinot_procesar(v_empresa, v_fecha);
    v_fechas := array_append(v_fechas, v_fecha);
  end loop;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_empresa,
    'asistencia_novedades',
    v_novedad_id,
    'sinot_novedad_registrar',
    null,
    jsonb_build_object(
      'persona_id', p_persona_id,
      'tipo',       p_tipo,
      'desde',      p_desde,
      'hasta',      p_hasta,
      'fechas',     to_jsonb(v_fechas)
    ),
    auth.uid()
  );

  return jsonb_build_object(
    'ok',                true,
    'id',                v_novedad_id,
    'persona_id',        p_persona_id,
    'tipo',              p_tipo,
    'desde',             p_desde,
    'hasta',             p_hasta,
    'fechas_procesadas', to_jsonb(v_fechas)
  );
end;
$$;

revoke all on function public.sinot_novedad_registrar(uuid, text, date, date, time, time, text)
  from public, anon;
grant execute on function public.sinot_novedad_registrar(uuid, text, date, date, time, time, text)
  to authenticated;

-- ---------------------------------------------------------
-- 9. Borrar una novedad y reprocesar los días que cubría
--    Al reprocesar, sinot_procesar revive la tardanza que había
--    quedado anulada por esa novedad.
-- ---------------------------------------------------------
create or replace function public.sinot_novedad_borrar(p_novedad_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.sinot_empresa_actual();
  v_novedad public.asistencia_novedades;
  v_dias    smallint[];
  v_fecha   date;
  v_fechas  date[] := array[]::date[];
begin
  if v_empresa is null then
    raise exception 'No hay una empresa activa para el usuario'
      using errcode = '42501';
  end if;
  if not public.sinot_puede_operar() then
    raise exception 'Solo gerencia o coordinación borra novedades'
      using errcode = '42501';
  end if;
  if p_novedad_id is null then
    raise exception 'p_novedad_id es obligatorio' using errcode = '22023';
  end if;

  select * into v_novedad
    from public.asistencia_novedades
   where id = p_novedad_id
     and empresa_id = v_empresa
   for update;

  if not found then
    raise exception 'Novedad no encontrada en la empresa actual'
      using errcode = 'P0002';
  end if;

  delete from public.asistencia_novedades
   where id = p_novedad_id;

  select coalesce(p.dias_laborables, c.dias_laborables)
    into v_dias
    from public.asistencia_personas p
    join public.asistencia_configuracion c
      on c.empresa_id = p.empresa_id
   where p.id = v_novedad.persona_id
     and p.empresa_id = v_empresa;

  if v_dias is null then
    select dias_laborables
      into v_dias
      from public.asistencia_configuracion
     where empresa_id = v_empresa;
  end if;
  v_dias := coalesce(v_dias, '{1,2,3,4,5,6}'::smallint[]);

  for v_fecha in
    select d::date
      from generate_series(
             v_novedad.desde::timestamp, v_novedad.hasta::timestamp, interval '1 day'
           ) as g(d)
     where extract(isodow from d)::smallint = any (v_dias)
     order by 1
  loop
    perform public.sinot_procesar(v_empresa, v_fecha);
    v_fechas := array_append(v_fechas, v_fecha);
  end loop;

  insert into public.sinot_eventos (
    empresa_id, tabla, registro_id, accion, antes, despues, usuario_id
  ) values (
    v_empresa,
    'asistencia_novedades',
    p_novedad_id,
    'sinot_novedad_borrar',
    jsonb_build_object(
      'persona_id', v_novedad.persona_id,
      'tipo',       v_novedad.tipo,
      'desde',      v_novedad.desde,
      'hasta',      v_novedad.hasta
    ),
    jsonb_build_object('fechas', to_jsonb(v_fechas)),
    auth.uid()
  );

  return jsonb_build_object(
    'ok',                true,
    'id',                p_novedad_id,
    'persona_id',        v_novedad.persona_id,
    'tipo',              v_novedad.tipo,
    'desde',             v_novedad.desde,
    'hasta',             v_novedad.hasta,
    'fechas_procesadas', to_jsonb(v_fechas)
  );
end;
$$;

revoke all on function public.sinot_novedad_borrar(uuid) from public, anon;
grant execute on function public.sinot_novedad_borrar(uuid) to authenticated;
