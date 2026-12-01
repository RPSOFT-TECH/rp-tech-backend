-- =========================================================
-- Nombre del PDF en el histórico: SIREP lo envía en datos_originales
-- (nombre_archivo); RP-TECH lo guarda y separa el cliente
-- ("CREARTE_03.pdf" -> "CREARTE") para relacionar con el cliente.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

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
  'datos_originales', jsonb_build_object('tinta_leida', 'orig. epson', 'nombre_archivo', 'MUNDO_SUBLIMADO_02.pdf'),
  'escaneo_sha256', repeat('a', 64), 'escaneo_tipo', 'application/pdf', 'escaneo_paginas', 1
) as d;
grant select on envio to service_role;

-- 1-2. Al importar se guarda el nombre y se separa el cliente.
select pg_temp.como_servidor();
insert into res select 'con', public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'), (select d from envio), 'x/con.pdf');
select pg_temp.vuelve_a_postgres();
select is((select nombre_archivo from public.reportes_historicos where id = (select (valor ->> 'id')::uuid from res where clave = 'con')),
  'MUNDO_SUBLIMADO_02.pdf', 'Se guarda el nombre del PDF');
select is((select cliente_archivo from public.reportes_historicos where id = (select (valor ->> 'id')::uuid from res where clave = 'con')),
  'MUNDO SUBLIMADO', 'Se separa el cliente del nombre (sin correlativo ni extensión)');

-- 3. Otros formatos.
select is((select public.cliente_desde_archivo('CREARTE_03.pdf')), 'CREARTE', 'CREARTE_03.pdf -> CREARTE');
select is((select public.cliente_desde_archivo('Grafinca-4.PDF')), 'Grafinca', 'Grafinca-4.PDF -> Grafinca');

-- 4-7. Completar los que se importaron sin nombre (carga única).
select pg_temp.como_servidor();
insert into res select 'sin', public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'),
  (select d - 'datos_originales' || jsonb_build_object('sirep_id', 'aaaaaaaa-0000-0000-0000-000000000001', 'numero_talonario', '009991') from envio),
  'x/sin.pdf');
select pg_temp.vuelve_a_postgres();
select is((select nombre_archivo from public.reportes_historicos where sirep_id = 'aaaaaaaa-0000-0000-0000-000000000001'), null,
  'Un reporte importado sin nombre queda vacío');

select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.completar_nombres_archivo('[{"sirep_id":"aaaaaaaa-0000-0000-0000-000000000001","nombre_archivo":"CREARTE_01.pdf"}]') $$,
  '42501', null, 'El coordinador no hace la carga');

select pg_temp.como('gerente@rptech.test');
select is(public.completar_nombres_archivo(
  '[{"sirep_id":"aaaaaaaa-0000-0000-0000-000000000001","nombre_archivo":"CREARTE_01.pdf"},
    {"sirep_id":"3f6c1e2a-9b7d-4c1e-8a5f-2d4b6c8e0f12","nombre_archivo":"OTRO_09.pdf"}]'), 1,
  'Completa solo los que no tenían nombre');
select pg_temp.vuelve_a_postgres();
select is((select cliente_archivo from public.reportes_historicos where sirep_id = 'aaaaaaaa-0000-0000-0000-000000000001'), 'CREARTE',
  'El reporte completado ya tiene su cliente');

-- 8. Desde el SQL Editor (sesión directa, sin claims) también se puede.
select pg_temp.como_servidor();
insert into res select 'sin2', public.importar_historico(
  (select id from emp where nombre = 'RP Tech Demo'),
  (select d - 'datos_originales' || jsonb_build_object('sirep_id', 'aaaaaaaa-0000-0000-0000-000000000002', 'numero_talonario', '009992') from envio),
  'x/sin2.pdf');
select pg_temp.vuelve_a_postgres();
select is(public.completar_nombres_archivo('[{"sirep_id":"aaaaaaaa-0000-0000-0000-000000000002","nombre_archivo":"GRAFINCA_04.pdf"}]'), 1,
  'Desde el SQL Editor también se completa');

-- 9. El resto del reporte sigue cerrado.
select throws_ok($$ update public.reportes_historicos set procedimiento = 'cambiado' where sirep_id = 'aaaaaaaa-0000-0000-0000-000000000001' $$,
  '42501', null, 'El histórico sigue cerrado para lo demás');

-- Vincular un reporte que ya tiene nombre de PDF (cliente_archivo es calculada).
select lives_ok($$ update public.reportes_historicos
                    set cliente_id = (select id from public.clientes limit 1), vinculado_en = now()
                  where id = (select (valor ->> 'id')::uuid from res where clave = 'con') $$,
  'Se puede vincular un reporte que tiene nombre de PDF');
select is((select cliente_archivo from public.reportes_historicos where id = (select (valor ->> 'id')::uuid from res where clave = 'con')),
  'MUNDO SUBLIMADO', 'Al vincular, el cliente del archivo se mantiene');

select * from finish();
rollback;
