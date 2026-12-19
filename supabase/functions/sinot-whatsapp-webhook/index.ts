// ============================================================================
// Edge Function "sinot-whatsapp-webhook" (SINOT-WA-T04)
//
// Recibe verificaciones y notificaciones de estado desde WhatsApp Cloud API:
//   - GET: valida hub.mode=subscribe y SINOT_WHATSAPP_VERIFY_TOKEN -> 200 con
//     hub.challenge (text/plain); si falla -> 403.
//   - POST: lee raw body antes de parsear JSON, valida X-Hub-Signature-256 con
//     HMAC SHA-256 usando SINOT_META_APP_SECRET -> 403 si falla (sin persistir).
//   - Persiste cada evento (incluidos huérfanos que lleguen antes de id_externo)
//     en sinot_whatsapp_webhook_eventos mediante sinot_whatsapp_webhook_registrar,
//     garantizando idempotencia y no retroceso de estados (ej. leido -> entregado).
//   - Responde HTTP 200 únicamente después de persistir correctamente.
//   - Nunca expone secretos, firmas ni teléfonos completos en logs ni BD.
// ============================================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

export type EstadoMeta = "aceptado" | "enviado" | "entregado" | "leido" | "fallido";

export const PRIORIDAD_ESTADO: Record<EstadoMeta, number> = {
  aceptado: 1,
  enviado: 2,
  entregado: 3,
  leido: 4,
  fallido: 0,
};

export interface MetaStatusEvent {
  id?: string;
  status?: string;
  timestamp?: string;
  errors?: Array<{ code?: number; title?: string; message?: string; error_data?: { details?: string } }>;
}

export interface MetaWebhookPayload {
  object?: string;
  entry?: Array<{
    id?: string;
    changes?: Array<{
      field?: string;
      value?: {
        statuses?: MetaStatusEvent[];
      };
    }>;
  }>;
}

export interface EventoWebhookPersistir {
  clave_evento: string;
  id_externo: string;
  estado_meta: EstadoMeta;
  evento_en: string;
  error_meta: string | null;
}

export interface ResultadoRegistroEvento {
  ok: boolean;
  duplicado?: boolean;
  estado_proceso: "pendiente" | "aplicado" | "ignorado" | "duplicado";
  estado_meta?: string | null;
}

export interface DependenciasWebhook {
  getEnv: (name: string) => string | undefined;
  registrarEvento: (ev: EventoWebhookPersistir) => Promise<{ data: ResultadoRegistroEvento | null; error: string | null }>;
}

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });

export function timingSafeEqualStr(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i++) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

