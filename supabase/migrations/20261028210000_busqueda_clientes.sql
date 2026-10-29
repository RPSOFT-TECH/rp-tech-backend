-- =========================================================
-- Búsqueda de clientes
-- Normaliza el texto (sin acentos, sin mayúsculas) para poder
-- buscar por razón social, y busca por RUC como prefijo.
-- La empresa del usuario se respeta con el RLS de clientes.
-- =========================================================

-- =========================================================
-- 1. Extensión unaccent (no venía con la base)
-- =========================================================
create extension if not exists unaccent with schema extensions;

-- =========================================================
-- 2. Función auxiliar de normalización
-- Quita acentos, pasa a minúsculas y recorta los espacios.
-- Se usa el diccionario con el esquema explícito para que no
-- dependa del search_path de quien la llame.
-- =========================================================
create or replace function public.normalizar_texto(p_texto text)
returns text
language sql
immutable
strict
set search_path = ''
as $$
  select lower(btrim(extensions.unaccent('extensions.unaccent'::regdictionary, p_texto)))
$$;

comment on function public.normalizar_texto(text) is
  'Minúsculas, sin acentos y sin espacios sobrantes, para comparar textos.';

-- =========================================================
-- 3. Función de búsqueda
-- Devuelve hasta 10 clientes activos de la empresa del usuario,
-- ordenados por razón social.
--
-- Es security invoker a propósito: al leer public.clientes se
-- aplica el RLS, que ya deja pasar solo a quien puede ver la
-- empresa (public.puede_ver_empresa). Así el aislamiento entre
-- empresas no depende de esta función.
--
-- La razón social se busca "contiene" sobre el texto normalizado,
-- y el RUC se busca "empieza con". Se usa strpos y starts_with
-- para que el % y el _ del texto buscado se busquen literales.
-- =========================================================
create or replace function public.buscar_clientes(p_texto text)
returns table (
  id               uuid,
  razon_social     text,
  ruc              text,
  telefono         text,
  email            text,
  soporte_vigente  boolean
)
language sql
stable
security invoker
set search_path = ''
as $$
  with t as (
    select public.normalizar_texto(p_texto) as txt
  )
  select
    c.id,
    c.razon_social,
    c.ruc,
    c.telefono,
    c.email,
    c.soporte_vigente
  from public.clientes c
  cross join t
  where c.activo
    and t.txt <> ''
    and (
      strpos(public.normalizar_texto(c.razon_social), t.txt) > 0
      or starts_with(c.ruc, t.txt)
    )
  order by c.razon_social
  limit 10
$$;

comment on function public.buscar_clientes(text) is
  'Busca clientes activos de la empresa del usuario por razón social (contiene) o RUC (prefijo). Máximo 10.';

-- =========================================================
-- 4. Permisos
-- Solo los usuarios autenticados usan la búsqueda.
-- =========================================================
revoke execute on function public.normalizar_texto(text) from public, anon;
revoke execute on function public.buscar_clientes(text) from public, anon;
grant  execute on function public.normalizar_texto(text) to authenticated;
grant  execute on function public.buscar_clientes(text) to authenticated;
