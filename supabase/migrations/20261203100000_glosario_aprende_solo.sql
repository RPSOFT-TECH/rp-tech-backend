-- =========================================================
-- El glosario del dictado aprende solo.
--
-- Antes: cada corrección de un técnico ("guaiper" -> "wiper") quedaba
-- pendiente hasta que el Gerente la aprobaba.
-- Ahora: una corrección se aprueba sola cuando se repite en 3 dictados
-- distintos o la hacen 2 técnicos distintos. Si el término no existe en
-- el glosario, se crea (categoría deducida de los catálogos o
-- "Sin clasificar"). El Gerente puede seguir aprobando antes, editar o
-- desactivar lo aprendido.
--
-- Para que un error no se vuelva regla, no se aprende cuando:
--   - la palabra dictada es muy corta o es una palabra común del español;
--   - la palabra dictada ya es un término del glosario;
--   - la misma palabra se corrigió de formas distintas (es ambigua);
--   - el Gerente ya rechazó esa corrección;
--   - el término existe pero el Gerente lo desactivó.
-- =========================================================

-- 1. Categoría para lo aprendido que no se puede deducir.
alter table public.glosario drop constraint if exists glosario_categoria_check;
alter table public.glosario add constraint glosario_categoria_check
  check (categoria in ('repuesto', 'parte', 'cabezal', 'software', 'falla', 'accion', 'otro'));

-- 2. Cuándo aprendió solo el término (null: cargado o escrito a mano).
alter table public.glosario add column if not exists aprendido_en timestamptz;

-- 3. Rechazar deja marca: esa corrección no se vuelve a aprender sola.
alter table public.correcciones_dictado add column if not exists rechazada boolean not null default false;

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
  update public.correcciones_dictado set revisada = true, rechazada = true
  where empresa_id = public.empresa_actual() and lower(dictado) = lower(btrim(p_dictado)) and corregido = btrim(p_corregido);
end;
$$;

-- 4. Aprender las correcciones de un dictado (la llama registrar_dictado).
create or replace function public.aprender_correcciones(p_empresa uuid, p_dictado_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  -- Umbrales: 3 dictados distintos o 2 técnicos distintos.
  c_min_dictados constant integer := 3;
  c_min_tecnicos constant integer := 2;
  c_min_largo    constant integer := 3;
  c_comunes      constant text[] := array[
    'que','los','las','por','con','para','una','uno','unos','unas','del','pero','como','más','mas',
    'este','esta','esto','ese','esa','eso','son','fue','hay','sin','muy','ya','sus','les','nos',
    'está','esta','están','estan','tiene','tienen','se','donde','cuando','todo','todos','toda',
    'bien','mal','sí','si','no','también','tambien','entre','sobre','desde','hasta','luego'
  ];
  v_par       record;
  v_categoria text;
  v_aprendidas integer := 0;
begin
  for v_par in
    select distinct lower(btrim(c.dictado)) as dictado, btrim(c.corregido) as corregido
    from public.correcciones_dictado c
    where c.dictado_id = p_dictado_id and not c.revisada
  loop
    -- Palabras que no se aprenden solas.
    continue when char_length(v_par.dictado) < c_min_largo
               or v_par.dictado = lower(v_par.corregido)
               or v_par.dictado = any(c_comunes);
    continue when exists (
      select 1 from public.glosario g where g.empresa_id = p_empresa and lower(g.termino) = v_par.dictado);
    continue when exists (
      select 1 from public.correcciones_dictado c
      where c.empresa_id = p_empresa and lower(c.dictado) = v_par.dictado and c.corregido = v_par.corregido and c.rechazada);
    continue when exists (
      select 1 from public.correcciones_dictado c
      where c.empresa_id = p_empresa and not c.revisada
        and lower(c.dictado) = v_par.dictado and c.corregido <> v_par.corregido);
    continue when exists (
      select 1 from public.glosario g
      where g.empresa_id = p_empresa and lower(g.termino) = lower(v_par.corregido) and not g.activo);

    -- ¿Se repitió lo suficiente?
    continue when not exists (
      select 1
      from public.correcciones_dictado c
      join public.dictados d on d.id = c.dictado_id
      where c.empresa_id = p_empresa and not c.revisada
        and lower(c.dictado) = v_par.dictado and c.corregido = v_par.corregido
      having count(distinct c.dictado_id) >= c_min_dictados or count(distinct d.usuario_id) >= c_min_tecnicos);

    -- Categoría: la del catálogo donde ya existe el término, si no "otro".
    v_categoria := case
      when exists (select 1 from public.modelos_cabezal m where m.empresa_id = p_empresa and lower(m.nombre) = lower(v_par.corregido)) then 'cabezal'
      when exists (select 1 from public.repuestos r where r.empresa_id = p_empresa and lower(r.descripcion) = lower(v_par.corregido)) then 'repuesto'
      else 'otro'
    end;

    insert into public.glosario (empresa_id, termino, variantes, categoria, aprendido_en)
    values (p_empresa, v_par.corregido, array[v_par.dictado], v_categoria, now())
    on conflict (empresa_id, termino) do update
      set variantes = case when v_par.dictado = any(public.glosario.variantes)
                           then public.glosario.variantes
                           else public.glosario.variantes || v_par.dictado end,
          aprendido_en = now();

    update public.correcciones_dictado set revisada = true
    where empresa_id = p_empresa and lower(dictado) = v_par.dictado and corregido = v_par.corregido;
    v_aprendidas := v_aprendidas + 1;
  end loop;
  return v_aprendidas;
end;
$$;

revoke execute on function public.aprender_correcciones(uuid, uuid) from public, anon, authenticated;

-- 5. registrar_dictado: igual que antes y al final aprende.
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

  perform public.aprender_correcciones(v_empresa, v_id);
end;
$$;
