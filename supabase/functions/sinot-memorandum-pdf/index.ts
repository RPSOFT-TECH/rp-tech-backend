// =========================================================
// Edge Function "sinot-memorandum-pdf" (SINOT-S1-T10)
//
// El Gerente Técnico valida un memorándum por tardanzas:
//   1. Comprueba su sesión y su rol (la base también lo comprueba).
//   2. Arma el PDF con la plantilla A4 (pdf-lib), con los datos que
//      devuelve sinot_memorandum_datos.
//   3. Lo guarda en el bucket privado sinot-documentos con su SHA-256.
//   4. Llama a sinot_memorandum_por_imprimir, que deja el memorándum
//      en Por imprimir y prepara el mensaje de WhatsApp.
//
// Llamada desde la app (con la sesión del Gerente):
//   supabase.functions.invoke('sinot-memorandum-pdf', { body: { memorandum_id } })
// Respuesta: { ok, id, numero, estado, pdf_ruta, pdf_sha256, url }
//
// Mismo método que reporte-pdf. Ningún memorándum se imprime sin este
// paso (artículo 29.6 del Reglamento).
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";
import { generarPdf, type MemorandumDatos } from "./pdf.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: { ...CORS, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });

const URL_SB = Deno.env.get("SUPABASE_URL") ?? "";
const ANON = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
const BUCKET = "sinot-documentos";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

async function sha256(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const hash = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(hash))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/** El número configurable no debe poder cambiar carpetas del bucket. */
function nombreArchivo(numero: string): string {
  return `${numero.replace(/[^A-Za-z0-9._-]/g, "-")}.pdf`;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Usa POST" }, 405);

  if (!URL_SB || !ANON || !SERVICIO) {
    return json({ error: "Faltan las variables de Supabase en la función" }, 500);
  }

  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Inicia sesión" }, 401);

  let cuerpo: { memorandum_id?: string } = {};
  try {
    cuerpo = await req.json();
  } catch {
    return json({ error: "El cuerpo debe ser JSON" }, 400);
  }
  const memorandumId = (cuerpo.memorandum_id ?? "").trim();
  if (!UUID.test(memorandumId)) return json({ error: "Falta memorandum_id válido" }, 400);

  // 1. Sesión del Gerente. La función de base vuelve a comprobar el rol.
  const usuario = createClient(URL_SB, ANON, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: sesion, error: errorSesion } = await usuario.auth.getUser(
    authorization.replace(/^Bearer /i, ""),
  );
  if (errorSesion || !sesion.user) return json({ error: "Inicia sesión" }, 401);

  // Solo gerencia valida. Coordinación puede leer el memorándum, pero no
  // generar el PDF (se comprueba antes de subir nada a Storage).
  const { data: esGerencia, error: errorRol } = await usuario.rpc("sinot_es_gerencia");
  if (errorRol) return json({ error: "No se pudo comprobar tu rol" }, 500);
  if (esGerencia !== true) return json({ error: "Solo el Gerente Técnico valida el memorándum" }, 403);

  // 2. Datos de la plantilla (RLS y rol se comprueban en la base).
  const { data: datos, error: errorDatos } = await usuario.rpc("sinot_memorandum_datos", {
    p_memorandum_id: memorandumId,
  });
  if (errorDatos) {
    const noAutorizado = /42501/.test(errorDatos.code ?? "") ||
      /Solo el Gerente/i.test(errorDatos.message ?? "");
    return json({ error: errorDatos.message ?? "No se pudo leer el memorándum" }, noAutorizado ? 403 : 400);
  }
  if (!datos) return json({ error: "Memorándum no encontrado" }, 404);

  const d = datos as MemorandumDatos & { empresa: { id: string } };
  if (d.estado !== "por_validar") {
    return json(
      { error: `El memorándum ya no está por validar (estado: ${d.estado})`, estado: d.estado },
      409,
    );
  }

  // La validación ocurre ahora: la plantilla imprime la fecha del día.
  d.validado_en = d.validado_en ?? new Date().toISOString();

  // 3. PDF y SHA-256.
  let bytes: Uint8Array<ArrayBuffer> | null = null;
  try {
    bytes = (await generarPdf(d)) as Uint8Array<ArrayBuffer>;
  } catch (e) {
    return json({ error: "No se pudo generar el PDF: " + (e as Error).message }, 500);
  }
  const sha = await sha256(bytes);

  const ruta = `${d.empresa.id}/${nombreArchivo(d.numero)}`;
  const admin = createClient(URL_SB, SERVICIO, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const subida = await admin.storage.from(BUCKET).upload(
    ruta,
    new Blob([bytes], { type: "application/pdf" }),
    { contentType: "application/pdf", upsert: true },
  );
  if (subida.error) {
    return json({ error: "No se pudo guardar el PDF: " + subida.error.message }, 500);
  }

  // 4. Estado Por imprimir + mensaje preparado (con la sesión del Gerente).
  const { data: guardado, error: errorGuardado } = await usuario.rpc("sinot_memorandum_por_imprimir", {
    p_memorandum_id: memorandumId,
    p_pdf_ruta: ruta,
    p_pdf_sha256: sha,
  });
  if (errorGuardado) {
    return json({ error: errorGuardado.message ?? "No se pudo registrar la validación" }, 409);
  }

  const { data: firmada } = await admin.storage.from(BUCKET).createSignedUrl(ruta, 60 * 10);

  return json({
    ok: true,
    ...(guardado as Record<string, unknown>),
    url: firmada?.signedUrl ?? null,
  });
});
