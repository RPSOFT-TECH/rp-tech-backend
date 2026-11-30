-- =========================================================
-- RPT-S4-T11: conformidad a distancia para servicios remotos.
--
-- En un servicio remoto el técnico no está con el cliente para que
-- firme en su celular. El técnico llena el reporte, elige el
-- resultado y crea un enlace que vence a las 48 horas. El cliente lo
-- abre sin cuenta (página pública del frontend + función del
-- servidor "conformidad"), lee el reporte, firma, y el reporte se
-- cierra como si lo cerrara el técnico.
--
-- Seguridad:
-- - El token solo se muestra una vez al técnico; en la base se guarda
--   su huella SHA-256, así que quien lea la tabla no puede usarlo.
-- - Un visitante sin cuenta solo puede llamar ver_conformidad_remota
--   con el token. Firmar lo hace la función del servidor (rol de
--   servicio), que además sube la imagen de la firma a Storage.
-- - Crear un enlace nuevo anula los anteriores del mismo reporte.
-- =========================================================

create table public.conformidades_remotas (
  id             uuid primary key default gen_random_uuid(),
  empresa_id     uuid not null references public.empresas (id),
  reporte_id     uuid not null references public.reportes (id),
  token_hash     text not null unique,
  resultado      text not null check (resultado in ('resuelto', 'pendiente')),
  requerimiento  text,
  -- Hora de salida al terminar el servicio, no la de la firma (que
  -- puede ser al día siguiente y inflaría las horas trabajadas).
  hora_salida    timestamptz not null default now(),
  creado_por     uuid not null references public.perfiles (id),
  creado_en      timestamptz not null default now(),
  vence_en       timestamptz not null default now() + interval '48 hours',
  anulado_en     timestamptz,
  firmado_en     timestamptz,
  nombre_firmante text
);

create index conformidades_remotas_reporte_idx on public.conformidades_remotas (reporte_id);

alter table public.conformidades_remotas enable row level security;
-- Lectura para quien puede ver la empresa (seguimiento en la app).
-- Nadie escribe directo: todo pasa por las funciones de abajo.
create policy conformidades_remotas_leer on public.conformidades_remotas
  for select to authenticated using (public.puede_ver_empresa(empresa_id));
revoke all on public.conformidades_remotas from anon;

create or replace function public.huella_token(p_token text)
returns text
language sql
immutable
set search_path = ''
as $$
  select encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
$$;

-- ---------------------------------------------------------
-- El técnico crea el enlace
-- ---------------------------------------------------------
create or replace function public.crear_conformidad_remota(
  p_reporte uuid, p_resultado text, p_requerimiento text default null)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_r       public.reportes;
  v_remota  boolean;
  v_token   text;
begin
  select * into v_r from public.reportes where id = p_reporte;
  if not found or v_r.tecnico_id <> auth.uid() or not public.tiene_rol('tecnico') then
    raise exception 'Solo el técnico asignado pide la conformidad' using errcode = '42501';
  end if;
  select coalesce(m.remota, false) into v_remota
  from public.casos c left join public.modalidades m on m.id = c.modalidad_id
  where c.id = v_r.caso_id;
  if not v_remota then
    raise exception 'La conformidad a distancia es solo para servicios remotos';
  end if;

  -- Se prueba el cierre con la misma función que usa el técnico y se
  -- deshace: así el enlace solo se crea si el reporte se puede cerrar,
  -- y el cliente nunca firma algo que luego falle.
  begin
    perform public.cerrar_reporte(p_reporte, p_resultado, p_requerimiento);
    raise exception using errcode = 'RPT01', message = 'prueba de cierre';
  exception
    when sqlstate 'RPT01' then null;
  end;

  update public.conformidades_remotas set anulado_en = now()
  where reporte_id = p_reporte and firmado_en is null and anulado_en is null;

  v_token := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.conformidades_remotas (empresa_id, reporte_id, token_hash, resultado, requerimiento, creado_por)
  values (v_r.empresa_id, p_reporte, public.huella_token(v_token), p_resultado, nullif(btrim(p_requerimiento), ''), auth.uid());
  return v_token;
