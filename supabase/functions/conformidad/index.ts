// =========================================================
// Edge Function "conformidad" (RPT-S4-T11)
// Conformidad a distancia para servicios remotos.
//
// Es pública (verify_jwt = false): el cliente la usa sin cuenta desde
// la página /conformidad/<token> del frontend. Todo lo que hace sin
// sesión exige un token vigente (48 h, de un solo uso), que la base
// guarda solo como huella SHA-256.
//
// POST { accion: "ver", token }
//   -> resumen del reporte para que el cliente lo lea, o 404.
// POST { accion: "firmar", token, nombre, firma }   (firma: data URL PNG)
//   -> sube la firma a Storage, cierra el reporte (firmar_conformidad_remota)
//      y genera y envía el PDF al cliente (reporte-pdf).
// POST { accion: "enviar", reporte_id, enlace, para? }   (con sesión)
//   -> el técnico o el Coordinador envían el enlace por correo.
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";
import { correoValido, elegirConfig, enviarCorreo } from "../reporte-pdf/envio.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const ANON = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!;
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;
const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });

/** La firma pesa poco; un límite evita que se usen el bucket o la función para subir archivos grandes. */
const MAX_FIRMA_BYTES = 300 * 1024;
const TOKEN_VALIDO = /^[0-9a-f]{48}$/;

