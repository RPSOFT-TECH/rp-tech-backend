-- =========================================================
-- SIMON: vincular el usuario de una TV (simon_vincular_pantalla).
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(19);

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

create temp table e on commit drop as select id from public.empresas where nombre = 'RP Tech Demo';
grant select on e to authenticated;

create or replace function pg_temp.usuario(p_email text, p_rol text, p_empresa uuid) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', p_email,
          extensions.crypt('x', extensions.gen_salt('bf')), now(),
          jsonb_build_object('provider', 'email', 'empresa_id', p_empresa),
          jsonb_build_object('nombre_completo', p_email), now(), now(), '', '', '', '');
  if p_rol is not null then
    insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
    values (p_empresa, v_id, (select id from public.roles where codigo = p_rol),
            (now() at time zone 'America/Lima')::date - 1);
  end if;
  return v_id;
end;
$$;

create temp table u on commit drop as
select pg_temp.usuario('tv2@simon.test', 'pantalla', (select id from e)) as tv2,
       pg_temp.usuario('sin-rol@simon.test', 'tecnico', (select id from e)) as tecnico,
       pg_temp.usuario('tv-otra@simon.test', 'pantalla', (select id from public.empresas where nombre <> 'RP Tech Demo' limit 1)) as otra;
grant select on u to authenticated;

-- ---------------------------------------------------------
-- 1. El gerente crea y vincula una TV nueva
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
select is(public.simon_vincular_pantalla('tv-sala-02', (select tv2 from u)) - 'usuario_id',
  '{"codigo": "TV-SALA-02", "creada": true, "antes_en": null}'::jsonb,
  '1. Una TV que no existe se crea (el código va en mayúsculas)');

select pg_temp.vuelve_a_postgres();
select is((select usuario_id from public.simon_pantallas where codigo = 'TV-SALA-02' and empresa_id = (select id from e)),
  (select tv2 from u), '2. La TV queda con su usuario');
select is((select count(*)::int from public.simon_pantalla_vistas v join public.simon_pantallas p on p.id = v.pantalla_id
           where p.codigo = 'TV-SALA-02' and p.empresa_id = (select id from e)), 4, '3. La TV nueva tiene las cuatro vistas');
select is((select vista_actual from public.simon_pantalla_estado s join public.simon_pantallas p on p.id = s.pantalla_id
           where p.codigo = 'TV-SALA-02' and p.empresa_id = (select id from e)), 'programacion', '4. Y su estado listo para Realtime');

-- 5-6. La TV nueva ve lo suyo.
select pg_temp.como('tv2@simon.test');
select ok(public.simon_vista_programacion('TV-SALA-02') ? 'indicadores', '5. La TV nueva ve su vista');
select throws_ok($$ select public.simon_vista_programacion('TV-SALA-01') $$, '42501', null, '6. Y no la de otra TV');

-- ---------------------------------------------------------
-- 2. Mover y desvincular
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
select is(public.simon_vincular_pantalla('TV-SALA-03', (select tv2 from u)) ->> 'antes_en', 'TV-SALA-02',
  '7. Vincularlo a otra TV lo mueve: un usuario, una TV');
select pg_temp.vuelve_a_postgres();
select ok((select usuario_id is null from public.simon_pantallas where codigo = 'TV-SALA-02' and empresa_id = (select id from e)),
  '8. La TV anterior queda sin usuario');

select pg_temp.como('gerente@rptech.test');
select is(public.simon_vincular_pantalla('TV-SALA-03', null) ->> 'creada', 'false', '9. Desvincular una TV existente');
select pg_temp.vuelve_a_postgres();
select ok((select usuario_id is null from public.simon_pantallas where codigo = 'TV-SALA-03' and empresa_id = (select id from e)),
  '10. La TV queda sin usuario');
select pg_temp.como('tv2@simon.test');
select throws_ok($$ select public.simon_vista_programacion('TV-SALA-03') $$, '42501', null, '11. Desvinculada, la TV ya no ve nada');

select pg_temp.vuelve_a_postgres();
create temp table vistas_antes on commit drop as
select count(*)::int as n from public.simon_pantalla_vistas v join public.simon_pantallas p on p.id = v.pantalla_id
where p.codigo = 'TV-SALA-01' and p.empresa_id = (select id from e);
select pg_temp.como('gerente@rptech.test');
select is(public.simon_vincular_pantalla('TV-SALA-01', (select tv2 from u)) ->> 'creada', 'false',
  '12. Vincular a una TV que ya existe no la vuelve a crear');
select pg_temp.vuelve_a_postgres();
select is((select count(*)::int from public.simon_pantalla_vistas v join public.simon_pantallas p on p.id = v.pantalla_id
           where p.codigo = 'TV-SALA-01' and p.empresa_id = (select id from e)),
  (select n from vistas_antes), '13. Ni le agrega vistas');

-- ---------------------------------------------------------
-- 3. Reglas
-- ---------------------------------------------------------
select pg_temp.como('gerente@rptech.test');
select throws_ok($$ select public.simon_vincular_pantalla('TV-SALA-04', (select tecnico from u)) $$, '22023', null,
  '14. Sin el rol Pantalla no se vincula');
select throws_ok($$ select public.simon_vincular_pantalla('TV-SALA-04', (select otra from u)) $$, '23514', null,
  '15. Un usuario de otra empresa no se vincula');
select throws_ok($$ select public.simon_vincular_pantalla('tv sala', (select tv2 from u)) $$, '22023', null,
  '16. Código de TV inválido');
select throws_ok($$ select public.simon_vincular_pantalla('TV-NO-EXISTE', null) $$, 'P0002', null,
  '17. No se desvincula una TV que no existe');

select pg_temp.como('coordinador@rptech.test');
select throws_ok($$ select public.simon_vincular_pantalla('TV-SALA-05', (select tv2 from u)) $$, '42501', null,
  '18. El coordinador no vincula');
select pg_temp.como('tv-sala@simon.local');
select throws_ok($$ select public.simon_vincular_pantalla('TV-SALA-05', (select tv2 from u)) $$, '42501', null,
  '19. La TV no se vincula sola');

select * from finish();
rollback;
