-- =========================================================
-- RPT-S4-T13 y T14: glosario técnico del dictado y su aprendizaje.
--
-- El dictado del celular no reconoce los nombres de repuestos y partes,
-- en su mayoría en inglés ("guaiper" en vez de wiper). El glosario
-- guarda el término correcto, sus variantes (cómo se oye o se escribe
-- mal) y su categoría. Sirve de dos formas:
-- - Se envía al proveedor de transcripción como vocabulario
--   (vocabulario_dictado reúne el glosario y los catálogos).
-- - El frontend corrige el texto dictado cambiando cada variante por
--   su término.
--
-- Aprendizaje: cuando el técnico corrige una palabra dictada, se guarda
-- el par (registrar_dictado). El Gerente ve las correcciones más
-- frecuentes y las aprueba como variantes (aprobar_correccion).
-- metrica_dictado_semanal da las palabras corregidas por cada 100.
-- =========================================================

-- ---------------------------------------------------------
-- 1. Glosario (catálogo por empresa)
-- ---------------------------------------------------------
create table public.glosario (
  id              uuid primary key default gen_random_uuid(),
  empresa_id      uuid not null references public.empresas (id) default public.empresa_actual(),
  termino         text not null,
  variantes       text[] not null default '{}',
  categoria       text not null check (categoria in ('repuesto', 'parte', 'cabezal', 'software', 'falla', 'accion')),
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  actualizado_en  timestamptz not null default now(),
  constraint glosario_empresa_termino_key unique (empresa_id, termino)
);

create trigger glosario_actualizado_en
  before update on public.glosario
  for each row execute function public.tocar_actualizado_en();

-- Todos leen el de su empresa; solo el Gerente o el Superadministrador lo cambian.
select public.aplicar_rls_catalogo('glosario');

