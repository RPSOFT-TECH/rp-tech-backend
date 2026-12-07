-- =========================================================
-- SIMON-S2-T07: órdenes a la pantalla (simon_orden).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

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
select e.id as rp, p.id as tv1
from public.empresas e
join public.simon_pantallas p on p.empresa_id = e.id and p.codigo = 'TV-SALA-01'
where e.nombre = 'RP Tech Demo';
grant select on d to authenticated;

-- Segunda pantalla de la misma empresa, con dos vistas.
insert into public.simon_pantallas (empresa_id, codigo, nombre)
values ((select rp from d), 'TV-TALLER-01', 'Televisor del taller');
insert into public.simon_pantalla_vistas (empresa_id, pantalla_id, vista, orden, segundos)
select (select rp from d), id, x.vista, x.orden, 15
from public.simon_pantallas, (values ('programacion', 1), ('puntualidad_dia', 2)) as x(vista, orden)
where codigo = 'TV-TALLER-01' and empresa_id = (select rp from d);
insert into public.simon_pantalla_estado (empresa_id, pantalla_id, vista_actual)
select (select rp from d), id, 'programacion' from public.simon_pantallas where codigo = 'TV-TALLER-01' and empresa_id = (select rp from d);

-- Estado inicial conocido de TV-SALA-01.
update public.simon_pantalla_estado set vista_actual = 'programacion', en_pausa = false, pausa_hasta = null
where pantalla_id = (select tv1 from d);

-- ---------------------------------------------------------
-- La TV ordena a su pantalla
-- ---------------------------------------------------------
select pg_temp.como('tv-sala@simon.local');

-- 1-4. Siguiente y anterior, en círculo.
select is(public.simon_orden('TV-SALA-01', 'siguiente') ->> 'vista_actual', 'puntualidad_dia', 'Siguiente pasa a la vista que sigue');
select is(public.simon_orden('TV-SALA-01', 'ir_a', 'puntualidad_mes') ->> 'vista_actual', 'puntualidad_mes', 'ir_a fija la vista');
select is(public.simon_orden('TV-SALA-01', 'siguiente') ->> 'vista_actual', 'programacion', 'Después de la última vuelve a la primera');
select is(public.simon_orden('TV-SALA-01', 'anterior') ->> 'vista_actual', 'puntualidad_mes', 'Anterior desde la primera va a la última');

-- 5-7. Pausa de 10 minutos y play.
create temp table pausa on commit drop as select public.simon_orden('TV-SALA-01', 'pausa') as r, now() as en;
select is((select (r ->> 'en_pausa')::boolean from pausa), true, 'Pausa: la pantalla queda en pausa');
select is((select (r ->> 'pausa_hasta')::timestamptz - en from pausa), interval '10 minutes',
  'La pausa dura los 10 minutos de la configuración');
select is(public.simon_orden('TV-SALA-01', 'play') -> 'pausa_hasta', 'null'::jsonb, 'Play levanta la pausa');

-- 8. Una orden de navegación mantiene la pausa vigente.
select public.simon_orden('TV-SALA-01', 'pausa');
select is((public.simon_orden('TV-SALA-01', 'siguiente') ->> 'en_pausa')::boolean, true,
  'Cambiar de vista no levanta la pausa vigente');

-- 9. El estado queda guardado (es lo que la TV recibe por Realtime).
select is((select vista_actual || ' ' || en_pausa from public.simon_pantalla_estado), 'programacion true',
  'La TV lee el estado de su pantalla');

-- 10. Pausa vencida: se considera levantada, sin tareas programadas.
select pg_temp.vuelve_a_postgres();
update public.simon_pantalla_estado set pausa_hasta = now() - interval '1 minute' where pantalla_id = (select tv1 from d);
select pg_temp.como('tv-sala@simon.local');
select is(public.simon_orden('TV-SALA-01', 'siguiente') - 'vista_actual',
  '{"en_pausa": false, "pausa_hasta": null}'::jsonb, 'Una pausa vencida se considera levantada');

-- 11-13. Errores claros.
select throws_ok($$ select public.simon_orden('TV-SALA-01', 'apagar') $$, '22023', null, 'Una acción desconocida da error');
select throws_ok($$ select public.simon_orden('TV-SALA-01', 'ir_a', null) $$, '22023', null, 'ir_a sin vista da error');
select throws_ok($$ select public.simon_orden('TV-SALA-01', 'ir_a', 'otra_vista') $$, '22023', null, 'ir_a a una vista que no tiene la pantalla da error');

-- 14. La pantalla solo ordena a la suya.
select throws_ok($$ select public.simon_orden('TV-TALLER-01', 'siguiente') $$, '42501', null,
  'La pantalla no da órdenes a otra pantalla');

-- Pausa configurable (se prueba en 15).
select pg_temp.vuelve_a_postgres();
update public.simon_configuracion set minutos_pausa = 3 where empresa_id = (select rp from d);

-- ---------------------------------------------------------
-- Administrador
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
create temp table pausa3 on commit drop as select public.simon_orden('TV-TALLER-01', 'pausa') as r, now() as en;
select is((select (r ->> 'pausa_hasta')::timestamptz - en from pausa3), interval '3 minutes',
  'El coordinador pausa otra pantalla con los minutos configurados');

-- 16. Con vistas propias de la pantalla.
select is(public.simon_orden('TV-TALLER-01', 'siguiente') ->> 'vista_actual', 'puntualidad_dia',
  'Cada pantalla rota entre sus propias vistas');

-- 17-18. Las órdenes quedan registradas con su origen; nadie las escribe directo.
select is((select string_agg(accion || ':' || origen, ',' order by creado_en, accion)
           from public.simon_ordenes where pantalla_id = (select id from public.simon_pantallas where codigo = 'TV-TALLER-01')),
  'pausa:admin,siguiente:admin', 'Las órdenes del administrador quedan con origen admin');
select is((select count(*)::int from public.simon_ordenes where pantalla_id = (select tv1 from d) and origen = 'tv'), 9,
  'Las de la TV quedan con origen tv');

-- 19-20. Sin permiso.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.simon_orden('TV-SALA-01', 'siguiente') $$, '42501', null, 'El técnico no da órdenes');
select pg_temp.como('coordinador@otra.test');
select throws_ok($$ select public.simon_orden('TV-TALLER-01', 'siguiente') $$, 'P0002', null,
  'Otra empresa no encuentra la pantalla de RP Tech');

select * from finish();
rollback;
