-- =========================================================
-- SIMON v1.5: un caso de RP-TECH en atención con su visita en
-- un día futuro aparece en "Próximos" (rama rptech), como los
-- servicios manuales activos con fecha futura.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(5);

create temp table d on commit drop as
select e.id as rp, (now() at time zone 'America/Lima')::date as hoy
from public.empresas e where e.nombre = 'RP Tech Demo';

-- Un caso de los datos de ejemplo pasa a "en atención" con su última visita
-- dentro de 7 días (como OS-2026-00013 en producción).
create temp table caso on commit drop as
select c.id, c.numero
from public.casos c
where c.empresa_id = (select rp from d)
  and exists (select 1 from public.reportes r where r.caso_id = c.id)
order by c.numero
limit 1;

alter table public.casos disable trigger user;
alter table public.reportes disable trigger user;
update public.casos set estado = 'en_atencion', motivo_espera_id = null where id = (select id from caso);
update public.reportes r set fecha_programada = (select hoy from d) + 7
where r.id = (select r2.id from public.reportes r2 where r2.caso_id = (select id from caso) order by r2.numero_visita desc limit 1);
alter table public.casos enable trigger user;
alter table public.reportes enable trigger user;

grant select on d to authenticated;
select set_config('request.jwt.claims',
  json_build_object('sub', (select id from auth.users where email = 'tv-sala@simon.local'), 'role', 'authenticated')::text, true);
select set_config('role', 'authenticated', true);
create temp table rpt on commit drop as
select public.simon_vista_programacion('TV-SALA-01', (select hoy from d), 'rptech') as r;
create temp table dia on commit drop as
select public.simon_vista_programacion('TV-SALA-01', (select hoy from d) + 7, 'rptech') as r;
select set_config('role', 'postgres', true);

create temp table fila on commit drop as
select x as s from rpt, jsonb_array_elements(r -> 'servicios') x
where x ->> 'numero_orden' = (select numero from caso);

select is((select count(*)::int from fila), 1,
  '1. El caso en atención con visita futura llega con la fecha de hoy (para Próximos)');
select is((select s ->> 'estado' from fila), 'atendiendo',
  '2. Conserva su estado (atendiendo)');
select ok(not exists (
    select 1 from rpt, jsonb_array_elements(r -> 'servicios') b, fila
    where coalesce((b ->> 'fecha')::date, (select hoy from d)) <= (select hoy from d)
      and (fila.s ->> 'n')::int < (b ->> 'n')::int),
  '3. Va después de todos los servicios de hoy');
select is((select (r -> 'indicadores' ->> 'atendiendo')::int from rpt),
          (select count(*)::int from rpt, jsonb_array_elements(r -> 'servicios') x
            where x ->> 'estado' = 'atendiendo' and (x ->> 'fecha')::date = (select hoy from d)),
  '4. No suma en "atendiendo" de hoy');
select is((select count(*)::int from dia, jsonb_array_elements(r -> 'servicios') x
            where x ->> 'numero_orden' = (select numero from caso)), 1,
  '5. El día de su visita sigue apareciendo (sin duplicarse)');

select * from finish();
rollback;
