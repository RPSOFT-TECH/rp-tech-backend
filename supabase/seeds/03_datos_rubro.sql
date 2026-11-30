-- =========================================================
-- RPT-S4-T04: datos de prueba del rubro.
--
-- 10 empresas, 15 equipos del catálogo de modelos y 20 casos con sus
-- reportes. El contenido técnico (fallas, procedimientos, conclusiones,
-- recomendaciones) está adaptado de reportes reales del talonario
-- digitalizados por SIREP. Las empresas, contactos, teléfonos, RUC,
-- direcciones y números de serie son inventados: no hay datos de
-- clientes reales.
--
-- Los casos se crean con las funciones del flujo (programar_visita,
-- registrar_llegada, cerrar_reporte) para que cumplan las mismas reglas
-- que en la aplicación. Solo para la base local y la de pruebas.
--
-- Se agrega a los datos de ejemplo de 02_clientes_equipos.sql en lugar de
-- reemplazarlos porque las pruebas de la base usan algunos de ellos.
-- =========================================================

do $$
declare
  v_emp       uuid := (select id from public.empresas where nombre = 'RP Tech Demo');
  v_coord     uuid := (select id from auth.users where email = 'coordinador@rptech.test');
  v_tec       uuid[] := array[(select id from auth.users where email = 'tecnico1@rptech.test'),
                              (select id from auth.users where email = 'tecnico2@rptech.test')];
  v_hoy       date := (now() at time zone 'America/Lima')::date;
  v_cliente   uuid;
  v_caso      uuid;
  v_rep       uuid;
  v_tecnico   uuid;
  i           integer;
  c           record;
  e           record;
  k           record;
