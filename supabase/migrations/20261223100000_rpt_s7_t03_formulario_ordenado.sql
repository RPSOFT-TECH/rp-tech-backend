-- =========================================================
-- RPT-S7-T03: formulario ordenado (registro del caso).
--
-- Lo que cambia:
--   1. El NÂ° de cabezales va de 1 a 8 (antes 1, 2, 3, 4, 6 u 8).
--   2. La serie del equipo y la fecha de instalaciÃ³n son opcionales.
--   3. El modo de servicio dice si lleva control de pago (requiere_pago).
--      Solo "Facturado" lo lleva: es lo que decide si aparece el bloque
--      de pago del formulario.
--   4. El caso guarda la condiciÃ³n de pago y el monto estimado, que
--      escribe la coordinadora al registrarlo.
--   5. La sugerencia del modo avisa cuando falta la fecha de instalaciÃ³n
--      (Punto 5 del Sprint 7): sin fecha no se puede saber si la mÃ¡quina
--      sigue en garantÃ­a y la decisiÃ³n es de la coordinadora.
--
-- El tÃ©cnico, la fecha y la hora de la visita ya son opcionales en la
-- base: la visita vive en reportes y programar_visita() es la Ãºnica vÃ­a
-- para crearla. El formulario web es lo que cambia (rama del frontend).
--
-- Reversa en docs/reversa/20261223100000_rpt_s7_t03_formulario_ordenado.sql.
-- =========================================================

-- ---------------------------------------------------------
-- 1. NÂ° de cabezales: de 1 a 8
-- ---------------------------------------------------------
alter table public.equipos
  drop constraint if exists equipos_cabezal_cantidad_check;
alter table public.equipos
  add constraint equipos_cabezal_cantidad_rango
    check (cabezal_cantidad between 1 and 8);

alter table public.modelos_equipo
  drop constraint if exists modelos_equipo_cabezal_cantidad_check;
alter table public.modelos_equipo
  add constraint modelos_equipo_cabezal_cantidad_rango
    check (cabezal_cantidad between 1 and 8);

comment on constraint equipos_cabezal_cantidad_rango on public.equipos is
  'RPT-S7-T03: una mÃ¡quina puede tener de 1 a 8 cabezales.';
comment on constraint modelos_equipo_cabezal_cantidad_rango on public.modelos_equipo is
  'RPT-S7-T03: un modelo de equipo puede tener de 1 a 8 cabezales.';

-- ---------------------------------------------------------
-- 2. Serie opcional
--
-- La serie es el identificador visible del equipo, pero hay mÃ¡quinas
-- sin serie (o con la serie ilegible). Antes no se podÃ­a registrar.
--
-- El Ã­ndice Ãºnico pasa a ser parcial: solo exige unicidad cuando la
-- serie existe. Con serie vacÃ­a se guardan varias mÃ¡quinas del mismo
-- cliente, que es justo lo que pasa en la calle.
-- ---------------------------------------------------------
alter table public.equipos alter column numero_serie drop not null;

alter table public.equipos
  drop constraint if exists equipos_empresa_id_numero_serie_key;

create unique index if not exists equipos_empresa_id_numero_serie_unico
  on public.equipos (empresa_id, numero_serie)
  where numero_serie is not null;

comment on column public.equipos.numero_serie is
  'RPT-S7-T03: es opcional. La unicidad por empresa solo se exige cuando la serie existe.';

-- ---------------------------------------------------------
-- 3. El modo de servicio dice si lleva control de pago
--
-- AsÃ­ el formulario no tiene que comparar nombres: mira la bandera.
-- "Facturado" siempre lleva control de pago, aunque el Gerente lo
-- renombre: el trigger lo vuelve a marcar.
-- ---------------------------------------------------------
alter table public.modos_servicio
  add column if not exists requiere_pago boolean not null default false;

comment on column public.modos_servicio.requiere_pago is
  'RPT-S7-T03: el modo lleva control de pago (condiciÃ³n y monto). Solo "Facturado".';

create or replace function public.modos_servicio_marcar_requiere_pago()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if lower(btrim(new.nombre)) = 'facturado' then
    new.requiere_pago := true;
  end if;
  return new;
