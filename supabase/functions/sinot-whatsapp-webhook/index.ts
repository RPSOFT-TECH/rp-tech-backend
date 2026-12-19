// =========================================================
// Edge Function "sinot-whatsapp-webhook" (SINOT-WA-T04)
//
// Webhook de Meta Cloud API para SINOT. verify_jwt = false:
// Meta no tiene sesión de RP-TECH; la petición se autentica
// con la firma HMAC SHA-256 de X-Hub-Signature-256 sobre el
// body crudo, usando SINOT_META_APP_SECRET.
//
// GET  -> verificación de suscripción (hub.challenge).
// POST -> actualiza el estado de sinot_mensajes por id_externo.
//
// Nunca se registran tokens, firmas, secretos ni teléfonos completos.
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "x-hub-signature-256, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: {
      ...CORS,
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });

const URL_SB = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICIO =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
const APP_SECRET = (Deno.env.get("SINOT_META_APP_SECRET") ?? "").trim();
const VERIFY_TOKEN = (Deno.env.get("SINOT_WHATSAPP_VERIFY_TOKEN") ?? "").trim();

/** Orden de avance permitido: un estado posterior nunca retrocede. */
const RANGO_ESTADO_META: Record<string, number> = {
  aceptado: 1,
  enviado: 2,
  entregado: 3,
  leido: 4,
  fallido: 0,
};

/** Comparación en tiempo constante, como en sinot-impresion. */
function mismaFirma(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  const max = Math.max(x.length, y.length);
  for (let i = 0; i < max; i++) {
    dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  }
  return dif === 0 && y.length > 0 && x.length > 0;
}

async function firmaValida(cuerpoCrudo: Uint8Array, cabecera: string): Promise<boolean> {
  if (!APP_SECRET) return false;
  const esperada = `sha256=${await hmacSha256Hex(APP_SECRET, cuerpoCrudo)}`;
  // La cabecera puede traer varias firmas separadas por coma.
  return cabecera
    .split(",")
    .map((parte) => parte.trim())
    .filter(Boolean)
    .some((parte) => mismaFirma(parte, esperada));
}

