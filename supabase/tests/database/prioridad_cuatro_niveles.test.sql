-- =========================================================
-- RPT-S6-T04: prioridad del caso en cuatro niveles.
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
select (select id from public.casos where numero = 'OS-2026-00017') as caso;
grant select on d to authenticated;

select is((select count(*)::int from public.casos where prioridad not in ('critica', 'alta', 'media', 'programada')), 0,
  '1. Ningún caso queda con normal o urgente');
select is((select column_default from information_schema.columns
            where table_schema = 'public' and table_name = 'casos' and column_name = 'prioridad'), '''media''::text',
  '2. Un caso nuevo nace con prioridad media');

select pg_temp.como('coordinador@rptech.test');
select is(public.cambiar_prioridad((select caso from d), 'critica'), 'critica', '3. Crítica');
select is(public.cambiar_prioridad((select caso from d), 'programada'), 'programada', '4. Programada');
select is(public.cambiar_prioridad((select caso from d), 'urgente'), 'alta', '5. Urgente (pantalla de antes) se guarda como alta');
select is(public.cambiar_prioridad((select caso from d), 'normal'), 'media', '6. Normal (pantalla de antes) se guarda como media');
update public.casos set prioridad = 'urgente' where id = (select caso from d);
select is((select prioridad from public.casos where id = (select caso from d)), 'alta',
  '7. Un update directo con urgente también se traduce');
select throws_ok($$ select public.cambiar_prioridad((select caso from d), 'baja') $$, '22023', null,
  '8. Un nivel fuera de la lista da error claro');
select pg_temp.vuelve_a_postgres();
select throws_ok($$ update public.casos set prioridad = 'baja' where id = (select caso from d) $$, '23514', null,
  '9. La base no acepta un nivel fuera de la lista');

-- En una transacción todos los cambios tienen la misma hora: se comparan como conjunto.
select is((select string_agg(anterior || '>' || nueva, ',' order by anterior || '>' || nueva) from public.historial_prioridad
            where caso_id = (select caso from d)),
  'alta>media,critica>programada,media>alta,media>critica,programada>alta', '10. Cada cambio queda en el historial');
select is(public.rango_prioridad('critica')::text || public.rango_prioridad('alta') || public.rango_prioridad('media')
          || public.rango_prioridad('programada'), '1234', '11. Orden: crítica, alta, media, programada');

-- SIMON sigue recibiendo el nivel y la prioridad de antes.
select pg_temp.como('tv-sala@simon.local');
select is((select x ->> 'prioridad_nivel' || ' ' || (x ->> 'prioridad')
             from jsonb_array_elements(public.simon_vista_programacion('TV-SALA-01') -> 'servicios') x
            where x ->> 'numero_orden' = 'OS-2026-00017'), 'alta urgente',
  '12. La TV recibe alta y, para la pantalla actual, urgente');
select pg_temp.vuelve_a_postgres();

select * from finish();
rollback;
