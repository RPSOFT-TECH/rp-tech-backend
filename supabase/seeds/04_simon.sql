-- =========================================================
-- SIMON-S2-T02: datos de prueba del módulo SIMON. TODOS FICTICIOS.
-- Nunca van aquí nombres reales del personal, marcaciones ni clientes.
--
-- - Configuración inicial de cada empresa (TV-SALA-01 y sus 4 vistas).
-- - Usuario de la TV: tv-sala@simon.local (rol pantalla), contraseña de desarrollo.
-- - 15 personas: 5 del equipo técnico, 2 por revisar (del huellero).
-- - Marcaciones de 5 semanas hasta ayer, con los casos límite de la
--   sección "Reglas de asistencia" en días fijos de la semana pasada.
-- - Novedades de cada tipo y 12 servicios manuales en todos los estados.
-- Se puede ejecutar varias veces sin duplicar.
-- =========================================================
select public.simon_preparar_empresa(e.id) from public.empresas e;

do $$
declare
  v_rp     uuid := (select id from public.empresas where nombre = 'RP Tech Demo');
  v_hoy    date := (now() at time zone 'America/Lima')::date;
  -- Lunes de la semana pasada: los casos límite van de lunes a sábado de esa semana.
  v_lun    date := date_trunc('week', (now() at time zone 'America/Lima')::date)::date - 7;
  v_tv     uuid;
  p        record;
  d        date;
  n        integer;