async function hmacSha256Hex(clave: string, datos: Uint8Array): Promise<string> {
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(clave),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const firma = await crypto.subtle.sign("HMAC", cryptoKey, datos);
  return Array.from(new Uint8Array(firma))
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

interface EventoEstado {
  id?: string;
  status?: string;
  timestamp?: string;
  errors?: Array<{ code?: number | string; title?: string }>;
}

interface MensajeEntrada {
  id?: string;
  status?: string;
  timestamp?: string;
  errors?: Array<{ code?: number | string; title?: string }>;
}

interface Cambio {
  idExterno: string;
  estadoMeta: string;
  hubTimestamp: string | null;
  errorMeta: string | null;
}

/** Extracts statuses from top-level and message-change events. */
function extraerEventos(valor: unknown): EventoEstado[] {
  const eventos: EventoEstado[] = [];
  if (Array.isArray(valor)) {
    for (const item of valor) {
      if (!item || typeof item !== "object") continue;
      const ev = item as EventoEstado;
      if (typeof ev.id === "string" && typeof ev.status === "string") eventos.push(ev);
    }
  }
  return eventos;
}

function eventosDelCuerpo(cuerpo: unknown): EventoEstado[] {
  const raiz = (cuerpo ?? {}) as Record<string, unknown>;
  const eventos = extraerEventos(raiz.statuses ?? raiz.status);
  for (const entrada of Array.isArray(raiz.entry) ? raiz.entry : []) {
    if (!entrada || typeof entrada !== "object") continue;
    const entry = entrada as Record<string, unknown>;
    for (const cambio of Array.isArray(entry.changes) ? entry.changes : []) {
      if (!cambio || typeof cambio !== "object") continue;
      const ch = cambio as Record<string, unknown>;
      if (ch.field !== "messages") continue;
      const value = (ch.value ?? {}) as Record<string, unknown>;
      eventos.push(...extraerEventos(value.statuses ?? value.status));
      const mensajes = Array.isArray(value.messages) ? value.messages : [];
      for (const mensaje of mensajes as MensajeEntrada[]) {
        if (mensaje && typeof mensaje.id === "string" && typeof mensaje.status === "string") {
          eventos.push(mensaje);
        }
      }
    }
  }
  return eventos;
}

function fechaDe(timestamp: string | undefined): string | null {
  if (!timestamp || !/^\d+$/.test(timestamp)) return null;
  const milisegundos = Number(timestamp) * 1000;
  if (!Number.isFinite(milisegundos)) return null;
  return new Date(milisegundos).toISOString();
}

function textoError(errors: EventoEstado["errors"]): string | null {
  if (!Array.isArray(errors) || errors.length === 0) return null;
  const primero = errors[0] ?? {};
  const codigo = primero.code != null ? String(primero.code) : "";
  const titulo = typeof primero.title === "string" ? primero.title.trim() : "";
  const detalle = [codigo, titulo].filter(Boolean).join(": ");
  return (detalle || "error_meta").slice(0, 400);
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });

  if (req.method === "GET") {
    const url = new URL(req.url);
    const modo = url.searchParams.get("hub.mode") ?? "";
    const token = url.searchParams.get("hub.verify_token") ?? "";
    const challenge = url.searchParams.get("hub.challenge");
    if (modo !== "subscribe" || !VERIFY_TOKEN || !mismaFirma(token, VERIFY_TOKEN)) {
      return new Response("Forbidden", { status: 403, headers: CORS });
    }
    // challenge puede ser numérico; Meta espera el mismo valor, sin JSON.
    return new Response(challenge ?? "", {
      status: 200,
      headers: { ...CORS, "Content-Type": "text/plain; charset=utf-8" },
    });
  }

  if (req.method !== "POST") return json({ ok: false, error: "metodo_no_permitido" }, 405);

  // El body se lee UNA sola vez y en crudo: la firma se calcula sobre estos
  // bytes exactos, antes de cualquier JSON.parse.
  let cuerpoCrudo: Uint8Array;
  try {
    cuerpoCrudo = new Uint8Array(await req.arrayBuffer());
  } catch {
    return json({ ok: false, error: "body_invalido" }, 400);
  }
  if (cuerpoCrudo.length === 0) return json({ ok: false, error: "body_vacio" }, 400);

  if (!(await firmaValida(cuerpoCrudo, req.headers.get("X-Hub-Signature-256") ?? ""))) {
    return json({ ok: false, error: "firma_invalida" }, 403);
  }

  if (!URL_SB || !SERVICIO) {
    console.error("sinot-whatsapp-webhook: faltan SUPABASE_URL o clave de servicio");
    return json({ ok: false, error: "error_interno", detalle: "configuracion_servidor_incompleta" }, 500);
  }

  let cuerpo: unknown;
  try {
    cuerpo = JSON.parse(new TextDecoder().decode(cuerpoCrudo));
  } catch {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  const cambios = new Map<string, Cambio>();
  for (const evento of eventosDelCuerpo(cuerpo)) {
    const idExterno = evento.id?.trim();
    const estadoMeta = evento.status?.trim();
    if (!idExterno || !estadoMeta || !(estadoMeta in RANGO_ESTADO_META)) continue;
    const errorMeta = textoError(evento.errors);
    const anterior = cambios.get(idExterno);
    if (anterior && RANGO_ESTADO_META[anterior.estadoMeta] > RANGO_ESTADO_META[estadoMeta]) {
      // Un "leido" posterior no debe ser sobrescrito por un "entregado" tardío.
      continue;
    }
    cambios.set(idExterno, {
      idExterno,
      estadoMeta,
      hubTimestamp: fechaDe(evento.timestamp),
      errorMeta,
    });
  }

  if (cambios.size === 0) {
    // Meta reenvía confirmaciones de suscripción u otros eventos sin statuses.
    return json({ ok: true, actualizados: 0 });
  }

  const admin = createClient(URL_SB, SERVICIO, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let actualizados = 0;
  let sinCoincidencia = 0;
  for (const cambio of cambios.values()) {
    const { data: fila, error: errorLectura } = await admin
      .from("sinot_mensajes")
      .select("id, estado_meta")
      .eq("id_externo", cambio.idExterno)
      .maybeSingle();
    if (errorLectura) {
      return json({ ok: false, error: "error_consulta", detalle: errorLectura.message }, 500);
    }
    if (!fila) {
      sinCoincidencia++;
      continue;
    }

    const estadoActual = typeof fila.estado_meta === "string" ? fila.estado_meta : null;
    const rangoActual = estadoActual && estadoActual in RANGO_ESTADO_META
      ? RANGO_ESTADO_META[estadoActual]
      : 0;
    const rangoNuevo = RANGO_ESTADO_META[cambio.estadoMeta];
    if (rangoNuevo <= rangoActual) {
      // Repeated or backwards state: do not write.
      continue;
    }

    const cambiosFila: Record<string, unknown> = {
      estado_meta: cambio.estadoMeta,
      error_meta: cambio.errorMeta,
    };
    if (cambio.estadoMeta === "entregado") {
      cambiosFila.entregado_en = cambio.hubTimestamp ?? new Date().toISOString();
    }
    if (cambio.estadoMeta === "leido") {
      cambiosFila.leido_en = cambio.hubTimestamp ?? new Date().toISOString();
    }

    let consulta = admin
      .from("sinot_mensajes")
      .update(cambiosFila)
      .eq("id", fila.id as string)
      .eq("id_externo", cambio.idExterno);
    if (estadoActual) {
      // Doble barrera: aunque llegue una actualización concurrente, el UPDATE
      // solo aplica si el estado sigue siendo estrictamente anterior.
      const estadosPermitidos = Object.entries(RANGO_ESTADO_META)
        .filter(([estado, rango]) => rango < rangoNuevo && estado !== "fallido")
        .map(([estado]) => estado);
      consulta = consulta.in("estado_meta", estadosPermitidos);
    } else {
      consulta = consulta.is("estado_meta", null);
    }
    const { data: actualizado, error: errorEscritura } = await consulta.select("id").maybeSingle();
    if (errorEscritura) {
      return json({ ok: false, error: "error_actualizacion", detalle: errorEscritura.message }, 500);
    }
    if (actualizado) actualizados++;
  }

  return json({ ok: true, actualizados, sin_coincidencia: sinCoincidencia });
});
