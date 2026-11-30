-- =========================================================
-- RPT-S3-T09: cambio de contraseña obligatorio en el primer ingreso.
--
-- perfiles.debe_cambiar_clave dice si el usuario tiene que cambiar
-- su contraseña antes de usar el sistema. El frontend lo lee al
-- iniciar sesión y lo manda a la pantalla Cambiar contraseña.
--
-- - Los usuarios que ya existen quedan en false: ya trabajan con su
--   clave y no se les corta el acceso con esta migración.
-- - Los usuarios nuevos nacen en true: entran con una clave temporal
--   que les dio el administrador.
-- - El usuario solo puede apagar su propio indicador, con
--   marcar_clave_cambiada(), después de cambiar la clave en Auth.
-- - El Gerente (o el Superadministrador) puede volver a encenderlo
--   para obligar a un cambio, con la política perfiles_gestionar.
-- =========================================================

alter table public.perfiles
  add column debe_cambiar_clave boolean not null default false;

-- A partir de aquí, los perfiles nuevos nacen obligados a cambiarla.
alter table public.perfiles
  alter column debe_cambiar_clave set default true;

create or replace function public.marcar_clave_cambiada()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Inicia sesión para continuar' using errcode = '42501';
  end if;
  -- Solo el propio perfil: nadie apaga el indicador de otra persona.
  update public.perfiles set debe_cambiar_clave = false where id = auth.uid();
end;
$$;

revoke execute on function public.marcar_clave_cambiada() from public, anon;
grant execute on function public.marcar_clave_cambiada() to authenticated;
