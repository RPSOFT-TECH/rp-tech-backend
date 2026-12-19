# sinot-whatsapp-webhook

Webhook de Meta Cloud API para SINOT (SINOT-WA-T04).

## Qué hace

- **GET:** verificación de la suscripción. Responde `hub.challenge` solo si `hub.verify_token` coincide con `SINOT_WHATSAPP_VERIFY_TOKEN`; si no, 403.
- **POST:** valida la firma `X-Hub-Signature-256` (HMAC SHA-256 del body crudo con `SINOT_META_APP_SECRET`). Si falla, responde 403 y no guarda nada.
- **Estados:** traduce los estados de Meta (`sent`, `delivered`, `read`, `failed`) a los de SINOT (`enviado`, `entregado`, `leido`, `fallido`).
- **Guardado:** registra cada evento con la RPC `sinot_whatsapp_webhook_registrar` (migración `20261217100010`).
  - Es idempotente: el mismo evento no se duplica.
  - Un estado nunca retrocede (`leido` no vuelve a `entregado`).
  - Los eventos que llegan antes de que `sinot_mensajes` tenga su `id_externo` quedan `pendiente` y se aplican solos cuando se guarda ese id (trigger de la migración).
  - Cada cambio aplicado queda en `sinot_eventos`.
- **Respuesta:** responde 200 solo después de guardar. Si falla, responde 500 con un error genérico para que Meta reintente.

## Secrets de la función

- `SINOT_META_APP_SECRET`
- `SINOT_WHATSAPP_VERIFY_TOKEN`
- `SUPABASE_URL` y `SUPABASE_SERVICE_ROLE_KEY` (los pone Supabase)

`verify_jwt = false` en `supabase/config.toml`: Meta no tiene sesión de RP-TECH y se autentica con la firma.

URL a registrar en Meta:

```text
https://<project-ref>.supabase.co/functions/v1/sinot-whatsapp-webhook
```

No se registran tokens, firmas, secretos, textos de mensajes ni teléfonos completos.

## Pruebas

```bash
deno test -A supabase/functions/sinot-whatsapp-webhook/index.test.ts
```
