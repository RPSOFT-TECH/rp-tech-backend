# sinot-whatsapp-webhook

Meta Cloud API webhook for SINOT (SINOT-WA-T04).

Configure these function secrets in Supabase:

- `SINOT_META_APP_SECRET`
- `SINOT_WHATSAPP_VERIFY_TOKEN`
- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY` (or `SUPABASE_SECRET_KEY`)

`verify_jwt = false` in `supabase/config.toml`: Meta sends no RP-TECH session. Authentication is the HMAC SHA-256 signature in `X-Hub-Signature-256`, verified against the raw request body.

Point the Meta webhook at:

```text
https://<project-ref>.supabase.co/functions/v1/sinot-whatsapp-webhook
```

No tokens, signatures, secrets, message bodies, or full phone numbers are logged.
