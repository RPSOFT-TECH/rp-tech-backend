-- =========================================================
-- RPT-S3-T09: cambio de contraseña obligatorio en el primer ingreso.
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

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

-- Un usuario nuevo, creado como lo hace la función usuarios.
insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated',
        'zz.nuevo@rptech.test', extensions.crypt('Temporal123', extensions.gen_salt('bf')), now(),
        jsonb_build_object('empresa_id', (select id from public.empresas where nombre = 'RP Tech Demo')),
        '{"nombre_completo":"ZZ Nuevo"}', now(), now());
insert into public.usuario_roles (perfil_id, empresa_id, rol_id, desde)
select u.id, (select id from public.empresas where nombre = 'RP Tech Demo'),
       (select id from public.roles where codigo = 'tecnico'), (now() at time zone 'America/Lima')::date - 1
from auth.users u where u.email = 'zz.nuevo@rptech.test';

-- 1. El usuario nuevo nace obligado a cambiar su clave.
select is(
  (select debe_cambiar_clave from public.perfiles p join auth.users u on u.id = p.id
    where u.email = 'zz.nuevo@rptech.test'),
  true, 'Un usuario nuevo debe cambiar su contraseña');

-- 2. El usuario ve su propio indicador (el frontend lo lee al entrar).
select pg_temp.como('zz.nuevo@rptech.test');
select is(
  (select debe_cambiar_clave from public.perfiles where id = auth.uid()),
  true, 'El usuario lee su propio indicador');

-- 3. No puede apagarlo editando su perfil a mano.
update public.perfiles set debe_cambiar_clave = false where id = auth.uid();
select pg_temp.vuelve_a_postgres();
select is(
  (select debe_cambiar_clave from public.perfiles p join auth.users u on u.id = p.id
    where u.email = 'zz.nuevo@rptech.test'),
  true, 'El usuario no apaga el indicador editando su perfil');

-- 4. Lo apaga con marcar_clave_cambiada().
select pg_temp.como('zz.nuevo@rptech.test');
select lives_ok($$ select public.marcar_clave_cambiada() $$, 'El usuario marca su clave como cambiada');
select pg_temp.vuelve_a_postgres();
select is(
  (select debe_cambiar_clave from public.perfiles p join auth.users u on u.id = p.id
    where u.email = 'zz.nuevo@rptech.test'),
  false, 'Después de cambiarla ya no se le pide');

-- 5. marcar_clave_cambiada() no toca el perfil de otra persona.
update public.perfiles set debe_cambiar_clave = true
 where id = (select id from auth.users where email = 'tecnico1@rptech.test');
select pg_temp.como('zz.nuevo@rptech.test');
select public.marcar_clave_cambiada();
select pg_temp.vuelve_a_postgres();
select is(
  (select debe_cambiar_clave from public.perfiles p join auth.users u on u.id = p.id
    where u.email = 'tecnico1@rptech.test'),
  true, 'No apaga el indicador de otro usuario');

-- 6. Sin sesión no se puede llamar.
set local role anon;
select throws_ok($$ select public.marcar_clave_cambiada() $$, '42501', null,
  'Sin sesión no se marca nada');

select * from finish();
rollback;
