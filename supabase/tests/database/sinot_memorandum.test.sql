-- =========================================================
-- SINOT-S1-T10: memorándum en PDF y estados.
-- Se corre con: npx supabase test db
--
-- Comprueba:
--   - La plantilla lee trabajador, cargo, área, periodo, tardanzas,
--     avisos enviados y memorándum acumulado.
--   - Solo el Gerente Técnico genera el PDF y valida (art. 29.6).
--   - El SHA-256 y la ruta quedan guardados; el detalle congela
--     tardanzas y avisos impresos; el mensaje resuelve {...} y {{...}}.
--   - La entrega y la explicación (coordinación) y el resultado
--     (gerencia: firme o sin_efecto) avanzan el estado y dejan evento.
--   - La anulación recalcula el conteo y anula la tardanza originadora.
--   - Técnico, consulta, ventas y pantalla no leen tablas de SINOT;
--     coordinador no genera/valida ni escribe directo en sinot_memorandums.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(36);

insert into public.empresas (nombre, ruc)
values ('Empresa Memorándum SINOT', '20999999911');
create temp table e on commit drop as
  select id from public.empresas where nombre = 'Empresa Memorándum SINOT';
grant select on e to authenticated;

create or replace function pg_temp.como(p_email text) returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', (select id from auth.users where email = p_email), 'role', 'authenticated')::text,
    true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create or replace function pg_temp.vuelve_a_postgres() returns void
language plpgsql as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true);
end;
$$;

create or replace function pg_temp.usuario(p_email text, p_rol text) returns uuid
language plpgsql as $$
declare v_id uuid := gen_random_uuid();
begin
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          confirmation_token, email_change, email_change_token_new, recovery_token)
  values ('00000000-0000-0000-0000-000000000000', v_id, 'authenticated', 'authenticated', p_email,
          extensions.crypt('x', extensions.gen_salt('bf')), now(),
          jsonb_build_object('provider', 'email', 'empresa_id', (select id from e)),
          jsonb_build_object('nombre_completo', 'Usuario ' || p_rol), now(), now(), '', '', '', '');
  insert into public.usuario_roles (empresa_id, perfil_id, rol_id, desde)
  values ((select id from e), v_id, (select id from public.roles where codigo = p_rol),
          (now() at time zone 'America/Lima')::date - 1);
  return v_id;
end;
$$;

select pg_temp.usuario('gerente-memo@sinot.test', 'gerente');
select pg_temp.usuario('coord-memo@sinot.test', 'coordinador');
select pg_temp.usuario('tec-memo@sinot.test', 'tecnico');
select pg_temp.usuario('cons-memo@sinot.test', 'consulta');
select pg_temp.usuario('ven-memo@sinot.test', 'ventas');
select pg_temp.usuario('tv-memo@sinot.test', 'pantalla');

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}' from e;

insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento)
select id, 'tardanza', v.vez, v.accion, 0
from e cross join (values (1, 'aviso'), (2, 'advertencia'), (3, 'memorandum'), (4, 'memorandum')) as v(vez, accion);

-- Plantilla oficial con llaves simples {...} según especificación SINOT Sprint 1
insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
select id, 'memorandum',
       'GO Service, control de asistencia. Hola, {nombre}. Registraste tu {vez}.ª tardanza {periodo} el {fecha} a las {hora}. Se emitió el memorándum {numero}, que recibirás impreso para tu firma.'
from e;

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
select id, 'aviso', 'Hola {nombre}, aviso de tardanza {fecha}.' from e;

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, area, cargo, estado, aplica_reglamento
)
select id, 'Persona Memorandum', 'Memo', 'M01', 'soporte_tecnico', 'Técnico de campo', 'activa', true
from e;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, p.empresa_id, '+51900000901'
from public.asistencia_personas p
where p.empresa_id = (select id from e) and p.codigo_huellero = 'M01';

create temp table m on commit drop as
select gen_random_uuid() as memo_id,
       gen_random_uuid() as memo2_id,
       gen_random_uuid() as memo3_id,
       gen_random_uuid() as memo4_id,
       (select id from auth.users where email = 'gerente-memo@sinot.test') as gerente_id,
       (select id from public.asistencia_personas
         where empresa_id = (select id from e) and codigo_huellero = 'M01') as persona_id;