end;
$$;

create trigger a_modos_servicio_requiere_pago
  before insert or update on public.modos_servicio
  for each row execute function public.modos_servicio_marcar_requiere_pago();

-- Las empresas que ya existen.
update public.modos_servicio set requiere_pago = true where lower(btrim(nombre)) = 'facturado';

-- ---------------------------------------------------------
-- 4. La condiciÃ³n y el monto estimado de pago del caso
--
-- Los escribe la coordinadora al registrar el caso, solo cuando el
-- modo lleva control de pago. El registro de pagos y el estado
-- (Pendiente, Parcial o Pagado) son del T02.
-- ---------------------------------------------------------
alter table public.casos add column if not exists pago_condicion text;
alter table public.casos add column if not exists pago_monto_estimado numeric(12,2);

alter table public.casos
  drop constraint if exists casos_pago_condicion_valida;
alter table public.casos
  add constraint casos_pago_condicion_valida
    check (pago_condicion is null or pago_condicion in ('antes', 'al_terminar', 'despues'));

alter table public.casos
  drop constraint if exists casos_pago_monto_estimado_valido;
alter table public.casos
  add constraint casos_pago_monto_estimado_valido
    check (pago_monto_estimado is null or pago_monto_estimado >= 0);

comment on column public.casos.pago_condicion is
  'RPT-S7-T03: condiciÃ³n del pago elegida por la coordinadora (antes, al_terminar, despues).';
comment on column public.casos.pago_monto_estimado is
  'RPT-S7-T03: monto estimado del servicio. Opcional; lo corrige la coordinadora al cobrar.';

-- Si el modo no lleva control de pago, el caso no guarda pago.
-- Se valida en cada cambio, no solo cuando cambia el modo: la regla es
-- que un caso sin modo de pago nunca tiene condición ni monto.
create or replace function public.casos_validar_pago()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_requiere boolean;
begin
  select coalesce(m.requiere_pago, false) into v_requiere
  from public.modos_servicio m
  where m.id = new.modo_servicio_id;

  if not coalesce(v_requiere, false) then
    new.pago_condicion := null;
    new.pago_monto_estimado := null;
  end if;
  return new;
end;
$$;

create trigger c_casos_validar_pago
  before insert or update on public.casos
  for each row execute function public.casos_validar_pago();