begin
  if v_emp is null or v_coord is null or exists (select 1 from public.clientes where ruc = '20777000001') then
    return; -- sin los usuarios de prueba o ya cargado
  end if;

  -- -------------------------------------------------------
  -- 1. Empresas (clientes), su local y su contacto
  -- -------------------------------------------------------
  for c in select * from (values
    (1,  'ESTAMPADOS DEL NORTE S.A.C.',   'Av. Industrial 1450',          'Independencia',   'Rocío Salinas',   '999100201', true),
    (2,  'SUBLITEX LIMA E.I.R.L.',         'Jr. Gamarra 820, int. 305',    'La Victoria',     'Jorge Medina',    '999100202', true),
    (3,  'DTF ANDINO S.A.C.',              'Av. Los Próceres 312',         'San Juan de Lurigancho', 'Karina Flores', '999100203', false),
    (4,  'TEXTIL COLOR SUR S.R.L.',        'Calle Las Gardenias 155',      'Villa El Salvador', 'Miguel Ccahuana', '999100204', false),
    (5,  'PRINT MODA E.I.R.L.',            'Av. Aviación 2290',            'San Borja',       'Lucía Paredes',   '999100205', true),
    (6,  'GRÁFICOS LA CAPITAL S.A.C.',     'Jr. Huallaga 540',             'Cercado de Lima', 'Pedro Quispe',    '999100206', false),
    (7,  'CONFECCIONES ALTIPLANO S.A.C.',  'Av. Universitaria 4021',       'Los Olivos',      'Ana Mamani',      '999100207', true),
    (8,  'UV DISEÑOS S.A.C.',              'Calle Los Tulipanes 78',       'Surquillo',       'Carlos Vega',     '999100208', false),
    (9,  'LÁSER TEXTIL PACÍFICO S.A.C.',   'Av. Néstor Gambetta 6110',     'Callao',          'Sofía Ramírez',   '999100209', false),
    (10, 'MUNDO SUBLIMADO E.I.R.L.',       'Jr. Antonio Bazo 1022',        'La Victoria',     'Diego Torres',    '999100210', true)
  ) as t(n, razon, direccion, distrito, contacto, telefono, soporte)
  loop
    insert into public.clientes (empresa_id, razon_social, ruc, telefono, email, soporte_vigente)
    values (v_emp, c.razon, '207770000' || lpad(c.n::text, 2, '0'), c.telefono,
            'contacto' || c.n || '@cliente-ejemplo.test', c.soporte)
    returning id into v_cliente;
    insert into public.sedes (empresa_id, cliente_id, nombre, direccion, distrito, principal)
    values (v_emp, v_cliente, 'Local principal', c.direccion, c.distrito, true);
    insert into public.contactos (empresa_id, cliente_id, nombre, cargo, telefono, email)
    values (v_emp, v_cliente, c.contacto, 'Encargado de producción', c.telefono, 'contacto' || c.n || '@cliente-ejemplo.test');
  end loop;

  -- -------------------------------------------------------
  -- 2. Equipos (modelo del catálogo; la línea y el cabezal salen del modelo)
  -- -------------------------------------------------------
  for e in select * from (values
    (1,  1,  'Subli 1804',          280), (2,  1,  'DTF FK-0604',        120),
    (3,  2,  'Subli 2008',          420), (4,  3,  'DTF All in One',      60),
    (5,  3,  'DTF FK-0604',         500), (6,  4,  'Calandra 1842',      700),
    (7,  5,  'Subli 1804',           90), (8,  5,  'Ecosolvente 3204',   900),
    (9,  6,  'Ecosolvente 3204',    380), (10, 7,  'DTF FK-0604',        200),
    (11, 7,  'Subli 2008',           30), (12, 8,  'UV cama plana 6090', 150),
    (13, 8,  'DTF UV RTR',          330), (14, 9,  'Láser Textil 1925',  610),
    (15, 10, 'Subli 1804',          250)
  ) as t(n, cliente_n, modelo, dias_instalado)
  loop
    insert into public.equipos (empresa_id, cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion, modelo_equipo_id)
    select v_emp, cl.id, s.id, m.linea_id, m.modelo, 'EJ-' || lpad(e.n::text, 4, '0'), v_hoy - e.dias_instalado, m.id
    from public.clientes cl
    join public.sedes s on s.cliente_id = cl.id
    join public.modelos_equipo m on m.empresa_id = v_emp and m.modelo = e.modelo
    where cl.ruc = '207770000' || lpad(e.cliente_n::text, 2, '0');
  end loop;

  -- -------------------------------------------------------
  -- 3. Casos y reportes
  --    estado: por_programar | programado | en_atencion | atendido
  -- -------------------------------------------------------
  for k in select * from (values
    -- n, equipo, tipo, estado, incidencia, procedimiento, conclusión, recomendaciones
    (1,  'EJ-0002', 'Mantenimiento general', 'atendido', 'Mantenimiento general programado',
     'Mantenimiento completo y cambio de consumibles (dampers y filtros). Limpieza de la parte mecánica, del sistema de tintas y del cabezal. Se dejó test de inyectores completo.',
     'Máquina operativa.', 'Cambio de capping y del batidor en el próximo mantenimiento.'),
    (2,  'EJ-0005', 'Inspección y diagnóstico', 'atendido', 'Contaminación de cabezales',
     'Test de cabezales contaminado y capping station totalmente sucio. Se limpiaron caps, wiper y toda la base, y la base del carro de cabezales retirando la tinta seca.',
     'Equipo operativo. Mejorar la limpieza de los consumibles (caps, wiper y station).', 'Limpieza diaria de caps y wiper.'),
    (3,  'EJ-0010', 'Inspección y diagnóstico', 'atendido', 'Salen líneas en la impresión',
     'El test salió con rayas. Se configuró la limpieza y siguió igual; se intercambiaron dampers y mejoró. Se cambiaron líneas y se enviaron pruebas: mejoró, pero el cabezal sigue tapado.',
     'Cabezal tapado.', 'Cambiar el cabezal y hacer limpieza general.'),
    (4,  'EJ-0004', 'Mantenimiento general', 'atendido', 'Tapado en tinta blanca',
     'Test incompleto. Se retiró la tinta del tanque y de la línea, se pasó solución limpiadora y se lavó el tanque, que tenía sedimento. Se probó y mejoró; faltan algunas líneas que se abrirán imprimiendo.',
     'Tanque con sedimento obstruyó el damper.', 'Imprimir a diario y mantener limpio el tubo de la línea de blanco.'),
    (5,  'EJ-0001', 'Instalación', 'atendido', 'Instalación de máquina nueva',
     'Armado físico del plotter, montaje de cabezales y llenado de tintas. Calibración e instalación de Flexiprint y PrintExp. Capacitación en el uso del software y de la máquina, y en limpiezas lógicas y físicas.',
     'Instalación concluida. Máquina operativa y usuario capacitado.', 'Seguir las recomendaciones de limpieza y conectar a un estabilizador.'),
    (6,  'EJ-0006', 'Mantenimiento general', 'atendido', 'Mantenimiento de calandra',
     'Limpieza general, revisión de la faja y de las zonas de engranajes. Calibración y lubricación de rodillos. Prueba de temperatura en toda la superficie.',
     'Máquina operativa.', 'Mantenimiento cada 6 meses.'),
    (7,  'EJ-0013', 'Inspección y diagnóstico', 'atendido', 'La máquina no reconoce el eje',
     'Al iniciar, el carro se movía solo hacia el medio. Se revisó y limpió el encoder y luego el sensor del encoder; el problema continuó.',
     'El sensor del encoder no enciende por daño o desgaste.', 'Cambiar el sensor de encoder y el encoder.'),
    (8,  'EJ-0009', 'Mantenimiento general', 'atendido', 'Mantenimiento general',
     'Limpieza general, extracción de fajas, limpieza de la zona de succión, linear block y motion. Al probar las bombas se encontró falla en la zona de válvulas.',
     'Equipo mecánicamente funcional; requiere cambio de piezas para el problema de alimentación.', 'Cotizar válvulas y bombas.'),
    (9,  'EJ-0010', 'Inspección y diagnóstico', 'en_atencion', 'Falla en la placa carriage', null, null, null),
    (10, 'EJ-0012', 'Mantenimiento general', 'en_atencion', 'Mantenimiento de UV cama plana', null, null, null),
    (11, 'EJ-0003', 'Inspección y diagnóstico', 'en_atencion', 'Bandas en la impresión', null, null, null),
    (12, 'EJ-0014', 'Mantenimiento general', 'en_atencion', 'Revisión del láser y la óptica', null, null, null),
    (13, 'EJ-0007', 'Entrenamiento técnico', 'programado', 'Capacitación al nuevo operador', null, null, null),
    (14, 'EJ-0008', 'Perfilación de color', 'programado', 'Los colores no coinciden con el diseño', null, null, null),
    (15, 'EJ-0011', 'Inspección y diagnóstico', 'programado', 'No sale bien el test de inyectores', null, null, null),
    (16, 'EJ-0015', 'Mantenimiento general', 'programado', 'Mantenimiento preventivo', null, null, null),
    (17, 'EJ-0005', 'Inspección y diagnóstico', 'por_programar', 'El cabezal golpea el material', null, null, null),
    (18, 'EJ-0013', 'Mantenimiento general', 'por_programar', 'Cambio de dampers y filtros', null, null, null),
    (19, 'EJ-0002', 'Inspección y diagnóstico', 'por_programar', 'Ruido en el carro al imprimir', null, null, null),
    (20, 'EJ-0006', 'Inspección y diagnóstico', 'por_programar', 'La calandra no calienta parejo', null, null, null)
  ) as t(n, serie, tipo, estado, incidencia, procedimiento, conclusion, recomendaciones)
  loop
    v_tecnico := v_tec[1 + (k.n % 2)];

    -- Coordinador: registra el caso
    perform set_config('request.jwt.claims', json_build_object('sub', v_coord, 'role', 'authenticated')::text, true);
    insert into public.casos (cliente_id, sede_id, contacto_id, telefono, equipo_id, incidencia,
                              tipo_servicio_id, modalidad_id, modo_servicio_id, modo_sugerido_id)
    select eq.cliente_id, eq.sede_id,
           (select id from public.contactos where cliente_id = eq.cliente_id limit 1),
           (select telefono from public.contactos where cliente_id = eq.cliente_id limit 1),
           eq.id, k.incidencia,
           (select id from public.tipos_servicio where empresa_id = v_emp and nombre = k.tipo),
           (select id from public.modalidades where empresa_id = v_emp and nombre = 'En el local del cliente'),
           public.sugerir_modo_servicio(eq.id), public.sugerir_modo_servicio(eq.id)
    from public.equipos eq where eq.numero_serie = k.serie
    returning id into v_caso;

    continue when k.estado = 'por_programar';

    -- Coordinador: programa la visita (los atendidos, en días pasados)
    v_rep := public.programar_visita(
      v_caso, v_tecnico,
      case when k.estado = 'atendido' then v_hoy - (21 - k.n) when k.estado = 'programado' then v_hoy + (k.n - 12) else v_hoy end,
      make_time(9 + (k.n % 6), 0, 0));

    continue when k.estado = 'programado';

    -- Técnico: llega y llena el reporte
    perform set_config('request.jwt.claims', json_build_object('sub', v_tecnico, 'role', 'authenticated')::text, true);
    perform public.registrar_llegada(v_rep, now() - interval '3 hours');

    continue when k.estado = 'en_atencion';

    perform public.flujo(true, 'Datos de prueba');
    update public.reportes
    set estado_equipo = 'operativo', estado_cabezales = 'bueno', limpieza = 'limpio', tinta = 'Original',
        sistema_proteccion = 'estabilizador', voltaje_ln = 220, voltaje_lt = 220, voltaje_nt = 1,
        operador = 'Operador de turno', procedimiento = k.procedimiento, conclusion = k.conclusion,
        recomendaciones = k.recomendaciones,
        firma_operador = v_rep || '/firma-operador.png', nombre_operador_firma = 'Operador de turno',
        firma_cliente = v_rep || '/firma-cliente.png',
        nombre_cliente_firma = (select contactos.nombre from public.casos join public.contactos on contactos.id = casos.contacto_id where casos.id = v_caso)
    where id = v_rep;
    perform public.flujo(false);
    insert into public.adjuntos (reporte_id, tipo, ruta) values
      (v_rep, 'foto_ingreso', v_rep || '/ingreso.jpg'), (v_rep, 'foto_salida', v_rep || '/salida.jpg');
    perform public.cerrar_reporte(v_rep, 'resuelto', null, now() - interval '1 hour');
  end loop;

  perform set_config('request.jwt.claims', '', true);
end;
$$;
