-- =========================================================
-- SIMON-S2-T07: órdenes a la pantalla.
--
-- simon_orden(p_pantalla, p_accion, p_vista) cambia simon_pantalla_estado
-- (que la TV escucha por Realtime) y deja la orden en simon_ordenes.
--
-- Acciones (contrato v1):
--   anterior / siguiente  vista anterior o siguiente entre las activas de
--                         la pantalla, en su orden y en círculo;
--   ir_a                  fija p_vista (debe estar activa en la pantalla);
--   pausa                 pausa_hasta = ahora + minutos_pausa (10 por
--                         defecto, en simon_configuracion);
--   play                  levanta la pausa.
-- Una orden fija la vista y la TV reinicia el conteo de segundos.
--
-- Pausa vencida: si pausa_hasta ya pasó, la pausa se considera levantada
-- (la respuesta trae en_pausa = false), sin tareas programadas.
--
-- Quién ordena:
--   la pantalla, solo a la suya (origen "tv");
--   superadmin, gerente y coordinador, a las de su empresa (origen "admin").
--
-- SOLO AGREGA una función. Las órdenes solo se escriben por aquí.
-- =========================================================

create or replace function public.simon_orden(p_pantalla text, p_accion text, p_vista text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_empresa  uuid := public.empresa_actual();
  v_pantalla uuid;
  v_origen   text;
  v_estado   public.simon_pantalla_estado%rowtype;
  v_vistas   text[];
  v_pos      integer;
  v_vista    text;
  v_en_pausa boolean;
  v_hasta    timestamptz;
  v_minutos  integer;
begin
  select p.id into v_pantalla
  from public.simon_pantallas p
  where p.empresa_id = v_empresa and p.codigo = p_pantalla;

  if v_pantalla is null then
    if public.tiene_rol('pantalla') or public.simon_puede_escribir(v_empresa) then
      raise exception 'No existe la pantalla %', p_pantalla using errcode = 'P0002';
    end if;
    raise exception 'No tienes permiso para dar órdenes a esta pantalla' using errcode = '42501';
  end if;

  if public.simon_es_mi_pantalla(v_pantalla) then
    v_origen := 'tv';
  elsif public.simon_puede_escribir(v_empresa) then
    v_origen := 'admin';
  else
    raise exception 'No tienes permiso para dar órdenes a esta pantalla' using errcode = '42501';
  end if;

  if p_accion is null or p_accion not in ('anterior', 'siguiente', 'pausa', 'play', 'ir_a') then
    raise exception 'Acción no válida: %', coalesce(p_accion, '(vacía)') using errcode = '22023';
  end if;

  select array_agg(v.vista order by v.orden, v.vista) into v_vistas
  from public.simon_pantalla_vistas v
  where v.pantalla_id = v_pantalla and v.activa;

  if v_vistas is null then
    raise exception 'La pantalla % no tiene vistas activas', p_pantalla using errcode = '22023';
  end if;

  -- Bloquea la fila para que dos órdenes seguidas no se pisen.
  select * into v_estado from public.simon_pantalla_estado where pantalla_id = v_pantalla for update;
  if not found then
    insert into public.simon_pantalla_estado (empresa_id, pantalla_id, vista_actual)
    values (v_empresa, v_pantalla, v_vistas[1])
    returning * into v_estado;
  end if;

  -- Pausa vigente (una vencida cuenta como levantada).
  v_en_pausa := v_estado.en_pausa and (v_estado.pausa_hasta is null or v_estado.pausa_hasta > now());
  v_hasta    := case when v_en_pausa then v_estado.pausa_hasta end;
  v_vista    := coalesce(v_estado.vista_actual, v_vistas[1]);
  v_pos      := coalesce(array_position(v_vistas, v_vista), 1);

  case p_accion
    when 'siguiente' then
      v_vista := v_vistas[(v_pos % cardinality(v_vistas)) + 1];
    when 'anterior' then
      v_vista := v_vistas[((v_pos - 2 + cardinality(v_vistas)) % cardinality(v_vistas)) + 1];
    when 'ir_a' then
      if p_vista is null or not (p_vista = any (v_vistas)) then
        raise exception 'La vista % no está activa en la pantalla %', coalesce(p_vista, '(vacía)'), p_pantalla
          using errcode = '22023';
      end if;
      v_vista := p_vista;
    when 'pausa' then
      select c.minutos_pausa into v_minutos from public.simon_configuracion c where c.empresa_id = v_empresa;
      v_en_pausa := true;
      v_hasta    := now() + make_interval(mins => coalesce(v_minutos, 10));
    when 'play' then
      v_en_pausa := false;
      v_hasta    := null;
  end case;

  update public.simon_pantalla_estado
  set vista_actual    = v_vista,
      en_pausa        = v_en_pausa,
      pausa_hasta     = v_hasta,
      actualizado_por = auth.uid()
  where pantalla_id = v_pantalla;

  insert into public.simon_ordenes (empresa_id, pantalla_id, accion, vista, origen, usuario_id)
  values (v_empresa, v_pantalla, p_accion, v_vista, v_origen, auth.uid());

  return jsonb_build_object(
    'vista_actual', v_vista,
    'en_pausa', v_en_pausa,
    'pausa_hasta', v_hasta
  );
end;
$$;

revoke execute on function public.simon_orden(text, text, text) from public, anon;
grant execute on function public.simon_orden(text, text, text) to authenticated;
