-- =========================================================
-- Reversa de 20261215110000_rpt_s6_t04_prioridad.sql
--
-- Vuelve a normal/urgente: crítica y alta pasan a urgente; media y
-- programada pasan a normal (se pierde la diferencia entre crítica y alta,
-- y entre media y programada). Una sola transacción.
-- El frontend de antes debe volver a publicarse junto con esta reversa.
-- =========================================================
begin;

drop trigger casos_traducir_prioridad on public.casos;
drop function public.casos_traducir_prioridad();
alter table public.casos drop constraint casos_prioridad_check;

alter table public.casos disable trigger user;
update public.casos
set prioridad = case when prioridad in ('critica', 'alta') then 'urgente' else 'normal' end
where prioridad not in ('normal', 'urgente');
alter table public.casos enable trigger user;

alter table public.casos alter column prioridad set default 'normal';
alter table public.casos add constraint casos_prioridad_check check (prioridad in ('normal', 'urgente'));
drop index public.casos_prioridad_idx;
create index casos_prioridad_idx on public.casos (empresa_id, prioridad) where prioridad = 'urgente';
drop function public.rango_prioridad(text);

create or replace function public.cambiar_prioridad(p_caso uuid, p_prioridad text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_caso public.casos%rowtype;
begin
  if p_prioridad is null or p_prioridad not in ('normal', 'urgente') then
    raise exception 'La prioridad es normal o urgente' using errcode = '22023';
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
  update public.casos set prioridad = p_prioridad where id = p_caso;
  return p_prioridad;
end;
$$;
revoke execute on function public.cambiar_prioridad(uuid, text) from public, anon;
grant execute on function public.cambiar_prioridad(uuid, text) to authenticated;

do $$
begin
  if to_regclass('supabase_migrations.schema_migrations') is not null then
    delete from supabase_migrations.schema_migrations where version = '20261215110000';
  end if;
end;
$$;

commit;