grant select on m to authenticated;

-- Dos memorándums previos: uno firme (cuenta) y uno sin efecto (no cuenta para art. 28).
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select m.memo2_id, (select id from e), 'MEM-2030-0001', m.persona_id, '2030-03', 3, 'firme',
       now() - interval '10 days'
from m;

insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select gen_random_uuid(), (select id from e), 'MEM-2030-0002', m.persona_id, '2030-03', 4, 'sin_efecto',
       now() - interval '5 days'
from m;

-- Memorándum que se valida en esta prueba (3.ª tardanza de 2030-04, incluyendo una muy_grave previa).
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select memo_id, (select id from e), 'MEM-2030-0003', m.persona_id, '2030-04', 3, 'por_validar',
       now() - interval '1 hour'
from m;

-- Memorándum extra para anular (4.ª tardanza).
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select memo3_id, (select id from e), 'MEM-2030-0004', m.persona_id, '2030-04', 4, 'por_validar',
       now() - interval '30 minutes'
from m;

-- Memorándum extra para probar resultado sin_efecto.
insert into public.sinot_memorandums (
  id, empresa_id, numero, persona_id, periodo, numero_acumulado, estado, creado_en
)
select memo4_id, (select id from e), 'MEM-2030-0005', m.persona_id, '2030-04', 5, 'entregado',
       now() - interval '10 minutes'
from m;

-- 3 tardanzas acumuladas del periodo hasta el 2030-04-03 (leve, muy_grave y leve) + 4.ª del 2030-04-10.
insert into public.sinot_tardanzas (
  empresa_id, persona_id, fecha, hora_ingreso, minutos, tramo, en_cliente, periodo, vez, accion, estado
)
select (select id from e), m.persona_id, v.fecha::date, v.hora::time, v.mins, v.tramo,
       false, '2030-04', v.vez, v.accion, 'vigente'
from m
cross join (values
  ('2030-04-01', '08:52:00',  7, 'leve',      1, 'aviso'),
  ('2030-04-02', '09:35:00', 50, 'muy_grave', 2, 'advertencia'),
  ('2030-04-03', '08:55:00', 10, 'leve',      3, 'memorandum'),
  ('2030-04-10', '09:20:00', 35, 'grave',     4, 'memorandum')
) as v(fecha, hora, mins, tramo, vez, accion);

insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
select (select id from e), m.memo_id, t.id
from m
join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-03';

insert into public.sinot_memorandum_detalle (empresa_id, memorandum_id, tardanza_id)
select (select id from e), m.memo3_id, t.id
from m
join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-10';

-- Avisos ya enviados en el periodo (dos) y uno sin enviar (no debe salir en la tabla del PDF).
insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor, enviado_en)
select (select id from e), m.persona_id, t.id, 'aviso', 'Aviso uno', '+51900000901', 'enviado', 'manual',
       now() - interval '3 days'
from m join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-01';

insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor, enviado_en)
select (select id from e), m.persona_id, t.id, 'advertencia', 'Advertencia dos', '+51900000901', 'enviado', 'manual',
       now() - interval '2 days'
from m join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-02';

insert into public.sinot_mensajes (empresa_id, persona_id, tardanza_id, tipo, texto, telefono, estado, proveedor)
select (select id from e), m.persona_id, t.id, 'aviso', 'Aviso sin enviar', '+51900000901', 'por_aprobar', 'manual'
from m join public.sinot_tardanzas t on t.persona_id = m.persona_id and t.fecha = date '2030-04-01';

