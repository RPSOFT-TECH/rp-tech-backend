begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(11);

insert into public.empresas (nombre, ruc)
values ('Empresa Catálogo SINOT', '20999999931'),
       ('Otra Empresa Catálogo SINOT', '20999999932');

create temp table e on commit drop as
select
  (select id from public.empresas where nombre = 'Empresa Catálogo SINOT') as empresa,
  (select id from public.empresas where nombre = 'Otra Empresa Catálogo SINOT') as otra;
grant select on e to authenticated;

insert into public.sinot_motivos (empresa_id, tipo, nombre, orden, activo)
select empresa, x.tipo, x.nombre, x.orden, x.activo
from e
cross join (values
  ('decision', 'Decisión de prueba', 1, true),
  ('novedad', 'Novedad de prueba', 2, true),
  ('anulacion', 'Anulación de prueba', 3, false)
) as x(tipo, nombre, orden, activo);

insert into public.sinot_motivos (empresa_id, tipo, nombre)
select otra, 'decision', 'Motivo de otra empresa' from e;

create or replace function pg_temp.como_sinot(p_empresa uuid, p_rol text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claim.empresa_id', p_empresa::text, true);
  perform set_config('request.jwt.claim.role_app', p_rol, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

select pg_temp.como_sinot((select empresa from e), 'gerente');
select is((select count(*)::int from public.sinot_motivos), 3,
  'La gerencia ve todos los motivos de su empresa, también los inactivos');
select is((select count(*)::int from public.sinot_motivos where tipo = 'anulacion'), 1,
  'El catálogo guarda motivos de anulación');
select lives_ok(
  $$insert into public.sinot_motivos (empresa_id, tipo, nombre)
    values ((select empresa from e), 'decision', 'Nuevo motivo')$$,
  'La gerencia puede agregar motivos');
select is((select count(*)::int from public.sinot_motivos), 4,
  'El motivo agregado queda disponible en su empresa');
select lives_ok(
  $$update public.sinot_motivos set activo = false
    where empresa_id = (select empresa from e) and nombre = 'Nuevo motivo'$$,
  'La gerencia puede desactivar motivos sin borrarlos');
select is((select activo from public.sinot_motivos where nombre = 'Nuevo motivo'), false,
  'La desactivación conserva el motivo');
select throws_ok(
  $$insert into public.sinot_motivos (empresa_id, tipo, nombre)
    values ((select empresa from e), 'tipo_invalido', 'No permitido')$$,
  '23514', null, 'Solo se aceptan decision, novedad y anulacion');
select throws_ok(
  $$delete from public.sinot_motivos where nombre = 'Decisión de prueba'$$,
  '42501', null, 'La eliminación física no está permitida');

select pg_temp.como_sinot((select empresa from e), 'coordinador');
select is((select count(*)::int from public.sinot_motivos), 4,
  'Coordinación puede leer el catálogo de su empresa');
select throws_ok(
  $$insert into public.sinot_motivos (empresa_id, tipo, nombre)
    values ((select empresa from e), 'novedad', 'No permitido')$$,
  '42501', null, 'Coordinación no puede editar el catálogo');

select pg_temp.como_sinot((select otra from e), 'gerente');
select is((select count(*)::int from public.sinot_motivos), 1,
  'La gerencia no ve motivos de otra empresa');

select * from finish();
rollback;