end;
$$;

revoke execute on function public.crear_conformidad_remota(uuid, text, text) from public, anon;
grant execute on function public.crear_conformidad_remota(uuid, text, text) to authenticated;

-- Enlace vigente para un token (o nada).
create or replace function public.conformidad_vigente(p_token text)
returns public.conformidades_remotas
language sql
stable
security definer
set search_path = ''
as $$
  select * from public.conformidades_remotas
  where token_hash = public.huella_token(p_token)
    and firmado_en is null and anulado_en is null and vence_en > now()
$$;

revoke execute on function public.conformidad_vigente(text) from public, anon, authenticated;

-- ---------------------------------------------------------
-- El cliente lo ve (sin cuenta, solo con el token)
-- ---------------------------------------------------------
create or replace function public.ver_conformidad_remota(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  k public.conformidades_remotas;
begin
  k := public.conformidad_vigente(p_token);
  if k.id is null then
    return null;
  end if;
  return (
    select jsonb_build_object(
      'empresa',         e.nombre,
      'cliente',         cl.razon_social,
      'numero_caso',     c.numero,
      'numero_reporte',  r.numero,
      'equipo',          concat_ws(' ', eq.modelo, eq.numero_serie),
      'incidencia',      c.incidencia,
      'tecnico',         p.nombre_completo,
      'procedimiento',   r.procedimiento,
      'conclusion',      r.conclusion,
      'recomendaciones', r.recomendaciones,
      'resultado',       k.resultado,
      'requerimiento',   k.requerimiento,
      'repuestos', coalesce((
        select jsonb_agg(jsonb_build_object('codigo', rr.codigo, 'descripcion', rr.descripcion,
                                            'cantidad', rr.cantidad, 'tipo', rr.tipo))
        from public.reporte_repuestos rr where rr.reporte_id = r.id), '[]'::jsonb),
      'vence_en',        k.vence_en)
    from public.reportes r
    join public.casos c on c.id = r.caso_id
    join public.empresas e on e.id = r.empresa_id
    left join public.clientes cl on cl.id = c.cliente_id
    left join public.equipos eq on eq.id = c.equipo_id
    left join public.perfiles p on p.id = r.tecnico_id
    where r.id = k.reporte_id
  );
end;
$$;

revoke execute on function public.ver_conformidad_remota(text) from public;
grant execute on function public.ver_conformidad_remota(text) to anon, authenticated;

-- ---------------------------------------------------------
-- La función del servidor registra la firma y cierra el reporte
-- ---------------------------------------------------------
create or replace function public.firmar_conformidad_remota(p_token text, p_nombre text, p_firma_ruta text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  k public.conformidades_remotas;
begin
  k := public.conformidad_vigente(p_token);
  if k.id is null then
    raise exception 'El enlace ya no es válido';
  end if;
  if coalesce(btrim(p_nombre), '') = '' or coalesce(btrim(p_firma_ruta), '') = '' then
    raise exception 'Faltan el nombre y la firma';
  end if;

  perform public.flujo(true, 'Firma del cliente a distancia');
  update public.reportes set firma_cliente = p_firma_ruta, nombre_cliente_firma = btrim(p_nombre)
  where id = k.reporte_id;
  update public.conformidades_remotas set firmado_en = now(), nombre_firmante = btrim(p_nombre) where id = k.id;
  perform public.flujo(false);

  -- El cierre lo hace cerrar_reporte, con las mismas reglas de siempre,
  -- en nombre del técnico que pidió la conformidad.
  perform set_config('request.jwt.claims',
    json_build_object('sub', k.creado_por, 'role', 'authenticated')::text, true);
  perform public.cerrar_reporte(k.reporte_id, k.resultado, k.requerimiento, k.hora_salida);
  perform set_config('request.jwt.claims', '', true);
  return k.reporte_id;
end;
$$;

-- Solo el rol de servicio (la función "conformidad" del servidor).
revoke execute on function public.firmar_conformidad_remota(text, text, text) from public, anon, authenticated;
