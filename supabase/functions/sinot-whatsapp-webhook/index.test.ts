// ============================================================================
// Pruebas unitarias de sinot-whatsapp-webhook (SINOT-WA-T04)
// Ejecutar con: deno test supabase/functions/sinot-whatsapp-webhook/index.test.ts
// ============================================================================
import {
  calcularFirmaMeta,
  crearManejadorWebhook,
  puedeTransicionarEstadoMeta,
  type EventoWebhookPersistir,
  type ResultadoRegistroEvento,
} from "./index.ts";

function assertEquals<T>(actual: T, expected: T, msg?: string): void {
  if (actual !== expected) {
    throw new Error(`${msg ?? "Assertion failed"}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}

const TEST_APP_SECRET = "test-app-secret-ficticio-sinot";
const TEST_VERIFY_TOKEN = "test-verify-token-ficticio-sinot";

function construirPayloadStatus(id: string, status: string, timestamp = "1766070000"): string {
  return JSON.stringify({
    object: "whatsapp_business_account",
    entry: [
      {
        id: "WABA_TEST_001",
        changes: [
          {
            field: "messages",
            value: {
              statuses: [{ id, status, timestamp }],
            },
          },
        ],
      },
    ],
  });
}

function crearStoreEnMemoria(mensajesIniciales: Record<string, string | null>) {
  const mensajes = new Map<string, string | null>(Object.entries(mensajesIniciales));
  const eventos = new Map<string, EventoWebhookPersistir & { estado_proceso: string }>();
  let llamadas = 0;

  const registrarEvento = async (
    ev: EventoWebhookPersistir,
  ): Promise<{ data: ResultadoRegistroEvento | null; error: string | null }> => {
    llamadas++;
    if (eventos.has(ev.clave_evento)) {
      return { data: { ok: true, duplicado: true, estado_proceso: "duplicado" }, error: null };
    }

    if (!mensajes.has(ev.id_externo)) {
      eventos.set(ev.clave_evento, { ...ev, estado_proceso: "pendiente" });
      return { data: { ok: true, duplicado: false, estado_proceso: "pendiente" }, error: null };
    }

    const actual = mensajes.get(ev.id_externo) ?? null;
    if (!puedeTransicionarEstadoMeta(actual, ev.estado_meta)) {
      eventos.set(ev.clave_evento, { ...ev, estado_proceso: "ignorado" });
      return { data: { ok: true, duplicado: false, estado_proceso: "ignorado", estado_meta: actual }, error: null };
    }

    mensajes.set(ev.id_externo, ev.estado_meta);
    eventos.set(ev.clave_evento, { ...ev, estado_proceso: "aplicado" });
    return { data: { ok: true, duplicado: false, estado_proceso: "aplicado", estado_meta: ev.estado_meta }, error: null };
  };

  return {
    mensajes,
    eventos,
    get llamadas() {
      return llamadas;
    },
    registrarEvento,
  };
}

function crearEnvFake() {
  const vars: Record<string, string> = {
    SINOT_META_APP_SECRET: TEST_APP_SECRET,
    SINOT_WHATSAPP_VERIFY_TOKEN: TEST_VERIFY_TOKEN,
  };
  return (name: string) => vars[name];
}

Deno.test("GET verificacion: token valido devuelve 200 con hub.challenge y token invalido devuelve 403", async () => {
  const store = crearStoreEnMemoria({});
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const okResp = await handler(
    new Request(`https://local.test/webhook?hub.mode=subscribe&hub.verify_token=${TEST_VERIFY_TOKEN}&hub.challenge=CHALLENGE_123`, {
      method: "GET",
    }),
  );
  assertEquals(okResp.status, 200);
  assertEquals(await okResp.text(), "CHALLENGE_123");

  const badResp = await handler(
    new Request("https://local.test/webhook?hub.mode=subscribe&hub.verify_token=incorrecto&hub.challenge=CHALLENGE_123", {
      method: "GET",
    }),
  );
  assertEquals(badResp.status, 403);
});

Deno.test("POST con firma X-Hub-Signature-256 invalida devuelve 403 y no persiste nada", async () => {
  const store = crearStoreEnMemoria({ "wamid.test.sig": "aceptado" });
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const body = construirPayloadStatus("wamid.test.sig", "delivered");
  const resp = await handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Hub-Signature-256": "sha256=" + "0".repeat(64),
      },
      body,
    }),
  );

  assertEquals(resp.status, 403, "Firma inválida debe devolver 403");
  assertEquals(store.llamadas, 0, "No debe invocar persistencia si falla HMAC");
  assertEquals(store.eventos.size, 0, "No debe insertar eventos en sinot_whatsapp_webhook_eventos");
  assertEquals(store.mensajes.get("wamid.test.sig"), "aceptado", "No debe alterar sinot_mensajes");
});

