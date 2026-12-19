import { createClient } from "npm:@supabase/supabase-js@2.117.3";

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

// Secretos WhatsApp (solo nombres; valores via entorno, nunca hardcodeados)
const WA_TOKEN = Deno.env.get("SINOT_WHATSAPP_TOKEN") ?? "";
const _WA_APP_SECRET = Deno.env.get("SINOT_META_APP_SECRET") ?? ""; // reservado (webhook/T04)
const _WA_VERIFY_TOKEN = Deno.env.get("SINOT_WHATSAPP_VERIFY_TOKEN") ?? ""; // reservado (webhook/T04)
const WA_PHONE_ID = Deno.env.get("SINOT_WHATSAPP_PHONE_NUMBER_ID") ?? "";
const _WA_WABA_ID = Deno.env.get("SINOT_WHATSAPP_WABA_ID") ?? ""; // reservado
const WA_API_VERSION = (Deno.env.get("SINOT_WHATSAPP_API_VERSION") ?? "v25.0").trim() || "v25.0";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type Accion = "enviar" | "preparar_manual" | "confirmar_manual" | "aprobar";

interface Body {
  accion?: Accion;
  mensaje_id?: string;
  proveedor?: "manual" | "api_meta";
  mock?: boolean;
  id_externo?: string;
}

function enmascarar(tel: string | null | undefined): string | null {
  const d = (tel ?? "").replace(/\D/g, "");
  if (!d) return null;
  if (d.length <= 4) return "*".repeat(d.length);
  return `+${"*".repeat(Math.max(d.length - 4, 2))}${d.slice(-4)}`;
}

function errMsg(e: unknown): string {
  if (e && typeof e === "object" && "message" in e) return String((e as { message: string }).message);
  return String(e);
}

function metaErrorDetalle(cuerpo: unknown): { codigo: string | null; texto: string } {
  const c = (cuerpo ?? {}) as Record<string, unknown>;
  const err = (c.error ?? {}) as Record<string, unknown>;
  const codigo = err.code != null ? String(err.code) : (err.error_subcode != null ? String(err.error_subcode) : null);
  const texto = String(err.message ?? err.error_user_msg ?? JSON.stringify(c)).slice(0, 400);
  return { codigo, texto };
}

