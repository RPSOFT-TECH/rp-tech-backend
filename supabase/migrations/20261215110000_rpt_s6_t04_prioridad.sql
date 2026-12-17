-- =========================================================
-- RPT-S6-T04: prioridad del caso en cuatro niveles.
--
--   crítica     máquina parada con entrega comprometida; el mismo día
--   alta        máquina parada; 24 horas
--   media       imprime con falla; de 48 a 72 horas
--   programada  mantenimiento, instalación, capacitación o perfilación
--
-- Los casos urgentes pasan a alta y los normales a media. Mientras haya
-- pantallas que todavía envían normal o urgente, la base los traduce
-- (urgente -> alta, normal -> media), así nada falla entre el paso a
-- producción de la base y el del frontend.
-- El historial de prioridad guarda los valores como se registraron; las
-- pantallas muestran normal y urgente con su nombre nuevo.
-- Cambia una restricción existente (los valores de casos.prioridad) y
-- traduce los datos: ver docs/decisiones/2026-12-15-prioridad-cuatro-niveles.md.
-- Reversa en docs/reversa/20261215110000_rpt_s6_t04_prioridad.sql.
-- =========================================================

-- Traduce los valores de antes. Corre antes de la restricción.
create or replace function public.casos_traducir_prioridad()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.prioridad := case new.prioridad when 'urgente' then 'alta' when 'normal' then 'media' else new.prioridad end;
  return new;
end;
$$;
revoke execute on function public.casos_traducir_prioridad() from public, anon, authenticated;

alter table public.casos drop constraint casos_prioridad_check;

-- Los datos se traducen sin pasar por los triggers del caso: no es un
-- cambio de prioridad decidido por alguien, no va al historial ni cambia
-- actualizado_en.
alter table public.casos disable trigger user;
update public.casos
set prioridad = case prioridad when 'urgente' then 'alta' when 'normal' then 'media' else prioridad end
where prioridad in ('urgente', 'normal');
alter table public.casos enable trigger user;

alter table public.casos alter column prioridad set default 'media';
alter table public.casos add constraint casos_prioridad_check
  check (prioridad in ('critica', 'alta', 'media', 'programada'));

create trigger casos_traducir_prioridad
  before insert or update of prioridad on public.casos
  for each row execute function public.casos_traducir_prioridad();

drop index public.casos_prioridad_idx;
create index casos_prioridad_idx on public.casos (empresa_id, prioridad) where prioridad in ('critica', 'alta');

-- Orden de la lista de casos: crítica, alta, media, programada.
create or replace function public.rango_prioridad(p text)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case p
           when 'critica' then 1 when 'alta' then 2 when 'urgente' then 2
           when 'media' then 3 when 'normal' then 3 when 'programada' then 4 else 3 end
$$;

-- Acepta los cuatro niveles; normal y urgente se traducen (pantallas de antes).
create or replace function public.cambiar_prioridad(p_caso uuid, p_prioridad text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caso public.casos%rowtype;
  v_nivel text := case p_prioridad when 'urgente' then 'alta' when 'normal' then 'media' else p_prioridad end;
begin
  if v_nivel is null or v_nivel not in ('critica', 'alta', 'media', 'programada') then
    raise exception 'La prioridad es crítica, alta, media o programada' using errcode = '22023';
  end if;
  select * into v_caso from public.casos where id = p_caso;
  if not found or not public.puede_ver_empresa(v_caso.empresa_id) then
    raise exception 'No existe el caso' using errcode = 'P0002';
  end if;
  if not (public.es_superadmin()
          or (v_caso.empresa_id = public.empresa_actual()
              and (public.tiene_rol('coordinador') or public.tiene_rol('gerente')))) then
    raise exception 'Solo el coordinador o el gerente cambian la prioridad' using errcode = '42501';
  end if;
  if v_caso.estado in ('cerrado', 'anulado') then
    raise exception 'El caso está %: ya no se modifica', v_caso.estado using errcode = '22023';
  end if;
  update public.casos set prioridad = v_nivel where id = p_caso;
  return v_nivel;
end;
$$;
revoke execute on function public.cambiar_prioridad(uuid, text) from public, anon;
grant execute on function public.cambiar_prioridad(uuid, text) to authenticated;
