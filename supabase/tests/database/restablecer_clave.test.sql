-- =========================================================
-- Registro de contraseñas restablecidas: lo leen el superadmin y el
-- Gerente de la empresa; nadie lo escribe desde la app.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(4);

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

insert into public.restablecimientos_clave (empresa_id, perfil_id, restablecido_por)
select p.empresa_id, p.id, (select id from public.perfiles where email = 'gerente@rptech.test')
from public.perfiles p where p.email = 'tecnico1@rptech.test';

select pg_temp.como('gerente@rptech.test');
select is((select count(*)::int from public.restablecimientos_clave), 1, '1. El Gerente ve los restablecimientos de su empresa');
select throws_ok($$ insert into public.restablecimientos_clave (empresa_id, perfil_id)
                    select empresa_id, id from public.perfiles where email = 'tecnico2@rptech.test' $$,
  '42501', null, '2. Nadie lo escribe desde la app');
select pg_temp.como('coordinador@rptech.test');
select is((select count(*)::int from public.restablecimientos_clave), 0, '3. El coordinador no lo ve');
select pg_temp.como('coordinador@otra.test');
select is((select count(*)::int from public.restablecimientos_clave), 0, '4. Otra empresa no lo ve');

select * from finish();
rollback;
