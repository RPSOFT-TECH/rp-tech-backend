-- =========================================================
-- Correo de envío configurable desde la app (por empresa).
--   - El Gerente (o el superadmin) guarda servidor, puerto,
--     usuario, remitente, copia y contraseña.
--   - La contraseña se cifra en Supabase Vault y nunca vuelve
--     a la app: la app solo sabe si hay una guardada.
--   - La Edge Function "reporte-pdf" la lee con la clave de
--     servicio. Sin configuración propia usa los secretos
--     SMTP_* de Supabase, como antes.
-- =========================================================

create extension if not exists supabase_vault with schema vault;

create table public.config_correo (
  empresa_id     uuid primary key references public.empresas(id) on delete cascade,
  host           text not null,
  puerto         integer not null default 465 check (puerto between 1 and 65535),
  usuario        text,
  remitente      text not null,
  copia          text,
  secreto_id     uuid,              -- contraseña en vault.secrets
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references public.perfiles(id)
);

comment on table public.config_correo is
  'Servidor de correo (SMTP) de cada empresa para enviar el PDF del reporte. La contraseña está cifrada en Vault.';

-- Nadie la lee ni la escribe directo: solo por las funciones de abajo.
alter table public.config_correo enable row level security;
revoke all on public.config_correo from public, anon, authenticated;

-- ¿Quien llama puede configurar el correo de esa empresa?
create or replace function public.puede_configurar_correo(p_empresa uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.es_superadmin() or (p_empresa = public.empresa_actual() and public.tiene_rol('gerente'))
$$;

revoke execute on function public.puede_configurar_correo(uuid) from public, anon;
grant execute on function public.puede_configurar_correo(uuid) to authenticated;

-- ---------------------------------------------------------
-- Leer la configuración (sin la contraseña)
-- ---------------------------------------------------------
create or replace function public.correo_config(p_empresa uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v public.config_correo;
begin
  if not public.puede_configurar_correo(p_empresa) then
    raise exception 'Solo el Gerente configura el correo de su empresa' using errcode = '42501';
  end if;
  select * into v from public.config_correo where empresa_id = p_empresa;
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'host', v.host,
    'puerto', v.puerto,
    'usuario', v.usuario,
    'remitente', v.remitente,
    'copia', v.copia,
    'tiene_clave', v.secreto_id is not null,
    'actualizado_en', v.actualizado_en
  );
end;
$$;

revoke execute on function public.correo_config(uuid) from public, anon;
grant execute on function public.correo_config(uuid) to authenticated;

-- ---------------------------------------------------------
-- Guardar la configuración.
--   p_clave null  -> se conserva la contraseña guardada.
--   p_clave ''    -> se borra la contraseña.
-- ---------------------------------------------------------
create or replace function public.guardar_correo_config(
  p_empresa   uuid,
  p_host      text,
  p_puerto    integer,
  p_usuario   text,
  p_remitente text,
  p_copia     text,
  p_clave     text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actual  public.config_correo;
  v_secreto uuid;
  v_host    text := nullif(btrim(p_host), '');
  v_rem     text := nullif(btrim(p_remitente), '');
  v_copia   text := nullif(btrim(p_copia), '');
  v_correo  text := '[^[:space:]@<>]+@[^[:space:]@<>]+\.[^[:space:]@<>]+';
begin
  if not public.puede_configurar_correo(p_empresa) then
    raise exception 'Solo el Gerente configura el correo de su empresa' using errcode = '42501';
  end if;
  if v_host is null then
    raise exception 'Indica el servidor de correo (por ejemplo smtp.gmail.com)';
  end if;
  if p_puerto is null or p_puerto < 1 or p_puerto > 65535 then
    raise exception 'El puerto no es válido (suele ser 465 o 587)';
  end if;
  if v_rem is null or v_rem !~ v_correo then
    raise exception 'El remitente debe incluir un correo válido, por ejemplo: Empresa <reportes@empresa.com>';
  end if;
  if v_copia is not null and v_copia !~ ('^' || v_correo || '$') then
    raise exception 'El correo de copia no es válido';
  end if;

  select * into v_actual from public.config_correo where empresa_id = p_empresa;
  v_secreto := v_actual.secreto_id;

  if p_clave is not null then
    if p_clave = '' then
      if v_secreto is not null then
        delete from vault.secrets where id = v_secreto;
      end if;
      v_secreto := null;
    elsif v_secreto is null then
      v_secreto := vault.create_secret(p_clave, 'smtp_' || p_empresa::text, 'Contraseña SMTP de la empresa');
    else
      perform vault.update_secret(v_secreto, p_clave);
    end if;
  end if;

  insert into public.config_correo (empresa_id, host, puerto, usuario, remitente, copia, secreto_id, actualizado_en, actualizado_por)
  values (p_empresa, v_host, p_puerto, nullif(btrim(p_usuario), ''), v_rem, v_copia, v_secreto, now(), auth.uid())
  on conflict (empresa_id) do update set
    host = excluded.host,
    puerto = excluded.puerto,
    usuario = excluded.usuario,
    remitente = excluded.remitente,
    copia = excluded.copia,
    secreto_id = excluded.secreto_id,
    actualizado_en = excluded.actualizado_en,
    actualizado_por = excluded.actualizado_por;

  return public.correo_config(p_empresa);
end;
$$;

revoke execute on function public.guardar_correo_config(uuid, text, integer, text, text, text, text) from public, anon;
grant execute on function public.guardar_correo_config(uuid, text, integer, text, text, text, text) to authenticated;

-- ---------------------------------------------------------
-- Quitar la configuración propia (vuelve a los secretos SMTP_*)
-- ---------------------------------------------------------
create or replace function public.quitar_correo_config(p_empresa uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_secreto uuid;
begin
  if not public.puede_configurar_correo(p_empresa) then
    raise exception 'Solo el Gerente configura el correo de su empresa' using errcode = '42501';
  end if;
  delete from public.config_correo where empresa_id = p_empresa returning secreto_id into v_secreto;
  if v_secreto is not null then
    delete from vault.secrets where id = v_secreto;
  end if;
end;
$$;

revoke execute on function public.quitar_correo_config(uuid) from public, anon;
grant execute on function public.quitar_correo_config(uuid) to authenticated;

-- ---------------------------------------------------------
-- Para la Edge Function: la configuración con la contraseña.
-- Solo la clave de servicio puede ejecutarla.
-- ---------------------------------------------------------
create or replace function public.correo_config_envio(p_empresa uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'host', c.host,
    'puerto', c.puerto,
    'usuario', c.usuario,
    'remitente', c.remitente,
    'copia', c.copia,
    'clave', (select s.decrypted_secret from vault.decrypted_secrets s where s.id = c.secreto_id)
  )
  from public.config_correo c
  where c.empresa_id = p_empresa
$$;

revoke execute on function public.correo_config_envio(uuid) from public, anon, authenticated;
grant execute on function public.correo_config_envio(uuid) to service_role;
