-- =========================================================
-- Usuarios de prueba: uno por rol (más un segundo técnico).
-- Contraseña común SOLO para desarrollo y proyecto temporal: Rptech2026!
-- Se puede ejecutar varias veces: si el correo ya existe, no lo crea.
-- El rol va en raw_app_meta_data; el trigger crea el perfil solo.
-- =========================================================
do $$
declare
  u    record;
  v_id uuid;
begin
  for u in
    select * from (values
      ('admin@rptech.test',        'Administrador Prueba', 'administrador'),
      ('coordinadora@rptech.test', 'Carla Coordinadora',   'coordinadora'),
      ('jefe@rptech.test',         'Jorge Jefe Técnico',   'jefe_tecnico'),
      ('tecnico1@rptech.test',     'Tomás Técnico',        'tecnico'),
      ('tecnico2@rptech.test',     'Teresa Técnica',       'tecnico'),
      ('ventas@rptech.test',       'Víctor Ventas',        'ventas')
    ) as t(email, nombre, rol)
  loop
    if exists (select 1 from auth.users where email = u.email) then
      continue;
    end if;

    v_id := gen_random_uuid();

    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      '00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
      u.email, extensions.crypt('Rptech2026!', extensions.gen_salt('bf')), now(),
      jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'rol', u.rol),
      jsonb_build_object('nombre_completo', u.nombre),
      now(), now(), '', '', '', ''
    );

    -- Sin identidad de tipo email el usuario no puede iniciar sesión.
    insert into auth.identities (
      id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
    ) values (
      gen_random_uuid(), v_id, v_id::text,
      jsonb_build_object('sub', v_id::text, 'email', u.email, 'email_verified', true),
      'email', now(), now(), now()
    );
  end loop;
end;
$$;
