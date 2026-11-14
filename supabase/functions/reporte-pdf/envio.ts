// Canales de envío del reporte. El correo funciona por SMTP (Mailpit en local;
// Resend, Gmail u otro proveedor en la nube). Cada empresa puede guardar su
// propio servidor desde la app (tabla config_correo, contraseña en Vault);
// si no lo hizo se usan los secretos SMTP_* de Supabase. WhatsApp queda preparado con la
// API de WhatsApp Cloud de Meta: se activa cuando haya credenciales.
import nodemailer from "npm:nodemailer@6.9.16";

export interface ResultadoEnvio {
  canal: "correo" | "whatsapp";
  destino: string | null;
  estado: "enviado" | "error" | "no_configurado";
  detalle: string | null;
}

const env = (k: string) => Deno.env.get(k) ?? "";

// Servidor de correo con el que se envía.
export interface ConfigSmtp {
  host: string;
  puerto: number;
  usuario: string | null;
  clave: string | null;
  remitente: string;
  copia: string | null;
  origen: "empresa" | "supabase";
}

export function configDeSupabase(): ConfigSmtp | null {
  if (!env("SMTP_HOST")) return null;
  return {
    host: env("SMTP_HOST"),
    puerto: Number(env("SMTP_PORT") || "587"),
    usuario: env("SMTP_USER") || null,
    clave: env("SMTP_PASS") || null,
    remitente: env("CORREO_REMITENTE") || "RP-TECH <reportes@rptech.test>",
    copia: env("CORREO_COPIA") || null,
    origen: "supabase",
  };
}

// La configuración de la empresa (de correo_config_envio) o, si no hay, la de Supabase.
export function elegirConfig(empresa: Record<string, unknown> | null | undefined): ConfigSmtp | null {
  if (empresa && typeof empresa.host === "string" && empresa.host) {
    return {
      host: empresa.host,
      puerto: Number(empresa.puerto) || 465,
      usuario: (empresa.usuario as string) || null,
      clave: (empresa.clave as string) || null,
      remitente: String(empresa.remitente ?? ""),
      copia: (empresa.copia as string) || null,
      origen: "empresa",
    };
  }
  return configDeSupabase();
}

// Traduce los errores más comunes del servidor de correo.
function explicar(error: unknown): string {
  const e = error as { code?: string; responseCode?: number; message?: string };
  const texto = String(e?.message ?? error);
  if (e?.code === "EAUTH" || e?.responseCode === 535) return "El servidor rechazó el usuario o la contraseña. En Gmail usa una contraseña de aplicación.";
  if (e?.code === "ECONNECTION" || e?.code === "ETIMEDOUT" || /timeout|ECONNREFUSED/i.test(texto)) return "No se pudo conectar con el servidor de correo. Revisa el servidor y el puerto (465 o 587).";
  if (e?.code === "EENVELOPE") return "El servidor no aceptó el remitente o el destinatario.";
  return texto.slice(0, 500);
}

export function correoValido(c: string | null | undefined): boolean {
  return !!c && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(c.trim());
}

export async function enviarCorreo(o: {
  para: string | null;
  asunto: string;
  html: string;
  texto: string;
  adjunto?: { nombre: string; bytes: Uint8Array };
  config?: ConfigSmtp | null;
  sinCopia?: boolean;
}): Promise<ResultadoEnvio> {
  if (!correoValido(o.para)) {
    return { canal: "correo", destino: o.para, estado: "error", detalle: "El contacto y el cliente no tienen un correo válido" };
  }
  const config = o.config === undefined ? configDeSupabase() : o.config;
  if (!config) {
    return { canal: "correo", destino: o.para, estado: "no_configurado", detalle: "Falta configurar el correo de envío (Administración → Parámetros)" };
  }
  try {
    const transporte = nodemailer.createTransport({
      host: config.host,
      port: config.puerto,
      secure: config.puerto === 465,
      auth: config.usuario ? { user: config.usuario, pass: config.clave ?? "" } : undefined,
      tls: { rejectUnauthorized: env("SMTP_TLS_INSEGURO") !== "true" },
      connectionTimeout: 15000,
      greetingTimeout: 15000,
    });
    const info = await transporte.sendMail({
      from: config.remitente,
      to: o.para!.trim(),
      cc: o.sinCopia ? undefined : config.copia || undefined,
      subject: o.asunto,
      text: o.texto,
      html: o.html,
      attachments: o.adjunto ? [{ filename: o.adjunto.nombre, content: o.adjunto.bytes, contentType: "application/pdf" }] : [],
    });
    return { canal: "correo", destino: o.para!.trim(), estado: "enviado", detalle: info.messageId ?? null };
  } catch (e) {
    return { canal: "correo", destino: o.para, estado: "error", detalle: explicar(e) };
  }
}

// Envía el PDF como documento por la API de WhatsApp Cloud de Meta.
// Requiere WHATSAPP_TOKEN y WHATSAPP_PHONE_ID; sin ellos queda "no_configurado".
// Ojo: Meta cobra por conversación iniciada por la empresa y exige una plantilla
// aprobada si el cliente no escribió en las últimas 24 horas.
export async function enviarWhatsApp(o: { telefono: string | null; urlPdf: string; nombreArchivo: string; texto: string }): Promise<ResultadoEnvio> {
  const numero = (o.telefono ?? "").replace(/\D/g, "");
  const destino = numero ? (numero.length === 9 ? "51" + numero : numero) : null; // Perú: 9 dígitos → 51
  if (!env("WHATSAPP_TOKEN") || !env("WHATSAPP_PHONE_ID")) {
    return { canal: "whatsapp", destino, estado: "no_configurado", detalle: "WhatsApp no está configurado" };
  }
  if (!destino) return { canal: "whatsapp", destino, estado: "error", detalle: "No hay teléfono del cliente" };
  try {
    const resp = await fetch(`https://graph.facebook.com/v21.0/${env("WHATSAPP_PHONE_ID")}/messages`, {
      method: "POST",
      headers: { Authorization: `Bearer ${env("WHATSAPP_TOKEN")}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        messaging_product: "whatsapp",
        to: destino,
        type: "document",
        document: { link: o.urlPdf, filename: o.nombreArchivo, caption: o.texto },
      }),
    });
    const cuerpo = await resp.json().catch(() => ({}));
    if (!resp.ok) return { canal: "whatsapp", destino, estado: "error", detalle: JSON.stringify(cuerpo).slice(0, 500) };
    return { canal: "whatsapp", destino, estado: "enviado", detalle: cuerpo?.messages?.[0]?.id ?? null };
  } catch (e) {
    return { canal: "whatsapp", destino, estado: "error", detalle: String((e as Error).message ?? e).slice(0, 500) };
  }
}
