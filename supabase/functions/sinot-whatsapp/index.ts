// =========================================================
// Edge Function "sinot-whatsapp" (SINOT-S1-T09)
//
// Cola de mensajes de WhatsApp del módulo SINOT. Se llama con la
// sesión del usuario de RP-TECH (Authorization Bearer + anon key),
// igual que sinot-memorandum-pdf. No usa x-sinot-clave: esa clave es
// solo para los contratos del agente de recepción.
//
//   GET  -> bandeja de mensajes (por aprobar, por enviar y fallidos).
//           En modo automático agrega la cola ya preparada.
//   POST -> { accion: 'aprobar' | 'enviar' | 'anular' | 'marcar',
//             id, resultado?, detalle?, id_externo? }
//             aprobar: pasa de por_aprobar a por_enviar.
//             enviar:  elige el proveedor de la configuración. El
//                      manual devuelve el enlace wa.me; la API de Meta
//                      envía y guarda el id externo.
//             anular:  anula un mensaje que todavía no salió.
//             marcar:  confirma el envío manual o registra el fallo.
//
// La base vuelve a comprobar empresa y rol en cada llamada. El envío
// externo vive aquí; las funciones SQL solo administran estado.
//
// Variables: WHATSAPP_TOKEN, WHATSAPP_PHONE_NUMBER_ID,
// WHATSAPP_TEMPLATE_LANGUAGE (nunca en el repositorio).
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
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

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const URL_SB = Deno.env.get("SUPABASE_URL") ?? "";
const ANON = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";

// La API de Meta usa el nombre nuevo; se acepta WHATSAPP_PHONE_ID por
// compatibilidad con reporte-pdf, que ya lo usa en producción.
const WA_TOKEN = (Deno.env.get("WHATSAPP_TOKEN") ?? "").trim();
const WA_PHONE = (
  Deno.env.get("WHATSAPP_PHONE_NUMBER_ID") ??
  Deno.env.get("WHATSAPP_PHONE_ID") ??
  ""
).trim();
const WA_LANG = (Deno.env.get("WHATSAPP_TEMPLATE_LANGUAGE") ?? "").trim() || "es";

interface Mensaje {
  id: string;
  persona_id: string;
  empresa_id: string;
  tipo: string;
  texto: string;
  telefono: string | null;
  estado: string;
  proveedor: string | null;
  plantilla_meta: string | null;
}

interface Preparacion {
  enlace?: string;
  idExterno?: string;
  error?: string;
  detalle?: string;
}

interface ProveedorWhatsApp {
  nombre: "manual" | "api_meta";
  preparar(mensaje: Mensaje): Promise<Preparacion>;
}

interface Configuracion {
  modo_envio: "revision" | "automatico";
  proveedor_whatsapp: "manual" | "api_meta";
}

type Cliente = ReturnType<typeof createClient>;

/** Deja solo dígitos: WhatsApp no acepta el signo + en wa.me ni en Meta. */
function soloDigitos(telefono: string | null): string {
  return (telefono ?? "").replace(/\D/g, "");
}

/**
 * Proveedor manual: no envía nada. Devuelve el enlace de wa.me para que
 * el usuario abra WhatsApp y confirme después con accion 'marcar'.
 */
class ManualProveedor implements ProveedorWhatsApp {
  readonly nombre = "manual" as const;

  async preparar(mensaje: Mensaje): Promise<Preparacion> {
    const numero = soloDigitos(mensaje.telefono);
    if (!numero) return { error: "sin_telefono" };
    return {
      enlace: `https://wa.me/${numero}?text=${encodeURIComponent(mensaje.texto)}`,
    };
  }
}

/**
 * Proveedor de la API oficial (WhatsApp Cloud API de Meta). Envía la
 * plantilla aprobada del tipo de mensaje y devuelve su id externo.
 * Si faltan credenciales devuelve api_no_configurada; no lanza.
 */
class MetaProveedor implements ProveedorWhatsApp {
  readonly nombre = "api_meta" as const;

  async preparar(mensaje: Mensaje): Promise<Preparacion> {
    if (!WA_TOKEN || !WA_PHONE) return { error: "api_no_configurada" };

    const numero = soloDigitos(mensaje.telefono);
    if (!numero) return { error: "sin_telefono" };

    const plantilla = (mensaje.plantilla_meta ?? "").trim();
    if (!plantilla) return { error: "plantilla_no_configurada" };

    try {
      const respuesta = await fetch(
        `https://graph.facebook.com/v21.0/${WA_PHONE}/messages`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${WA_TOKEN}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            messaging_product: "whatsapp",
            to: numero,
            type: "template",
            template: {
              name: plantilla,
              language: { code: WA_LANG },
            },
          }),
        },
      );

      const cuerpo = await respuesta.json().catch(() => ({}));
      if (!respuesta.ok) {
        return {
          error: "api_error",
          detalle: JSON.stringify(cuerpo).slice(0, 500),
        };
      }

      const id = (cuerpo as { messages?: Array<{ id?: string }> }).messages?.[0]?.id;
      if (!id) return { error: "sin_id_externo", detalle: "Meta no devolvió el id del mensaje" };
      return { idExterno: id };
    } catch (e) {
      return {
        error: "api_error",
        detalle: String((e as Error).message ?? e).slice(0, 500),
      };
    }
  }
}

