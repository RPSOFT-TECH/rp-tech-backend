-- ============================================================================
-- Reversión de 20261217100008_sinot_correcciones.sql (Paso 1 de 4)
-- Referencia del estado anterior: origin/main (20261217100001..03) y 20261217100006.
-- NO elimina tablas, filas, marcaciones, memorándums ni columnas preexistentes.
-- Ejecutar dentro de una ventana de mantenimiento con respaldo previo.
-- ============================================================================

begin;

-- 1. Eliminar únicamente índices introducidos por 20261217100008
drop index if exists public.sinot_tardanzas_persona_periodo_idx;
drop index if exists public.sinot_mensajes_tardanza_idx;
drop index if exists public.sinot_detalle_tardanza_idx;

-- 2. Eliminar únicamente constraints FK introducidos por 20261217100008
alter table public.sinot_configuracion      drop constraint if exists sinot_configuracion_empresa_fk;
alter table public.sinot_reglas             drop constraint if exists sinot_reglas_empresa_fk;
alter table public.sinot_plantillas         drop constraint if exists sinot_plantillas_empresa_fk;
alter table public.sinot_tardanzas          drop constraint if exists sinot_tardanzas_empresa_fk,
                                            drop constraint if exists sinot_tardanzas_persona_fk,
                                            drop constraint if exists sinot_tardanzas_decidido_por_fk;
alter table public.sinot_memorandums        drop constraint if exists sinot_memorandums_empresa_fk,
                                            drop constraint if exists sinot_memorandums_persona_fk,
                                            drop constraint if exists sinot_memorandums_validado_por_fk,
                                            drop constraint if exists sinot_memorandums_resultado_por_fk;
alter table public.sinot_mensajes           drop constraint if exists sinot_mensajes_empresa_fk,
                                            drop constraint if exists sinot_mensajes_persona_fk,
                                            drop constraint if exists sinot_mensajes_enviado_por_fk;
alter table public.sinot_memorandum_detalle drop constraint if exists sinot_memorandum_detalle_empresa_fk;
alter table public.sinot_eventos            drop constraint if exists sinot_eventos_empresa_fk;

-- 3. Eliminar funciones nuevas creadas exclusivamente en 20261217100008
drop function if exists public.sinot_reprocesar(date);
drop function if exists public.sinot_decidir(uuid, boolean, text);
drop function if exists public.sinot_anular_tardanza(uuid, text);
drop function if exists public.sinot_acciones_tardanza(uuid);
drop function if exists public.sinot_conteo(uuid, uuid, text);
drop function if exists public.sinot_periodo(text, date);
drop function if exists public.sinot_tramo_texto(text);
drop function if exists public.sinot_texto(text, jsonb);
drop function if exists public.sinot_preparar_empresa(uuid);

-- 4. Restaurar public.sinot_procesar(uuid, date) original desde origin/main (20261217100001)
--    Nota: sinot_recalcular_conteo y sinot_memorandum_datos se restauran a origin/main
--    en el Paso 3 (03_revertir_20261217100006_sinot_mejoras_memorandum.sql).
-- Migración SINOT Sprint 1 (T08): función public.sinot_procesar(p_empresa_id, p_fecha)
-- Reglas:
--   - SECURITY DEFINER + SET search_path = ''
--   - Solo lectura sobre tablas de asistencia_*; escritura aislada en sinot_*
--   - Respeta decisiones manuales (autorizada, no_autorizada, anulada)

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
    elsif v_rec.tramo = 'muy_grave' then
      v_estado := 'por_decidir';
      v_accion := 'por_decidir';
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
         and t.estado = 'vigente'
         and t.tramo in ('leve', 'grave');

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
          estado         = excluded.estado,
          actualizado_en = now()
      where public.sinot_tardanzas.estado in ('vigente', 'por_decidir')
    returning id into v_tardanza_id;

    if v_tardanza_id is null then
      v_total_omitidas := v_total_omitidas + 1;
      continue;
    end if;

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
      'mensajes_creados', v_total_mensajes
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
    'mensajes_creados', v_total_mensajes
  );
end;
$$;

revoke all on function public.sinot_procesar(uuid, date) from public, anon, authenticated;
grant execute on function public.sinot_procesar(uuid, date) to service_role;


commit;
