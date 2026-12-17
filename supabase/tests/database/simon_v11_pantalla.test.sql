-- =========================================================
-- SIMON v1.1: vistas nuevas, tema y música, anuncios, cinta, meta,
-- actividades, notas de "sin registro" y mes fijado.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(37);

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

-- Persona de prueba: martes 3/11 sin marcación (con nota), miércoles 4/11 tarde (con nota que no aplica).
insert into public.asistencia_personas (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero)
values ((select rp from d), 'Nora Nota', 'Nora', 'N11');
insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen)
select (select rp from d), id, '2026-11-04', '09:10', 'manual' from public.asistencia_personas where codigo_huellero = 'N11';
create temp table nora on commit drop as select id from public.asistencia_personas where codigo_huellero = 'N11';
grant select on nora to authenticated;

-- ---------------------------------------------------------
-- 1. Vistas nuevas
-- ---------------------------------------------------------
insert into public.simon_pantalla_vistas (empresa_id, pantalla_id, vista, orden, segundos)
select (select rp from d), (select tv1 from d), x.v, x.o, 10
from (values ('anuncios', 5), ('meta', 6), ('actividades', 7), ('proximos_servicios', 8)) x(v, o);

select pg_temp.como('tv-sala@simon.local');
select is(public.simon_orden('TV-SALA-01', 'ir_a', 'anuncios') ->> 'vista_actual', 'anuncios', '1. La TV va a la vista de anuncios');
select is(public.simon_orden('TV-SALA-01', 'siguiente') ->> 'vista_actual', 'meta', '2. Las vistas nuevas rotan en su orden');
select pg_temp.vuelve_a_postgres();
select throws_ok($$ insert into public.simon_pantalla_vistas (empresa_id, pantalla_id, vista, orden)
                   values ((select rp from d), (select tv1 from d), 'ranking', 9) $$,
  '23514', null, '3. Una vista que no existe se rechaza');

-- ---------------------------------------------------------
-- 2. Tema y música
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
select is(public.simon_ajustar_pantalla('TV-SALA-01', '{"tema": "oscuro", "musica_lista": "lista-1", "musica_sonando": true}') - 'musica_saltar_en',
  '{"tema": "oscuro", "musica_lista": "lista-1", "musica_sonando": true}'::jsonb, '4. El coordinador cambia tema y música');
select ok((public.simon_ajustar_pantalla('TV-SALA-01', '{"saltar": true}') ->> 'musica_saltar_en') is not null,
  '5. saltar marca la hora para pasar a la siguiente canción');
select is(public.simon_ajustar_pantalla('TV-SALA-01', '{"musica_lista": null}') ->> 'tema', 'oscuro',
  '6. Un ajuste no borra los demás');
select throws_ok($$ select public.simon_ajustar_pantalla('TV-SALA-01', '{"volumen": 3}') $$, '22023', null, '7. Un ajuste desconocido da error');
select throws_ok($$ select public.simon_ajustar_pantalla('TV-SALA-01', '{"tema": "azul"}') $$, '22023', null, '8. Un tema inválido da error');
select throws_ok($$ select public.simon_ajustar_pantalla('TV-NO-EXISTE', '{"tema": "claro"}') $$, 'P0002', null, '9. Pantalla inexistente');

select pg_temp.como('tv-sala@simon.local');
select is((select tema || ' ' || musica_sonando from public.simon_pantalla_estado), 'oscuro true',
  '10. La TV lee su tema y su música en el estado (Realtime)');
select throws_ok($$ select public.simon_ajustar_pantalla('TV-SALA-01', '{"tema": "claro"}') $$, '42501', null,
  '11. La pantalla no se ajusta a sí misma');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.simon_ajustar_pantalla('TV-SALA-01', '{"tema": "claro"}') $$, '42501', null,
  '12. El técnico no ajusta la pantalla');
-- La otra empresa tiene su propia TV-SALA-01: la ajusta sin tocar la de RP Tech.
select pg_temp.como('coordinador@otra.test');
select public.simon_ajustar_pantalla('TV-SALA-01', '{"tema": "claro"}');
select pg_temp.vuelve_a_postgres();
select is((select tema from public.simon_pantalla_estado where pantalla_id = (select tv1 from d)), 'oscuro',
  '13. Otra empresa ajusta su pantalla, no la de RP Tech');

-- ---------------------------------------------------------
-- 3. Anuncios, cinta y meta
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
insert into public.simon_anuncios (titulo, descripcion, responsables) values ('Capacitación', 'Sala 2', '{Ana,Luis}');
insert into public.simon_cinta (tipo, texto) values ('logro', '0 tardanzas ayer');
insert into public.simon_metas (anio, mes, porcentaje) values (2026, 12, 40);

select pg_temp.como('tv-sala@simon.local');
select is((select count(*)::int from public.simon_anuncios), 1, '14. La TV lee los anuncios');
select is((select texto from public.simon_cinta), '0 tardanzas ayer', '15. La TV lee la cinta');
select is((select porcentaje from public.simon_metas where anio = 2026 and mes = 12), 40, '16. La TV lee la meta');
select throws_ok($$ insert into public.simon_anuncios (empresa_id, titulo) values ((select rp from d), 'Desde la TV') $$,
  '42501', null, '17. La TV no escribe anuncios');

