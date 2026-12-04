-- =========================================================
-- Vincular el histórico: el equipo y la sede se sugieren solo del
-- cliente elegido.
--
-- Antes sugerir_vinculo buscaba el equipo y la sede entre todos los de
-- la empresa: "DTF 4H" proponía la máquina de otro cliente porque el
-- texto se parecía. vincular_historico ya rechazaba guardarla, pero la
-- sugerencia confundía.
--
-- Ahora, con p_cliente:
--   - equipo y sede: solo los de ese cliente, todos (un cliente tiene
--     pocos), ordenados por parecido con lo escrito en el papel;
--   - cliente y técnico: igual que antes.
-- Sin p_cliente se comporta como antes.
-- =========================================================

drop function if exists public.sugerir_vinculo(text, text, integer);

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
    raise exception 'Solo el Gerente o el Coordinador vinculan reportes históricos' using errcode = '42501';
  end if;
  if p_tipo not in ('cliente', 'equipo', 'tecnico', 'sede') then
    raise exception 'Tipo de vínculo no válido: %', p_tipo using errcode = '22023';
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
      select e.id, concat_ws(' · ', e.modelo, 'S/N ' || e.numero_serie)::text,
             (case when v_q = '' then 0 else greatest(
               extensions.similarity(public.normalizar_texto(e.numero_serie), v_q),
               extensions.word_similarity(public.normalizar_texto(e.numero_serie), v_q),
               extensions.similarity(public.normalizar_texto(coalesce(e.modelo, '') || ' ' || e.numero_serie), v_q),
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
               extensions.similarity(public.normalizar_texto(s.nombre), v_q),
               extensions.word_similarity(v_q, public.normalizar_texto(coalesce(s.direccion, '') || ' ' || s.nombre))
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
