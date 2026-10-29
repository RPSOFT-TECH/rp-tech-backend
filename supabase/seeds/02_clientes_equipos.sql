-- =========================================================
-- Datos de prueba de clientes, sedes, contactos y equipos.
-- Corre después de 01_empresas_usuarios.sql (de ahí toma
-- las empresas y sus catálogos).
-- Se puede ejecutar varias veces sin duplicar.
-- =========================================================
do $$
declare
  v_rp    uuid;
  v_otra  uuid;
  v_emp   uuid;
  v_cli   uuid;
  v_sede  uuid;
  v_linea uuid;
  v_cab   uuid;
  c       record;
  e       record;
begin
  -- Primero se revisa si ya hay clientes. Si hay al menos uno, no se
  -- inserta nada: ni clientes, ni contactos, ni sedes, ni equipos.
  if exists (select 1 from public.clientes) then
    raise notice 'Ya hay clientes: no se insertan datos de prueba.';
    return;
  end if;

  select id into v_rp   from public.empresas where nombre = 'RP Tech Demo';
  select id into v_otra from public.empresas where nombre = 'Otra Empresa Demo';

  if v_rp is null or v_otra is null then
    raise exception 'Faltan las empresas de prueba: ejecuta primero 01_empresas_usuarios.sql';
  end if;

  -- =========================================================
  -- 1. Clientes: 10 en RP Tech Demo, 2 en Otra Empresa Demo
  -- =========================================================
  for c in
    select * from (values
      ('rp',   'TEXTILES ANDINOS S.A.C.',   '20123456789', '999111001', 'andinos@rptech.test',     true),
      ('rp',   'ESTAMPADOS PERÚ S.R.L.',    '20123456790', '999111002', 'stamped@rptech.test',     true),
      ('rp',   'IMPRESIONES DEL SUR S.A.C.','20123456791', '999111003', 'sur@rptech.test',         false),
      ('rp',   'TEXTILES SACHA S.A.C.',     '20123456792', '999111004', 'sacha@rptech.test',       false),
      ('rp',   'COLOR Y TEXTURA S.A.C.',    '20123456793', '999111005', 'color@rptech.test',       true),
      ('rp',   'ACABADOS PREMIUM S.A.C.',   '20123456794', '999111006', 'acabados@rptech.test',   false),
      ('rp',   'SERIGRAFÍA ANDINA S.A.C.',  '20123456795', '999111007', 'serigrafia@rptech.test', false),
      ('rp',   'TEJIDOS DEL NORTE S.A.C.',  '20123456796', '999111008', 'tejidos@rptech.test',     false),
      ('rp',   'GRÁFICA MODERNA S.A.C.',    '20123456797', '999111009', 'grafica@rptech.test',     false),
      ('rp',   'TINTORERÍA CENTRAL S.A.C.', '20123456798', '999111010', 'tintoreria@rptech.test',  false),
      ('otra', 'COMERCIAL ANDINA S.A.C.',   '20134567890', '999222001', 'comercial@otracorp.test', true),
      ('otra', 'DISTRIBUIDORA SUR S.A.C.',  '20134567891', '999222002', 'distribuidora@otracorp.test', false)
    ) as t(empresa, razon_social, ruc, telefono, email, soporte)
  loop
    insert into public.clientes (empresa_id, razon_social, ruc, telefono, email, soporte_vigente)
    values (
      case when c.empresa = 'rp' then v_rp else v_otra end,
      c.razon_social, c.ruc, c.telefono, c.email, c.soporte
    )
    on conflict (empresa_id, ruc) do nothing;
  end loop;

  -- =========================================================
  -- 2. Contactos: de 1 a 3 por cliente
  -- =========================================================
  for c in
    select * from (values
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'María Quispe',       'Jefa de Planta',          '999111101', 'mquispe@rptech.test'),
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'Jorge Candia',       'Gerente de Producción',   '999111102', 'jcandia@rptech.test'),
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'Lucía Ramos',        'Coordinadora de Compras', '999111103', 'lramos@rptech.test'),
      ('rp', 'ESTAMPADOS PERÚ S.R.L.',    'Diego Fernández',    'Dueño',                   '999111104', 'dfernandez@rptech.test'),
      ('rp', 'ESTAMPADOS PERÚ S.R.L.',    'Rosa Meléndez',      'Jefa de Diseño',          '999111105', 'rmelendez@rptech.test'),
      ('rp', 'IMPRESIONES DEL SUR S.A.C.','Andrés Vega',        'Jefe de Producción',      '999111106', 'avega@rptech.test'),
      ('rp', 'TEXTILES SACHA S.A.C.',     'Paola Inca',         'Administradora',          '999111107', 'pinca@rptech.test'),
      ('rp', 'TEXTILES SACHA S.A.C.',     'Hugo Cáceres',       'Supervisor de Planta',    '999111108', 'hcaceres@rptech.test'),
      ('rp', 'COLOR Y TEXTURA S.A.C.',    'Silvia Mamani',      'Directora de Diseño',     '999111109', 'smamani@rptech.test'),
      ('rp', 'ACABADOS PREMIUM S.A.C.',   'Fernando Guzmán',    'Jefe de Acabados',        '999111110', 'fguzman@rptech.test'),
      ('rp', 'ACABADOS PREMIUM S.A.C.',   'Claudia Neyra',      'Coordinadora Logística',  '999111111', 'cneyra@rptech.test'),
      ('rp', 'SERIGRAFÍA ANDINA S.A.C.',  'Iván Tito',          'Jefe de Serigrafía',      '999111112', 'itito@rptech.test'),
      ('rp', 'TEJIDOS DEL NORTE S.A.C.',  'Marta Phua',         'Administradora',          '999111113', 'mphua@rptech.test'),
      ('rp', 'GRÁFICA MODERNA S.A.C.',    'Kevin Ríos',         'Diseñador Gráfico',       '999111114', 'krios@rptech.test'),
      ('rp', 'TINTORERÍA CENTRAL S.A.C.', 'Elena Huamán',       'Jefa de Tintorería',      '999111115', 'ehuaman@rptech.test'),
      ('rp', 'TINTORERÍA CENTRAL S.A.C.', 'Tomás Alarcón',      'Operario',                '999111116', 'talarcon@rptech.test'),
      ('otra','COMERCIAL ANDINA S.A.C.',  'Sofía Chávez',       'Ejecutiva Comercial',     '999222101', 'schavez@otracorp.test'),
      ('otra','DISTRIBUIDORA SUR S.A.C.', 'Gonzalo Ruiz',       'Jefe de Logística',       '999222102', 'gruiz@otracorp.test')
    ) as t(empresa, cliente, nombre, cargo, telefono, email)
  loop
    select cl.id, cl.empresa_id into v_cli, v_emp
    from public.clientes cl
    where cl.razon_social = c.cliente
      and cl.empresa_id = case when c.empresa = 'rp' then v_rp else v_otra end;

    if v_cli is null then
      raise exception 'No se encontró el cliente %', c.cliente;
    end if;

    if not exists (
      select 1 from public.contactos ct
      where ct.cliente_id = v_cli and ct.nombre = c.nombre
    ) then
      insert into public.contactos (empresa_id, cliente_id, nombre, cargo, telefono, email)
      values (v_emp, v_cli, c.nombre, c.cargo, c.telefono, c.email);
    end if;
  end loop;

  -- =========================================================
  -- 3. Sedes: de 1 a 3 por cliente, una sola principal
  -- =========================================================
  for c in
    select * from (values
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'Planta Principal',     'Av. Los Frutales 120',       'Ate',         'Frente a la plaza',        true),
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'Taller Norte',         'Av. El Derby 455',           'Ancón',       'Al lado del parque',        false),
      ('rp', 'ESTAMPADOS PERÚ S.R.L.',    'Casa Central',         'Jr. Carabaya 890',           'Lince',       'A dos cuadras del parque',  true),
      ('rp', 'IMPRESIONES DEL SUR S.A.C.','Planta Sur',           'Av. Los Follanos 210',       'San Bartolo','Junto al almacén',        true),
      ('rp', 'IMPRESIONES DEL SUR S.A.C.','Almacén Miraflores',   'Av. Francisco Bolognesi 333', 'Miraflores',  'Portón azul',              false),
      ('rp', 'TEXTILES SACHA S.A.C.',     'Local Ate',            'Av. Santa Cruz 740',         'Ate',         'Frente al mercado',         true),
      ('rp', 'COLOR Y TEXTURA S.A.C.',    'Nave Industrial',      'Av. Los Cardos 55',          'San Isidro',  'Galpón 3',                 true),
      ('rp', 'COLOR Y TEXTURA S.A.C.',    'Oficina Central',      'Jr. San Martín 455',         'Cercado',     'Piso 2',                   false),
      ('rp', 'ACABADOS PREMIUM S.A.C.',   'Planta de Acabados',   'Av. Argentina 1500',         'Callao',      'Galpón 7',                 true),
      ('rp', 'SERIGRAFÍA ANDINA S.A.C.',  'Taller Andino',        'Av. Los Álamos 100',         'Lince',       'Por el parque',             true),
      ('rp', 'SERIGRAFÍA ANDINA S.A.C.',  'Depósito Sur',         'Av. Los Pinos 220',          'Villa María','Zona de carga',            false),
      ('rp', 'TEJIDOS DEL NORTE S.A.C.',  'Planta Norte',         'Av. Las Begonias 900',       'Carabayllo', 'Puerta 2',                 true),
      ('rp', 'GRÁFICA MODERNA S.A.C.',    'Centro de Gráfica',    'Av. Arequipa 1200',          'Lima',        'Piso 3',                   true),
      ('rp', 'TINTORERÍA CENTRAL S.A.C.', 'Planta Central',       'Av. Sáenz Peña 430',         'Miraflores',  'Galpón 1',                 true),
      ('otra','COMERCIAL ANDINA S.A.C.',  'Oficina Principal',    'Jr. Unión 500',              'Cercado',     'Piso 4',                   true),
      ('otra','DISTRIBUIDORA SUR S.A.C.', 'Almacén Sur',          'Av. Almirante Miguel 88',    'Surco',       'Portón 1',                 true)
    ) as t(empresa, cliente, nombre, direccion, distrito, referencia, principal)
  loop
    select cl.id, cl.empresa_id into v_cli, v_emp
    from public.clientes cl
    where cl.razon_social = c.cliente
      and cl.empresa_id = case when c.empresa = 'rp' then v_rp else v_otra end;

    if v_cli is null then
      raise exception 'No se encontró el cliente %', c.cliente;
    end if;

    if not exists (
      select 1 from public.sedes sd
      where sd.cliente_id = v_cli and sd.nombre = c.nombre
    ) then
      insert into public.sedes (empresa_id, cliente_id, nombre, direccion, distrito, referencia, principal)
      values (v_emp, v_cli, c.nombre, c.direccion, c.distrito, c.referencia, c.principal);
    end if;
  end loop;

  -- =========================================================
  -- 4. Equipos: 15 en RP Tech Demo repartidos entre las 8
  --    líneas, 1 en cada cliente de Otra Empresa Demo.
  --    Láser, láser textil y calandra van sin cabezal.
  -- =========================================================
  for e in
    select * from (values
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'Sublimación',  'DTG 1000',         'SN-1001', 'Epson i3200', 4,  8, 'Planta Principal'),
      ('rp', 'ESTAMPADOS PERÚ S.R.L.',    'Sublimación',  'DTG 800',          'SN-1002', 'Epson i1600', 2, 14, 'Casa Central'),
      ('rp', 'IMPRESIONES DEL SUR S.A.C.','Sublimación',  'DTG 500',          'SN-1003', 'Epson i3200', 2, 20, 'Planta Sur'),
      ('rp', 'COLOR Y TEXTURA S.A.C.',    'DTF',          'DTF 600',          'SN-1004', 'Epson DX5',   2, 10, 'Nave Industrial'),
      ('rp', 'ACABADOS PREMIUM S.A.C.',   'DTF',          'DTF 400',          'SN-1005', 'Epson DX7',   2, 18, 'Planta de Acabados'),
      ('rp', 'SERIGRAFÍA ANDINA S.A.C.',  'DTF UV',       'UV DTF 300',       'SN-1006', 'Epson TX800', 1,  6, 'Taller Andino'),
      ('rp', 'TEJIDOS DEL NORTE S.A.C.',  'DTF UV',       'UV DTF 200',       'SN-1007', 'Epson 4720',  2, 24, 'Planta Norte'),
      ('rp', 'COLOR Y TEXTURA S.A.C.',    'Calandra',     'Calandra 200',     'SN-1008', null,         null, 12, 'Nave Industrial'),
      ('rp', 'IMPRESIONES DEL SUR S.A.C.','Calandra',     'Calandra 150',     'SN-1009', null,         null, 30, 'Planta Sur'),
      ('rp', 'ACABADOS PREMIUM S.A.C.',   'UV cama plana','UV 1200',          'SN-1010', 'Epson i3200', 4,  9, 'Planta de Acabados'),
      ('rp', 'TINTORERÍA CENTRAL S.A.C.', 'UV cama plana','UV 800',           'SN-1011', 'Epson XP600', 2, 15, 'Planta Central'),
      ('rp', 'ESTAMPADOS PERÚ S.R.L.',    'Ecosolvente',  'Eco 500',          'SN-1012', 'Epson i3200', 2, 22, 'Casa Central'),
      ('rp', 'TEXTILES SACHA S.A.C.',     'Ecosolvente',  'Eco 300',          'SN-1013', 'Konica 512i', 2, 11, 'Local Ate'),
      ('rp', 'GRÁFICA MODERNA S.A.C.',    'Láser',        'Láser 400',        'SN-1014', null,         null, 16, 'Centro de Gráfica'),
      ('rp', 'TEXTILES ANDINOS S.A.C.',   'Láser textil', 'Láser Textil 200', 'SN-1015', null,         null, 26, 'Taller Norte'),
      -- SN-1007 se repite en Otra Empresa Demo: el número de serie
      -- es único por empresa, no entre empresas.
      ('otra','COMERCIAL ANDINA S.A.C.',  'Sublimación',  'DTG 200',          'SN-1007', 'Epson i3200', 2, 12, 'Oficina Principal'),
      ('otra','DISTRIBUIDORA SUR S.A.C.', 'Láser',        'Láser 300',        'SN-2001', null,         null, 18, 'Almacén Sur')
    ) as t(empresa, cliente, linea, modelo, serie, cabezal, cantidad, meses, sede)
  loop
    v_cab := null;

    select cl.id, cl.empresa_id into v_cli, v_emp
    from public.clientes cl
    where cl.razon_social = e.cliente
      and cl.empresa_id = case when e.empresa = 'rp' then v_rp else v_otra end;

    if v_cli is null then
      raise exception 'No se encontró el cliente %', e.cliente;
    end if;

    select sd.id into v_sede
    from public.sedes sd
    where sd.cliente_id = v_cli and sd.nombre = e.sede;

    if v_sede is null then
      raise exception 'No se encontró la sede % del cliente %', e.sede, e.cliente;
    end if;

    select l.id into v_linea
    from public.lineas_maquina l
    where l.nombre = e.linea and l.empresa_id = v_emp;

    if v_linea is null then
      raise exception 'No se encontró la línea de máquina %', e.linea;
    end if;

    if e.cabezal is not null then
      select m.id into v_cab
      from public.modelos_cabezal m
      where m.nombre = e.cabezal and m.empresa_id = v_emp;

      if v_cab is null then
        raise exception 'No se encontró el modelo de cabezal %', e.cabezal;
      end if;
    end if;

    insert into public.equipos (
      empresa_id, cliente_id, sede_id, linea_id, modelo, numero_serie,
      cabezal_modelo_id, cabezal_cantidad, fecha_instalacion
    )
    values (
      v_emp, v_cli, v_sede, v_linea, e.modelo, e.serie,
      v_cab, e.cantidad,
      ((now() at time zone 'America/Lima')::date - make_interval(months => e.meses))::date
    )
    on conflict (empresa_id, numero_serie) do nothing;
  end loop;
end;
$$;
