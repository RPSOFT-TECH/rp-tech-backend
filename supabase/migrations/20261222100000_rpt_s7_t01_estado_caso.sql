-- =========================================================
-- RPT-S7-T01: estado del caso, elegido por la coordinadora.
--
--   por_programar  Abierto por programar
--   en_curso       Abierto en curso
--   en_espera      Abierto en espera, siempre con motivo
--   cerrado        Cerrado, después de la posventa
--
-- casos.estado se conserva: es la situación automática de la visita y la
-- siguen leyendo SIMON y las pantallas de antes. casos.estado_caso es lo
-- que decide la coordinadora. Las acciones del técnico (llegada y cierre
-- del reporte) no cambian estado_caso.
--
-- El motivo es el que ya existía (casos.motivo_espera_id). No se agrega otra
-- llave de casos a motivos_espera: con dos, la consulta del frontend
-- publicado sería ambigua y la lista de casos no cargaría.
--
-- Anulado no es un estado del caso: se sigue leyendo de casos.estado.
-- Esta migración solo agrega. Ver docs/decisiones/2026-12-22-estado-del-caso.md.
-- Reversa en docs/reversa/20261222100000_rpt_s7_t01_estado_caso.sql.
-- =========================================================

alter table public.casos add column estado_caso text not null default 'por_programar';

comment on column public.casos.estado_caso is
  'Estado que elige la coordinadora (RPT-S7-T01). La situación de la visita sigue en casos.estado.';

-- Los casos actuales toman el estado de su situación. Sin triggers: no es una
-- decisión de nadie, no va al historial ni cambia actualizado_en.
alter table public.casos disable trigger user;
update public.casos
set estado_caso = case estado
                    when 'programado'  then 'en_curso'
                    when 'en_atencion' then 'en_curso'
                    when 'atendido'    then 'en_curso'
                    when 'en_espera'   then 'en_espera'
                    when 'cerrado'     then 'cerrado'
                    else 'por_programar'
                  end;
alter table public.casos enable trigger user;

alter table public.casos
  add constraint casos_estado_caso_valido
    check (estado_caso in ('por_programar', 'en_curso', 'en_espera', 'cerrado')),
  add constraint casos_estado_caso_espera_con_motivo
    check (estado_caso <> 'en_espera' or motivo_espera_id is not null);

create index casos_estado_caso_idx on public.casos (empresa_id, estado_caso);

