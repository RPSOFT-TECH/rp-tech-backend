-- =========================================================
-- Pruebas del histórico (RPT-S3-T03, T04 y T05):
-- importación sin duplicados, validación, permisos, cierre,
-- vínculo y búsqueda por similitud.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(30);

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text,
    true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create or replace function pg_temp.como_servidor() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
  perform set_config('role', 'service_role', true);
end;
$$;

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create temp table emp on commit drop as select nombre, id from public.empresas;
create temp table res (clave text primary key, valor jsonb) on commit drop;
grant select on emp, res to authenticated, service_role;
grant insert, select on res to service_role;

-- Un envío válido, como el ejemplo del contrato
create temp table envio on commit drop as select jsonb_build_object(
  'version', 1,
  'sirep_id', '3f6c1e2a-9b7d-4c1e-8a5f-2d4b6c8e0f12',
  'numero_talonario', '004512',
  'fecha', '2025-08-14',
  'cliente_texto', 'Textiles Andinos SAC',
  'equipo_texto', 'DTG 1000 S/N SN-1001',
  'tecnico_texto', 'J. Quispe',
  'motivo', 'Imprime con líneas blancas',
  'estado_equipo', 'inoperativo',
  'ultimo_mantenimiento', '2025-05-02',
  'limpieza', 'sucio',
  'estado_cabezales', 'regular',
  'sistema_proteccion', 'estabilizador',
  'tinta', 'Original Epson',
  'voltaje_ln', 220, 'voltaje_lt', 221, 'voltaje_nt', 1.5,
  'operador', 'Jorge Candia',
  'procedimiento', 'Limpieza de cabezal y cambio de damper dañado',
  'conclusion', 'Damper dañado generaba falta de inyección',
  'resultado', 'resuelto',
  'hora_llegada', '10:05', 'hora_salida', '12:41',
  'repuestos', jsonb_build_array(jsonb_build_object('codigo', 'DMP-F9', 'descripcion', 'Damper F9470', 'cantidad', 1, 'tipo', 'venta')),
  'garantia', 'no', 'facturado', 'si',
  'firma_operador_presente', true, 'firma_cliente_presente', false,
  'revision_campos', jsonb_build_object('voltaje_nt', jsonb_build_object('confianza', 'baja', 'estado', 'corregido')),
  'revisado_por', 'Miguel Quijano', 'revisado_en', '2026-11-16T10:30:00-05:00',
  'datos_originales', jsonb_build_object('tinta_leida', 'orig. epson'),
  'escaneo_sha256', repeat('a', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 1
) as d;
grant select on envio to service_role;

-- 1-2. El servidor importa; la app no puede
select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ select public.importar_historico((select id from emp where nombre = 'RP Tech Demo'), (select d from envio), 'x/y.pdf') $$,
  '42501', null, 'Un usuario de la app no puede importar');

select pg_temp.como_servidor();
insert into res select 'primero', public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'), (select d from envio),
  (select id from emp where nombre = 'RP Tech Demo')::text || '/' || repeat('a', 64) || '.pdf');
select is((select valor ->> 'resultado' from res where clave = 'primero'), 'creado', 'El servidor importa un reporte válido');

-- 3-4. Importar dos veces el mismo reporte no lo duplica
insert into res select 'segundo', public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'), (select d from envio), 'otra/ruta.pdf');
select is((select valor ->> 'resultado' from res where clave = 'segundo'), 'ya_existia', 'El mismo sirep_id devuelve ya_existia');
select is((select valor ->> 'id' from res where clave = 'segundo'), (select valor ->> 'id' from res where clave = 'primero'),
  'Y devuelve el mismo id');

-- 5. Talonario repetido con otro sirep_id: se rechaza
insert into res select 'talonario', public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'),
  (select d || '{"sirep_id": "otro-sirep-id"}' from envio), 'x.pdf');
select is((select valor ->> 'codigo' from res where clave = 'talonario'), 'talonario_duplicado',
  'Un talonario repetido con otro sirep_id se rechaza');

-- 6. Sin talonario se acepta (identificado por sirep_id), dos veces con distinto sirep_id
insert into res select 'sin_tal_1', public.importar_historico((select id from emp where nombre = 'RP Tech Demo'),
  (select (d - 'numero_talonario') || '{"sirep_id": "s-1"}' from envio), 'x1.pdf');
insert into res select 'sin_tal_2', public.importar_historico((select id from emp where nombre = 'RP Tech Demo'),
  (select (d - 'numero_talonario' - 'horas') || '{"sirep_id": "s-2"}' from envio), 'x2.pdf');
select is((select count(*)::int from res where clave like 'sin_tal_%' and valor ->> 'resultado' = 'creado'), 2,
  'Dos reportes sin talonario se aceptan');

-- 7-11. Validación con el motivo por campo
insert into res select 'malo', public.importar_historico((select id from emp where nombre = 'RP Tech Demo'),
  (select d || jsonb_build_object(
     'sirep_id', 'malo-1', 'numero_talonario', '900001',
     'estado_equipo', 'funciona', 'voltaje_ln', '220V', 'fecha', '14/08/2025', 'hora_llegada', '10.05',
     'repuestos', jsonb_build_array(jsonb_build_object('descripcion', 'Damper', 'cantidad', 0, 'tipo', 'regalo')))
   from envio), 'x.pdf');
select is((select valor ->> 'codigo' from res where clave = 'malo'), 'datos_invalidos', 'Un envío con errores se rechaza');
select is((select valor -> 'campos' ->> 'estado_equipo' from res where clave = 'malo'), 'operativo o inoperativo',
  'Valor fuera de la lista: se indica el campo');