-- Carga inicial: términos del Sprint 4 con variantes frecuentes del
-- dictado en español. Se completa con lo que aprueba el Gerente.
create or replace function public.crear_glosario_inicial(p_empresa_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.glosario (empresa_id, termino, variantes, categoria) values
    (p_empresa_id, 'cap',                    '{"kap"}',                                            'parte'),
    (p_empresa_id, 'damper',                 '{"dámper","dumper","dánper","demper"}',              'repuesto'),
    (p_empresa_id, 'wiper',                  '{"guaiper","waiper","uaiper","huaiper"}',            'repuesto'),
    (p_empresa_id, 'encoder',                '{"encóder","enconder","encouder"}',                  'parte'),
    (p_empresa_id, 'capping station',        '{"caping station","capin station","capping estación"}', 'parte'),
    (p_empresa_id, 'carriage board',         '{"carriage bord","carrich board","carrich bord"}',   'parte'),
    (p_empresa_id, 'i3200',                  '{"i 3200","i tres mil doscientos","y 3200","i3 200"}', 'cabezal'),
    (p_empresa_id, 'PrintExp',               '{"print exp","print ex","printex"}',                 'software'),
    (p_empresa_id, 'Flexiprint',             '{"flexi print","flexiprin","flexi prin"}',           'software'),
    (p_empresa_id, 'test de inyectores',     '{"tes de inyectores","test de inyector"}',           'accion'),
    (p_empresa_id, 'alcohol isopropílico',   '{"alcohol isopropilico","alcohol iso propílico"}',   'repuesto')
  on conflict (empresa_id, termino) do nothing;
end;
$$;

revoke execute on function public.crear_glosario_inicial(uuid) from public, anon, authenticated;

select public.crear_glosario_inicial(e.id) from public.empresas e;

create or replace function public.empresas_crear_glosario_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_glosario_inicial(new.id);
  return new;
end;
$$;

create trigger empresas_crear_glosario
  after insert on public.empresas
  for each row execute function public.empresas_crear_glosario_trg();

-- ---------------------------------------------------------
-- 2. Vocabulario para el proveedor: glosario + catálogos
-- ---------------------------------------------------------
create view public.vocabulario_dictado with (security_invoker = true) as
  select empresa_id, termino, variantes, categoria from public.glosario where activo
  union
  select empresa_id, nombre, '{}'::text[], 'cabezal' from public.modelos_cabezal where activo
  union
  select empresa_id, descripcion, '{}'::text[], 'repuesto' from public.repuestos where activo
  union
  select empresa_id, modelo, '{}'::text[], 'parte' from public.modelos_equipo where activo;

-- ---------------------------------------------------------
-- 3. Dictados y correcciones de los técnicos
-- ---------------------------------------------------------
create table public.dictados (
  id          uuid primary key default gen_random_uuid(),
  empresa_id  uuid not null references public.empresas (id) default public.empresa_actual(),
  usuario_id  uuid not null references public.perfiles (id) default auth.uid(),
  proveedor   text not null,
  palabras    integer not null check (palabras >= 0),
  corregidas  integer not null check (corregidas >= 0),
  creado_en   timestamptz not null default now()
);

create table public.correcciones_dictado (
  id           uuid primary key default gen_random_uuid(),
  empresa_id   uuid not null references public.empresas (id),
  dictado_id   uuid not null references public.dictados (id),
  dictado      text not null,
  corregido    text not null,
  revisada     boolean not null default false,
  creado_en    timestamptz not null default now()
);

create index correcciones_dictado_pendientes_idx
  on public.correcciones_dictado (empresa_id, lower(dictado), corregido) where not revisada;

alter table public.dictados enable row level security;
alter table public.correcciones_dictado enable row level security;
-- Las escriben solo las funciones de abajo; las leen el Gerente y el
-- Superadministrador de la empresa (para la métrica y las aprobaciones).
create policy dictados_leer on public.dictados for select to authenticated
  using (public.es_superadmin() or (empresa_id = public.empresa_actual() and public.tiene_rol('gerente')));
create policy correcciones_dictado_leer on public.correcciones_dictado for select to authenticated
  using (public.es_superadmin() or (empresa_id = public.empresa_actual() and public.tiene_rol('gerente')));
revoke all on public.dictados, public.correcciones_dictado from anon;

-- El técnico registra cada dictado insertado: cuántas palabras y qué
-- palabras corrigió a mano (pares dictado -> corregido).
create or replace function public.registrar_dictado(p_palabras integer, p_correcciones jsonb, p_proveedor text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_id      uuid;
  v_total   integer := coalesce(jsonb_array_length(p_correcciones), 0);
begin
  if auth.uid() is null or v_empresa is null or not public.tiene_algun_rol() then
    raise exception 'Inicia sesión para continuar' using errcode = '42501';
  end if;
  if p_palabras is null or p_palabras < 0 or v_total > 200 then
    raise exception 'Datos del dictado no válidos';
  end if;

  insert into public.dictados (empresa_id, usuario_id, proveedor, palabras, corregidas)
  values (v_empresa, auth.uid(), left(coalesce(p_proveedor, 'desconocido'), 40), p_palabras, v_total)
  returning id into v_id;

  insert into public.correcciones_dictado (empresa_id, dictado_id, dictado, corregido)
  select v_empresa, v_id, left(btrim(c ->> 'dictado'), 120), left(btrim(c ->> 'corregido'), 120)
  from jsonb_array_elements(coalesce(p_correcciones, '[]'::jsonb)) c
  where coalesce(btrim(c ->> 'dictado'), '') <> '' and coalesce(btrim(c ->> 'corregido'), '') <> '';
end;
$$;

revoke execute on function public.registrar_dictado(integer, jsonb, text) from public, anon;
grant execute on function public.registrar_dictado(integer, jsonb, text) to authenticated;

-- Correcciones pendientes de revisar, de la más frecuente a la menos.
create view public.correcciones_frecuentes with (security_invoker = true) as
select empresa_id, lower(dictado) as dictado, corregido, count(*)::int as veces, max(creado_en) as ultima
from public.correcciones_dictado
where not revisada
group by empresa_id, lower(dictado), corregido;

-- El Gerente aprueba: la palabra dictada pasa a ser variante del término
-- (o se crea el término). Rechazar marca las correcciones como revisadas.
create or replace function public.aprobar_correccion(p_dictado text, p_corregido text, p_categoria text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
begin
  if not (public.es_superadmin() or public.tiene_rol('gerente')) then
    raise exception 'Solo el Gerente aprueba correcciones del glosario' using errcode = '42501';
  end if;
  insert into public.glosario (empresa_id, termino, variantes, categoria)
  values (v_empresa, btrim(p_corregido), array[lower(btrim(p_dictado))], p_categoria)
  on conflict (empresa_id, termino) do update
    set variantes = case when lower(btrim(p_dictado)) = any(public.glosario.variantes)
                         then public.glosario.variantes
                         else public.glosario.variantes || lower(btrim(p_dictado)) end,
        activo = true;
  update public.correcciones_dictado set revisada = true
  where empresa_id = v_empresa and lower(dictado) = lower(btrim(p_dictado)) and corregido = btrim(p_corregido);
end;
$$;

create or replace function public.rechazar_correccion(p_dictado text, p_corregido text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (public.es_superadmin() or public.tiene_rol('gerente')) then
    raise exception 'Solo el Gerente revisa correcciones del glosario' using errcode = '42501';
  end if;
  update public.correcciones_dictado set revisada = true
  where empresa_id = public.empresa_actual() and lower(dictado) = lower(btrim(p_dictado)) and corregido = btrim(p_corregido);
end;
$$;

revoke execute on function public.aprobar_correccion(text, text, text) from public, anon;
grant execute on function public.aprobar_correccion(text, text, text) to authenticated;
revoke execute on function public.rechazar_correccion(text, text) from public, anon;
grant execute on function public.rechazar_correccion(text, text) to authenticated;

-- ---------------------------------------------------------
-- 4. Métrica semanal: palabras corregidas por cada 100 dictadas
-- ---------------------------------------------------------
create view public.metrica_dictado_semanal with (security_invoker = true) as
select empresa_id,
       date_trunc('week', creado_en at time zone 'America/Lima')::date as semana,
       proveedor,
       sum(palabras)::int as palabras,
       sum(corregidas)::int as corregidas,
       round(100.0 * sum(corregidas) / nullif(sum(palabras), 0), 1) as corregidas_por_100
from public.dictados
group by 1, 2, 3;
