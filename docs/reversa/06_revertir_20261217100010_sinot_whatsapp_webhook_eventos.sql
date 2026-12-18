-- ============================================================================
-- Reversion de 20261217100010_sinot_whatsapp_webhook_eventos.sql
-- Referencia del estado anterior: 20261217100009_sinot_whatsapp_modelo_y_rpcs.sql.
-- Retira exclusivamente los objetos creados por la migracion 0010:
--   - Trigger trg_sinot_mensajes_reconciliar_webhook sobre sinot_mensajes.
--   - Funciones de registro, reconciliacion y orden de estados del webhook.
--   - Indices y tabla sinot_whatsapp_webhook_eventos (opcionalmente comentada
--     si se requiere preservar historico; descomentar para limpieza completa).
-- NO toca migraciones 0000..0009 ni columnas de sinot_mensajes.
-- ============================================================================

begin;

-- 1. Quitar trigger de reconciliacion automatica en sinot_mensajes (0010)
drop trigger if exists trg_sinot_mensajes_reconciliar_webhook on public.sinot_mensajes;

-- 2. Quitar funciones nuevas (0010)
drop function if exists public.sinot_mensajes_reconciliar_webhook_tg();
drop function if exists public.sinot_whatsapp_reconciliar_pendientes(text);
drop function if exists public.sinot_whatsapp_webhook_registrar(text, text, text, timestamptz, text);
drop function if exists public.sinot_whatsapp_puede_transicionar_estado_meta(text, text);

-- 3. Quitar indices nuevos (0010)
drop index if exists public.idx_sinot_wa_webhook_eventos_id_externo;
drop index if exists public.idx_sinot_wa_webhook_eventos_pendientes;
drop index if exists public.uq_sinot_wa_webhook_eventos_clave;

-- 4. Quitar tabla nueva creada exclusivamente por 0010 (respaldar antes si
--    existen eventos pendientes de reconciliacion).
drop table if exists public.sinot_whatsapp_webhook_eventos;

commit;