-- ---------------------------------------------------------
-- Motivo de espera "Pago pendiente" en cada empresa
-- ---------------------------------------------------------
create or replace function public.crear_motivo_pago_pendiente(p_empresa uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.motivos_espera (empresa_id, nombre, orden)
  values (p_empresa, 'Pago pendiente', 4)
  on conflict (empresa_id, nombre) do nothing;
$$;
revoke execute on function public.crear_motivo_pago_pendiente(uuid) from public, anon, authenticated;

create or replace function public.empresas_crear_motivo_pago_trg()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.crear_motivo_pago_pendiente(new.id);
  return new;
end;
$$;
revoke execute on function public.empresas_crear_motivo_pago_trg() from public, anon, authenticated;

-- Después de empresas_crear_catalogos (los triggers corren por nombre).
create trigger empresas_crear_motivo_pago
  after insert on public.empresas
  for each row execute function public.empresas_crear_motivo_pago_trg();

select public.crear_motivo_pago_pendiente(id) from public.empresas;

-- ---------------------------------------------------------
-- El estado del caso sigue a las acciones de la coordinadora
-- ---------------------------------------------------------
create or replace function public.casos_seguir_estado_caso()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.estado_caso := 'por_programar';
    return new;
  end if;

  if new.estado_caso is distinct from old.estado_caso then
    -- Solo cambiar_estado_caso() lo asigna directo.
    if not public.en_flujo() then
      raise exception 'El estado del caso solo cambia con las acciones del flujo';
    end if;
    return new;
  end if;

  if new.estado is not distinct from old.estado then
    return new;
  end if;

  if old.estado = 'en_atencion' then
    -- El técnico cerró su reporte: el estado del caso no se mueve. Si el caso
    -- estaba en espera y falta otra visita, la situación también queda en espera.
    if new.estado = 'por_programar' and old.estado_caso = 'en_espera' then
      new.estado := 'en_espera';
    end if;
  elsif new.estado = 'programado' then
    new.estado_caso := 'en_curso';
  elsif new.estado in ('por_programar', 'en_espera', 'cerrado') then
    new.estado_caso := new.estado;
    if new.estado_caso <> 'en_espera' then
      new.motivo_espera_id := null;
    end if;
  end if;
  return new;
end;
$$;
revoke execute on function public.casos_seguir_estado_caso() from public, anon, authenticated;

-- El nombre empieza con "c_" para que corra después de casos_preparar y de la
-- protección del flujo.
create trigger c_casos_seguir_estado_caso
  before insert or update on public.casos
  for each row execute function public.casos_seguir_estado_caso();

-- ---------------------------------------------------------
-- Historial: quién, cuándo y con qué motivo
-- ---------------------------------------------------------
create table public.historial_estado_caso (
  id             uuid primary key default gen_random_uuid(),
  empresa_id     uuid not null references public.empresas (id),
  caso_id        uuid not null references public.casos (id),
  anterior       text not null,
  nuevo          text not null,
  motivo         text,
  usuario_id     uuid references public.perfiles (id),
  fecha          timestamptz not null default now(),
  creado_en      timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
create index historial_estado_caso_caso_idx on public.historial_estado_caso (caso_id, fecha desc);

alter table public.historial_estado_caso enable row level security;
revoke all on public.historial_estado_caso from anon;
-- Lo lee quien ve el caso. Nadie lo escribe directo: lo llena el trigger.
create policy historial_estado_caso_leer on public.historial_estado_caso
  for select to authenticated
  using (exists (select 1 from public.casos c where c.id = caso_id));

create trigger historial_estado_caso_solo_insercion
  before update or delete on public.historial_estado_caso
  for each row execute function public.solo_insercion();

create or replace function public.casos_registrar_estado_caso()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.historial_estado_caso (empresa_id, caso_id, anterior, nuevo, motivo, usuario_id)
  values (new.empresa_id, new.id, old.estado_caso, new.estado_caso,
          nullif(coalesce(current_setting('rp.motivo', true), ''), ''), auth.uid());
  return null;
end;
$$;
revoke execute on function public.casos_registrar_estado_caso() from public, anon, authenticated;

-- Sin lista de columnas: el estado del caso también lo cambia el trigger de arriba.
create trigger casos_registrar_estado_caso
  after update on public.casos
  for each row
  when (new.estado_caso is distinct from old.estado_caso
        or (new.estado_caso = 'en_espera' and new.motivo_espera_id is distinct from old.motivo_espera_id))
  execute function public.casos_registrar_estado_caso();

-- ---------------------------------------------------------
-- La coordinadora elige el estado, desde la lista o el detalle
-- ---------------------------------------------------------
create or replace function public.cambiar_estado_caso(
  p_caso uuid, p_estado text, p_motivo uuid default null, p_comentario text default null)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caso       public.casos;
  v_comentario text := nullif(btrim(p_comentario), '');
  v_nombre     text;
  v_situacion  text;
begin
  if p_estado is null or p_estado not in ('por_programar', 'en_curso', 'en_espera', 'cerrado') then
    raise exception 'El estado es Abierto por programar, Abierto en curso, Abierto en espera o Cerrado'
      using errcode = '22023';
  end if;
  select * into v_caso from public.casos where id = p_caso for update;
  if not found or not public.es_coordinador_de(v_caso.empresa_id) then
    raise exception 'Solo el Coordinador cambia el estado del caso' using errcode = '42501';
  end if;
  if v_caso.estado = 'anulado' then
    raise exception 'El caso está anulado: ya no se modifica';
  end if;
  if v_caso.estado = 'cerrado' then
    raise exception 'El caso está cerrado: usa Reabrir por misma falla';
  end if;
  if p_estado = 'cerrado' then
    raise exception 'Registra la posventa: si el cliente está conforme, el caso se cierra';
  end if;
  if p_estado = v_caso.estado_caso
     and (p_estado <> 'en_espera' or (p_motivo is not distinct from v_caso.motivo_espera_id and v_comentario is null)) then
    raise exception 'El caso ya tiene ese estado';
  end if;

  if p_estado = 'en_espera' then
    select m.nombre into v_nombre from public.motivos_espera m
    where m.id = p_motivo and m.empresa_id = v_caso.empresa_id and m.activo;
    if v_nombre is null then
      raise exception 'Elige el motivo de la espera';
    end if;
    if v_nombre = 'Otro' and v_comentario is null then
      raise exception 'Con el motivo Otro, escribe el detalle';
    end if;
    perform public.flujo(true, v_nombre || coalesce(': ' || v_comentario, ''));
    -- Como hasta ahora: si la visita programada no empezó, se quita.
    if v_caso.estado in ('por_programar', 'programado') then
      perform public.quitar_visita_sin_iniciar(p_caso);
    end if;
    -- Con el técnico en atención o el reporte cerrado, la situación no cambia.
    v_situacion := case when v_caso.estado in ('por_programar', 'programado') then 'en_espera' else v_caso.estado end;
    update public.casos
    set estado = v_situacion, estado_caso = 'en_espera', motivo_espera_id = p_motivo
    where id = p_caso;
  else
    if p_estado = 'por_programar' and v_caso.estado = 'programado' then
      raise exception 'El caso tiene una visita programada: reprográmala o pon el caso en espera';
    end if;
    if p_estado = 'por_programar' and v_caso.estado = 'en_atencion' then
      raise exception 'El técnico está en atención: debe cerrar su reporte primero';
    end if;
    -- Por programar pide otra visita: la situación vuelve a Sin técnico para
    -- que se pueda programar. Al salir de la espera, también.
    v_situacion := case when p_estado = 'por_programar' or v_caso.estado = 'en_espera' then 'por_programar'
                        else v_caso.estado end;
    perform public.flujo(true, v_comentario);
    update public.casos
    set estado = v_situacion, estado_caso = p_estado, motivo_espera_id = null
    where id = p_caso;
  end if;
  perform public.flujo(false);
  return p_estado;
end;
$$;
revoke execute on function public.cambiar_estado_caso(uuid, text, uuid, text) from public, anon;
grant execute on function public.cambiar_estado_caso(uuid, text, uuid, text) to authenticated;
