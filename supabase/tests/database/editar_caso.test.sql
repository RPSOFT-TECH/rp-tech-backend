-- =========================================================
-- RPT-S6-T06: editar el caso con historial (quién, cuándo y por qué).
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
select c.id as caso, c.cliente_id as cliente, c.empresa_id as emp,
       (select k.id from public.contactos k where k.cliente_id = c.cliente_id and k.id <> c.contacto_id limit 1) as otro_contacto,
       (select e.id from public.equipos e where e.cliente_id <> c.cliente_id and e.empresa_id = c.empresa_id limit 1) as equipo_ajeno,
       (select t.id from public.tipos_servicio t where t.empresa_id = c.empresa_id and t.nombre = 'Reparación') as reparacion,
       (select id from public.casos where numero = 'OS-2026-00020') as cerrado
from public.casos c where c.numero = 'OS-2026-00017';
grant select on d to authenticated;

select pg_temp.como('coordinador@rptech.test');
select is((select jsonb_array_length(public.editar_caso((select caso from d),
            jsonb_build_object('telefono', '988777666', 'incidencia', 'La impresora no enciende (actualizado)',
                               'prioridad', 'critica', 'tipo_servicio_id', (select reparacion from d)),
            'El cliente llamó con más detalle'))), 4, '1. El coordinador cambia cuatro datos a la vez');
select is((select telefono || ' / ' || prioridad from public.casos where id = (select caso from d)), '988777666 / critica',
  '2. Los datos cambian en el caso');
select is((select count(*)::int from public.historial_cambios_caso where caso_id = (select caso from d)), 4,
  '3. Un registro en el historial por cada campo');
select pg_temp.vuelve_a_postgres();
select is((select nuevo || ' por ' || (select email from auth.users where id = usuario_id) || ': ' || motivo
             from public.historial_cambios_caso where caso_id = (select caso from d) and campo = 'servicio'),
  'Reparación por coordinador@rptech.test: El cliente llamó con más detalle', '4. Con nombre legible, quién y por qué');
select pg_temp.como('coordinador@rptech.test');
select is((select jsonb_array_length(public.editar_caso((select caso from d), jsonb_build_object('telefono', '988777666'), 'Sin cambio real'))),
  0, '5. Repetir el mismo valor no suma historial');
select ok((select otro_contacto is null from d) or (select jsonb_array_length(public.editar_caso((select caso from d),
            jsonb_build_object('contacto_id', (select otro_contacto from d)), 'Cambió el responsable')) = 1),
  '6. Cambia el contacto por otro del mismo cliente');
select throws_ok($$ select public.editar_caso((select caso from d), jsonb_build_object('equipo_id', (select equipo_ajeno from d)), 'Equipo de otro cliente') $$,
  '23514', null, '7. No acepta un equipo de otro cliente');
select throws_ok($$ select public.editar_caso((select caso from d), jsonb_build_object('telefono', '999111222'), 'no') $$,
  '22023', null, '8. Sin motivo no se edita');
select throws_ok($$ select public.editar_caso((select caso from d), jsonb_build_object('estado', 'cerrado'), 'Intento de cerrar') $$,
  '22023', null, '9. El estado no se edita por aquí');
select public.anular_caso((select cerrado from d), 'Prueba: caso registrado por error');
select throws_ok($$ select public.editar_caso((select cerrado from d), jsonb_build_object('telefono', '999111222'), 'Caso anulado') $$,
  '22023', null, '10. Un caso anulado (o cerrado) no se edita');

select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.editar_caso((select caso from d), jsonb_build_object('telefono', '999111222'), 'Soy técnico') $$,
  '42501', null, '11. El técnico no edita el caso');
select is((select count(*)::int from public.historial_cambios_caso where caso_id = (select caso from d)), 0,
  '12. El técnico no ve el historial de un caso que no es suyo');
select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
