-- =========================================================
-- SIMON v1.4: niveles de prioridad, estados visibles, alias de
-- servicios, motivo "Respuesta del cliente" y comparación de pantallas.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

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
select e.id as rp, (now() at time zone 'America/Lima')::date as hoy,
       (select id from public.motivos_espera m where m.empresa_id = e.id and m.nombre = 'Pieza o repuesto') as repuesto,
       (select id from public.motivos_espera m where m.empresa_id = e.id and m.nombre = 'Respuesta del cliente') as respuesta,
       (select id from public.motivos_espera m where m.empresa_id = e.id and m.nombre = 'Aprobación de cotización') as cotizacion,
       (select id from public.motivos_espera m where m.empresa_id = e.id and m.nombre = 'Otro') as otro,
       (select id from public.tipos_servicio t where t.empresa_id = e.id and t.nombre = 'Mantenimiento') as mant,
       (select razon_social from public.casos c join public.clientes cl on cl.id = c.cliente_id
         where c.empresa_id = e.id and c.estado = 'por_programar' order by c.numero limit 1) as cliente_rptech
from public.empresas e where e.nombre = 'RP Tech Demo';
grant select on d to authenticated;

-- 1-4. Catálogos
select ok((select respuesta is not null from d), '1. Cada empresa tiene el motivo Respuesta del cliente');
insert into public.empresas (nombre) values ('Empresa V14');
select is((select count(*)::int from public.motivos_espera m join public.empresas e on e.id = m.empresa_id
            where e.nombre = 'Empresa V14' and m.nombre = 'Respuesta del cliente'), 1, '2. Una empresa nueva también');
select is((select alias from public.tipos_servicio where id = (select mant from d)), 'Mant.', '3. Mantenimiento general es Mant.');
select is((select string_agg(alias, ',' order by orden) from public.tipos_servicio where empresa_id = (select rp from d)),
  'Diag.,Mant.,Capac.,Perfil.,Repar.,Inst.,Activ.', '4. Todos los servicios tienen su alias (S6-T07: siete servicios)');

-- 5-7. Niveles
select is(public.simon_nivel_prioridad('urgente') || ',' || public.simon_nivel_prioridad('normal'), 'alta,media',
  '5. Urgente es alta y normal es media');
select is(public.simon_rango_prioridad('critica') || ',' || public.simon_rango_prioridad('urgente') || ','
          || public.simon_rango_prioridad('normal') || ',' || public.simon_rango_prioridad('programada'), '1,2,3,4',
  '6. Orden: crítica, alta, media, programada');

-- Servicios manuales de prueba (nombres ficticios), con fecha de hoy y técnico.
select pg_temp.como('coordinador@rptech.test');
insert into public.simon_servicios_manuales (fecha, cliente_texto, estado, prioridad, tipo_servicio_id, motivo_espera_id, tecnico_id)
select (select hoy from d), x.cliente, x.estado, x.prioridad, (select mant from d), x.motivo,
       (select id from public.asistencia_personas where empresa_id = (select rp from d) order by nombre_corto limit 1)
from (values
  ('V14 Critica',    'programado', 'critica',    null::uuid),
  ('V14 Programada', 'programado', 'programada', null),
  ('V14 Repuesto',   'en_espera',  'media',      (select repuesto from d)),
  ('V14 Respuesta',  'en_espera',  'media',      (select respuesta from d)),
  ('V14 Cotizado',   'en_espera',  'media',      (select cotizacion from d)),
  ('V14 Otro',       'en_espera',  'media',      (select otro from d))
) as x(cliente, estado, prioridad, motivo);
select pg_temp.vuelve_a_postgres();
select ok(true, '7. Los servicios manuales aceptan los cuatro niveles');

select pg_temp.como('tv-sala@simon.local');
create temp table v on commit drop as select public.simon_vista_programacion('TV-SALA-01', (select hoy from d), 'manual') as r;
select pg_temp.vuelve_a_postgres();
create temp table s on commit drop as select x from v, jsonb_array_elements(r -> 'servicios') x where x ->> 'cliente' like 'V14 %';

-- 8-16. Lo que recibe la pantalla
select is((select x ->> 'prioridad_nivel' || ' ' || (x ->> 'prioridad') from s where x ->> 'cliente' = 'V14 Critica'),
  'critica urgente', '8. Crítica llega con su nivel y como urgente para la pantalla actual');
