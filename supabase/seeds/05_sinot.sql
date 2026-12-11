-- Seed ficticio SINOT Sprint 1 (T06/T08)
-- Solo datos ficticios: personas de prueba, marcaciones y novedades.
-- Las tardanzas, mensajes y memorandums NO se insertan a mano: al final se
-- llama a public.sinot_procesar con las reglas de asistencia de la empresa.
-- Horario asumido (zona America/Lima, como el resto del nucleo asistencia_*):
-- entrada 08:45, tolerancia 5 (a tiempo hasta 08:50:59), leve hasta 15,
-- grave hasta 45, muy grave hasta 60, ingreso hasta 12:00 y limite en
-- cliente 09:30. Dias laborables: lunes a sabado.
-- Se puede ejecutar varias veces sin duplicar.

do $$
declare
  v_empresa_id uuid;
  v_fecha      date;
begin
  select id into v_empresa_id
    from public.empresas
   where nombre = 'RP Tech Demo'
   limit 1;

  if v_empresa_id is null then
    raise notice 'SINOT: no existe la empresa RP Tech Demo; se omite el seed.';
    return;
  end if;

  -- ---------------------------------------------------------
  -- 1. Horario de la empresa
  -- ---------------------------------------------------------
  -- Se fija explicitamente para que las marcaciones de prueba produzcan
  -- siempre los mismos minutos, sin depender de ediciones locales previas.
  insert into public.asistencia_configuracion (
    empresa_id, hora_entrada, tolerancia_minutos, ingreso_hasta,
    dias_laborables, limite_en_cliente, leve_hasta, grave_hasta, muy_grave_hasta
  ) values (
    v_empresa_id, '08:45', 5, '12:00', '{1,2,3,4,5,6}', '09:30', 15, 45, 60
  )
  on conflict (empresa_id) do update set
    hora_entrada       = excluded.hora_entrada,
    tolerancia_minutos = excluded.tolerancia_minutos,
    ingreso_hasta      = excluded.ingreso_hasta,
    dias_laborables    = excluded.dias_laborables,
    limite_en_cliente  = excluded.limite_en_cliente,
    leve_hasta         = excluded.leve_hasta,
    grave_hasta        = excluded.grave_hasta,
    muy_grave_hasta    = excluded.muy_grave_hasta;

  -- ---------------------------------------------------------
  -- 2. Configuracion SINOT de la empresa
  -- ---------------------------------------------------------
  insert into public.sinot_configuracion (
    empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
  ) values (
    v_empresa_id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
  ) on conflict (empresa_id) do nothing;

  insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento) values
    (v_empresa_id, 'tardanza', 1, 'aviso', 0),
    (v_empresa_id, 'tardanza', 2, 'advertencia', 0),
    (v_empresa_id, 'tardanza', 3, 'memorandum', 0),
    (v_empresa_id, 'tardanza', 4, 'memorandum', 1)
  on conflict (empresa_id, conducta, vez) do nothing;

  -- Variables que reemplaza sinot_procesar: nombre, fecha, hora, minutos,
  -- vez, periodo y numero. Cualquier otra queda literal en el mensaje.
  insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla) values
    (v_empresa_id, 'aviso',
     'Hola {{nombre}}, registramos tu ingreso el {{fecha}} a las {{hora}} con {{minutos}} minutos de tardanza. Es tu {{vez}} tardanza del periodo {{periodo}}.'),
    (v_empresa_id, 'advertencia',
     'Hola {{nombre}}, el {{fecha}} ingresaste a las {{hora}} con {{minutos}} minutos de tardanza. Es tu {{vez}} tardanza del periodo {{periodo}}; evita acumular una tercera.'),
    (v_empresa_id, 'memorandum',
     'Hola {{nombre}}, por acumular {{vez}} tardanzas en el periodo {{periodo}} se genero el memorandum {{numero}}, correspondiente al ingreso del {{fecha}} a las {{hora}} ({{minutos}} minutos).'),
    (v_empresa_id, 'correccion',
     'Hola {{nombre}}, dejamos sin efecto el registro del {{fecha}} tras la revision de asistencia.')
  on conflict (empresa_id, tipo) do nothing;

  -- ---------------------------------------------------------
  -- 3. Doce personas ficticias (huellero 301 a 312)
  -- ---------------------------------------------------------
  insert into public.asistencia_personas (
    empresa_id, nombre_mostrar, nombre_corto, nombre_huellero, codigo_huellero,
    area, cargo, equipo_tecnico, desde, estado, aplica_reglamento
  ) values
    (v_empresa_id, 'Persona Prueba 301', 'Prueba 301', 'Huellero 301', '301', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 302', 'Prueba 302', 'Huellero 302', '302', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 303', 'Prueba 303', 'Huellero 303', '303', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 304', 'Prueba 304', 'Huellero 304', '304', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 305', 'Prueba 305', 'Huellero 305', '305', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 306', 'Prueba 306', 'Huellero 306', '306', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 307', 'Prueba 307', 'Huellero 307', '307', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 308', 'Prueba 308', 'Huellero 308', '308', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 309', 'Prueba 309', 'Huellero 309', '309', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 310', 'Prueba 310', 'Huellero 310', '310', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 311', 'Prueba 311', 'Huellero 311', '311', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', true),
    (v_empresa_id, 'Persona Prueba 312', 'Prueba 312', 'Huellero 312', '312', 'por_confirmar', 'Personal de prueba', false, '2026-11-01', 'activa', false)
  on conflict (empresa_id, codigo_huellero) do nothing;

  -- ---------------------------------------------------------
  -- 4. Contactos de WhatsApp (la 312 queda sin telefono)
  -- ---------------------------------------------------------
  insert into public.asistencia_personas_contacto (
    persona_id, empresa_id, telefono_whatsapp
  )
  select p.id, v_empresa_id, '+51900000' || p.codigo_huellero
    from public.asistencia_personas p
   where p.empresa_id = v_empresa_id
     and p.codigo_huellero between '301' and '311'
  on conflict (persona_id) do nothing;

  -- ---------------------------------------------------------
  -- 5. Marcaciones (3 semanas de lunes a sabado: 2026-11-16 a 2026-12-05)
  -- ---------------------------------------------------------
  -- Casos limite de la semana 1 y repeticiones tardias de las semanas 2 y 3.
  insert into public.asistencia_marcaciones (
    empresa_id, persona_id, fecha, hora, origen, id_externo
  )
  select v_empresa_id,
         p.id,
         v.fecha,
         v.hora,
         'huellero',
         'SEED-' || v.codigo || '-' || to_char(v.fecha, 'YYYY-MM-DD') || '-1'
    from (values
      -- Semana 1 (2026-11-16, lunes)
      ('301', date '2026-11-16', time '08:48'),     -- a tiempo
      ('302', date '2026-11-16', time '08:50:59'),  -- a tiempo, limite de tolerancia
      ('303', date '2026-11-16', time '08:51'),     -- leve +6
      ('304', date '2026-11-16', time '09:00:59'),  -- leve +15, limite
      ('305', date '2026-11-16', time '09:01'),     -- grave +16
      ('306', date '2026-11-16', time '09:30:59'),  -- grave +45, limite
      ('307', date '2026-11-16', time '09:45:59'),  -- muy grave +60, limite
      ('308', date '2026-11-16', time '09:46'),     -- fuera de hora +61
      ('309', date '2026-11-16', time '16:22'),     -- sin marcacion de ingreso
      ('310', date '2026-11-16', time '09:40'),     -- ingreso en cliente
      ('311', date '2026-11-16', time '09:20'),     -- permiso justificado
      ('312', date '2026-11-16', time '08:55'),     -- no aplica reglamento
      -- Semana 2 (escalada de vez dentro de noviembre)
      ('303', date '2026-11-23', time '08:58'),     -- leve +13, vez 2
      ('304', date '2026-11-24', time '09:03'),     -- grave +18, vez 2
      ('305', date '2026-11-25', time '09:10'),     -- grave +25, vez 2
      ('307', date '2026-11-26', time '09:44'),     -- muy grave +59, vez 2
      -- Semana 3
      ('303', date '2026-11-30', time '08:57'),     -- leve +12, vez 3: memorandum
      ('303', date '2026-12-01', time '08:52'),     -- leve +7, periodo 2026-12: vez 1
      ('305', date '2026-12-01', time '09:04'),     -- grave +19, periodo 2026-12: vez 1
      ('304', date '2026-12-02', time '08:56'),     -- leve +11, periodo 2026-12: vez 1
      ('307', date '2026-12-03', time '09:43')      -- muy grave +58, periodo 2026-12: vez 1
    ) as v(codigo, fecha, hora)
    join public.asistencia_personas p
      on p.empresa_id = v_empresa_id
     and p.codigo_huellero = v.codigo
  on conflict do nothing;

  -- Resto del personal y de los dias: ingreso a tiempo 08:47.
  insert into public.asistencia_marcaciones (
    empresa_id, persona_id, fecha, hora, origen, id_externo
  )
  select v_empresa_id,
         p.id,
         d::date,
         time '08:47',
         'huellero',
         'SEED-' || p.codigo_huellero || '-' || to_char(d, 'YYYY-MM-DD') || '-1'
    from public.asistencia_personas p
    cross join generate_series(
      date '2026-11-16', date '2026-12-05', interval '1 day'
    ) as d
   where p.empresa_id = v_empresa_id
     and p.codigo_huellero between '301' and '312'
     and extract(isodow from d) between 1 and 6
     and not exists (
       select 1
         from public.asistencia_marcaciones m
        where m.empresa_id = v_empresa_id
          and m.persona_id = p.id
          and m.fecha = d::date
     )
  on conflict do nothing;

  -- ---------------------------------------------------------
  -- 6. Novedades de los casos limite (solo la fecha del caso)
  -- ---------------------------------------------------------
  insert into public.asistencia_novedades (
    empresa_id, persona_id, tipo, desde, hasta, hora_llegada, hora_limite, detalle
  )
  select v_empresa_id, p.id, 'ingreso_en_cliente',
         date '2026-11-16', date '2026-11-16',
         time '09:40', time '09:30',
         'Visita programada en sede de cliente'
    from public.asistencia_personas p
   where p.empresa_id = v_empresa_id
     and p.codigo_huellero = '310'
     and not exists (
       select 1 from public.asistencia_novedades n
        where n.empresa_id = v_empresa_id
          and n.persona_id = p.id
          and n.tipo = 'ingreso_en_cliente'
          and n.desde = date '2026-11-16'
     );

  insert into public.asistencia_novedades (
    empresa_id, persona_id, tipo, desde, hasta, detalle
  )
  select v_empresa_id, p.id, 'permiso',
         date '2026-11-16', date '2026-11-16',
         'Permiso personal'
    from public.asistencia_personas p
   where p.empresa_id = v_empresa_id
     and p.codigo_huellero = '311'
     and not exists (
       select 1 from public.asistencia_novedades n
        where n.empresa_id = v_empresa_id
          and n.persona_id = p.id
          and n.tipo = 'permiso'
          and n.desde = date '2026-11-16'
     );

  -- ---------------------------------------------------------
  -- 7. Procesar las fechas sembradas (18 dias habiles)
  -- ---------------------------------------------------------
  -- Las tardanzas se derivan de la regla: no se insertan a mano.
  -- Si la empresa no tiene sinot_configuracion, sinot_procesar falla y el
  -- seed continua con la fecha siguiente.
  for v_fecha in
    select d::date
      from generate_series(
        date '2026-11-16', date '2026-12-05', interval '1 day'
      ) as d
     where extract(isodow from d) between 1 and 6
     order by 1
  loop
    begin
      perform public.sinot_procesar(v_empresa_id, v_fecha);
    exception when others then
      raise notice 'SINOT: no se pudo procesar % (%): %',
        v_fecha, sqlstate, sqlerrm;
    end;
  end loop;
end $$;
