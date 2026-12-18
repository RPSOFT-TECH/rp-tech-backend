begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(11);

create or replace function pg_temp.como_sinot(p_empresa uuid, p_rol text, p_email text)
returns void
language plpgsql
as $$
begin
  perform set_config('role', 'postgres', true);
  perform set_config(
    'request.jwt.claims',
    json_build_object(
      'sub', (select id from auth.users where email = p_email),
      'role', 'authenticated',
      'empresa_id', p_empresa,
      'role_app', p_rol
    )::text,
    true
  );
  perform set_config('request.jwt.claim.empresa_id', p_empresa::text, true);
  perform set_config('request.jwt.claim.role_app', p_rol, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

insert into public.empresas (nombre, ruc)
values ('SINOT WhatsApp auditoria', '20999999998'),
       ('SINOT WhatsApp otra empresa', '20999999997');

create temporary table t_ctx on commit drop as
select
  (select id from public.empresas where nombre = 'SINOT WhatsApp auditoria') as empresa,
  (select id from public.empresas where nombre = 'SINOT WhatsApp otra empresa') as otra;

insert into public.sinot_configuracion (empresa_id, modo_envio, proveedor_whatsapp)
select empresa, 'revision', 'manual' from t_ctx
union all
select otra, 'revision', 'manual' from t_ctx;

insert into public.asistencia_personas
  (empresa_id, nombre_mostrar, nombre_corto, codigo_huellero, estado, aplica_reglamento)
select empresa, 'Persona Cola', 'Persona Cola', 'WHATSAPP-01', 'activa', true
from t_ctx;

create temporary table t_persona on commit drop as
select id from public.asistencia_personas where codigo_huellero = 'WHATSAPP-01';

insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor)
select empresa, (select id from t_persona), 'aviso', 'Mensaje de prueba', '+51900000001', 'por_aprobar', 'manual'
from t_ctx;

insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor)
select empresa, (select id from t_persona), 'correccion', 'Sin teléfono', null, 'por_aprobar', 'manual'
from t_ctx;

insert into public.sinot_mensajes
  (empresa_id, persona_id, tipo, texto, telefono, estado, proveedor)
select empresa, (select id from t_persona), 'advertencia', 'Mensaje para registrar fallo', '+51900000001', 'por_enviar', 'manual'
from t_ctx;

create temporary table t_mensajes on commit drop as
select m.id, m.texto
from public.sinot_mensajes m
join public.asistencia_personas p on p.id = m.persona_id
where p.codigo_huellero = 'WHATSAPP-01';
grant select on t_ctx, t_mensajes to authenticated;

select is(
  (select count(*)::int from public.sinot_eventos e
    where e.tabla = 'sinot_mensajes'
      and e.registro_id = (select id from t_mensajes where texto = 'Mensaje de prueba')
      and e.accion = 'mensaje_creado'),
  1,
  'La inserción de un mensaje deja un evento de auditoría'
);

select pg_temp.como_sinot((select empresa from t_ctx), 'coordinador', 'coordinador@rptech.test');
select is(
  public.sinot_mensaje_accion(
    (select id from t_mensajes where texto = 'Mensaje de prueba'),
    'aprobar'
  ) ->> 'estado',
  'por_enviar',
  'Coordinación aprueba un mensaje pendiente en modo revisión'
);

select is(
  (select e.antes ->> 'estado'
    from public.sinot_eventos e
   where e.tabla = 'sinot_mensajes'
     and e.registro_id = (select id from t_mensajes where texto = 'Mensaje de prueba')
     and e.accion = 'mensaje_estado_actualizado'
   order by e.creado_en desc limit 1),
  'por_aprobar',
  'El historial registra el estado previo a la aprobación'
);

select is(
  (select e.despues ->> 'estado'
    from public.sinot_eventos e
   where e.tabla = 'sinot_mensajes'
     and e.registro_id = (select id from t_mensajes where texto = 'Mensaje de prueba')
     and e.accion = 'mensaje_estado_actualizado'
   order by e.creado_en desc limit 1),
  'por_enviar',
  'El historial registra el estado aprobado'
);

select is(
  public.sinot_mensaje_accion(
    (select id from t_mensajes where texto = 'Mensaje de prueba'),
    'enviado'
  ) ->> 'estado',
  'enviado',
  'Coordinación registra el envío manual'
);

select is(
  (select e.usuario_id
    from public.sinot_eventos e
   where e.tabla = 'sinot_mensajes'
     and e.registro_id = (select id from t_mensajes where texto = 'Mensaje de prueba')
     and e.accion = 'mensaje_estado_actualizado'
   order by e.creado_en desc limit 1),
  (select id from auth.users where email = 'coordinador@rptech.test'),
  'El evento de envío identifica al usuario que lo registró'
);

select throws_ok(
  format(
    $$select public.sinot_mensaje_accion(%L::uuid, 'aprobar')$$,
    (select id from t_mensajes where texto = 'Sin teléfono')
  ),
  '22023',
  null,
  'No se aprueba un mensaje sin teléfono válido'
);

select throws_ok(
  format(
    $$select public.sinot_mensaje_accion(%L::uuid, 'fallido')$$,
    (select id from t_mensajes where texto = 'Mensaje para registrar fallo')
  ),
  '22023',
  null,
  'El fallo requiere una descripción'
);

select pg_temp.como_sinot((select empresa from t_ctx), 'tecnico', 'tecnico1@rptech.test');
select throws_ok(
  format(
    $$select public.sinot_mensaje_accion(%L::uuid, 'aprobar')$$,
    (select id from t_mensajes where texto = 'Mensaje para registrar fallo')
  ),
  '42501',
  null,
  'Un usuario técnico no puede aprobar mensajes'
);

select pg_temp.como_sinot((select otra from t_ctx), 'coordinador', 'coordinador@rptech.test');
select throws_ok(
  format(
    $$select public.sinot_mensaje_accion(%L::uuid, 'aprobar')$$,
    (select id from t_mensajes where texto = 'Mensaje de prueba')
  ),
  'P0002',
  null,
  'Una empresa no puede cambiar mensajes de otra empresa'
);

select pg_temp.como_sinot((select empresa from t_ctx), 'coordinador', 'coordinador@rptech.test');
reset role;
update public.sinot_configuracion
   set modo_envio = 'automatico'
 where empresa_id = (select empresa from t_ctx);
select pg_temp.como_sinot((select empresa from t_ctx), 'coordinador', 'coordinador@rptech.test');
select throws_ok(
  format(
    $$select public.sinot_mensaje_accion(%L::uuid, 'aprobar')$$,
    (select id from t_mensajes where texto = 'Mensaje para registrar fallo')
  ),
  '42501',
  null,
  'El modo automático no admite cambios manuales desde la interfaz'
);

select * from finish();
rollback;
