-- =========================================================
-- RPT-S5-T06 y T07: prioridad del caso, ciudad y distrito; y la vista
-- "Servicios de hoy" de SIMON v1.2 (prioridad, ubicación y cotizar).
-- Se corren con: npx supabase test db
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

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create temp table d on commit drop as
select e.id as rp,
       (select id from public.casos where numero = 'OS-2026-00017') as caso,
       (select id from public.casos where numero = 'OS-2026-00011') as hoy,
       (select id from public.casos where numero = 'OS-2026-00018') as espera,
       (select id from public.casos where numero = 'OS-2026-00019') as otra_espera,
       (select id from public.empresas where nombre = 'Otra Empresa Demo') as otra
from public.empresas e where e.nombre = 'RP Tech Demo';
grant select on d to authenticated;

-- ---------------------------------------------------------
-- T06. Prioridad
-- ---------------------------------------------------------
select is((select prioridad from public.casos where id = (select caso from d)), 'media', '1. Un caso nace con prioridad media (S6-T04: antes normal)');

select pg_temp.como('coordinador@rptech.test');
select is(public.cambiar_prioridad((select caso from d), 'urgente'), 'alta', '2. El coordinador lo pasa a urgente, que ahora es alta');
select pg_temp.vuelve_a_postgres();
select is((select anterior || ' -> ' || nueva || ' por ' || (select email from auth.users where id = usuario_id)
           from public.historial_prioridad where caso_id = (select caso from d)),
  'media -> alta por coordinador@rptech.test', '3. El cambio queda en el historial con quién lo hizo');

select pg_temp.como('gerente@rptech.test');
select is(public.cambiar_prioridad((select caso from d), 'normal'), 'media', '4. El gerente también la cambia');
select is((select count(*)::int from public.historial_prioridad where caso_id = (select caso from d)), 2,
  '5. El gerente ve el historial de prioridad');

select pg_temp.como('coordinador@rptech.test');
update public.casos set prioridad = 'urgente' where id = (select caso from d);
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.historial_prioridad where caso_id = (select caso from d)), 3,
  '6. Un cambio directo del coordinador también queda en el historial');
select pg_temp.como('coordinador@rptech.test');
select is(public.cambiar_prioridad((select caso from d), 'urgente'), 'alta', '7. Repetir la misma prioridad no suma historial...');
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.historial_prioridad where caso_id = (select caso from d)), 3, '8. ...porque no cambió');

select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.cambiar_prioridad((select caso from d), 'muy alta') $$, '22023', null, '9. Solo los niveles de la lista');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.cambiar_prioridad((select hoy from d), 'urgente') $$, '42501', null, '10. El técnico no la cambia');
select pg_temp.como('consulta@rptech.test');
select throws_ok($$ select public.cambiar_prioridad((select caso from d), 'normal') $$, '42501', null, '11. Consulta no la cambia');
select pg_temp.como('coordinador@otra.test');
select throws_ok($$ select public.cambiar_prioridad((select caso from d), 'normal') $$, 'P0002', null, '12. Otra empresa no encuentra el caso');
select pg_temp.como('gerente@rptech.test');
select lives_ok($$ select public.cambiar_prioridad((select id from public.casos where estado = 'atendido' limit 1), 'urgente') $$,
  '13. Un caso atendido (aún no cerrado) se puede cambiar');

-- ---------------------------------------------------------
-- T07. Ciudades y ubicación
-- ---------------------------------------------------------
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.sedes s join public.ciudades c on c.id = s.ciudad_id
           where c.nombre = 'Lima'), (select count(*)::int from public.sedes), '14. Las direcciones que ya existían quedan en Lima');
select is((select count(*)::int from public.ciudades where nombre = 'Lima' and pide_distrito), (select count(*)::int from public.empresas),
  '15. Cada empresa tiene Lima, que pide distrito');
insert into public.empresas (nombre) values ('Empresa Ciudades Prueba');
select is((select count(*)::int from public.ciudades c join public.empresas e on e.id = c.empresa_id
           where e.nombre = 'Empresa Ciudades Prueba' and c.nombre = 'Lima'), 1, '16. Una empresa nueva nace con Lima');

select pg_temp.como('gerente@rptech.test');
-- S6-T03: Ica ya viene en la lista de provincias; el gerente amplía con otra ciudad.
insert into public.ciudades (nombre) values ('Leticia');
select is((select count(*)::int from public.ciudades where nombre = 'Leticia' and empresa_id = (select rp from d) and not pide_distrito), 1,
  '17. El gerente amplía el catálogo con otra ciudad');
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ insert into public.ciudades (nombre) values ('Quito') $$, '42501', null, '18. El coordinador no amplía el catálogo');

