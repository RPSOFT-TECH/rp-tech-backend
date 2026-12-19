-- ============================================================================
-- Reversion de 20261217100009_sinot_whatsapp_modelo_y_rpcs.sql
-- Referencia del estado anterior: 20261217100000_sinot_modelo_datos.sql + 20261217100001/03.
-- NO elimina tablas, filas, mensajes, memorandums ni columnas preexistentes.
-- Las columnas agregadas por 0009 se conservan (no destructivo); si se requiere
-- eliminarlas, hacerlo en una ventana controlada tras respaldar datos.
--
-- ADVERTENCIA: antes de revertir, asegurar que no existan mensajes en estados
-- nuevos ('enviando','incierto') ni dependencias externas activas.
-- ============================================================================

begin;

-- 1. Quitar funciones RPC nuevas (0009)
drop function if exists public.sinot_mensaje_finalizar_envio(uuid, uuid, text, text, text, text);
drop function if exists public.sinot_mensaje_reclamar_envio(uuid, uuid, uuid, text);
drop function if exists public.sinot_mensaje_anular(uuid, text);
drop function if exists public.sinot_mensaje_resolver_incierto(uuid, text, text, text);
drop function if exists public.sinot_mensaje_reintentar(uuid);
drop function if exists public.sinot_mensaje_confirmar_manual(uuid, text);
drop function if exists public.sinot_mensaje_preparar_manual(uuid);
drop function if exists public.sinot_mensaje_aprobar(uuid);
drop function if exists public.sinot_enmascarar_telefono(text);
drop function if exists public.sinot_normalizar_telefono(text);

-- 2. Quitar indices nuevos (0009)
drop index if exists public.sinot_mensajes_enviando_idx;
drop index if exists public.sinot_mensajes_id_externo_idx;
drop index if exists public.sinot_mensajes_pendientes_idx;
drop index if exists public.uq_sinot_mensajes_idempotencia;

-- 3. Restaurar constraint de estados al conjunto original (0000)
--    NOTA: fallara si existen filas con estado enviando/incierto. Resolver antes.
alter table public.sinot_mensajes
  drop constraint if exists sinot_mensajes_estado_check;
alter table public.sinot_mensajes
  add constraint sinot_mensajes_estado_check
  check (estado in ('por_aprobar', 'por_enviar', 'enviado', 'fallido', 'anulado'));

-- 4. Restaurar constraint de proveedor (sin 'api_meta' ya estaba en 0000; 0009 no lo cambio,
--    pero se reafirma por seguridad)
alter table public.sinot_mensajes
  drop constraint if exists sinot_mensajes_proveedor_check;
alter table public.sinot_mensajes
  add constraint sinot_mensajes_proveedor_check
  check (proveedor in ('manual', 'api_meta'));

-- 5. Quitar constraint de destinos de prueba (0009). Columna se conserva.
alter table public.sinot_configuracion
  drop constraint if exists chk_sinot_configuracion_destinos_prueba;

-- 6. Restaurar politica de escritura de sinot_mensajes al modelo 0000
--    (0009 la elimino para forzar uso de RPCs)
drop policy if exists "sinot_mensajes_write" on public.sinot_mensajes;
create policy "sinot_mensajes_write"
  on public.sinot_mensajes
  for all
  to authenticated
  using (public.sinot_tiene_acceso_lectura() and empresa_id = public.mi_empresa())
  with check (public.sinot_tiene_acceso_lectura() and empresa_id = public.mi_empresa());

-- 7. (Opcional, NO ejecutado por defecto) columnas agregadas por 0009.
--    Se conservan para no perder datos. Si se requiere limpieza total:
-- alter table public.sinot_configuracion
--   drop column if exists whatsapp_modo_prueba,
--   drop column if exists whatsapp_destinos_prueba;
-- alter table public.sinot_plantillas
--   drop column if exists plantilla_meta_idioma,
--   drop column if exists plantilla_meta_variables;
-- alter table public.sinot_mensajes
--   drop column if exists aprobado_por,
--   drop column if exists aprobado_en,
--   drop column if exists intentos,
--   drop column if exists reclamado_en,
--   drop column if exists clave_idempotencia,
--   drop column if exists parametros_meta,
--   drop column if exists estado_meta,
--   drop column if exists entregado_en,
--   drop column if exists leido_en,
--   drop column if exists error_meta;

commit;