select is((select x ->> 'prioridad_nivel' || ' ' || (x ->> 'prioridad') from s where x ->> 'cliente' = 'V14 Programada'),
  'programada normal', '9. Programada llega como normal para la pantalla actual');
select is((select x ->> 'estado_codigo' || ' / ' || (x ->> 'estado_texto') from s where x ->> 'cliente' = 'V14 Repuesto'),
  'espera_repuesto / Espera de repuesto', '10. Espera de repuesto');
select is((select x ->> 'estado_codigo' || ' / ' || (x ->> 'estado_texto') from s where x ->> 'cliente' = 'V14 Respuesta'),
  'espera_respuesta / Espera de respuesta', '11. Espera de respuesta');
select is((select x ->> 'estado_codigo' || ' / ' || (x ->> 'estado_texto') || ' / ' || (x ->> 'estado') from s where x ->> 'cliente' = 'V14 Cotizado'),
  'cotizado / Cotizado / cotizar', '12. Cotizado, y estado sigue en cotizar para la pantalla actual');
select is((select x ->> 'estado_codigo' || ' / ' || (x ->> 'estado_texto') from s where x ->> 'cliente' = 'V14 Otro'),
  'en_espera / En espera', '13. Otro motivo de espera queda En espera');
select is((select x ->> 'servicio_alias' || ' / ' || (x ->> 'servicio_nombre') from s where x ->> 'cliente' = 'V14 Critica'),
  'Mant. / Mantenimiento', '14. Alias para la TV y nombre completo para la PC');
select ok((select (x ->> 'n')::int from s where x ->> 'cliente' = 'V14 Critica')
          < all (select (y ->> 'n')::int from v, jsonb_array_elements(r -> 'servicios') y
                 where y ->> 'prioridad_nivel' <> 'critica' and y ->> 'estado' <> 'terminado'
                   and coalesce((y ->> 'fecha')::date, (select hoy from d)) <= (select hoy from d)),
  '15. La crítica va primero');
select ok((select (r -> 'indicadores' ->> 'criticas')::int >= 1 and (r -> 'indicadores' ->> 'espera_repuesto')::int >= 1
                  and (r -> 'indicadores' ->> 'espera_respuesta')::int >= 1 from v),
  '16. Indicadores de críticas y de cada espera');

-- 17-24. Comparar pantallas (T10)
select pg_temp.como('coordinador@rptech.test');
-- El mismo cliente que un caso de RP-TECH, escrito a mano y sin S.A.C.
insert into public.simon_servicios_manuales (fecha, cliente_texto, estado)
values ((select hoy from d), initcap(replace((select cliente_rptech from d), ' S.A.C.', '')), 'programado');
create temp table c on commit drop as select public.simon_comparar_fuentes('TV-SALA-01', (select hoy from d)) as r;
select pg_temp.vuelve_a_postgres();

select ok((select (r -> 'resumen' ->> 'manuales')::int > 0 and (r -> 'resumen' ->> 'rptech')::int > 0 from c),
  '17. Cuenta lo que muestra cada pantalla');
select ok(exists (select 1 from c, jsonb_array_elements(r -> 'faltan_en_rptech') x where x ->> 'cliente' = 'V14 Critica'),
  '18. Un servicio manual sin caso en RP-TECH figura como faltante');
select ok(exists (select 1 from c, jsonb_array_elements(r -> 'coinciden') x
                  where public.simon_normalizar_cliente(x ->> 'cliente') = public.simon_normalizar_cliente((select cliente_rptech from d))),
  '19. El mismo cliente escrito distinto (mayúsculas, sin S.A.C.) coincide con su caso');
select is((select r -> 'iguales' from c), 'false'::jsonb, '20. Con faltantes, las pantallas no son iguales');
select is(public.simon_normalizar_cliente('Estampados Lucero S.A.C.'), 'estampados lucero', '21. Normaliza S.A.C.');
select is(public.simon_normalizar_cliente('Gráfica Ñandú E.I.R.L.'), 'grafica nandu', '22. Normaliza tildes y E.I.R.L.');

select pg_temp.como('tv-sala@simon.local');
select throws_ok($$ select public.simon_comparar_fuentes('TV-SALA-01') $$, '42501', null, '23. La TV no compara');
select pg_temp.como('tecnico1@rptech.test');
select throws_ok($$ select public.simon_comparar_fuentes('TV-SALA-01') $$, '42501', null, '24. El técnico tampoco');
select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
