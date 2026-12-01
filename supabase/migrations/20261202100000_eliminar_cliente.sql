-- =========================================================
-- Eliminar un cliente desde Administración.
--
-- Borrar un cliente a mano no funciona: sus sedes, contactos y equipos
-- lo impiden (on delete restrict). eliminar_cliente borra todo junto,
-- en una sola transacción, con estas reglas:
-- - Solo el Gerente de la empresa o el Superadministrador (las mismas
--   que la política de borrado de clientes).
-- - Si el cliente tiene casos, no se borra: los casos son el historial
--   del servicio. Se avisa para desactivarlo en su lugar.
-- - Los reportes del histórico vinculados al cliente quedan sin vincular
--   (on delete set null); el reporte en papel no se pierde.
-- Devuelve cuántos reportes del histórico quedaron sin vincular.
-- =========================================================

create or replace function public.eliminar_cliente(p_cliente uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c     public.clientes;
  v_casos integer;
  v_hist  integer;
begin
  select * into v_c from public.clientes where id = p_cliente for update;
  if not found or not (public.es_superadmin()
                       or (v_c.empresa_id = public.empresa_actual() and public.tiene_rol('gerente'))) then
    raise exception 'Solo el Gerente o el Superadministrador eliminan clientes' using errcode = '42501';
  end if;

  select count(*) into v_casos from public.casos where cliente_id = p_cliente;
  if v_casos > 0 then
    raise exception 'El cliente tiene % caso(s): no se puede eliminar. Desactívalo para ocultarlo de las listas.', v_casos;
  end if;

  select count(*) into v_hist from public.reportes_historicos where cliente_id = p_cliente;

  delete from public.equipos   where cliente_id = p_cliente;
  delete from public.contactos where cliente_id = p_cliente;
  delete from public.sedes     where cliente_id = p_cliente;
  delete from public.clientes  where id = p_cliente;

  return jsonb_build_object('historicos_desvinculados', v_hist);
end;
$$;

revoke execute on function public.eliminar_cliente(uuid) from public, anon;
grant execute on function public.eliminar_cliente(uuid) to authenticated;
