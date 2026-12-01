-- =========================================================
-- Servicios para SIMON (simon_servicios): solo lectura, por cambios.
-- Se corren con: npx supabase test db
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

create temp table emp on commit drop as select id from public.empresas where nombre = 'RP Tech Demo';
create temp table res (clave text primary key, valor int) on commit drop;
grant select on emp to service_role, authenticated;
grant select, insert on res to service_role;

-- 1-2. Nadie de la app puede llamarla: solo el servidor.
select is(has_function_privilege('anon', 'public.simon_servicios(uuid, timestamptz, text, integer)', 'execute'), false, 'Sin cuenta no se puede llamar');
select is(has_function_privilege('authenticated', 'public.simon_servicios(uuid, timestamptz, text, integer)', 'execute'), false, 'Un usuario de la app no puede llamarla');

-- 3. Carga inicial: los servicios abiertos de la empresa.
select set_config('role', 'service_role', true);
select ok((select count(*) from public.simon_servicios((select id from emp))) >= 1, 'La carga inicial trae servicios');
select is(
  (select count(*)::int from public.simon_servicios((select id from emp)) where estado in ('cerrado', 'anulado') and actualizado_en < now() - interval '1 day'),
  0, 'La carga inicial no trae cerrados o anulados antiguos');
select set_config('role', 'postgres', true);

-- 4. Con el cursor en "ahora" no hay cambios.
select set_config('role', 'service_role', true);
select is((select count(*)::int from public.simon_servicios((select id from emp), now() + interval '1 second')), 0,
  'Sin cambios desde el cursor no devuelve nada');
select set_config('role', 'postgres', true);

-- 5. Un cambio en un caso aparece en la siguiente consulta, y solo ese.
create temp table caso on commit drop as select id, numero from public.casos where empresa_id = (select id from emp) limit 1;
grant select on caso to service_role;
-- Dentro de la transacción now() es fijo y el trigger lo usa como fecha de cambio.
create temp table cursor_t on commit drop as select now() - interval '1 millisecond' as t;
grant select on cursor_t to service_role;
select public.flujo(true, 'prueba SIMON');
update public.casos set incidencia = incidencia || ' (revisado)' where id = (select id from caso);
select public.flujo(false);
select set_config('role', 'service_role', true);
select results_eq(
  $$ select numero_orden from public.simon_servicios((select id from emp), (select t from cursor_t)) $$,
  $$ select numero from caso $$,
  'Solo vuelve el caso que cambió');

-- 6. Lleva lo que muestra la pantalla y el estado tal cual de RP-TECH.
select ok((select estado in ('por_programar', 'programado', 'en_atencion', 'en_espera', 'atendido', 'cerrado', 'anulado')
           from public.simon_servicios((select id from emp), (select t from cursor_t)) limit 1),
  'El estado llega con el valor de RP-TECH');
select ok((select fecha is not null and cliente is not null from public.simon_servicios((select id from emp), (select t from cursor_t)) limit 1),
  'Llegan la fecha y el cliente');
select set_config('role', 'postgres', true);

-- 7. No expone datos de contacto.
select is(
  (select count(*)::int from information_schema.routines r
     join information_schema.parameters a on a.specific_name = r.specific_name
    where r.routine_name = 'simon_servicios' and a.parameter_mode = 'OUT' and a.parameter_name in ('telefono', 'contacto', 'email')),
  0, 'No devuelve teléfono, contacto ni correo');

-- 8-10. Paginado: muchas filas que cambian en el mismo instante (actualización
-- masiva) se entregan completas, sin repetir y sin quedar en un bucle.
select public.flujo(true, 'prueba SIMON paginado');
update public.casos set incidencia = incidencia || '.' where empresa_id = (select id from emp);
select public.flujo(false);
create temp table pag (n int, numero text, cambio timestamptz) on commit drop;
grant select, insert on pag to service_role;
create temp table total_t on commit drop as select count(*)::int as n from public.casos where empresa_id = (select id from emp);
grant select on total_t to service_role;
select set_config('role', 'service_role', true);
do $$
declare
  v_desde timestamptz := (select t from cursor_t);
  v_despues text := null;
  v_pagina int := 0;
  r record;
  v_ultimo record;
begin
  loop
    v_pagina := v_pagina + 1;
    exit when v_pagina > 100;  -- seguro contra bucle infinito
    v_ultimo := null;
    for r in select * from public.simon_servicios((select id from emp), v_desde, v_despues, 3) loop
      insert into pag values (v_pagina, r.numero_orden, r.actualizado_en);
      v_ultimo := r;
    end loop;
    exit when v_ultimo is null;
    v_desde := v_ultimo.actualizado_en;
    v_despues := v_ultimo.numero_orden;
  end loop;
end $$;
select is((select count(distinct numero)::int from pag), (select n from total_t), 'El paginado entrega todos los casos cambiados');
select is((select count(*)::int from pag), (select count(distinct numero)::int from pag), 'Sin repetir ninguno');
select ok((select max(n) from pag) < 100, 'Termina (no queda en bucle con filas del mismo instante)');
select set_config('role', 'postgres', true);

select * from finish();
rollback;