-- Direcciones nuevas (las crea el coordinador, como hoy).
create temp table cl on commit drop as select id from public.clientes where empresa_id = (select rp from d) order by razon_social limit 1;
grant select on cl to authenticated;
insert into public.sedes (cliente_id, nombre, direccion, ciudad_id)
values ((select id from cl), 'Taller Ica', 'Av. Principal 123', (select id from public.ciudades where nombre = 'Ica' and empresa_id = (select rp from d)));
select is(public.ubicacion_sede((select id from public.sedes where nombre = 'Taller Ica')), 'Ica',
  '19. Una dirección de Ica se guarda sin distrito y su ubicación es Ica');
select throws_ok($$ insert into public.sedes (cliente_id, nombre, direccion) values ((select id from cl), 'Sin distrito', 'Jr. Uno 1') $$,
  '23514', null, '20. Sin ciudad es Lima, y en Lima el distrito es obligatorio');
insert into public.sedes (cliente_id, nombre, direccion, distrito) values ((select id from cl), 'Gamarra', 'Jr. Gamarra 1', 'La Victoria');
select is(public.ubicacion_sede((select id from public.sedes where nombre = 'Gamarra')), 'La Victoria',
  '21. En Lima la ubicación es el distrito');
select throws_ok($$ update public.sedes set ciudad_id = (select id from public.ciudades where nombre = 'Lima' and empresa_id = (select rp from d))
                    where nombre = 'Taller Ica' $$, '23514', null, '22. Pasar una dirección a Lima sin distrito no se guarda');
-- El id de una ciudad ajena se toma como administrador: el coordinador ni la ve.
select pg_temp.vuelve_a_postgres();
create temp table ajena on commit drop as select id from public.ciudades where nombre = 'Lima' and empresa_id = (select otra from d);
grant select on ajena to authenticated;
select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ insert into public.sedes (cliente_id, nombre, direccion, distrito, ciudad_id)
                    values ((select id from cl), 'Ajena', 'Jr. Dos 2', 'Surco', (select id from ajena)) $$,
  '23514', null, '23. No se usa una ciudad de otra empresa');
select pg_temp.como('coordinador@otra.test');
select is(public.ubicacion_sede((select id from public.sedes where nombre = 'Gamarra')), null, '24. Otra empresa no lee la ubicación');

-- ---------------------------------------------------------
-- SIMON v1.2
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select public.cambiar_prioridad((select hoy from d), 'urgente');
select public.poner_en_espera((select espera from d),
  (select id from public.motivos_espera where empresa_id = (select rp from d) and nombre = 'Aprobación de cotización'), 'Se envió cotización');
select public.poner_en_espera((select otra_espera from d),
  (select id from public.motivos_espera where empresa_id = (select rp from d) and nombre = 'Pieza o repuesto'), 'Falta repuesto');

select pg_temp.como('tv-sala@simon.local');
create temp table v on commit drop as select public.simon_vista_programacion('TV-SALA-01') as r;
create temp table s on commit drop as select x from v, jsonb_array_elements(r -> 'servicios') x;
select is((select x ->> 'prioridad' || ' / ' || (x ->> 'ubicacion') from s where x ->> 'numero_orden' = 'OS-2026-00011'),
  'urgente / La Victoria', '25. La TV recibe la prioridad real y la ubicación');
select is((select count(*)::int from s where x ->> 'prioridad' = 'normal'
            and (x ->> 'n')::int < (select (y ->> 'n')::int from s z(y) where y ->> 'numero_orden' = 'OS-2026-00011')), 0,
  '26. Ningún servicio normal va antes del urgente');
select is((select x ->> 'estado' from s where x ->> 'numero_orden' = 'OS-2026-00018'), 'cotizar',
  '27. En espera por cotización se muestra como cotizar');
select is((select x ->> 'estado' from s where x ->> 'numero_orden' = 'OS-2026-00019'), 'en_espera',
  '28. Otro motivo de espera sigue en espera');
select is((select (r -> 'indicadores' ->> 'por_cotizar')::int from v), 1, '29. Indicador por cotizar');
select is((select x ->> 'hora' from s where x ->> 'numero_orden' = 'OS-2026-00018'), null, '30. Cotizar va sin hora, como en espera');

select * from finish();
rollback;
