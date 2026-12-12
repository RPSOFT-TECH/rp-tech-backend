-- =========================================================
-- SINOT-S1-T06: datos de prueba del módulo SINOT. TODOS FICTICIOS.
-- Nunca van aquí nombres reales del personal, marcaciones ni teléfonos.
--
-- SINOT trabaja sobre el núcleo de asistencia: usa las 15 personas
-- ficticias y las marcaciones de 04_simon.sql (con los casos límite
-- de la semana pasada). Aquí solo se prepara la configuración de cada
-- empresa y se procesan las últimas 3 semanas, para que la bandeja,
-- los mensajes y los memorándums tengan datos.
-- Se puede ejecutar varias veces sin duplicar.
-- =========================================================
select public.sinot_preparar_empresa(e.id) from public.empresas e;

do $$
declare
  v_rp  uuid := (select id from public.empresas where nombre = 'RP Tech Demo');
  v_hoy date := (now() at time zone 'America/Lima')::date;
  d     date;
begin
  if v_rp is null then
    return;
  end if;
  for d in select generate_series(v_hoy - 21, v_hoy - 1, interval '1 day')::date loop
    perform public.sinot_procesar(v_rp, d);
  end loop;
end;
$$;