select is((select valor -> 'campos' ->> 'voltaje_ln' from res where clave = 'malo'), 'debe ser un número entre 0 y 1000',
  'Voltaje como texto: se indica el campo');
select ok((select valor -> 'campos' ? 'fecha' and valor -> 'campos' ? 'hora_llegada' from res where clave = 'malo'),
  'Fecha y hora con otro formato: se indican los campos');
select ok((select valor -> 'campos' ? 'repuestos[0].tipo' and valor -> 'campos' ? 'repuestos[0].cantidad' from res where clave = 'malo'),
  'Repuesto con tipo y cantidad no válidos: se indica cuál');
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.reportes_historicos where sirep_id = 'malo-1'), 0, 'Y no se guarda nada');

-- Ids que las pruebas usan con otros usuarios (el RLS los ocultaría)
create temp table ids on commit drop as select
  (select id from public.reportes_historicos where sirep_id = 's-1') as hist,
  (select c.id from public.clientes c join emp on emp.id = c.empresa_id where emp.nombre = 'Otra Empresa Demo' limit 1) as cliente_otra;
grant select on ids to authenticated;

-- 13-15. Lo que se guarda
select is((select count(*)::int from public.repuestos_historicos r join public.reportes_historicos h on h.id = r.reporte_historico_id
           where h.sirep_id = '3f6c1e2a-9b7d-4c1e-8a5f-2d4b6c8e0f12' and r.tipo = 'venta'), 1, 'Se guardan sus repuestos');
select is((select horas from public.reportes_historicos where sirep_id = 's-2'), 2.60::numeric,
  'Sin horas, se calculan con la llegada y la salida');
select is((select revision_campos -> 'voltaje_nt' ->> 'confianza' from public.reportes_historicos where sirep_id = 's-1'), 'baja',
  'Se guarda la confianza por campo');

-- 16-19. Quién lo ve
select pg_temp.como('coordinador@rptech.test');
select is((select count(*)::int from public.reportes_historicos), 3, 'El coordinador ve el histórico de su empresa');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.reportes_historicos), 0, 'Un usuario de otra empresa no lo ve');
select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.reportes_historicos), 0, 'El técnico no lo ve');
select is((select count(*)::int from public.historial_unificado where origen = 'historico'), 0,
  'El técnico tampoco lo ve en el historial unificado');

-- 20-22. Entra cerrado: nadie lo modifica
select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ update public.reportes_historicos set procedimiento = 'otro' where sirep_id = 's-1' $$,
  '42501', null, 'La app no puede modificarlo');
select pg_temp.vuelve_a_postgres();
select throws_ok(
  $$ update public.reportes_historicos set procedimiento = 'otro' where sirep_id = 's-1' $$,
  '42501', null, 'Ni siquiera el servidor cambia lo leído');
select throws_ok(
  $$ insert into public.repuestos_historicos (empresa_id, reporte_historico_id, orden, descripcion, cantidad, tipo)
     select empresa_id, id, 9, 'Extra', 1, 'venta' from public.reportes_historicos where sirep_id = 's-1' $$,
  '42501', null, 'No se agregan repuestos después de importar');

-- 23-24. Búsqueda por similitud
select pg_temp.como('coordinador@rptech.test');
select ok((select etiqueta from public.sugerir_vinculo('cliente', 'TEXTIL ANDINO') limit 1) like 'TEXTILES ANDINOS S.A.C.%',
  'La búsqueda encuentra al cliente aunque esté escrito distinto');
select ok((select bool_or(etiqueta like '%SN-1001%') from public.sugerir_vinculo('equipo', 'dtg1000 sn1001')),
  'La búsqueda encuentra el equipo por modelo y serie con errores de escritura');

-- 25-28. Vínculo
select pg_temp.como('tecnico1@rptech.test');
select throws_ok(
  $$ select public.vincular_historico((select hist from ids), null, null, null, null) $$,
  '42501', null, 'El técnico no vincula');

select pg_temp.como('coordinador@rptech.test');
select throws_ok(
  $$ select public.vincular_historico(
       (select hist from ids), (select cliente_otra from ids),
       null, null, null) $$,
  '42501', null, 'No se vincula con un cliente de otra empresa');

select lives_ok(
  $$ select public.vincular_historico(
       (select id from public.reportes_historicos where sirep_id = '3f6c1e2a-9b7d-4c1e-8a5f-2d4b6c8e0f12'),
       (select id from public.clientes where razon_social = 'TEXTILES ANDINOS S.A.C.'),
       (select id from public.equipos where numero_serie = 'SN-1001'),
       null, null) $$,
  'El coordinador vincula cliente y equipo');
select isnt((select vinculado_por from public.reportes_historicos where sirep_id = '3f6c1e2a-9b7d-4c1e-8a5f-2d4b6c8e0f12'), null,
  'Queda quién lo vinculó');

-- 29. Historial unificado por equipo
select ok(exists (select 1 from public.historial_unificado
                  where origen = 'historico' and equipo_id = (select id from public.equipos where numero_serie = 'SN-1001')),
  'El reporte en papel aparece en el historial del equipo');

-- 30. Escaneo: solo quien ve el reporte
select pg_temp.vuelve_a_postgres();
insert into storage.objects (bucket_id, name)
select 'historicos', escaneo_ruta from public.reportes_historicos where sirep_id = '3f6c1e2a-9b7d-4c1e-8a5f-2d4b6c8e0f12';
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from storage.objects where bucket_id = 'historicos'), 0,
  'Otra empresa no ve el escaneo');

select * from finish();
rollback;
