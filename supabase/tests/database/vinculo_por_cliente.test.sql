-- =========================================================
-- Vincular el histórico: equipo y sede solo del cliente elegido.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(7);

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

-- Dos clientes con máquinas de nombre parecido.
insert into public.clientes (empresa_id, razon_social, ruc)
select e.id, x.nombre, x.ruc from public.empresas e, (values ('VINCULO UNO S.A.C.', '20999200001'), ('VINCULO DOS S.A.C.', '20999200002')) as x(nombre, ruc)
where e.nombre = 'RP Tech Demo';
insert into public.sedes (cliente_id, nombre, direccion, distrito, principal)
select id, 'Planta', case when ruc = '20999200001' then 'Av. Ignacio Cossio 100' else 'Av. Cossio 200' end, 'La Victoria', true
from public.clientes where ruc in ('20999200001', '20999200002');
insert into public.equipos (cliente_id, sede_id, linea_id, modelo, numero_serie, fecha_instalacion)
select c.id, s.id, (select l.id from public.lineas_maquina l where l.empresa_id = c.empresa_id and l.nombre = 'DTF'),
       case when c.ruc = '20999200001' then 'DTF 4H' else 'DTF 4H PRO' end,
       case when c.ruc = '20999200001' then 'VIN-0001' else 'VIN-0002' end, current_date - 100
from public.clientes c join public.sedes s on s.cliente_id = c.id where c.ruc in ('20999200001', '20999200002');

create temp table d on commit drop as
select (select id from public.clientes where ruc = '20999200001') as uno,
       (select id from public.clientes where ruc = '20999200002') as dos,
       (select id from public.clientes c where c.empresa_id <> (select empresa_id from public.clientes where ruc = '20999200001') limit 1) as ajeno;
grant select on d to authenticated;

select pg_temp.como('coordinador@rptech.test');

-- 1-2. Con cliente: solo sus equipos, aunque el de otro se parezca.
select is((select count(*)::int from public.sugerir_vinculo('equipo', 'DTF 4H PRO', 8, (select uno from d))), 1,
  'Con cliente elegido, solo aparecen sus equipos');
select is((select etiqueta from public.sugerir_vinculo('equipo', 'DTF 4H PRO', 8, (select uno from d))), 'DTF 4H · S/N VIN-0001',
  'Propone la máquina del cliente aunque el texto se parezca más a la de otro');

-- 3. Aunque el texto no se parezca, se listan las del cliente (son pocas).
select is((select count(*)::int from public.sugerir_vinculo('equipo', 'zzz', 8, (select uno from d))), 1,
  'Lista las máquinas del cliente aunque el texto no se parezca');

-- 4. Sede: solo las del cliente.
select is((select count(*)::int from public.sugerir_vinculo('sede', 'Cossio', 8, (select dos from d))), 1,
  'Con cliente elegido, solo aparecen sus sedes');

-- 5. Sin cliente: como antes, busca en toda la empresa.
select ok((select count(*) from public.sugerir_vinculo('equipo', 'VIN-000', 8)) >= 2,
  'Sin cliente elegido, busca en toda la empresa');

-- 6. Un cliente de otra empresa no devuelve nada.
select is((select count(*)::int from public.sugerir_vinculo('equipo', 'DTF', 8, (select ajeno from d))), 0,
  'Un cliente de otra empresa no devuelve nada');

-- 7. El técnico no sugiere vínculos.
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select * from public.sugerir_vinculo('equipo', 'DTF', 8, (select uno from d)) $$, '42501', null,
  'El técnico no vincula reportes históricos');

select * from finish();
rollback;