export async function calcularFirmaMeta(rawBody: ArrayBuffer, appSecret: string): Promise<string> {
  const keyBytes = new TextEncoder().encode(appSecret);
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    keyBytes,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sigBuf = await crypto.subtle.sign("HMAC", cryptoKey, rawBody);
  const hex = Array.from(new Uint8Array(sigBuf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  return `sha256=${hex}`;
}

export async function verificarFirmaMeta(rawBody: ArrayBuffer, signatureHeader: string, appSecret: string): Promise<boolean> {
  if (!appSecret || !signatureHeader) return false;
  const match = /^sha256=([0-9a-f]{64})$/i.exec(signatureHeader.trim());
  if (!match) return false;
  const esperada = await calcularFirmaMeta(rawBody, appSecret);
  return timingSafeEqualStr(`sha256=${match[1].toLowerCase()}`, esperada);
}

export function mapearEstadoMeta(rawStatus: string | undefined): EstadoMeta | null {
  switch ((rawStatus ?? "").trim().toLowerCase()) {
    case "sent":
      return "enviado";
    case "delivered":
      return "entregado";
    case "read":
      return "leido";
    case "failed":
      return "fallido";
    default:
      return null;
  }
}

export function puedeTransicionarEstadoMeta(actual: string | null, nuevo: EstadoMeta): boolean {
  if (!actual) return true;
  const estadoActual = actual as EstadoMeta;
  if (!(estadoActual in PRIORIDAD_ESTADO)) return true;

  if (nuevo === "fallido") {
    return estadoActual !== "entregado" && estadoActual !== "leido" && estadoActual !== "fallido";
  }
  if (estadoActual === "fallido") {
    return nuevo === "enviado" || nuevo === "entregado" || nuevo === "leido";
  }
  return PRIORIDAD_ESTADO[nuevo] > PRIORIDAD_ESTADO[estadoActual];
}

export function parsearTimestampMeta(rawTs: string | undefined): string {
  const sec = Number(rawTs);
  if (Number.isFinite(sec) && sec > 0) {
    return new Date(sec * 1000).toISOString();
  }
  return new Date().toISOString();
}

export function resumirErrorMeta(errors: MetaStatusEvent["errors"]): string | null {
  if (!Array.isArray(errors) || errors.length === 0) return null;
  const first = errors[0];
  const code = first.code ? `meta_${first.code}` : "meta_error";
  const detalle = (first.title ?? first.message ?? first.error_data?.details ?? "fallo_entrega").slice(0, 240);
  return `${code}: ${detalle}`;
}

export async function calcularClaveEvento(
  idExterno: string,
  estadoMeta: EstadoMeta,
  eventoEn: string,
  errorMeta: string | null,
): Promise<string> {
  const base = `${idExterno}|${estadoMeta}|${eventoEn}|${errorMeta ?? ""}`;
  const bytes = new TextEncoder().encode(base);
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

export function crearManejadorWebhook(deps: DependenciasWebhook): (req: Request) => Promise<Response> {
  return async (req: Request): Promise<Response> => {
    // 1. Verificación inicial del webhook (GET)
    if (req.method === "GET") {
      const url = new URL(req.url);
      const mode = (url.searchParams.get("hub.mode") ?? "").trim();
      const token = (url.searchParams.get("hub.verify_token") ?? "").trim();
      const challenge = url.searchParams.get("hub.challenge") ?? "";
      const expectedToken = (deps.getEnv("SINOT_WHATSAPP_VERIFY_TOKEN") ?? "").trim();

      if (mode === "subscribe" && expectedToken && token && timingSafeEqualStr(token, expectedToken) && challenge) {
        return new Response(challenge, {
          status: 200,
          headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
        });
      }
      return new Response("Forbidden", { status: 403 });
    }

    if (req.method !== "POST") {
      return json({ ok: false, error: "Método no permitido" }, 405);
    }

    // 2. Leer cuerpo original (raw body) ANTES de parsear JSON y validar HMAC SHA-256
    const rawBody = await req.arrayBuffer();
    const signature = req.headers.get("x-hub-signature-256") ?? "";
    const appSecret = (deps.getEnv("SINOT_META_APP_SECRET") ?? "").trim();

    const firmaValida = await verificarFirmaMeta(rawBody, signature, appSecret);
    if (!firmaValida) {
      console.warn(JSON.stringify({ evento: "sinot_wa_webhook_firma_invalida" }));
      return json({ ok: false, error: "Firma inválida" }, 403);
    }

    let payload: MetaWebhookPayload;
    try {
      const texto = new TextDecoder().decode(rawBody);
      payload = texto ? JSON.parse(texto) : {};
    } catch {
      return json({ ok: false, error: "JSON inválido" }, 400);
    }

    const statuses: MetaStatusEvent[] = [];
    for (const entry of payload.entry ?? []) {
      for (const change of entry.changes ?? []) {
        for (const st of change.value?.statuses ?? []) {
          statuses.push(st);
        }
      }
    }

    if (statuses.length === 0) {
      return json({ ok: true, procesados: 0, aplicados: 0, pendientes: 0, duplicados: 0, ignorados: 0 }, 200);
    }

    let aplicados = 0;
    let pendientes = 0;
    let duplicados = 0;
    let ignorados = 0;

    // 3. Persistir todos los eventos (incluyendo huérfanos en sinot_whatsapp_webhook_eventos)
    //    Solo responde 200 después de confirmar persistencia sin errores.
    for (const st of statuses) {
      const wamid = (st.id ?? "").trim();
      const nuevoEstado = mapearEstadoMeta(st.status);
      if (!wamid || !nuevoEstado) {
        ignorados++;
        continue;
      }

      const eventoEn = parsearTimestampMeta(st.timestamp);
      const errorMeta = nuevoEstado === "fallido" ? (resumirErrorMeta(st.errors) ?? "meta_failed") : null;
      const claveEvento = await calcularClaveEvento(wamid, nuevoEstado, eventoEn, errorMeta);

      const { data, error } = await deps.registrarEvento({
        clave_evento: claveEvento,
        id_externo: wamid,
        estado_meta: nuevoEstado,
        evento_en: eventoEn,
        error_meta: errorMeta,
      });

      if (error || !data) {
        console.error(JSON.stringify({
          evento: "sinot_wa_webhook_error_persistencia",
          id_externo: wamid,
          estado_meta: nuevoEstado,
        }));
        return json({ ok: false, error: "Error al persistir evento de webhook" }, 500);
      }

      if (data.duplicado || data.estado_proceso === "duplicado") {
        duplicados++;
      } else if (data.estado_proceso === "aplicado") {
        aplicados++;
      } else if (data.estado_proceso === "pendiente") {
        pendientes++;
      } else {
        ignorados++;
      }
    }

    return json({
      ok: true,
      procesados: statuses.length,
      aplicados,
      pendientes,
      duplicados,
      ignorados,
    }, 200);
  };
}

function crearDependenciasProduccion(): DependenciasWebhook {
  const urlSb = Deno.env.get("SUPABASE_URL") ?? "";
  const servicio = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
  const admin = urlSb && servicio
    ? createClient(urlSb, servicio, { auth: { persistSession: false, autoRefreshToken: false } })
    : null;

  return {
    getEnv: (name: string) => Deno.env.get(name),
    registrarEvento: async (ev: EventoWebhookPersistir) => {
      if (!admin) {
        return { data: null, error: "Faltan variables de Supabase en el webhook" };
      }
      const { data, error } = await admin.rpc("sinot_whatsapp_webhook_registrar", {
        p_clave_evento: ev.clave_evento,
        p_id_externo: ev.id_externo,
        p_estado_meta: ev.estado_meta,
        p_evento_en: ev.evento_en,
        p_error_meta: ev.error_meta,
      });
      if (error) {
        return { data: null, error: error.message ?? "Error RPC" };
      }
      return { data: data as ResultadoRegistroEvento, error: null };
    },
  };
}

if (import.meta.main) {
  const handler = crearManejadorWebhook(crearDependenciasProduccion());
  Deno.serve(handler);
}