Deno.test("POST con evento repetido es idempotente: no duplica ni altera estado", async () => {
  const store = crearStoreEnMemoria({ "wamid.test.dup": "aceptado" });
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const body = construirPayloadStatus("wamid.test.dup", "delivered", "1766070100");
  const firma = await calcularFirmaMeta(new TextEncoder().encode(body).buffer, TEST_APP_SECRET);

  const r1 = await handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Hub-Signature-256": firma },
      body,
    }),
  );
  assertEquals(r1.status, 200);
  const j1 = await r1.json();
  assertEquals(j1.aplicados, 1);
  assertEquals(j1.duplicados, 0);

  // Reenviar exactamente el mismo payload
  const r2 = await handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Hub-Signature-256": firma },
      body,
    }),
  );
  assertEquals(r2.status, 200);
  const j2 = await r2.json();
  assertEquals(j2.aplicados, 0);
  assertEquals(j2.duplicados, 1);
  assertEquals(store.eventos.size, 1, "No debe duplicar registros en eventos");
  assertEquals(store.mensajes.get("wamid.test.dup"), "entregado");
});

Deno.test("POST fuera de orden (leido -> entregado) mantiene leido sin retroceder", async () => {
  const store = crearStoreEnMemoria({ "wamid.test.orden": "leido" });
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const body = construirPayloadStatus("wamid.test.orden", "delivered", "1766070200");
  const firma = await calcularFirmaMeta(new TextEncoder().encode(body).buffer, TEST_APP_SECRET);

  const resp = await handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Hub-Signature-256": firma },
      body,
    }),
  );
  assertEquals(resp.status, 200);
  const data = await resp.json();
  assertEquals(data.aplicados, 0);
  assertEquals(data.ignorados, 1);
  assertEquals(store.mensajes.get("wamid.test.orden"), "leido", "Un entregado atrasado nunca debe sobrescribir leido");
});

Deno.test("POST con evento huerfano (antes de id_externo) persiste en cola como pendiente", async () => {
  const store = crearStoreEnMemoria({});
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const body = construirPayloadStatus("wamid.test.huerfano", "delivered", "1766070300");
  const firma = await calcularFirmaMeta(new TextEncoder().encode(body).buffer, TEST_APP_SECRET);

  const resp = await handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Hub-Signature-256": firma },
      body,
    }),
  );
  assertEquals(resp.status, 200);
  const data = await resp.json();
  assertEquals(data.pendientes, 1);
  assertEquals(store.eventos.size, 1, "Evento huérfano debe persistirse en sinot_whatsapp_webhook_eventos");
});

Deno.test("POST devuelve 500 si falla la persistencia (nunca 200 sin guardar)", async () => {
  const handler = crearManejadorWebhook({
    getEnv: crearEnvFake(),
    registrarEvento: async () => ({ data: null, error: "db_unavailable" }),
  });

  const body = construirPayloadStatus("wamid.test.err", "sent", "1766070400");
  const firma = await calcularFirmaMeta(new TextEncoder().encode(body).buffer, TEST_APP_SECRET);

  const resp = await handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Hub-Signature-256": firma },
      body,
    }),
  );
  assertEquals(resp.status, 500, "No debe confirmar 200 si falló la persistencia");
});

async function enviarFirmado(
  handler: (req: Request) => Promise<Response>,
  body: string,
): Promise<Response> {
  const firma = await calcularFirmaMeta(new TextEncoder().encode(body).buffer, TEST_APP_SECRET);
  return handler(
    new Request("https://local.test/webhook", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Hub-Signature-256": firma },
      body,
    }),
  );
}

Deno.test("POST con status 'failed' de Meta se guarda como fallido con su error", async () => {
  const store = crearStoreEnMemoria({ "wamid.test.fail": "enviado" });
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const body = JSON.stringify({
    object: "whatsapp_business_account",
    entry: [{
      id: "WABA_TEST_001",
      changes: [{
        field: "messages",
        value: {
          statuses: [{
            id: "wamid.test.fail",
            status: "failed",
            timestamp: "1766070300",
            errors: [{ code: 131026, title: "Message undeliverable" }],
          }],
        },
      }],
    }],
  });
  const resp = await enviarFirmado(handler, body);

  assertEquals(resp.status, 200);
  assertEquals((await resp.json()).aplicados, 1);
  assertEquals(store.mensajes.get("wamid.test.fail"), "fallido", "Un failed de Meta debe quedar como fallido");
  const evento = [...store.eventos.values()][0];
  assertEquals(evento.error_meta, "meta_131026: Message undeliverable");
});

Deno.test("POST traduce los estados de Meta en inglés (sent, delivered, read)", async () => {
  const store = crearStoreEnMemoria({ "wamid.test.en": null });
  const handler = crearManejadorWebhook({ getEnv: crearEnvFake(), registrarEvento: store.registrarEvento });

  const esperados: Array<[string, string, string]> = [
    ["sent", "enviado", "1766070400"],
    ["delivered", "entregado", "1766070401"],
    ["read", "leido", "1766070402"],
  ];
  for (const [statusMeta, estadoSinot, ts] of esperados) {
    const resp = await enviarFirmado(handler, construirPayloadStatus("wamid.test.en", statusMeta, ts));
    assertEquals(resp.status, 200);
    assertEquals(store.mensajes.get("wamid.test.en"), estadoSinot, `${statusMeta} debe quedar como ${estadoSinot}`);
  }

  const desconocido = await enviarFirmado(handler, construirPayloadStatus("wamid.test.en", "entregado", "1766070403"));
  assertEquals((await desconocido.json()).ignorados, 1, "Un estado que Meta no envía se ignora");
});
