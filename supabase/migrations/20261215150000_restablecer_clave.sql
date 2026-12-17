-- =========================================================
-- Restablecer la contraseña de una cuenta (pedido del 17 de diciembre).
--
-- La función del servidor "usuarios-clave" pone una clave temporal y
-- obliga a cambiarla al entrar (perfiles.debe_cambiar_clave). Aquí queda
-- quién la restableció y cuándo. Solo inserción, y solo la escribe la
-- función del servidor (clave de servicio).
-- =========================================================
create table public.restablecimientos_clave (
  id                uuid primary key default gen_random_uuid(),
  empresa_id        uuid not null references public.empresas (id),
  perfil_id         uuid not null references public.perfiles (id) on delete cascade,
  restablecido_por  uuid references public.perfiles (id),
  fecha             timestamptz not null default now()
);
create index restablecimientos_clave_perfil_idx on public.restablecimientos_clave (perfil_id, fecha desc);

alter table public.restablecimientos_clave enable row level security;
revoke all on public.restablecimientos_clave from anon, authenticated;
grant select on public.restablecimientos_clave to authenticated;

-- Lo leen el superadmin y el Gerente de la empresa. Nadie lo escribe desde la app.
create policy restablecimientos_clave_leer on public.restablecimientos_clave
  for select to authenticated
  using (public.es_superadmin() or (empresa_id = public.empresa_actual() and public.tiene_rol('gerente')));
