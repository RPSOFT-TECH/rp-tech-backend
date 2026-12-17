-- =========================================================
-- RPT-S6-T08: causa obligatoria y resultado Resuelto, Parcial o Pendiente.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;
create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create temp table d on commit drop as
select r.id as rep, r.caso_id as caso, r.empresa_id as emp,
       (select id from public.empresas where nombre = 'Otra Empresa Demo') as otra
from public.reportes r join public.casos c on c.id = r.caso_id
where c.numero = 'OS-2026-00010' and not r.cerrado;
grant select on d to authenticated;

-- 1-3. Catálogo
select is((select count(*)::int from public.causas where empresa_id = (select emp from d) and activo), 13,
  '1. La empresa tiene las 13 causas iniciales');
select pg_temp.como('gerente@rptech.test');
select lives_ok($$ insert into public.causas (nombre, orden) values ('Causa de prueba', 99) $$, '2. El gerente amplía el catálogo');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ insert into public.causas (nombre) values ('Otra de prueba') $$, '42501', null, '3. El técnico no edita el catálogo');

-- Reporte listo para cerrar, sin causa (datos ficticios).
update public.reportes
set procedimiento = 'Limpieza de cabezal y prueba de inyectores completa', conclusion = 'Equipo operativo con limitación',
    estado_equipo = 'operativo', estado_cabezales = 'regular', tinta = 'Original', limpieza = 'limpio',
    sistema_proteccion = 'ups', voltaje_ln = 220, voltaje_lt = 220, voltaje_nt = 1,
    firma_operador = (select rep from d) || '/fo.png', nombre_operador_firma = 'Operador Prueba',
    firma_cliente = (select rep from d) || '/fc.png', nombre_cliente_firma = 'Cliente Prueba'
where id = (select rep from d);
select pg_temp.vuelve_a_postgres();
insert into public.adjuntos (reporte_id, tipo, ruta)
values ((select rep from d), 'foto_ingreso', (select rep from d) || '/in.jpg'), ((select rep from d), 'foto_salida', (select rep from d) || '/out.jpg');

-- 4-6. Causa obligatoria
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.cerrar_reporte((select rep from d), 'resuelto') $$, 'P0001', 'Elige la causa de la falla',
  '4. Sin causa no se cierra');
-- Como el técnico no ve las causas de otra empresa (RLS), se prueba la regla de la base directamente.
select pg_temp.vuelve_a_postgres();
select throws_ok($$ update public.reportes set causa_id = (select id from public.causas where empresa_id = (select otra from d) limit 1)
                    where id = (select rep from d) $$, '23514', null, '5. No se usa una causa de otra empresa');
select pg_temp.como('tecnico1@rptech.test');
select lives_ok($$ update public.reportes set causa_id = (select id from public.causas where empresa_id = (select emp from d) and nombre = 'Tinta no original o incompatible')
                   where id = (select rep from d) $$, '6. El técnico elige la causa');

-- 7-11. Resultado Parcial
select throws_ok($$ select public.cerrar_reporte((select rep from d), 'parcial') $$, 'P0001', 'Indica la limitación que queda',
  '7. Parcial pide la limitación');
select throws_ok($$ select public.cerrar_reporte((select rep from d), 'otro') $$, 'P0001',
  'El resultado debe ser Resuelto, Parcial o Pendiente', '8. Resultado fuera de la lista');
select lives_ok($$ select public.cerrar_reporte((select rep from d), 'parcial', 'Imprime con bandas leves hasta cambiar el cabezal') $$,
  '9. Cierra como Parcial con su limitación');
select pg_temp.vuelve_a_postgres();
select is((select resultado || ' / ' || requerimiento from public.reportes where id = (select rep from d)),
  'parcial / Imprime con bandas leves hasta cambiar el cabezal', '10. El reporte guarda el resultado y la limitación');
select is((select estado from public.casos where id = (select caso from d)), 'atendido', '11. Con Parcial el caso pasa a Atendido (posventa)');
select is((select c.nombre from public.reportes r join public.causas c on c.id = r.causa_id where r.id = (select rep from d)),
  'Tinta no original o incompatible', '12. La causa queda en el reporte');

select * from finish();
rollback;