async function enviarMetaPlantilla(args: {
  telefono: string;
  plantilla: string;
  idioma: string;
  parametros: string[];
  mock: boolean;
}): Promise<{ ok: true; id_externo: string; mock: boolean } | { ok: false; codigo: string | null; texto: string; incierto: boolean }> {
  if (args.mock) {
    return { ok: true, id_externo: `mock-${crypto.randomUUID()}`, mock: true };
  }
  if (!WA_TOKEN || !WA_PHONE_ID) {
    return { ok: false, codigo: "config_faltante", texto: "Faltan secretos de WhatsApp (token/phone_number_id)", incierto: false };
  }

  const components = args.parametros.length > 0
    ? [{ type: "body", parameters: args.parametros.map((t) => ({ type: "text", text: String(t ?? "") })) }]
    : [];

  const payload = {
    messaging_product: "whatsapp",
    to: args.telefono,
    type: "template",
    template: {
      name: args.plantilla,
      language: { code: args.idioma || "es_PE" },
      ...(components.length ? { components } : {}),
    },
  };

  const url = `https://graph.facebook.com/${encodeURIComponent(WA_API_VERSION)}/${encodeURIComponent(WA_PHONE_ID)}/messages`;
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 15000);
  try {
    const resp = await fetch(url, {
      method: "POST",
      headers: { "Authorization": `Bearer ${WA_TOKEN}`, "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: ctrl.signal,
    });
    const cuerpo = await resp.json().catch(() => ({}));
    if (!resp.ok) {
      const det = metaErrorDetalle(cuerpo);
      return { ok: false, codigo: det.codigo, texto: det.texto, incierto: false };
    }
    const mensajes = (cuerpo as { messages?: Array<{ id?: string }> }).messages;
    const idExterno = mensajes?.[0]?.id;
    if (!idExterno) {
      return { ok: false, codigo: "respuesta_sin_id", texto: "Meta no devolvio id de mensaje", incierto: true };
    }
    return { ok: true, id_externo: String(idExterno), mock: false };
  } catch (e) {
    // Timeout/red: resultado incierto (no sabemos si Meta lo acepto)
    const texto = e instanceof DOMException && e.name === "AbortError" ? "timeout_contactando_meta" : "error_red_meta";
    return { ok: false, codigo: "red", texto, incierto: true };
  } finally {
    clearTimeout(timer);
  }
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, error: "metodo_no_permitido" }, 405);

  if (!URL_SB || !ANON || !SERVICIO) {
    return json({ ok: false, error: "error_interno", detalle: "configuracion_servidor_incompleta" }, 500);
  }

  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) return json({ ok: false, error: "no_autorizado" }, 401);

  let body: Body = {};
  try {
    body = await req.json();
  } catch {
    return json({ ok: false, error: "payload_invalido" }, 400);
  }

  const accion = body.accion;
  const mensajeId = (body.mensaje_id ?? "").trim();
  if (!accion || !["enviar", "preparar_manual", "confirmar_manual", "aprobar"].includes(accion)) {
    return json({ ok: false, error: "accion_invalida" }, 400);
  }
  if (!UUID.test(mensajeId)) return json({ ok: false, error: "mensaje_id_invalido" }, 400);

  // Cliente con JWT del usuario (RLS + identidad)
  const usuario = createClient(URL_SB, ANON, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: sesion, error: errSesion } = await usuario.auth.getUser(
    authorization.replace(/^Bearer /i, ""),
  );
  if (errSesion || !sesion.user) return json({ ok: false, error: "no_autorizado" }, 401);

  // Verificar acceso SINOT (coordinacion/gerencia/superadmin)
  const { data: acceso, error: errAcceso } = await usuario.rpc("sinot_tiene_acceso_lectura");
  if (errAcceso) return json({ ok: false, error: "error_interno" }, 500);
  if (acceso !== true) return json({ ok: false, error: "no_autorizado" }, 403);

  // Resolver empresa y mensaje (RLS)
  const { data: msg, error: errMsgDb } = await usuario
    .from("sinot_mensajes")
    .select("id, empresa_id, estado, proveedor, id_externo, telefono")
    .eq("id", mensajeId)
    .maybeSingle();
  if (errMsgDb) return json({ ok: false, error: "error_interno" }, 500);
  if (!msg) return json({ ok: false, error: "mensaje_no_encontrado" }, 404);

  const empresaId = msg.empresa_id as string;
  const admin = createClient(URL_SB, SERVICIO, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // -------- APROBAR --------
  if (accion === "aprobar") {
    const { data, error } = await usuario.rpc("sinot_mensaje_aprobar", { p_mensaje_id: mensajeId });
    if (error) return json({ ok: false, error: "no_se_pudo_aprobar", detalle: errMsg(error) }, 409);
    return json({ ok: true, accion, resultado: data });
  }

  // -------- MANUAL: preparar (genera wa.me, NO marca enviado) --------
  if (accion === "preparar_manual") {
    const { data, error } = await usuario.rpc("sinot_mensaje_preparar_manual", { p_mensaje_id: mensajeId });
    if (error) return json({ ok: false, error: mapRpcError(error), detalle: errMsg(error) }, 409);
    const r = data as Record<string, unknown>;
    const tel = String(r.telefono_digitos ?? "");
    const texto = String(r.texto ?? "");
    const waLink = tel ? `https://wa.me/${tel}?text=${encodeURIComponent(texto)}` : null;
    return json({
      ok: true,
      accion,
      proveedor: "manual",
      mensaje: {
        id: r.mensaje_id,
        estado: r.estado,
        telefono_enmascarado: r.telefono_enmascarado ?? enmascarar(tel),
        wa_link: waLink,
      },
    });
  }

  // -------- MANUAL: confirmar envio explicito --------
  if (accion === "confirmar_manual") {
    const { data, error } = await usuario.rpc("sinot_mensaje_confirmar_manual", {
      p_mensaje_id: mensajeId,
      p_id_externo: body.id_externo ?? null,
    });
    if (error) return json({ ok: false, error: mapRpcError(error), detalle: errMsg(error) }, 409);
    const r = data as Record<string, unknown>;
    return json({
      ok: true,
      accion,
      proveedor: "manual",
      mensaje: { id: r.mensaje_id, estado: r.estado, id_externo: r.id_externo ?? null, enviado_en: r.enviado_en ?? null },
    });
  }

  // -------- ENVIAR (api_meta) --------
  // No enviar si ya tiene id_externo (regla obligatoria)
  if (msg.id_externo) {
    return json({ ok: true, accion, duplicado: true, motivo: "ya_enviado", mensaje: { id: msg.id, estado: msg.estado, id_externo: msg.id_externo } });
  }
  // No enviar si no esta aprobado en modo revision (defensa; RPC tambien lo exige)
  if (msg.estado === "por_aprobar") {
    return json({ ok: false, error: "requiere_aprobacion", detalle: "El mensaje debe aprobarse antes de enviarse" }, 409);
  }

  // El modo simulado solo lo activa el servidor (secreto SINOT_WHATSAPP_MOCK).
  // Un `mock: true` en el body se ignora: si no, cualquier usuario SINOT
  // podría marcar un mensaje como enviado sin que salga a Meta.
  const usarMock = Deno.env.get("SINOT_WHATSAPP_MOCK") === "true";

  // Sin secretos de Meta no se reclama el envío: el mensaje queda como
  // estaba, sin gastar un intento ni pasar a fallido.
  if (!usarMock && (!WA_TOKEN || !WA_PHONE_ID)) {
    return json({ ok: false, error: "whatsapp_no_configurado", detalle: "Faltan los secretos de WhatsApp en el servidor" }, 503);
  }

  const clave = `wa:${mensajeId}:${Date.now()}`;
  const { data: reclamo, error: errReclamo } = await admin.rpc("sinot_mensaje_reclamar_envio", {
    p_empresa_id: empresaId,
    p_mensaje_id: mensajeId,
    p_usuario_id: sesion.user.id,
    p_clave_idempotencia: clave,
  });
  if (errReclamo) return json({ ok: false, error: mapRpcError(errReclamo), detalle: errMsg(errReclamo) }, 409);

  const rec = reclamo as Record<string, unknown>;
  if (rec.ya_procesado === true) {
    return json({ ok: true, accion, duplicado: true, motivo: "ya_enviado", mensaje: { id: rec.mensaje_id, estado: rec.estado, id_externo: rec.id_externo ?? null } });
  }

  const telefono = String(rec.telefono_digitos ?? "");
  const plantilla = String(rec.plantilla_meta_nombre ?? "");
  const idioma = String(rec.plantilla_meta_idioma ?? "es_PE");
  const parametros = Array.isArray(rec.parametros_ordenados) ? rec.parametros_ordenados.map((v) => String(v ?? "")) : [];
  const claveReal = String(rec.clave_idempotencia ?? clave);

  const envio = await enviarMetaPlantilla({ telefono, plantilla, idioma, parametros, mock: usarMock });

  if (envio.ok) {
    const { data: fin, error: errFin } = await admin.rpc("sinot_mensaje_finalizar_envio", {
      p_empresa_id: empresaId,
      p_mensaje_id: mensajeId,
      p_clave_idempotencia: claveReal,
      p_resultado: "enviado",
      p_id_externo: envio.id_externo,
      p_error: null,
    });
    if (errFin) {
      // Meta acepto pero no pudimos confirmar en BD: marcar incierto
      // El builder de supabase-js no tiene .catch(); el error viene en la
      // respuesta. Si también falla, el mensaje queda "enviando" y el
      // siguiente reclamo lo pasa a incierto.
      await admin.rpc("sinot_mensaje_finalizar_envio", {
        p_empresa_id: empresaId,
        p_mensaje_id: mensajeId,
        p_clave_idempotencia: claveReal,
        p_resultado: "incierto",
        p_id_externo: envio.id_externo,
        p_error: "meta_aceptado_pero_fallo_confirmacion_bd",
      });
      return json({ ok: false, error: "confirmacion_bd_fallida", requiere_verificacion: true, id_externo: envio.id_externo }, 500);
    }
    const f = fin as Record<string, unknown>;
    return json({
      ok: true,
      accion,
      proveedor: "api_meta",
      mock: envio.mock,
      mensaje: {
        id: f.mensaje_id,
        estado: f.estado,
        estado_meta: f.estado_meta ?? null,
        id_externo: f.id_externo,
        enviado_en: f.enviado_en,
        telefono_enmascarado: rec.telefono_enmascarado ?? enmascarar(telefono),
      },
    });
  }

  // Error Meta / red
  const resultado = envio.incierto ? "incierto" : "fallido";
  const errorTexto = [envio.codigo, envio.texto].filter(Boolean).join(": ").slice(0, 500);
  const { data: finErr } = await admin.rpc("sinot_mensaje_finalizar_envio", {
    p_empresa_id: empresaId,
    p_mensaje_id: mensajeId,
    p_clave_idempotencia: claveReal,
    p_resultado: resultado,
    p_id_externo: null,
    p_error: errorTexto || "error_envio",
  });

  // Si fallo definitivo, guardar codigo+texto en error_meta (columna dedicada)
  if (resultado === "fallido") {
    await admin.from("sinot_mensajes")
      .update({ error_meta: errorTexto.slice(0, 500) })
      .eq("id", mensajeId)
      .eq("empresa_id", empresaId)
      .eq("estado", "fallido");
  }

  const fe = (finErr ?? {}) as Record<string, unknown>;
  return json({
    ok: false,
    error: resultado === "incierto" ? "envio_incierto" : "meta_error",
    detalle: { codigo: envio.codigo, mensaje: envio.texto },
    mensaje: {
      id: fe.mensaje_id ?? mensajeId,
      estado: fe.estado ?? resultado,
      reintentable: fe.reintentable ?? (resultado === "fallido"),
      requiere_verificacion: fe.requiere_verificacion ?? (resultado === "incierto"),
      telefono_enmascarado: rec.telefono_enmascarado ?? enmascarar(telefono),
    },
  }, 502);
});

function mapRpcError(error: { message?: string }): string {
  const m = (error.message ?? "").toLowerCase();
  if (m.includes("requiere_aprobacion")) return "requiere_aprobacion";
  if (m.includes("ya_tiene_id_externo")) return "ya_tiene_id_externo";
  if (m.includes("telefono_invalido")) return "telefono_invalido";
  if (m.includes("telefono_faltante")) return "sin_telefono";
  if (m.includes("destino_no_autorizado")) return "destino_no_autorizado_prueba";
  if (m.includes("lista_pruebas_no_configurada")) return "lista_pruebas_no_configurada";
  if (m.includes("plantilla_meta_incompleta")) return "plantilla_no_configurada";
  if (m.includes("envio_en_curso")) return "envio_en_curso";
  if (m.includes("envio_incierto")) return "envio_incierto";
  if (m.includes("limite_reintentos")) return "limite_reintentos";
  if (m.includes("estado_incompatible")) return "estado_invalido";
  if (m.includes("proveedor_incompatible")) return "proveedor_incompatible";
  return "error_rpc";
}