-- ---------------------------------------------------------
-- 5. La sugerencia del modo avisa si falta la fecha de instalaciÃ³n
--
-- sugerir_modo_servicio() sigue devolviendo el modo (la usan el trigger
-- del caso y las pruebas). La funciÃ³n nueva devuelve el detalle, con
-- el aviso que pide el Punto 5 del Sprint 7:
--   "primero se sugiere la garantÃ­a del equipo. Si falta la fecha de
--    instalaciÃ³n, el sistema avisa y decide la coordinadora."
--
-- La prioridad no cambia: primero la garantÃ­a del equipo.
-- ---------------------------------------------------------
create or replace function public.sugerir_modo_servicio_detalle(p_equipo uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa     uuid;
  v_inst        date;
  v_soporte     boolean;
  v_meses       integer;
  v_nombre      text;
  v_modo        uuid;
  v_modo_nombre text;
  v_antiguedad  integer := 0;
  v_en_garantia boolean := false;
begin
  select e.empresa_id, e.fecha_instalacion, c.soporte_vigente
    into v_empresa, v_inst, v_soporte
  from public.equipos e
  join public.clientes c on c.id = e.cliente_id
  where e.id = p_equipo;

  if v_empresa is null then
    return null;
  end if;

  v_meses := (public.parametro(v_empresa, 'garantia_meses') #>> '{}')::integer;

  if v_inst is not null then
    v_antiguedad := (extract(year  from age((now() at time zone 'America/Lima')::date, v_inst))::integer * 12)
                  +  extract(month from age((now() at time zone 'America/Lima')::date, v_inst))::integer;
    if v_antiguedad < 0 then
      v_antiguedad := 0;
    end if;
    v_en_garantia := v_inst > ((now() at time zone 'America/Lima')::date - make_interval(months => v_meses));
  end if;

  -- La garantÃ­a del equipo va primero (Punto 5 del Sprint 7).
  if v_en_garantia then
    v_nombre := 'GarantÃ­a del equipo';
  elsif coalesce(v_soporte, false) then
    v_nombre := 'GarantÃ­a por insumos';
  else
    v_nombre := 'Facturado';
  end if;

  select m.id, m.nombre into v_modo, v_modo_nombre
  from public.modos_servicio m
  where m.empresa_id = v_empresa and m.nombre = v_nombre;

  return jsonb_build_object(
    'modo_id', v_modo,
    'modo_nombre', coalesce(v_modo_nombre, v_nombre),
    'falta_fecha_instalacion', (v_inst is null),
    'en_garantia', v_en_garantia,
    'antiguedad_meses', v_antiguedad,
    'garantia_meses', v_meses,
    'soporte_vigente', coalesce(v_soporte, false)
  );
end;
$$;

revoke execute on function public.sugerir_modo_servicio_detalle(uuid) from public, anon;
grant execute on function public.sugerir_modo_servicio_detalle(uuid) to authenticated;

create or replace function public.sugerir_modo_servicio(p_equipo uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select (public.sugerir_modo_servicio_detalle(p_equipo) ->> 'modo_id')::uuid
$$;

revoke execute on function public.sugerir_modo_servicio(uuid) from public, anon;
grant execute on function public.sugerir_modo_servicio(uuid) to authenticated;

comment on function public.sugerir_modo_servicio_detalle(uuid) is
  'RPT-S7-T03: sugiere el modo de servicio del equipo y avisa si falta la fecha de instalaciÃ³n.';

-- ---------------------------------------------------------
-- 6. La serie puede quedar vacía: los buscadores que armaban
--    "S/N " + serie se corrigen para que no muestren un "S/N"
--    colgado ni se rompan con la serie nula.
--
--    Se reescriben las dos funciones con el mismo cuerpo que
--    tenían, cambiando solo el armado de la etiqueta y los null.
-- ---------------------------------------------------------
create or replace function public._sugerir_vinculo(
  p_empresa uuid, p_tipo text, p_texto text, p_limite integer default 5
)
returns table (id uuid, etiqueta text, puntaje real)
language sql
stable
security definer
set search_path = ''
as $$
  with t as (select public.normalizar_texto(p_texto) as q),
  candidatos as (
    select c.id, c.razon_social || coalesce(' · RUC ' || c.ruc, '') as etiqueta,
           greatest(
             extensions.similarity(public.normalizar_texto(c.razon_social), t.q),
             extensions.word_similarity(t.q, public.normalizar_texto(c.razon_social)),
             case when c.ruc is not null and starts_with(c.ruc, t.q) then 1 else 0 end
           ) as puntaje
    from public.clientes c, t
    where p_tipo = 'cliente' and c.empresa_id = p_empresa and c.activo
    union all
    select e.id, concat_ws(' · ', e.modelo,
                           case when e.numero_serie is not null then 'S/N ' || e.numero_serie end,
                           cl.razon_social),
           greatest(
             extensions.similarity(public.normalizar_texto(coalesce(e.numero_serie, '')), t.q),
             extensions.word_similarity(public.normalizar_texto(coalesce(e.numero_serie, '')), t.q),
             extensions.similarity(public.normalizar_texto(coalesce(e.modelo, '') || ' ' || coalesce(e.numero_serie, '')), t.q),
             extensions.word_similarity(public.normalizar_texto(coalesce(e.modelo, '')), t.q) * 0.8
           )
    from public.equipos e
    join public.clientes cl on cl.id = e.cliente_id, t
    where p_tipo = 'equipo' and e.empresa_id = p_empresa
    union all
    select p.id, p.nombre_completo,
           greatest(
             extensions.similarity(public.normalizar_texto(p.nombre_completo), t.q),
             extensions.word_similarity(t.q, public.normalizar_texto(p.nombre_completo))
           )
    from public.profiles p, t
    where p_tipo = 'tecnico' and p.empresa_id = p_empresa
      and exists (select 1 from public.usuario_roles ur join public.roles r on r.id = ur.rol_id
                  where ur.perfil_id = p.id and r.codigo = 'tecnico')
    union all
    select s.id, concat_ws(' · ', s.nombre, s.direccion, cl.razon_social),
           greatest(
             extensions.similarity(public.normalizar_texto(coalesce(s.direccion, '')), t.q),
             extensions.similarity(public.normalizar_texto(s.nombre), t.q),
             extensions.word_similarity(t.q, public.normalizar_texto(coalesce(s.direccion, '') || ' ' || s.nombre))
           )
    from public.sedes s
    join public.clientes cl on cl.id = s.cliente_id, t
    where p_tipo = 'sede' and s.empresa_id = p_empresa
  )
  select id, etiqueta, puntaje::real
  from candidatos, t
  where t.q <> '' and puntaje >= 0.3
  order by puntaje desc, etiqueta
  limit least(greatest(coalesce(p_limite, 5), 1), 20)
$$;

revoke execute on function public._sugerir_vinculo(uuid, text, text, integer) from public, anon, authenticated;
grant execute on function public._sugerir_vinculo(uuid, text, text, integer) to service_role;

create or replace function public.sugerir_vinculo(
  p_tipo text, p_texto text, p_limite integer default 5, p_cliente uuid default null
)
returns table (id uuid, etiqueta text, puntaje real)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := public.empresa_actual();
  v_q       text := public.normalizar_texto(coalesce(p_texto, ''));
  v_limite  integer := least(greatest(coalesce(p_limite, 5), 1), 20);
begin
  if not (public.es_superadmin() or public.tiene_rol('gerente') or public.tiene_rol('coordinador')) then
    raise exception 'Solo el Gerente o el Coordinador vinculan reportes historicos' using errcode = '42501';
  end if;
  if p_tipo not in ('cliente', 'equipo', 'tecnico', 'sede') then
    raise exception 'Tipo de vinculo no valido' using errcode = '22023';
  end if;

  if p_cliente is null or p_tipo in ('cliente', 'tecnico') then
    return query select * from public._sugerir_vinculo(v_empresa, p_tipo, p_texto, p_limite);
    return;
  end if;

  -- El cliente debe ser de la empresa del usuario.
  if not exists (select 1 from public.clientes c where c.id = p_cliente and c.empresa_id = v_empresa) then
    return;
  end if;

  if p_tipo = 'equipo' then
    return query
      select e.id, concat_ws(' · ', e.modelo,
                             case when e.numero_serie is not null then 'S/N ' || e.numero_serie end)::text,
             (case when v_q = '' then 0 else greatest(
               extensions.similarity(public.normalizar_texto(coalesce(e.numero_serie, '')), v_q),
               extensions.word_similarity(v_q, public.normalizar_texto(coalesce(e.numero_serie, ''))),
               extensions.similarity(public.normalizar_texto(coalesce(e.modelo, '') || ' ' || coalesce(e.numero_serie, '')), v_q),
               extensions.word_similarity(public.normalizar_texto(coalesce(e.modelo, '')), v_q) * 0.8
             ) end)::real as puntaje
      from public.equipos e
      where e.cliente_id = p_cliente and e.empresa_id = v_empresa
      order by puntaje desc, 2
      limit v_limite;
  else
    return query
      select s.id, concat_ws(' · ', s.nombre, s.direccion)::text,
             (case when v_q = '' then 0 else greatest(
               extensions.similarity(public.normalizar_texto(coalesce(s.direccion, '')), v_q),
               extensions.similarity(public.normalizar_texto(coalesce(s.nombre, '')), v_q),
               extensions.word_similarity(v_q, public.normalizar_texto(coalesce(s.direccion, '') || ' ' || coalesce(s.nombre, '')))
             ) end)::real as puntaje
      from public.sedes s
      where s.cliente_id = p_cliente and s.empresa_id = v_empresa
      order by puntaje desc, 2
      limit v_limite;
  end if;
end;
$$;

revoke execute on function public.sugerir_vinculo(text, text, integer, uuid) from public, anon;
grant execute on function public.sugerir_vinculo(text, text, integer, uuid) to authenticated;