function crearProveedor(nombre: string | null | undefined): ProveedorWhatsApp {
  return nombre === "api_meta" ? new MetaProveedor() : new ManualProveedor();
}

/** Traduce el código de error de PostgreSQL al HTTP de la función. */
function estadoHttp(code: unknown): number {
  const c = String(code ?? "");
  if (c === "42501") return 403;
  if (c === "P0002") return 404;
  if (c === "P0001") return 409;
  if (c === "22023") return 400;
  return 400;
}

async function leerConfiguracion(usuario: Cliente): Promise<Configuracion | null> {
  const { data, error } = await usuario
    .from("sinot_configuracion")
    .select("modo_envio, proveedor_whatsapp")
    .limit(1)
    .maybeSingle();
  if (error || !data) return null;
  return data as unknown as Configuracion;
}

/**
 * Relee el mensaje antes de llamar al proveedor. Es la comprobación que
 * evita duplicar un envío: si ya está enviado, el llamador sale.
 */
async function leerMensaje(usuario: Cliente, id: string): Promise<Mensaje | null> {
  const { data, error } = await usuario
    .from("sinot_mensajes")
    .select("id, persona_id, empresa_id, tipo, texto, telefono, estado, proveedor")
    .eq("id", id)
    .maybeSingle();
  if (error || !data) return null;

  const mensaje = data as unknown as Omit<Mensaje, "plantilla_meta">;

  const { data: plantilla } = await usuario
    .from("sinot_plantillas")
    .select("plantilla_meta_nombre")
    .eq("empresa_id", mensaje.empresa_id)
    .eq("tipo", mensaje.tipo)
    .maybeSingle();

  return {
    ...mensaje,
    plantilla_meta:
      (plantilla as { plantilla_meta_nombre?: string | null } | null)
        ?.plantilla_meta_nombre ?? null,
  };
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "GET" && req.method !== "POST") {
    return json({ ok: false, error: "metodo_no_permitido" }, 405);
  }

  if (!URL_SB || !ANON) {
    return json({ ok: false, error: "Faltan las variables de Supabase en la función" }, 500);
  }

  const authorization = req.headers.get("Authorization") ?? "";
  if (!authorization.startsWith("Bearer ")) {
    return json({ ok: false, error: "Inicia sesión" }, 401);
  }

  // Sesión del usuario. Las funciones SQL vuelven a comprobar el rol.
  const usuario = createClient(URL_SB, ANON, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: sesion, error: errorSesion } = await usuario.auth.getUser(
    authorization.replace(/^Bearer /i, ""),
  );
  if (errorSesion || !sesion.user) {
    return json({ ok: false, error: "Inicia sesión" }, 401);
  }

  // ---------------- GET: bandeja de mensajes ----------------
  if (req.method === "GET") {
    const { data: bandeja, error: errorBandeja } = await usuario.rpc(
      "sinot_mensajes_bandeja",
      { p_empresa_id: null },
    );
    if (errorBandeja) {
      return json(
        { ok: false, error: errorBandeja.message ?? "No se pudo leer la bandeja" },
        estadoHttp(errorBandeja.code),
      );
    }

    const config = await leerConfiguracion(usuario);

    let cola: unknown[] = [];
    if (config?.modo_envio === "automatico") {
      const { data, error } = await usuario.rpc("sinot_cola_preparada", {
        p_empresa_id: null,
      });
      if (!error && Array.isArray(data)) cola = data;
    }

    return json({
      ok: true,
      modo_envio: config?.modo_envio ?? "revision",
      proveedor: config?.proveedor_whatsapp ?? "manual",
      bandeja: bandeja ?? [],
      cola,
    });
  }

  // ---------------- POST: acciones sobre un mensaje ----------------
  let cuerpo: {
    accion?: string;
    id?: string;
    resultado?: string;
    detalle?: string;
    id_externo?: string;
  } = {};
  try {
    cuerpo = await req.json();
  } catch {
    return json({ ok: false, error: "El cuerpo debe ser JSON" }, 400);
  }

  const accion = (cuerpo.accion ?? "").trim();
  const id = (cuerpo.id ?? "").trim();
  const detalle = typeof cuerpo.detalle === "string" ? cuerpo.detalle.trim() : "";
  const idExterno = typeof cuerpo.id_externo === "string" ? cuerpo.id_externo.trim() : "";

  if (!["aprobar", "enviar", "anular", "marcar"].includes(accion)) {
    return json({ ok: false, error: "accion_invalida" }, 400);
  }
  if (!UUID.test(id)) {
    return json({ ok: false, error: "id_invalido" }, 400);
  }

  if (accion === "aprobar") {
    const { data, error } = await usuario.rpc("sinot_mensaje_aprobar", {
      p_mensaje_id: id,
    });
    if (error) {
      return json(
        { ok: false, error: error.message ?? "No se pudo aprobar el mensaje" },
        estadoHttp(error.code),
      );
    }
    return json({ ok: true, ...(data as Record<string, unknown>) });
  }

  if (accion === "anular") {
    const { data, error } = await usuario.rpc("sinot_mensaje_anular", {
      p_mensaje_id: id,
      p_motivo: detalle || null,
    });
    if (error) {
      return json(
        { ok: false, error: error.message ?? "No se pudo anular el mensaje" },
        estadoHttp(error.code),
      );
    }
    return json({ ok: true, ...(data as Record<string, unknown>) });
  }

  if (accion === "marcar") {
    const resultado = (cuerpo.resultado ?? "").trim();
    if (resultado !== "enviado" && resultado !== "fallido") {
      return json({ ok: false, error: "resultado_invalido" }, 400);
    }

    const { data, error } = await usuario.rpc("sinot_mensaje_marcar", {
      p_mensaje_id: id,
      p_resultado: resultado,
      p_id_externo: idExterno || null,
      p_detalle: detalle || null,
    });
    if (error) {
      return json(
        { ok: false, error: error.message ?? "No se pudo marcar el mensaje" },
        estadoHttp(error.code),
      );
    }

    const r = (data ?? {}) as { ok?: boolean; motivo?: string };
    if (r.ok === false) {
      return json(
        { ok: false, error: r.motivo ?? "no_marcado", ...r },
        409,
      );
    }
    return json({ ok: true, ...(data as Record<string, unknown>) });
  }

  // ---------------- enviar ----------------
  const config = await leerConfiguracion(usuario);
  if (!config) {
    return json({ ok: false, error: "sin_configuracion" }, 409);
  }

  // Releer el estado justo antes de tocar al proveedor: si ya salió,
  // no se vuelve a enviar.
  const mensaje = await leerMensaje(usuario, id);
  if (!mensaje) {
    return json({ ok: false, error: "no_encontrado" }, 404);
  }
  if (mensaje.estado === "enviado") {
    return json({ ok: false, error: "ya_enviado" }, 409);
  }
  if (mensaje.estado === "anulado") {
    return json({ ok: false, error: "anulado", estado: mensaje.estado }, 409);
  }

  // En modo revisión nada sale sin la aprobación previa.
  if (config.modo_envio === "revision" && mensaje.estado !== "por_enviar") {
    return json(
      {
        ok: false,
        error: "requiere_aprobacion",
        estado: mensaje.estado,
      },
      409,
    );
  }

  const proveedor = crearProveedor(config.proveedor_whatsapp);
  const preparado = await proveedor.preparar(mensaje);

  if (preparado.error === "sin_telefono") {
    // El mensaje sigue en la bandeja; la app lo muestra como
    // "Sin teléfono" y no lo marca como enviado.
    return json(
      { ok: false, error: "sin_telefono", id, estado: mensaje.estado },
      409,
    );
  }
  if (preparado.error === "api_no_configurada") {
    return json({ ok: false, error: "api_no_configurada" }, 503);
  }

  if (preparado.error) {
    // El proveedor falló: se registra el fallo, sin tocar enviado_en.
    await usuario.rpc("sinot_mensaje_marcar", {
      p_mensaje_id: id,
      p_resultado: "fallido",
      p_id_externo: null,
      p_detalle: preparado.detalle ?? preparado.error,
    });
    return json(
      {
        ok: false,
        error: preparado.error,
        detalle: preparado.detalle ?? null,
        estado: "fallido",
      },
      502,
    );
  }

  // El proveedor manual no envía: devuelve el enlace y el usuario
  // confirma con accion 'marcar' cuando ya lo abrió.
  if (proveedor.nombre === "manual" && preparado.enlace) {
    return json({
      ok: true,
      proveedor: "manual",
      id,
      enlace: preparado.enlace,
      estado: mensaje.estado,
      confirmar: true,
    });
  }

  // API oficial: el mensaje ya salió; se guarda su id y estado.
  const { data: marcado, error: errorMarcado } = await usuario.rpc(
    "sinot_mensaje_marcar",
    {
      p_mensaje_id: id,
      p_resultado: "enviado",
      p_id_externo: preparado.idExterno ?? null,
      p_detalle: null,
    },
  );
  if (errorMarcado) {
    return json(
      { ok: false, error: errorMarcado.message ?? "No se pudo registrar el envío" },
      500,
    );
  }

  const r = (marcado ?? {}) as { ok?: boolean; motivo?: string };
  if (r.ok === false) {
    return json({ ok: false, error: r.motivo ?? "no_marcado", ...r }, 409);
  }

  return json({
    ok: true,
    proveedor: "api_meta",
    ...(marcado as Record<string, unknown>),
  });
});
