-- =========================================================
-- Especificación v1, lo que faltaba del backend:
--   1. Permisos del rol consulta, definidos por el superadmin.
--   2. Envíos del reporte al cliente (correo; WhatsApp preparado).
--   3. Vista de reportes para el historial por cliente y por equipo.
-- El PDF lo genera la Edge Function "reporte-pdf".
-- =========================================================

-- ---------------------------------------------------------
-- 1. Permisos del rol consulta
-- ---------------------------------------------------------
alter table public.empresas
  add column permisos_consulta jsonb not null
  default '{"casos": true, "reportes": true, "clientes": true}'::jsonb;

-- ¿El rol consulta de esa empresa puede ver ese recurso?
create or replace function public.consulta_puede(p_empresa uuid, p_recurso text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select (e.permisos_consulta ->> p_recurso)::boolean from public.empresas e where e.id = p_empresa), false)
$$;

revoke execute on function public.consulta_puede(uuid, text) from public, anon;
grant execute on function public.consulta_puede(uuid, text) to authenticated;

-- Solo el superadmin define qué ve el rol consulta.
create or replace function public.definir_permisos_consulta(p_empresa uuid, p_permisos jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_res jsonb;
begin
  if not public.es_superadmin() then
    raise exception 'Solo el superadmin define los permisos del rol consulta' using errcode = '42501';
  end if;
  update public.empresas
  set permisos_consulta = jsonb_build_object(
        'casos',    coalesce((p_permisos ->> 'casos')::boolean, false),
        'reportes', coalesce((p_permisos ->> 'reportes')::boolean, false),
        'clientes', coalesce((p_permisos ->> 'clientes')::boolean, false))
  where id = p_empresa
  returning permisos_consulta into v_res;
  if v_res is null then
    raise exception 'La empresa no existe';
  end if;
  return v_res;
end;
$$;

revoke execute on function public.definir_permisos_consulta(uuid, jsonb) from public, anon;
grant execute on function public.definir_permisos_consulta(uuid, jsonb) to authenticated;

-- Casos y reportes: consulta solo ve lo que el superadmin habilitó.
drop policy casos_leer on public.casos;
create policy casos_leer on public.casos
  for select to authenticated
  using (
    public.puede_ver_empresa(empresa_id)
    and (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador')
         or (public.tiene_rol('consulta') and public.consulta_puede(empresa_id, 'casos')))
  );

drop policy reportes_leer on public.reportes;
create policy reportes_leer on public.reportes
  for select to authenticated
  using (
    public.puede_ver_empresa(empresa_id)
    and (
      public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador')
      or (public.tiene_rol('consulta') and public.consulta_puede(empresa_id, 'reportes'))
      or ((tecnico_id = auth.uid() or tecnico_adjunto_id = auth.uid()) and public.tiene_rol('tecnico'))
    )
  );

-- Clientes, contactos, sedes y equipos: la oficina y el técnico los ven;
-- consulta, si el superadmin lo habilitó.
do $$
declare
  t text;
begin
  foreach t in array array['clientes', 'contactos', 'sedes', 'equipos'] loop
    execute format('drop policy %I on public.%I', t || '_leer', t);
    execute format(
      'create policy %I on public.%I for select to authenticated using ('
      'public.puede_ver_empresa(empresa_id) and ('
      'public.es_superadmin() or public.tiene_rol(''gerente'') or public.tiene_rol(''coordinador'') '
      'or public.tiene_rol(''tecnico'') '
      'or (public.tiene_rol(''consulta'') and public.consulta_puede(empresa_id, ''clientes''))))',
      t || '_leer', t);
  end loop;
end;
$$;

-- ---------------------------------------------------------
-- 2. Envíos del reporte
-- ---------------------------------------------------------

-- Canales de envío en los parámetros (WhatsApp desactivado por defecto).
create or replace function public.parametros_por_defecto()
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_build_object(
    -- TODO(pendiente de la especificación): confirmar el formato de numeración.
    'formato_caso',            'OS-{AAAA}-{NNNNN}',
    'formato_reporte',         'RT-{AAAA}-{NNNNN}',
    'garantia_meses',          12,
    'plazo_misma_falla_horas', 24,
    'tarifa_no_cubierta',      'USD 40 + IGV la hora o fracción',
    'texto_conformidad',       'Con el VB° doy la conformidad de que el servicio se realizó tal como indica este informe',
    'texto_legal',             'El cliente acepta la carta de garantía y la tarifa de servicios no cubiertos: USD 40 + IGV la hora o fracción.',
    'pdf',                     jsonb_build_object('logo', null, 'direccion', null, 'telefonos', null, 'correos', null, 'redes', null),
    'envio_correo',            true,
    'envio_whatsapp',          false
  )
$$;

create table public.envios_reporte (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id),
  reporte_id      uuid not null references public.reportes (id),
  canal           text not null check (canal in ('correo', 'whatsapp')),
  destino         text,
  estado          text not null check (estado in ('enviado', 'error', 'no_configurado')),
  detalle         text,
  enviado_por     uuid references public.perfiles (id),
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now()
);
create index envios_reporte_reporte_idx on public.envios_reporte (reporte_id);

create trigger envios_reporte_solo_insercion before update or delete on public.envios_reporte
  for each row execute function public.solo_insercion();

alter table public.envios_reporte enable row level security;
-- Lo ve quien ve el reporte. Lo escribe solo la Edge Function (con la clave de servicio).
create policy envios_reporte_leer on public.envios_reporte for select to authenticated
  using (exists (select 1 from public.reportes r where r.id = reporte_id));

-- ---------------------------------------------------------
-- 3. Reportes para el historial por cliente y por equipo
--    (los casos ya están en casos_lista, con cliente_id y equipo_id)
-- ---------------------------------------------------------
create view public.reportes_lista with (security_invoker = true) as
select
  r.id,
  r.empresa_id,
  r.caso_id,
  c.numero          as caso,
  c.estado          as estado_caso,
  r.numero,
  r.numero_fisico,
  r.numero_visita,
  r.fecha_programada,
  r.hora_llegada,
  r.hora_salida,
  r.horas,
  r.resultado,
  r.requerimiento,
  r.conclusion,
  r.cerrado,
  r.cerrado_en,
  r.pdf,
  c.cliente_id,
  cl.razon_social   as cliente,
  c.equipo_id,
  e.numero_serie,
  e.modelo          as equipo_modelo,
  ts.nombre         as tipo_servicio,
  p.nombre_completo as tecnico,
  pa.nombre_completo as tecnico_adjunto
from public.reportes r
join public.casos c           on c.id  = r.caso_id
join public.clientes cl       on cl.id = c.cliente_id
join public.equipos e         on e.id  = c.equipo_id
join public.tipos_servicio ts on ts.id = c.tipo_servicio_id
left join public.perfiles p   on p.id  = r.tecnico_id
left join public.perfiles pa  on pa.id = r.tecnico_adjunto_id;
