// =========================================================
// Edge Function "sinot-impresion" (SINOT-S1-T11, contrato 2)
//
// El agente de recepción la llama con su clave propia en la cabecera
// x-sinot-clave (sin usuario de RP-TECH). Solo hace lo que dice el
// contrato:
//   GET  -> documentos en estado Por imprimir, con id, número, nombre
//           de archivo, URL firmada de 10 minutos, SHA-256 y copias.
//   POST -> { id, resultado: "impreso" | "error", detalle }
//           confirma la impresión. Un documento impreso ya no vuelve
//           a la lista; un error queda para el siguiente ciclo.
//
// Variables de la función: SINOT_IMPRESION_CLAVE y
// SINOT_IMPRESION_EMPRESA_ID (nunca en el repositorio).
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

interface Documento {
  id: string;
  numero: string;
  nombre_archivo: string;
  ruta: string;
  sha256: string;
  copias: number;
  persona: string;
  validado_en: string | null;
  intentos: number;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const BUCKET = "sinot-documentos";
const URL_FIRMADA_SEGUNDOS = 10 * 60;

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });

/** Comparación en tiempo constante, como sinot-marcaciones. */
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
const CLAVE = (Deno.env.get("SINOT_IMPRESION_CLAVE") ?? "").trim();
const EMPRESA = (Deno.env.get("SINOT_IMPRESION_EMPRESA_ID") ?? Deno.env.get("SINOT_EMPRESA_ID") ?? "").trim();

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "GET" && req.method !== "POST") {
    return json({ ok: false, error: "metodo_no_permitido" }, 405);
  }

  const clave = (req.headers.get("x-sinot-clave") ?? "").trim();
  if (!clave || !mismaClave(clave, CLAVE)) {
    if (!CLAVE) console.error("sinot-impresion: falta configurar SINOT_IMPRESION_CLAVE");
    return json({ ok: false, error: "no_autorizado" }, 401);
  }

  if (!URL_SB || !SERVICIO || !UUID.test(EMPRESA)) {
    console.error("sinot-impresion: faltan SUPABASE_URL, clave de servicio o SINOT_IMPRESION_EMPRESA_ID");
    return json({ ok: false, error: "error_interno" }, 500);
  }

  const admin = createClient(URL_SB, SERVICIO, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // ---------------- GET: documentos por imprimir ----------------
  if (req.method === "GET") {
    const { data, error } = await admin.rpc("sinot_impresion_listar", {
      p_empresa_id: EMPRESA,
    });
    if (error) {
      return json({ ok: false, error: "error_listado", detalle: error.message }, 500);
    }

    const documentos = await Promise.all(
      ((data ?? []) as Documento[]).map(async (d) => {
        const { data: firmada, error: errorFirma } = await admin.storage
          .from(BUCKET)
          .createSignedUrl(d.ruta, URL_FIRMADA_SEGUNDOS);
        return {
          id: d.id,
          numero: d.numero,
          nombre_archivo: d.nombre_archivo,
          url: firmada?.signedUrl ?? null,
          expira_en: URL_FIRMADA_SEGUNDOS,
          sha256: d.sha256,
          copias: d.copias,
          persona: d.persona,
          intentos: d.intentos,
          ...(errorFirma ? { error: "no_se_pudo_firmar_la_url" } : {}),
        };
      }),
    );

    return json({ ok: true, documentos });
  }

  // ---------------- POST: confirmar resultado ----------------
  const contentType = req.headers.get("Content-Type") ?? "";
  if (!contentType.toLowerCase().includes("application/json")) {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  let cuerpo: { id?: string; resultado?: string; detalle?: string } = {};
  try {
    cuerpo = await req.json();
  } catch {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  const id = (cuerpo.id ?? "").trim();
  const resultado = (cuerpo.resultado ?? "").trim();
  const detalle = typeof cuerpo.detalle === "string" ? cuerpo.detalle.trim() : "";

  if (!UUID.test(id)) return json({ ok: false, error: "id_invalido" }, 400);
  if (resultado !== "impreso" && resultado !== "error") {
    return json({ ok: false, error: "resultado_invalido" }, 400);
  }
  if (resultado === "error" && !detalle) {
    return json({ ok: false, error: "detalle_requerido" }, 400);
  }
  if (detalle.length > 500) {
    return json({ ok: false, error: "detalle_largo" }, 400);
  }

  const { data, error } = await admin.rpc("sinot_impresion_confirmar", {
    p_empresa_id: EMPRESA,
    p_memorandum_id: id,
    p_resultado: resultado,
    p_detalle: detalle || null,
  });
  if (error) {
    return json({ ok: false, error: "error_confirmacion", detalle: error.message }, 500);
  }

  const r = (data ?? {}) as Record<string, unknown>;
  if (r.ok === false) {
    if (r.error === "no_encontrado") return json({ ok: false, error: "no_encontrado" }, 404);
    if (r.error === "estado_invalido" || r.error === "sin_pdf") {
      return json({ ...r, ok: false }, 409);
    }
    return json({ ...r, ok: false }, 400);
  }

  return json({ ok: true, ...r });
});