select is((select count(*)::int from public.simon_pantalla_vistas where pantalla_id = (select tv1 from d)), 8,
  '17b. La TV lee qué vistas rotan en su pantalla');
select is((select count(*)::int from public.simon_configuracion), 1, '17c. La TV lee la configuración de su empresa');

select pg_temp.como('tecnico1@rptech.test');
select is((select count(*)::int from public.simon_anuncios), 0, '18. El técnico no ve los anuncios del módulo');
select is((select count(*)::int from public.simon_configuracion), 0, '18b. El técnico no lee la configuración');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.simon_cinta), 0, '19. Otra empresa no ve la cinta');

select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ insert into public.simon_cinta (tipo, texto) values ('chisme', 'x') $$, '23514', null, '20. Tipo de cinta inválido');
-- v1.3: un mes puede tener varias metas (antes era una sola).
select lives_ok($$ insert into public.simon_metas (anio, mes, porcentaje, titulo) values (2026, 12, 50, 'Segunda meta') $$,
  '21. Un mes puede tener varias metas (v1.3)');
select throws_ok($$ insert into public.simon_metas (anio, mes, porcentaje) values (2026, 11, 120) $$, '23514', null,
  '22. La meta va de 0 a 100');

-- ---------------------------------------------------------
-- 4. Actividades y bitácora
-- ---------------------------------------------------------
insert into public.simon_actividades (persona_id, titulo, estado) values ((select id from nora), 'Ordenar repuestos', 'en_curso');
insert into public.simon_actividades_bitacora (actividad_id, autor_nombre, accion, que_hizo)
select id, 'Nora', 'avance', 'Clasifiqué cabezales' from public.simon_actividades where titulo = 'Ordenar repuestos';

select pg_temp.vuelve_a_postgres();
select is((select b.empresa_id from public.simon_actividades_bitacora b), (select rp from d),
  '23. La entrada de bitácora toma la empresa de su actividad');

select pg_temp.como('coordinador@rptech.test');
update public.simon_actividades_bitacora set que_hizo = 'otra cosa';
delete from public.simon_actividades_bitacora;
select pg_temp.vuelve_a_postgres();
select is((select que_hizo from public.simon_actividades_bitacora), 'Clasifiqué cabezales',
  '24. La bitácora no se edita ni se borra');

select pg_temp.como('tv-sala@simon.local');
select is((select a.titulo || ' / ' || b.accion from public.simon_actividades a join public.simon_actividades_bitacora b on b.actividad_id = a.id),
  'Ordenar repuestos / avance', '25. La TV lee actividades y bitácora');

select pg_temp.como('coordinador@otra.test');
select throws_ok($$ insert into public.simon_actividades (persona_id, titulo) values ((select id from nora), 'Ajena') $$,
  '23514', null, '26. Una actividad no apunta a personas de otra empresa');

-- ---------------------------------------------------------
-- 5. Notas de "sin registro"
-- ---------------------------------------------------------
select pg_temp.como('coordinador@rptech.test');
insert into public.asistencia_notas_dia (persona_id, fecha, motivo)
values ((select id from nora), '2026-11-03', 'Olvidó marcar'), ((select id from nora), '2026-11-04', 'No aplica: llegó tarde');
select pg_temp.vuelve_a_postgres();

select is((select estado || ' / ' || motivo from public.asistencia_calcular((select rp from d), '2026-11-03', '2026-11-03') where persona_id = (select id from nora)),
  'sin_registro / Olvidó marcar', '27. Un día sin registro muestra la nota de la coordinación');
select is((select estado || ' / ' || coalesce(motivo, '-') from public.asistencia_calcular((select rp from d), '2026-11-04', '2026-11-04') where persona_id = (select id from nora)),
  'tardanza / -', '28. Con marcación, la nota no se muestra');
select is((select empresa_id from public.asistencia_notas_dia where fecha = '2026-11-03'), (select rp from d),
  '29. La nota toma la empresa de la persona');

select pg_temp.como('gerente@rptech.test');
select is((select c ->> 'motivo'
           from jsonb_array_elements(public.simon_vista_puntualidad_semana('TV-SALA-01', '2026-11-02') -> 'personas') p,
                jsonb_array_elements(p -> 'celdas') c
           where p ->> 'persona_id' = (select id::text from nora) and c ->> 'fecha' = '2026-11-03'),
  'Olvidó marcar', '30. La vista semanal muestra la nota en la celda');

select pg_temp.como('tv-sala@simon.local');
select is((select count(*)::int from public.asistencia_notas_dia), 0, '31. La TV no lee la tabla de notas');

-- ---------------------------------------------------------
-- 6. Mes fijado para la TV
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
update public.simon_configuracion set mes_tv_anio = 2026, mes_tv_mes = 9 where empresa_id = (select rp from d);
select pg_temp.como('tv-sala@simon.local');
select is((public.simon_vista_puntualidad_mes() ->> 'mes')::int, 9, '32. Sin año ni mes, la TV ve el mes fijado');
select is((public.simon_vista_puntualidad_mes(2026, 10) ->> 'mes')::int, 10, '33. Con año y mes, manda lo pedido');
select pg_temp.vuelve_a_postgres();
select throws_ok($$ update public.simon_configuracion set mes_tv_anio = 2026, mes_tv_mes = null $$, '23514', null,
  '34. Año y mes se fijan juntos');

select * from finish();
rollback;
