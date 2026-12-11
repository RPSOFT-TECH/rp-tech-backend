// =========================================================
// Edge Function "sinot-marcaciones" (SINOT-S1-T07, contrato 1)
//
// El agente de recepción (BioTime) la llama en cada ciclo con su clave
// propia en la cabecera x-sinot-clave. La empresa queda fijada por el
// secreto SINOT_EMPRESA_ID en el servidor (igual que SIMON y SIREP).
//
//   POST /functions/v1/sinot-marcaciones
//   headers: x-sinot-clave, content-type: application/json
//   body: { "agente": "RECEPCION-01", "enviado_en": "...", "marcaciones": [...] }
//
//   marcaciones[].id_biotime  identificador de BioTime (deduplicación).
//   marcaciones[].codigo      código del huellero.
//   marcaciones[].nombre      nombre registrado en BioTime.
//   marcaciones[].fecha_hora  "YYYY-MM-DD HH:MM:SS" (hora local de Lima).
//   marcaciones[].tipo        valor de punch_state de BioTime, sin interpretar.
//   marcaciones[].terminal    terminal / PC de recepción (p. ej. K14).
//
// Lote: de 1 a 500 marcaciones por envío.
// Respuesta: { recibidas, insertadas, repetidas, personas_nuevas, errores }
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

interface LotePayload {
  agente?: unknown;
  enviado_en?: unknown;
  marcaciones?: unknown;
  procesar_automatico?: unknown;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });

/** Comparación en tiempo constante; exige clave configurada no vacía. */
function mismaClave(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  const max = Math.max(x.length, y.length);
  for (let i = 0; i < max; i++) {
    dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  }
  return dif === 0 && y.length > 0;
}

const URL_SB = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
const CLAVE = (Deno.env.get("SINOT_INGESTA_CLAVE") ?? Deno.env.get("SINOT_INGESTA_TOKEN") ?? "").trim();
const EMPRESA = (Deno.env.get("SINOT_EMPRESA_ID") ?? "").trim();

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") {
    return json({ ok: false, error: "metodo_no_permitido" }, 405);
  }

  // 1. Autenticación por clave propia (x-sinot-clave; Bearer aceptado solo como legado).
  const porCabecera = (req.headers.get("x-sinot-clave") ?? "").trim();
  const authHeader = req.headers.get("Authorization") ?? "";
  const bearerToken = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";

  const autorizado =
    (porCabecera.length > 0 && mismaClave(porCabecera, CLAVE)) ||
    (porCabecera.length === 0 && bearerToken.length > 0 && mismaClave(bearerToken, CLAVE));

  if (!autorizado) {
    if (!CLAVE) console.error("sinot-marcaciones: falta configurar SINOT_INGESTA_CLAVE");
    return json({ ok: false, error: "no_autorizado" }, 401);
  }

  if (!URL_SB || !SERVICIO || !UUID.test(EMPRESA)) {
    console.error("sinot-marcaciones: faltan SUPABASE_URL, clave de servicio o SINOT_EMPRESA_ID");
    return json({ ok: false, error: "error_interno" }, 500);
  }

  // La empresa sale de SINOT_EMPRESA_ID; si se envía x-empresa-id, debe coincidir.
  const empresaCabecera = (req.headers.get("x-empresa-id") ?? "").trim();
  if (
    empresaCabecera.length > 0 &&
    (!UUID.test(empresaCabecera) || empresaCabecera.toLowerCase() !== EMPRESA.toLowerCase())
  ) {
    return json(
      { ok: false, error: "empresa_no_autorizada", mensaje: "x-empresa-id no coincide con la empresa del agente" },
      403,
    );
  }

  const contentType = req.headers.get("Content-Type") ?? "";
  if (!contentType.toLowerCase().includes("application/json")) {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  let payload: LotePayload;
  try {
    const raw = await req.json();
    if (!raw || typeof raw !== "object" || Array.isArray(raw)) throw new Error();
    payload = raw as LotePayload;
  } catch {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  const agente = typeof payload.agente === "string" ? payload.agente.trim() : "";
  const enviadoEn = typeof payload.enviado_en === "string" ? payload.enviado_en.trim() : null;
  const marcaciones = Array.isArray(payload.marcaciones) ? payload.marcaciones : null;

  if (!agente) {
    return json({ ok: false, error: "payload_invalido", mensaje: "agente es obligatorio" }, 422);
  }

  if (!marcaciones || marcaciones.length === 0 || marcaciones.length > 500) {
    return json(
      { ok: false, error: "payload_invalido", mensaje: "marcaciones debe contener entre 1 y 500 registros" },
      422,
    );
  }

  const supabase = createClient(URL_SB, SERVICIO, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data, error: rpcErr } = await supabase.rpc("sinot_ingestar_marcaciones", {
    p_empresa_id: EMPRESA,
    p_lote_id: crypto.randomUUID(),
    p_marcaciones: marcaciones,
    p_procesar_automatico: payload.procesar_automatico !== false,
    p_agente: agente,
  });

  if (rpcErr) {
    console.error("sinot-marcaciones:", rpcErr.message);
    return json({ ok: false, error: "error_procesamiento", detalle: rpcErr.message }, 500);
  }

  const res = (data ?? {}) as Record<string, unknown>;

  return json({
    ok: true,
    lote_id: (res.lote_id as string) ?? null,
    agente,
    enviado_en: enviadoEn,
    recibidas: Number(res.recibidas ?? marcaciones.length),
    insertadas: Number(res.insertadas ?? 0),
    repetidas: Number(res.repetidas ?? 0),
    personas_nuevas: Number(res.personas_nuevas ?? 0),
    errores: Array.isArray(res.errores) ? res.errores : [],
  });
});