-- ---------------------------------------------------------
-- Gerente: datos de la plantilla
-- ---------------------------------------------------------
select pg_temp.como('gerente-memo@sinot.test');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'numero'),
  'MEM-2030-0003', 'La plantilla recibe el número del memorándum');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'total_tardanzas')::int,
  3, 'La tabla de tardanzas trae las 3 tardanzas del periodo (incluyendo muy_grave)');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'total_avisos')::int,
  2, 'La tabla de avisos trae solo los avisos enviados del periodo');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'numero_acumulado')::int,
  2, 'El acumulado cuenta firmes y el actual; excluye los sin_efecto (art. 28)');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'vez_periodo')::int,
  3, 'La plantilla recibe la vez de la tardanza en el periodo');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) #>> '{persona,nombre}'),
  'Persona Memorandum', 'La plantilla recibe el nombre del trabajador');

select is(
  (public.sinot_memorandum_datos((select memo_id from m)) #>> '{persona,area}'),
  'soporte_tecnico', 'La plantilla recibe el área del trabajador');

-- El PDF se sube al bucket privado de la empresa.
select lives_ok(
  $$ insert into storage.objects (bucket_id, name)
     select 'sinot-documentos', (select id from e) || '/MEM-2030-0003.pdf' $$,
  'El Gerente sube el PDF a la carpeta de su empresa');

select public.sinot_memorandum_por_imprimir(
  (select memo_id from m),
  (select id from e) || '/MEM-2030-0003.pdf',
  repeat('a', 64)
);

select is(
  (select estado from public.sinot_memorandums where id = (select memo_id from m)),
  'por_imprimir', 'Validar deja el memorándum Por imprimir');

select is(
  (select validado_por from public.sinot_memorandums where id = (select memo_id from m)),
  (select gerente_id from m),
  'La validación guarda al Gerente Técnico');

select is(
  (select pdf_sha256 from public.sinot_memorandums where id = (select memo_id from m)),
  repeat('a', 64), 'La validación guarda el SHA-256 del PDF');

select is(
  (select count(*) filter (where tardanza_id is not null) || ':' || count(*) filter (where mensaje_id is not null)
     from public.sinot_memorandum_detalle where memorandum_id = (select memo_id from m)),
  '3:2', 'sinot_memorandum_detalle guarda las 3 tardanzas y los 2 avisos impresos en el PDF');

select ok(
  exists (
    select 1 from public.sinot_eventos
     where registro_id = (select memo_id from m)
       and accion = 'memorandum_por_imprimir'
       and usuario_id = (select gerente_id from m)
  ), 'El cambio a Por imprimir queda en sinot_eventos con su usuario');

select ok(
  exists (
    select 1 from public.sinot_mensajes
     where memorandum_id = (select memo_id from m)
       and tipo = 'memorandum' and estado = 'por_aprobar'
       and telefono = '+51900000901'
       and texto like '%Memo%'
       and texto like '%del mes%'
       and texto like '%MEM-2030-0003%'
       and position('{' in texto) = 0
  ), 'Se prepara el mensaje de memorándum resolviendo placeholders con llaves simples {...}');

select throws_ok(
  $$ select public.sinot_memorandum_por_imprimir(
       (select memo_id from m),
       (select id from e) || '/MEM-2030-0003.pdf',
       repeat('a', 64)) $$,
  'P0001', null, 'Un memorándum validado no se vuelve a validar');

-- ---------------------------------------------------------
-- Permisos: Coordinador no valida ni edita directo; roles sin acceso leen 0
-- ---------------------------------------------------------
select pg_temp.como('coord-memo@sinot.test');

-- Coordinación ve el memorándum (registra entrega y explicación); generar
-- el PDF y validarlo siguen siendo de gerencia (prueba siguiente y la Edge
-- Function sinot-memorandum-pdf).
select ok(
  (public.sinot_memorandum_datos((select memo_id from m)) ->> 'numero') is not null,
  'El Coordinador ve los datos del memorándum');

select throws_ok(
  $$ select public.sinot_memorandum_por_imprimir(
       (select memo_id from m),
       (select id from e) || '/MEM-2030-0003.pdf',
       repeat('a', 64)) $$,
  '42501', null, 'El Coordinador no valida el memorándum');

update public.sinot_memorandums set estado = 'anulado' where id = (select memo3_id from m);
select is(
  (select estado from public.sinot_memorandums where id = (select memo3_id from m)),
  'por_validar', 'RLS impide al Coordinador alterar sinot_memorandums directamente');

select pg_temp.como('tec-memo@sinot.test');
select is((select count(*)::int from public.sinot_memorandums), 0,
  'El Técnico no lee ningún memorándum (RLS por rol)');

select pg_temp.como('cons-memo@sinot.test');
select is((select count(*)::int from public.sinot_memorandums), 0,
  'El rol Consulta no lee ningún memorándum');

select pg_temp.como('ven-memo@sinot.test');
select is((select count(*)::int from public.sinot_memorandums), 0,
  'El rol Ventas no lee ningún memorándum');

select pg_temp.como('tv-memo@sinot.test');
select is((select count(*)::int from public.sinot_memorandums), 0,
  'El rol Pantalla no lee ningún memorándum');

-- ---------------------------------------------------------
-- Entrega, explicación (Coordinación) y resultado (Gerente)
-- ---------------------------------------------------------
select pg_temp.vuelve_a_postgres();
update public.sinot_memorandums set estado = 'impreso' where id = (select memo_id from m);
select pg_temp.como('coord-memo@sinot.test');

select lives_ok(
  $$ select public.sinot_memorandum_entregar((select memo_id from m), null, 'Testigo de recepción') $$,
  'Coordinación registra la entrega con testigo');

select is(
  (select estado from public.sinot_memorandums where id = (select memo_id from m)),
  'entregado', 'La entrega deja el memorándum Entregado');

select ok(
  (select entregado_en is not null from public.sinot_memorandums where id = (select memo_id from m)),
  'La entrega guarda la fecha y hora de recepción');

select lives_ok(
  $$ select public.sinot_memorandum_explicacion(
       (select memo_id from m), 'El trabajador presentó constancia de tráfico') $$,
  'Coordinación registra la explicación del trabajador tras la entrega');

select is(
  (select explicacion from public.sinot_memorandums where id = (select memo_id from m)),
  'El trabajador presentó constancia de tráfico',
  'La explicación queda guardada en sinot_memorandums');

select throws_ok(
  $$ select public.sinot_memorandum_resultado((select memo_id from m), 'firme', 'Explicación') $$,
  '42501', null, 'El Coordinador no registra el resultado');

select pg_temp.como('gerente-memo@sinot.test');

select lives_ok(
  $$ select public.sinot_memorandum_resultado((select memo_id from m), 'firme') $$,
  'El Gerente registra el resultado Firme conservando la explicación registrada');

select is(
  (select estado || ':' || explicacion from public.sinot_memorandums where id = (select memo_id from m)),
  'firme:El trabajador presentó constancia de tráfico',
  'El resultado deja el memorándum Firme y conserva la explicación');

select lives_ok(
  $$ select public.sinot_memorandum_resultado(
       (select memo4_id from m), 'sin_efecto', 'Justificación acreditada') $$,
  'El Gerente puede dejar un memorándum Sin efecto');

-- ---------------------------------------------------------
-- Anulación: anula la tardanza originadora, recalcula conteo y deja evento
-- ---------------------------------------------------------
select lives_ok(
  $$ select public.sinot_memorandum_anular((select memo3_id from m), 'Error del registro de asistencia') $$,
  'El Gerente anula un memorándum antes de imprimir');

select is(
  (select estado from public.sinot_memorandums where id = (select memo3_id from m)),
  'anulado', 'La anulación deja el memorándum Anulado');

select is(
  (select estado from public.sinot_tardanzas where persona_id = (select persona_id from m)
     and fecha = date '2030-04-10'),
  'anulada', 'La anulación anula la tardanza que originó el memorándum');

select ok(
  (select vez is null and accion = 'ninguna' from public.sinot_tardanzas
     where persona_id = (select persona_id from m) and fecha = date '2030-04-10'),
  'La anulación limpia la vez y la acción de la tardanza');

select is(
  (select count(*)::int from public.sinot_eventos
     where registro_id = (select memo_id from m)
       and accion in ('memorandum_por_imprimir', 'memorandum_entregado', 'memorandum_explicacion', 'memorandum_firme')),
  4, 'Cada etapa del memorándum deja su evento en sinot_eventos');

select * from finish();
rollback;
