-- =========================================================
-- SINOT-S1-T08: decisiones de "fuera de hora" y novedades.
-- Se corre con: npx supabase test db
--
-- Comprueba:
--   - Autorizar una tardanza fuera de hora la deja autorizada, con
--     tramo muy_grave, y suma vez en el periodo.
--   - No autorizarla la deja no_autorizada, sin vez, y no cuenta.
--   - Autorizar la tercera tardanza del periodo genera el memorándum.
--   - Una novedad que justifica el día anula la tardanza, recalcula el
--     conteo y crea el mensaje de corrección sin marcadores.
--   - Borrar la novedad revive la tardanza.
--   - Decidir dos veces la misma tardanza y operar sin rol dan error.
-- =========================================================
begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(25);

insert into public.empresas (nombre, ruc)
values ('Empresa Decisiones SINOT', '20999999912');
create temp table e on commit drop as
  select id from public.empresas where nombre = 'Empresa Decisiones SINOT';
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

select pg_temp.usuario('gerente-dec@sinot.test', 'gerente');
select pg_temp.usuario('coord-dec@sinot.test', 'coordinador');
select pg_temp.usuario('tec-dec@sinot.test', 'tecnico');

insert into public.asistencia_configuracion (
  empresa_id, hora_entrada, tolerancia_minutos, ingreso_hasta,
  dias_laborables, limite_en_cliente, leve_hasta, grave_hasta, muy_grave_hasta
)
select id, '08:45:00', 5, '12:00:00', '{1,2,3,4,5,6}', '09:30:00', 15, 45, 60
from e;

insert into public.sinot_configuracion (
  empresa_id, periodo_conteo, hora_envio, modo_envio, proveedor_whatsapp, formato_numeracion
)
select id, 'mes', '10:30:00', 'revision', 'manual', 'MEM-{AAAA}-{NNNN}'
from e;

insert into public.sinot_reglas (empresa_id, conducta, vez, accion, dias_descuento)
select id, 'tardanza', v.vez, v.accion, 0
from e
cross join (values
  (1, 'aviso'),
  (2, 'advertencia'),
  (3, 'memorandum'),
  (4, 'memorandum')
) as v(vez, accion);

insert into public.sinot_plantillas (empresa_id, tipo, texto_plantilla)
select id, v.tipo, v.texto
from e
cross join (values
  ('aviso',       'Hola {{nombre}}, tardanza {{fecha}} {{hora}} ({{minutos}}m), vez {{vez}}.'),
  ('advertencia', 'Hola {{nombre}}, segunda tardanza {{fecha}}, vez {{vez}}.'),
  ('memorandum',  'Hola {{nombre}}, memo {{numero}} por vez {{vez}} el {{fecha}} en {{periodo}}.'),
  ('correccion',  'Hola {{nombre}}, corregimos el {{fecha}}: {{motivo}}. Tardanzas del periodo: {{conteo}}.')
) as v(tipo, texto);

insert into public.asistencia_personas (
  empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento
)
select id, 'Persona ' || c, 'Dec' || c, c, 'activa', true
from e
cross join unnest(array['D01', 'D02', 'D03', 'D04', 'D05']) as c;

create temp table t_per on commit drop as
select p.codigo_huellero as c, p.id
from public.asistencia_personas p
join e on e.id = p.empresa_id;
grant select on t_per to authenticated;

insert into public.asistencia_personas_contacto (persona_id, empresa_id, telefono_whatsapp)
select p.id, (select id from e), '+519000003' || right(p.c, 2)
from t_per p;

insert into public.asistencia_marcaciones (empresa_id, persona_id, fecha, hora, origen, id_externo)
select (select id from e), p.id, v.fecha::date, v.hora::time, 'sinot', 'dec-' || v.c || '-' || v.fecha
from (values
  ('D01', '2030-04-01', '09:55:00'),
  ('D02', '2030-04-01', '09:55:00'),
  ('D03', '2030-04-01', '08:55:00'),
  ('D04', '2030-04-01', '08:55:00'),
  ('D01', '2030-04-02', '08:55:00'),
  ('D02', '2030-04-02', '08:55:00'),
  ('D03', '2030-04-02', '08:56:00'),
  ('D03', '2030-04-03', '09:55:00'),
  ('D04', '2030-04-03', '08:56:00'),
  ('D05', '2030-04-01', '09:55:00'),
  ('D05', '2030-04-02', '08:55:00'),
  ('D05', '2030-04-03', '08:56:00')
) as v(c, fecha, hora)
join t_per p on p.c = v.c;

select public.sinot_procesar((select id from e), date '2030-04-01');

-- ---------------------------------------------------------
-- Fuera de hora autorizado
-- ---------------------------------------------------------
select pg_temp.como('gerente-dec@sinot.test');