begin
  if v_rp is null or exists (select 1 from public.asistencia_personas where empresa_id = v_rp) then
    return;
  end if;

  -- Usuario de la TV (rol pantalla).
  select id into v_tv from auth.users where email = 'tv-sala@simon.local';
  if v_tv is null then
    v_tv := gen_random_uuid();
    insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                            raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                            confirmation_token, email_change, email_change_token_new, recovery_token)
    values ('00000000-0000-0000-0000-000000000000', v_tv, 'authenticated', 'authenticated',
            'tv-sala@simon.local', extensions.crypt('Rptech2026!', extensions.gen_salt('bf')), now(),
            jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'empresa_id', v_rp),
            jsonb_build_object('nombre_completo', 'Televisor Sala Soporte'), now(), now(), '', '', '', '');
    insert into auth.identities (id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), v_tv, v_tv::text,
            jsonb_build_object('sub', v_tv::text, 'email', 'tv-sala@simon.local', 'email_verified', true),
            'email', now(), now(), now());
    insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
    values (v_rp, v_tv, (select id from public.roles where codigo = 'pantalla'), v_hoy - 30);
    update public.perfiles set debe_cambiar_clave = false where id = v_tv;
  end if;
  update public.simon_pantallas set usuario_id = v_tv where empresa_id = v_rp and codigo = 'TV-SALA-01';

  -- 15 personas ficticias. Dos técnicos enlazados a sus perfiles de RP-TECH.
  insert into public.asistencia_personas
    (empresa_id, nombre_mostrar, nombre_corto, nombre_huellero, codigo_huellero, perfil_id, area, cargo, equipo_tecnico, desde, estado)
  values
    (v_rp, 'Tomás Técnico',    'Tomás',   'TECNICO/TOMAS',    '101', (select id from auth.users where email = 'tecnico1@rptech.test'), 'soporte_tecnico', 'Técnico de campo', true, v_hoy - 400, 'activa'),
    (v_rp, 'Teresa Técnica',   'Teresa',  'TECNICA/TERESA',   '102', (select id from auth.users where email = 'tecnico2@rptech.test'), 'soporte_tecnico', 'Técnica de campo', true, v_hoy - 400, 'activa'),
    (v_rp, 'Mateo Quispe',     'Mateo',   'QUISPE/MATEO',     '103', null, 'soporte_tecnico', 'Técnico de taller', true,  v_hoy - 300, 'activa'),
    (v_rp, 'Valeria Rojas',    'Valeria', 'ROJAS/VALERIA',    '104', null, 'soporte_tecnico', 'Técnica remota',    true,  v_hoy - 300, 'activa'),
    (v_rp, 'Lucas Paredes',    'Lucas',   'PAREDES/LUCAS',    '105', null, 'soporte_tecnico', 'Técnico de campo',  true,  v_hoy - 200, 'activa'),
    (v_rp, 'Camila Vargas',    'Camila',  'VARGAS/CAMILA',    '201', null, 'administracion',  'Asistente',         false, v_hoy - 500, 'activa'),
    (v_rp, 'Diego Salazar',    'Diego',   'SALAZAR/DIEGO',    '202', null, 'ventas',          'Asesor comercial',  false, v_hoy - 500, 'activa'),
    (v_rp, 'Sofía Mendoza',    'Sofía',   'MENDOZA/SOFIA',    '203', null, 'ventas',          'Asesora comercial', false, v_hoy - 500, 'activa'),
    (v_rp, 'Nicolás Castro',   'Nicolás', 'CASTRO/NICOLAS',   '204', null, 'administracion',  'Contabilidad',      false, v_hoy - 500, 'activa'),
    (v_rp, 'Lucía Herrera',    'Lucía',   'HERRERA/LUCIA',    '205', null, 'administracion',  'Logística',         false, v_hoy - 500, 'activa'),
    (v_rp, 'Sebastián Flores', 'Sebas',   'FLORES/SEBASTIAN', '206', null, 'otra',            'Almacén',           false, v_hoy - 500, 'activa'),
    (v_rp, 'Elena Medina',     'Elena',   'MEDINA/ELENA',     '207', null, 'administracion',  'Recepción',         false, v_hoy - 500, 'activa'),
    -- Ingresó el miércoles de la semana pasada: lunes y martes no le aplican.
    (v_rp, 'Andrea Ríos',      'Andrea',  'RIOS/ANDREA',      '208', null, 'ventas',          'Asesora comercial', false, v_lun + 2,   'activa'),
    -- Del huellero, sin confirmar: no aparecen en las vistas hasta que se confirman.
    (v_rp, 'Rosa Quispe',      'Rosa',    'QUISPE/ROSA',      '901', null, 'por_confirmar',   null,                false, null,        'por_revisar'),
    (v_rp, 'Jorge Huamán',     'Jorge',   'HUAMAN/JORGE',     '902', null, 'por_confirmar',   null,                false, null,        'por_revisar');

  insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
  select id, v_rp, '9870000' || right(codigo_huellero, 2) from public.asistencia_personas
  where empresa_id = v_rp and codigo_huellero in ('101', '102', '103');

  -- Marcaciones de 5 semanas hasta ayer (lunes a sábado), sin los días de los
  -- casos límite (semana pasada, personas 101 a 105 y 201 a 204).
  -- Hora "pseudoaleatoria" fija por persona y día; algunos días sin registro
  -- y una salida de refrigerio a las 13:xx que no cuenta como ingreso.
  for p in select id, codigo_huellero, desde from public.asistencia_personas where empresa_id = v_rp loop
    for d in select g::date from generate_series(v_hoy - 35, v_hoy - 1, interval '1 day') g loop
      continue when extract(isodow from d) = 7;
      continue when p.desde is not null and d < p.desde;
      continue when d between v_lun and v_lun + 5
                and p.codigo_huellero in ('101', '102', '103', '104', '105', '201', '202', '203', '204');
      n := abs(hashtext(p.codigo_huellero || d::text)) % 100;
      continue when n < 4;  -- sin registro
      insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, id_externo, registrado_por)
      values (v_rp, p.id, d,
              case when n < 80 then time '08:20' + make_interval(mins => n % 30, secs => n % 60)  -- a tiempo
                   else time '08:51' + make_interval(mins => n % 25, secs => n % 50) end,         -- tardanza
              'huellero', 'BT-' || p.codigo_huellero || '-' || to_char(d, 'YYYYMMDD') || '-1', null);
      if n % 3 = 0 then
        insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, id_externo, registrado_por)
        values (v_rp, p.id, d, time '13:00' + make_interval(mins => n % 20), 'huellero',
                'BT-' || p.codigo_huellero || '-' || to_char(d, 'YYYYMMDD') || '-2', null);
      end if;
    end loop;
  end loop;

  -- Casos límite (semana pasada). persona(código) -> marcaciones.
  insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, registrado_por)
  select v_rp, (select id from public.asistencia_personas where empresa_id = v_rp and codigo_huellero = x.cod), v_lun + x.dia, x.hora::time, x.origen, null
  from (values
    ('101', 0, '08:50:59', 'huellero'),  -- a tiempo (último segundo)
    ('102', 0, '08:51:00', 'huellero'),  -- tardanza +6
    ('103', 0, '10:08:00', 'huellero'),  -- tardanza +83
    ('104', 0, '08:40:00', 'huellero'),  -- dos marcaciones: ingreso 08:40
    ('104', 0, '08:41:00', 'huellero'),
    ('105', 0, '13:02:00', 'huellero'),  -- solo después de las 12:00: sin registro
    ('201', 0, '09:00:59', 'huellero'),  -- +15 leve
    ('202', 0, '09:01:00', 'huellero'),  -- +16 grave
    ('203', 0, '09:45:59', 'huellero'),  -- +60 muy grave
    ('204', 0, '09:46:00', 'huellero'),  -- +61 fuera de hora
    ('102', 1, '08:47:00', 'manual'),    -- falta registrada y marcación: a tiempo
    ('103', 1, '09:30:00', 'huellero'),  -- vacaciones y marcación: no aplica
    ('104', 2, '09:20:00', 'manual'),    -- ingreso en cliente, a tiempo
    ('105', 2, '09:40:00', 'manual')     -- ingreso en cliente, tardanza +10
  ) as x(cod, dia, hora, origen);
  -- El resto de esa semana, a tiempo (08:35), salvo los días con caso límite
  -- o novedad: 101 martes (falta sin marcación), 102 martes, 103 martes a
  -- jueves (vacaciones), 104 y 105 miércoles (ingreso en cliente).
  insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, registrado_por)
  select v_rp, p2.id, v_lun + dia, '08:35', 'huellero', null
  from public.asistencia_personas p2, generate_series(1, 5) dia
  where p2.empresa_id = v_rp
    and p2.codigo_huellero in ('101', '102', '103', '104', '105', '201', '202', '203', '204')
    and (p2.codigo_huellero, dia) not in (('101', 1), ('102', 1), ('103', 1), ('103', 2), ('103', 3), ('104', 2), ('105', 2));

  -- Novedades de cada tipo.
  insert into public.asistencia_novedades (empresa_id, persona_id, tipo, desde, hasta, hora_llegada, hora_limite, detalle, registrado_por)
  select v_rp, (select id from public.asistencia_personas where empresa_id = v_rp and codigo_huellero = x.cod),
         x.tipo, v_lun + x.d1, v_lun + x.d2, x.llegada::time, x.limite::time, x.detalle, null
  from (values
    ('101', 'falta',              1, 1, null,    null,    null),
    ('102', 'falta',              1, 1, null,    null,    'Marcó igual: el formulario avisa la contradicción'),
    ('103', 'vacaciones',         1, 3, null,    null,    null),
    ('201', 'permiso',            0, 0, null,    null,    'Cita médica'),
    ('205', 'licencia',           0, 5, null,    null,    'Licencia por maternidad'),
    ('104', 'ingreso_en_cliente', 2, 2, '09:20', null,    'Cliente en Gamarra'),
    ('105', 'ingreso_en_cliente', 2, 2, '09:40', '09:30', 'Cliente en Ate')
  ) as x(cod, tipo, d1, d2, llegada, limite, detalle);
  -- Feriado de toda la empresa: jueves de hace dos semanas.
  insert into public.asistencia_novedades (empresa_id, persona_id, tipo, desde, hasta, detalle, registrado_por)
  values (v_rp, null, 'feriado', v_lun - 4, v_lun - 4, 'Feriado de prueba', null);

  -- 12 servicios manuales en todos los estados (hoy, salvo dos de otro día).
  insert into public.simon_servicios_manuales
    (empresa_id, fecha, hora, cliente_id, cliente_texto, tipo_servicio_id, linea_id, modalidad_id,
     tecnico_id, prioridad, estado, motivo_espera_id, posventa_pendiente, registrado_por)
  select v_rp, v_hoy + x.dia, x.hora::time,
         case when x.registrado then (select id from public.clientes where empresa_id = v_rp order by razon_social offset x.n limit 1) end,
         case when x.registrado then null else x.cliente end,
         (select id from public.tipos_servicio where empresa_id = v_rp and nombre = x.tipo),
         (select id from public.lineas_maquina where empresa_id = v_rp and nombre = x.linea),
         (select id from public.modalidades where empresa_id = v_rp order by orden offset x.modalidad limit 1),
         (select id from public.asistencia_personas where empresa_id = v_rp and codigo_huellero = x.tec),
         x.prioridad, x.estado,
         case when x.estado = 'en_espera' then (select id from public.motivos_espera where empresa_id = v_rp order by orden limit 1) end,
         x.posventa, null
  from (values
    (1,  0, '08:00', true,  null,                    'Mantenimiento general',    'DTF',          0, '101', 'normal',  'terminado',  true),
    (2,  0, '09:00', true,  null,                    'Inspección y diagnóstico', 'Sublimación',  0, '102', 'urgente', 'atendiendo', false),
    (3,  0, '10:00', false, 'Estampados Lucero',     'Perfilación de color',     'DTF',          1, '104', 'normal',  'programado', false),
    (4,  0, '11:00', true,  null,                    'Instalación',              'UV cama plana',0, '103', 'normal',  'programado', false),
    (5,  0, null,    false, 'Textiles Arcoíris',     'Perfilación de color',     'DTF',          2, null,  'normal',  'programado', false),
    (6,  0, null,    false, 'Confecciones Andinas',  'Mantenimiento general',    'Calandra',     0, null,  'urgente', 'programado', false),
    (7,  0, '12:00', true,  null,                    'Inspección y diagnóstico', 'Ecosolvente',  1, '105', 'normal',  'en_espera',  false),
    (8,  0, '14:00', true,  null,                    'Entrenamiento técnico',    'DTF UV',       0, '101', 'normal',  'programado', false),
    (9,  0, '15:00', true,  null,                    'Mantenimiento general',    'Sublimación',  0, '102', 'normal',  'programado', false),
    (10, 0, '16:30', false, 'Gráfica Sol',           'Inspección y diagnóstico', 'Láser textil', 2, '104', 'normal',  'terminado',  false),
    (11, -1, '10:00', true, null,                    'Mantenimiento general',    'DTF',          0, '103', 'normal',  'terminado',  true),
    (12, 1, '09:30', true,  null,                    'Instalación',              'Sublimación',  0, '105', 'normal',  'programado', false)
  ) as x(n, dia, hora, registrado, cliente, tipo, linea, modalidad, tec, prioridad, estado, posventa);
end;
$$;
