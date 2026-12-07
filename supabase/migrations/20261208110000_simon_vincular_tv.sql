-- =========================================================
-- SIMON: vincular el usuario de una TV desde RP-TECH.
--
-- simon_vincular_pantalla(p_codigo, p_usuario) deja al usuario con rol
-- "pantalla" como el de esa TV. Si la TV no existe (por ejemplo
-- TV-SALA-02), la crea con las cuatro vistas de siempre y su estado.
-- Si el usuario estaba en otra TV, se mueve: un usuario, una TV.
-- Con p_usuario null, la TV queda sin usuario (deja de ver todo).
--
-- La usan el Gerente y el superadmin desde "Usuarios y roles" (los que
-- crean usuarios y configuran pantallas) y el admin de SIMON.
--
-- SOLO AGREGA funciones.
-- =========================================================

-- Crea la TV con sus vistas y su estado si no existe. Uso interno.
create or replace function public.simon_crear_pantalla(p_empresa uuid, p_codigo text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_pantalla uuid;
begin
  insert into public.simon_pantallas (empresa_id, codigo, nombre)
  values (p_empresa, p_codigo, 'Televisor ' || p_codigo)
  on conflict (empresa_id, codigo) do nothing;
  select id into v_pantalla from public.simon_pantallas where empresa_id = p_empresa and codigo = p_codigo;

  insert into public.simon_pantalla_vistas (empresa_id, pantalla_id, vista, orden, segundos)
  values (p_empresa, v_pantalla, 'programacion', 1, 10),
         (p_empresa, v_pantalla, 'puntualidad_dia', 2, 10),
         (p_empresa, v_pantalla, 'puntualidad_semana', 3, 10),
         (p_empresa, v_pantalla, 'puntualidad_mes', 4, 10)
  on conflict (pantalla_id, vista) do nothing;

  insert into public.simon_pantalla_estado (empresa_id, pantalla_id, vista_actual)
  values (p_empresa, v_pantalla, 'programacion')
  on conflict (pantalla_id) do nothing;

  return v_pantalla;
end;
$$;

revoke execute on function public.simon_crear_pantalla(uuid, text) from public, anon, authenticated;

create or replace function public.simon_vincular_pantalla(p_codigo text, p_usuario uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_hoy      date := (now() at time zone 'America/Lima')::date;
  v_codigo   text := upper(btrim(coalesce(p_codigo, '')));
  v_pantalla uuid;
  v_creada   boolean := false;
  v_anterior text;
begin
  if v_empresa is null or not public.simon_puede_configurar(v_empresa) then
    raise exception 'Solo el Gerente vincula las TV' using errcode = '42501';
  end if;
  if v_codigo !~ '^[A-Z0-9-]{3,30}$' then
    raise exception 'El código de la TV va en mayúsculas, números y guiones (por ejemplo TV-SALA-02)'
      using errcode = '22023';
  end if;

  if p_usuario is not null then
    if not exists (select 1 from public.perfiles where id = p_usuario and empresa_id = v_empresa) then
      raise exception 'El usuario no es de tu empresa' using errcode = '23514';
    end if;
    -- El rol vigente o por empezar: se puede vincular antes de que la TV empiece.
    if not exists (
      select 1 from public.usuario_roles ur join public.roles r on r.id = ur.rol_id
      where ur.perfil_id = p_usuario and ur.empresa_id = v_empresa and r.codigo = 'pantalla'
        and (ur.hasta is null or ur.hasta >= v_hoy)) then
      raise exception 'El usuario no tiene el rol Pantalla (TV de SIMON)' using errcode = '22023';
    end if;
  end if;

  select id into v_pantalla from public.simon_pantallas where empresa_id = v_empresa and codigo = v_codigo;
  if v_pantalla is null then
    if p_usuario is null then
      raise exception 'No existe la TV %', v_codigo using errcode = 'P0002';
    end if;
    v_pantalla := public.simon_crear_pantalla(v_empresa, v_codigo);
    v_creada := true;
  end if;

  if p_usuario is not null then
    -- Un usuario, una TV: si estaba en otra, se mueve.
    update public.simon_pantallas
    set usuario_id = null
    where usuario_id = p_usuario and id <> v_pantalla
    returning codigo into v_anterior;
  end if;

  update public.simon_pantallas set usuario_id = p_usuario where id = v_pantalla;

  return jsonb_build_object(
    'codigo', v_codigo,
    'usuario_id', p_usuario,
    'creada', v_creada,
    'antes_en', v_anterior
  );
end;
$$;

revoke execute on function public.simon_vincular_pantalla(text, uuid) from public, anon;
grant execute on function public.simon_vincular_pantalla(text, uuid) to authenticated;
