-- =========================================================
-- El perfil se crea aunque la empresa llegue después del INSERT.
--
-- Por qué: la versión de Auth de la nube crea el usuario en dos
-- pasos dentro de la misma transacción. Primero hace el INSERT en
-- auth.users solo con provider/providers en raw_app_meta_data, y
-- luego un UPDATE con el app_metadata que mandamos (empresa_id).
-- El trigger anterior exigía empresa_id en el INSERT y fallaba con
-- "Database error creating new user" al crear usuarios desde la app.
--
-- Ahora:
--   - en el INSERT, si ya viene empresa_id, crea el perfil (como el
--     script primer_superadmin.sql); si no viene, no hace nada;
--   - en el UPDATE de raw_app_meta_data, si aparece empresa_id y el
--     usuario aún no tiene perfil, lo crea.
-- Un usuario sin empresa queda sin perfil ni roles: no ve nada (RLS).
-- La empresa sigue saliendo solo de raw_app_meta_data, que solo
-- escribe el servidor, nunca de raw_user_meta_data.
-- El UPDATE no cambia la empresa de un perfil que ya existe.
-- =========================================================
create or replace function public.crear_perfil_nuevo_usuario()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := nullif(new.raw_app_meta_data ->> 'empresa_id', '')::uuid;
begin
  if v_empresa is null then
    return new;  -- la empresa puede llegar en el UPDATE siguiente
  end if;

  insert into public.perfiles (id, empresa_id, nombre_completo, email, telefono)
  values (
    new.id,
    v_empresa,
    coalesce(new.raw_user_meta_data ->> 'nombre_completo', new.email),
    new.email,
    new.raw_user_meta_data ->> 'telefono'
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger al_recibir_empresa_usuario
  after update of raw_app_meta_data on auth.users
  for each row
  when (nullif(new.raw_app_meta_data ->> 'empresa_id', '') is not null
        and (old.raw_app_meta_data ->> 'empresa_id') is distinct from (new.raw_app_meta_data ->> 'empresa_id'))
  execute function public.crear_perfil_nuevo_usuario();
