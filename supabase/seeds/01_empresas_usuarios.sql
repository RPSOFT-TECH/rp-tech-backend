-- =========================================================
-- Empresas y usuarios de prueba.
-- Contraseña común SOLO para desarrollo y proyecto temporal: Rptech2026!
-- Se puede ejecutar varias veces sin duplicar.
-- =========================================================
do $$
declare
  v_rp   uuid;
  v_otra uuid;
  v_hoy  date := (now() at time zone 'America/Lima')::date;
  v_emp  uuid;
  v_id   uuid;
  u      record;
begin
  -- Empresas
  select id into v_rp from public.empresas where nombre = 'RP Tech Demo';
  if v_rp is null then
    insert into public.empresas (nombre, ruc) values ('RP Tech Demo', '20100000001') returning id into v_rp;
  end if;

  select id into v_otra from public.empresas where nombre = 'Otra Empresa Demo';
  if v_otra is null then
    insert into public.empresas (nombre, ruc) values ('Otra Empresa Demo', '20100000002') returning id into v_otra;
  end if;

  -- Usuarios: hasta_dias = días desde hoy en que vence el rol (null = sin fin)
  for u in
    select * from (values
      ('superadmin@rptech.test',           'Sara Superadmin',         'superadmin',  'rp',   null::int),
      ('gerente@rptech.test',              'Gustavo Gerente',         'gerente',     'rp',   null),
      ('coordinador@rptech.test',          'Carla Coordinadora',      'coordinador', 'rp',   null),
      ('coordinador.anterior@rptech.test', 'Carlos Coordinador',      'coordinador', 'rp',   -1),
      ('tecnico1@rptech.test',             'Tomás Técnico',           'tecnico',     'rp',   null),
      ('tecnico2@rptech.test',             'Teresa Técnica',          'tecnico',     'rp',   null),
      ('consulta@rptech.test',             'Cecilia Consulta',        'consulta',    'rp',   null),
      ('ventas@rptech.test',               'Víctor Ventas',           'ventas',      'rp',   null),
      ('coordinador@otra.test',            'Olga Coordinadora',       'coordinador', 'otra', null)
    ) as t(email, nombre, rol, empresa, hasta_dias)
  loop
    if exists (select 1 from auth.users where email = u.email) then
      continue;
    end if;

    v_emp := case when u.empresa = 'rp' then v_rp else v_otra end;
    v_id  := gen_random_uuid();

    insert into auth.users (
      instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) values (
      '00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated',
      u.email, extensions.crypt('Rptech2026!', extensions.gen_salt('bf')), now(),
      jsonb_build_object('provider', 'email', 'providers', jsonb_build_array('email'), 'empresa_id', v_emp),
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

    -- Asignación de rol: vigente desde hace un mes.
    insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde, hasta)
    values (
      v_emp,
      v_id,
      (select id from public.roles where codigo = u.rol),
      v_hoy - 30,
      case when u.hasta_dias is null then null else v_hoy + u.hasta_dias end
    );
  end loop;
end;
$$;

-- RPT-S3-T09: las cuentas de prueba no piden cambio de contraseña, para
-- poder entrar con ellas en local. Los usuarios reales sí lo piden.
update public.perfiles p set debe_cambiar_clave = false
from auth.users u
where u.id = p.id and u.email like '%@rptech.test';