async function huella(token: string): Promise<string> {
  const datos = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(token));
  return Array.from(new Uint8Array(datos)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

function pngDesdeDataUrl(firma: string): Uint8Array<ArrayBuffer> | null {
  const m = /^data:image\/png;base64,([A-Za-z0-9+/=]+)$/.exec(firma);
  if (!m) return null;
  const bytes = Uint8Array.from(atob(m[1]), (c) => c.charCodeAt(0));
  // Cabecera PNG: 89 50 4E 47.
  const esPng = bytes.length > 8 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47;
  return esPng && bytes.length <= MAX_FIRMA_BYTES ? bytes : null;
}

async function ver(token: string) {
  if (!TOKEN_VALIDO.test(token)) return json({ error: "El enlace no es válido o ya venció" }, 404);
  const { data, error } = await admin.rpc("ver_conformidad_remota", { p_token: token });
  if (error) return json({ error: "No se pudo leer el reporte" }, 500);
  return data ? json(data) : json({ error: "El enlace no es válido o ya venció" }, 404);
}

async function firmar(token: string, nombre: string, firma: string) {
  if (!TOKEN_VALIDO.test(token)) return json({ error: "El enlace no es válido o ya venció" }, 404);
  if (!nombre.trim()) return json({ error: "Escribe tu nombre" }, 400);
  const png = pngDesdeDataUrl(firma);
  if (!png) return json({ error: "La firma no es válida" }, 400);

  const { data: k } = await admin
    .from("conformidades_remotas")
    .select("reporte_id")
    .eq("token_hash", await huella(token))
    .is("firmado_en", null).is("anulado_en", null).gt("vence_en", new Date().toISOString())
    .maybeSingle();
  if (!k) return json({ error: "El enlace no es válido o ya venció" }, 404);

  const ruta = `${k.reporte_id}/firma-cliente-remota-${Date.now()}.png`;
  const subida = await admin.storage.from("reportes").upload(ruta, new Blob([png], { type: "image/png" }), { contentType: "image/png" });
  if (subida.error) return json({ error: "No se pudo guardar la firma" }, 500);

  const { error } = await admin.rpc("firmar_conformidad_remota", { p_token: token, p_nombre: nombre.trim(), p_firma_ruta: ruta });
  if (error) {
    await admin.storage.from("reportes").remove([ruta]); // no dejar firmas sueltas
    return json({ error: error.message }, 409);
  }

  // PDF y envío al cliente, como al cerrar en la app. Si falla, el reporte
  // ya está cerrado y firmado: el Coordinador puede reenviarlo desde la app.
  let pdf: unknown = null;
  try {
    const r = await fetch(`${URL_SB}/functions/v1/reporte-pdf`, {
      method: "POST",
      headers: { Authorization: `Bearer ${SERVICIO}`, "Content-Type": "application/json" },
      body: JSON.stringify({ reporte_id: k.reporte_id, enviar: true }),
    });
    pdf = await r.json();
  } catch (e) {
    pdf = { error: String(e) };
  }
  return json({ ok: true, pdf });
}

async function enviar(req: Request, cuerpo: { reporte_id?: string; enlace?: string; para?: string }) {
  const authorization = req.headers.get("Authorization") ?? "";
  const usuario = createClient(URL_SB, ANON, { global: { headers: { Authorization: authorization } } });
  const { data: { user } } = await usuario.auth.getUser(authorization.replace(/^Bearer /i, ""));
  if (!user) return json({ error: "Inicia sesión" }, 401);
  if (!cuerpo.reporte_id || !cuerpo.enlace) return json({ error: "Faltan el reporte y el enlace" }, 400);

  // El enlace debe ser de este reporte y estar vigente.
  const token = cuerpo.enlace.split("/").pop() ?? "";
  if (!TOKEN_VALIDO.test(token)) return json({ error: "El enlace no es válido" }, 400);
  const { data: k } = await admin.from("conformidades_remotas").select("id")
    .eq("reporte_id", cuerpo.reporte_id).eq("token_hash", await huella(token))
    .is("firmado_en", null).is("anulado_en", null).gt("vence_en", new Date().toISOString()).maybeSingle();
  if (!k) return json({ error: "El enlace no es válido o ya venció" }, 400);

  // Puede enviarlo el técnico de la visita o el Coordinador (RLS + roles).
  const { data: r } = await usuario.from("reportes")
    .select("id, empresa_id, tecnico_id, numero, casos(numero, contactos(nombre, email), clientes(email))")
    .eq("id", cuerpo.reporte_id).maybeSingle();
  if (!r) return json({ error: "Reporte no encontrado" }, 404);
  const { data: esCoord } = await usuario.rpc("es_coordinador_de", { p_empresa: r.empresa_id });
  if (!(r.tecnico_id === user.id || esCoord)) return json({ error: "Solo el técnico de la visita o el Coordinador" }, 403);

  // deno-lint-ignore no-explicit-any
  const c = (r as any).casos;
  const para = cuerpo.para || c?.contactos?.email || c?.clientes?.email || null;
  if (!correoValido(para)) return json({ error: "El cliente no tiene un correo válido. Copia el enlace y envíalo por WhatsApp." }, 400);
  const { data: empresa } = await admin.from("empresas").select("nombre").eq("id", r.empresa_id).single();
  const { data: smtp } = await admin.rpc("correo_config_envio", { p_empresa: r.empresa_id });
  const nombreEmpresa = empresa?.nombre ?? "RP-TECH";
  const saludo = `Estimado(a) ${c?.contactos?.nombre ?? "cliente"}:`;
  const texto = `Revise el reporte ${r.numero ?? ""} del caso ${c?.numero ?? ""} y firme su conformidad en este enlace (vence en 48 horas):`;
  const resultado = await enviarCorreo({
    config: elegirConfig(smtp),
    para,
    asunto: `${nombreEmpresa} · Conformidad del servicio ${r.numero ?? ""}`,
    texto: `${saludo}\n\n${texto}\n${cuerpo.enlace}\n\n${nombreEmpresa}`,
    html: `<p>${saludo}</p><p>${texto}</p><p><a href="${cuerpo.enlace}">${cuerpo.enlace}</a></p><p>${nombreEmpresa}</p>`,
  });
  return json(resultado, resultado.estado === "enviado" ? 200 : 502);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Usa POST" }, 405);
  // deno-lint-ignore no-explicit-any
  let cuerpo: any = {};
  try { cuerpo = await req.json(); } catch { /* sin cuerpo */ }
  switch (cuerpo.accion) {
    case "ver": return ver(String(cuerpo.token ?? ""));
    case "firmar": return firmar(String(cuerpo.token ?? ""), String(cuerpo.nombre ?? ""), String(cuerpo.firma ?? ""));
    case "enviar": return enviar(req, cuerpo);
    default: return json({ error: "Acción no válida" }, 400);
  }
});
