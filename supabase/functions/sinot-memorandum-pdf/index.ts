// Edge Function "sinot-memorandum-pdf" (SINOT-S1-T10)
// Genera el PDF A4 de un memorándum en estado por_validar, calcula su SHA-256,
// lo sube al bucket privado "sinot-documentos", actualiza pdf_ruta/pdf_sha256,
// transiciona a por_imprimir y audita en sinot_eventos. Sin WhatsApp.
import { createClient } from "npm:@supabase/supabase-js@2.117.3";
import { generarMemorandumPdf } from "./pdf.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const ROLES_GERENCIA = new Set(["superadmin", "gerente"]);

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: {
      ...CORS,
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const hashBuf = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(hashBuf))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, error: "metodo_no_permitido" }, 405);

  const urlSb = Deno.env.get("SUPABASE_URL") ?? "";
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";

  if (!urlSb || !serviceKey) {
    return json({ ok: false, error: "error_interno" }, 500);
  }

  const authHeader = req.headers.get("Authorization") ?? "";
  const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
  if (!token) return json({ ok: false, error: "no_autorizado" }, 401);

  let body: { memorandum_id?: string } = {};
  try {
    body = await req.json();
  } catch {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  const memorandumId = (body.memorandum_id ?? "").trim();
  if (!UUID_REGEX.test(memorandumId)) {
    return json(
      { ok: false, error: "payload_invalido", mensaje: "memorandum_id (UUID) es obligatorio" },
      422,
    );
  }

  const admin = createClient(urlSb, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // 1. Verificar usuario, rol (superadmin o gerente) y empresa_id
  const { data: userData, error: userErr } = await admin.auth.getUser(token);
  if (userErr || !userData?.user) {
    return json({ ok: false, error: "no_autorizado" }, 401);
  }

  const appMeta = (userData.user.app_metadata ?? {}) as Record<string, unknown>;
  let rol = String(appMeta.role_app ?? "").trim();
  let empresaId = String(appMeta.empresa_id ?? "").trim();

  if ((!ROLES_GERENCIA.has(rol) || !UUID_REGEX.test(empresaId)) && anonKey) {
    const clienteUsuario = createClient(urlSb, anonKey, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const [{ data: esSuper }, { data: esGer }, { data: empActual }] = await Promise.all([
      ROLES_GERENCIA.has(rol) ? Promise.resolve({ data: false }) : clienteUsuario.rpc("es_superadmin"),
      ROLES_GERENCIA.has(rol) ? Promise.resolve({ data: false }) : clienteUsuario.rpc("tiene_rol", { p_codigo: "gerente" }),
      UUID_REGEX.test(empresaId) ? Promise.resolve({ data: null }) : clienteUsuario.rpc("empresa_actual"),
    ]);
    if (!ROLES_GERENCIA.has(rol)) {
      if (esSuper) rol = "superadmin";
      else if (esGer) rol = "gerente";
    }
    if (!UUID_REGEX.test(empresaId) && typeof empActual === "string") {
      empresaId = empActual.trim();
    }
  }

  if (!ROLES_GERENCIA.has(rol)) {
    return json(
      { ok: false, error: "sin_permiso", mensaje: "Solo superadmin o gerente puede validar el memorándum" },
      403,
    );
  }

  if (!UUID_REGEX.test(empresaId)) {
    return json({ ok: false, error: "empresa_no_autorizada" }, 403);
  }

  // 2. Obtener datos completos del memorándum vía RPC SECURITY DEFINER
  const { data: datos, error: datosErr } = await admin.rpc("sinot_memorandum_datos_pdf", {
    p_empresa_id: empresaId,
    p_memorandum_id: memorandumId,
  });

  if (datosErr || !datos) {
    const status = datosErr?.code === "P0002" ? 404 : 500;
    return json(
      {
        ok: false,
        error: status === 404 ? "memorandum_no_encontrado" : "error_interno",
        detalle: datosErr?.message,
      },
      status,
    );
  }

  const mem = datos.memorandum;
  if (mem.estado !== "por_validar" && mem.estado !== "por_imprimir") {
    return json(
      {
        ok: false,
        error: "estado_incompatible",
        mensaje: `Estado actual '${mem.estado}' no admite generación/validación PDF`,
      },
      409,
    );
  }

  // 3. Generar PDF A4 compacto y calcular SHA-256
  const validadoEn = mem.validado_en ?? new Date().toISOString();
  const metaNombre = String(
    (userData.user.user_metadata as Record<string, unknown> | undefined)?.nombre_completo ?? "",
  ).trim();
  const gerenteNombre = datos.gerente_nombre || metaNombre || null;

  const { bytes, paginas } = await generarMemorandumPdf({
    empresa: datos.empresa,
    memorandum: {
      id: mem.id,
      numero: mem.numero,
      periodo: mem.periodo,
      numero_acumulado: mem.numero_acumulado,
      validado_en: validadoEn,
    },
    trabajador: datos.trabajador,
    gerente_nombre: gerenteNombre,
    tardanzas: datos.tardanzas ?? [],
    avisos: datos.avisos ?? [],
  });

  const sha256 = await sha256Hex(bytes);
  const nombreSeguro = String(mem.numero).replace(/[^A-Za-z0-9._-]/g, "_");
  const pdfRuta = `${empresaId}/${mem.periodo}/${nombreSeguro}.pdf`;

  // 4. Subir al bucket privado sinot-documentos
  const { error: uploadErr } = await admin.storage
    .from("sinot-documentos")
    .upload(pdfRuta, new Blob([bytes], { type: "application/pdf" }), {
      contentType: "application/pdf",
      upsert: true,
    });

  if (uploadErr) {
    return json({ ok: false, error: "error_storage", detalle: uploadErr.message }, 500);
  }

  // 5. Validar estado (por_validar -> por_imprimir), guardar pdf_ruta/pdf_sha256 y auditar
  const { data: validado, error: valErr } = await admin.rpc("sinot_validar_memorandum_pdf", {
    p_empresa_id: empresaId,
    p_memorandum_id: memorandumId,
    p_usuario_id: userData.user.id,
    p_rol: rol,
    p_pdf_ruta: pdfRuta,
    p_pdf_sha256: sha256,
  });

  if (valErr) {
    const status = valErr.code === "42501" ? 403 : valErr.code === "23514" ? 409 : 500;
    return json({ ok: false, error: "error_validacion", detalle: valErr.message }, status);
  }

  const { data: firmada } = await admin.storage
    .from("sinot-documentos")
    .createSignedUrl(pdfRuta, 60 * 60 * 24);

  return json(
    {
      ok: true,
      memorandum_id: validado.id,
      numero: validado.numero,
      numero_acumulado: validado.numero_acumulado,
      estado: validado.estado,
      validado_en: validado.validado_en,
      pdf_ruta: validado.pdf_ruta,
      pdf_sha256: validado.pdf_sha256,
      paginas,
      url: firmada?.signedUrl ?? null,
      ya_procesado: validado.ya_procesado ?? false,
    },
    200,
  );
});