select public.sinot_decidir_fuera_de_hora(
  (select t.id from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D01' and t.fecha = date '2030-04-01'),
  true,
  'Trabajo en cliente autorizado'
);

select pg_temp.vuelve_a_postgres();

select is(
  (select t.estado || ':' || t.tramo || ':' || t.vez || ':' || t.accion
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D01' and t.fecha = date '2030-04-01'),
  'autorizada:muy_grave:1:aviso',
  'Autorizar deja la tardanza autorizada, tramo muy_grave y vez 1'
);

select ok(
  exists (
    select 1
      from public.sinot_mensajes m
      join t_per p on p.id = m.persona_id
     where p.c = 'D01'
       and m.tipo = 'aviso'
       and m.estado = 'por_aprobar'
       and m.tardanza_id = (select t.id from public.sinot_tardanzas t
                             join t_per p2 on p2.id = t.persona_id
                            where p2.c = 'D01' and t.fecha = date '2030-04-01')
       and position('{{' in m.texto) = 0
  ),
  'Autorizar en vez 1 genera el aviso por aprobar con el texto resuelto'
);

select ok(
  exists (
    select 1 from public.sinot_eventos ev
     join t_per p on p.id = (select t.persona_id from public.sinot_tardanzas
                              where id = ev.registro_id)
     where ev.empresa_id = (select id from e)
       and p.c = 'D01'
       and ev.accion = 'decidir_fuera_de_hora'
       and (ev.despues ->> 'autorizado')::boolean
  ),
  'La decisión queda en sinot_eventos con su resultado'
);

-- ---------------------------------------------------------
-- Fuera de hora no autorizado
-- ---------------------------------------------------------
select pg_temp.como('gerente-dec@sinot.test');

select public.sinot_decidir_fuera_de_hora(
  (select t.id from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D02' and t.fecha = date '2030-04-01'),
  false,
  'No autorizado por coordinación'
);

select pg_temp.vuelve_a_postgres();

select ok(
  (select t.estado = 'no_autorizada' and t.vez is null and t.accion = 'inasistencia'
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D02' and t.fecha = date '2030-04-01'),
  'No autorizar deja la tardanza como inasistencia sin vez'
);

-- ---------------------------------------------------------
-- Errores de decisión y de rol
-- ---------------------------------------------------------
select pg_temp.como('gerente-dec@sinot.test');

select throws_ok(
  $$ select public.sinot_decidir_fuera_de_hora(
       (select t.id from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
         where p.c = 'D01' and t.fecha = date '2030-04-01'),
       true,
       'Segunda decisión') $$,
  'P0001', null,
  'Decidir dos veces la misma tardanza da error'
);

select pg_temp.vuelve_a_postgres();

select pg_temp.como('tec-dec@sinot.test');

select throws_ok(
  $$ select public.sinot_decidir_fuera_de_hora(
       (select t.id from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
         where p.c = 'D01' and t.fecha = date '2030-04-01'),
       true,
       'Intento del técnico') $$,
  '42501', null,
  'El técnico no decide tardanzas fuera de hora'
);

select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- La autorizada suma vez; la no autorizada no cuenta
-- ---------------------------------------------------------
select public.sinot_procesar((select id from e), date '2030-04-02');

select is(
  (select t.vez from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D02' and t.fecha = date '2030-04-02'),
  1,
  'La tardanza no autorizada no cuenta para la siguiente'
);

select is(
  (select t.tramo || ':' || t.vez || ':' || t.accion
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D01' and t.fecha = date '2030-04-02'),
  'leve:2:advertencia',
  'La tardanza autorizada suma vez en el periodo'
);

-- ---------------------------------------------------------
-- Tercera tardanza autorizada: memorándum
-- ---------------------------------------------------------
select public.sinot_procesar((select id from e), date '2030-04-03');

select pg_temp.como('gerente-dec@sinot.test');

select public.sinot_decidir_fuera_de_hora(
  (select t.id from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D03' and t.fecha = date '2030-04-03'),
  true,
  'Trabajo en cliente autorizado'
);

select pg_temp.vuelve_a_postgres();

select is(
  (select m.numero || ':' || m.numero_acumulado
     from public.sinot_memorandums m join t_per p on p.id = m.persona_id
    where p.c = 'D03' and m.periodo = '2030-04'),
  'MEM-2030-0001:3',
  'Autorizar la tercera tardanza genera el memorándum'
);

select is(
  (select count(*)::int
     from public.sinot_memorandum_detalle d
     join public.sinot_memorandums m on m.id = d.memorandum_id
     join t_per p on p.id = m.persona_id
    where p.c = 'D03' and m.numero = 'MEM-2030-0001'),
  1,
  'El memorándum queda vinculado a la tardanza en el detalle'
);

select ok(
  exists (
    select 1 from public.sinot_mensajes ms
     join public.sinot_memorandums m on m.id = ms.memorandum_id
     join t_per p on p.id = m.persona_id
    where p.c = 'D03' and m.numero = 'MEM-2030-0001'
      and ms.tipo = 'memorandum'
      and ms.texto like '%MEM-2030-0001%'
      and position('{{' in ms.texto) = 0
  ),
  'El mensaje de memorándum resuelve los marcadores'
);

select is(
  (select count(*)::int
     from public.sinot_mensajes m
    where m.tardanza_id = (select t.id from public.sinot_tardanzas t
                            join t_per p on p.id = t.persona_id
                           where p.c = 'D03' and t.fecha = date '2030-04-03')),
  1,
  'Autorizar en vez 3 genera un solo mensaje'
);

select is(
  (select m.tipo
     from public.sinot_mensajes m
    where m.tardanza_id = (select t.id from public.sinot_tardanzas t
                            join t_per p on p.id = t.persona_id
                           where p.c = 'D03' and t.fecha = date '2030-04-03')),
  'memorandum',
  'El único mensaje de la vez 3 es el memorándum'
);

-- ---------------------------------------------------------
-- La autorización sube la vez de otras filas: backfill del memorándum
-- ---------------------------------------------------------
select pg_temp.como('gerente-dec@sinot.test');

select public.sinot_decidir_fuera_de_hora(
  (select t.id from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D05' and t.fecha = date '2030-04-01'),
  true,
  'Trabajo en cliente autorizado'
);

select pg_temp.vuelve_a_postgres();

select is(
  (select t.vez || ':' || t.accion
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D05' and t.fecha = date '2030-04-03'),
  '3:memorandum',
  'La autorización sube a vez 3 la tardanza siguiente de la persona'
);

select ok(
  exists (
    select 1
      from public.sinot_memorandum_detalle d
      join public.sinot_memorandums m on m.id = d.memorandum_id
      join public.sinot_tardanzas t on t.id = d.tardanza_id
      join t_per p on p.id = m.persona_id
     where p.c = 'D05'
       and m.periodo = '2030-04'
       and m.numero_acumulado = 3
       and t.fecha = date '2030-04-03'
  ),
  'La fila que subió a vez 3 recibe su memorándum con detalle'
);

-- ---------------------------------------------------------
-- Novedad que justifica el día: anulación, recálculo y corrección
-- ---------------------------------------------------------
select pg_temp.como('coord-dec@sinot.test');

select lives_ok(
  $$ select public.sinot_novedad_registrar(
       (select id from t_per where c = 'D04'),
       'permiso',
       date '2030-04-01',
       date '2030-04-01',
       null, null,
       'Permiso personal') $$,
  'Coordinación registra una novedad de permiso'
);

select pg_temp.vuelve_a_postgres();

select ok(
  (select t.estado = 'anulada' and t.vez is null and t.accion = 'ninguna'
          and t.motivo = 'Anulada por novedad'
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D04' and t.fecha = date '2030-04-01'),
  'La tardanza del día con novedad queda anulada'
);

select is(
  (select t.vez || ':' || t.accion
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D04' and t.fecha = date '2030-04-03'),
  '1:aviso',
  'El conteo del periodo se recalcula después de la anulación'
);

select ok(
  (select ms.texto = 'Hola DecD04, corregimos el 01/04/2030: Permiso personal. Tardanzas del periodo: 1.'
          and position('{{' in ms.texto) = 0
     from public.sinot_mensajes ms join t_per p on p.id = ms.persona_id
    where p.c = 'D04' and ms.tipo = 'correccion'
      and ms.tardanza_id = (select t.id from public.sinot_tardanzas t
                             join t_per p2 on p2.id = t.persona_id
                            where p2.c = 'D04' and t.fecha = date '2030-04-01')),
  'El mensaje de corrección resuelve nombre, fecha, motivo y conteo, sin marcadores'
);

select is(
  (select ms.estado from public.sinot_mensajes ms join t_per p on p.id = ms.persona_id
    where p.c = 'D04' and ms.tipo = 'correccion'),
  'por_aprobar',
  'Con modo revisión la corrección queda por aprobar'
);

select is(
  (select t.estado from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D01' and t.fecha = date '2030-04-01'),
  'autorizada',
  'La anulación no toca las tardanzas autorizadas'
);

select pg_temp.como('tec-dec@sinot.test');

select throws_ok(
  $$ select public.sinot_novedad_registrar(
       (select id from t_per where c = 'D04'),
       'permiso',
       date '2030-04-02',
       date '2030-04-02',
       null, null,
       'Intento del técnico') $$,
  '42501', null,
  'El técnico no registra novedades'
);

select pg_temp.vuelve_a_postgres();

-- ---------------------------------------------------------
-- Borrar la novedad revive la tardanza
-- ---------------------------------------------------------
select pg_temp.como('coord-dec@sinot.test');

select lives_ok(
  $$ select public.sinot_novedad_borrar(
       (select id from public.asistencia_novedades
         where persona_id = (select id from t_per where c = 'D04')
           and tipo = 'permiso'
           and desde = date '2030-04-01')) $$,
  'Coordinación borra la novedad'
);

select pg_temp.vuelve_a_postgres();

select is(
  (select t.estado || ':' || t.tramo
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D04' and t.fecha = date '2030-04-01'),
  'vigente:leve',
  'Al borrar la novedad la tardanza vuelve a vigente'
);

select is(
  (select t.vez || ':' || t.accion
     from public.sinot_tardanzas t join t_per p on p.id = t.persona_id
    where p.c = 'D04' and t.fecha = date '2030-04-03'),
  '2:advertencia',
  'El conteo vuelve a su valor al borrar la novedad'
);

select * from finish();
rollback;
