// Canales de envío del reporte. El correo funciona por SMTP (Mailpit en local;
// Resend, Gmail u otro proveedor en la nube). WhatsApp queda preparado con la
// API de WhatsApp Cloud de Meta: se activa cuando haya credenciales.
import nodemailer from "npm:nodemailer@6.9.16";

export interface ResultadoEnvio {
  canal: "correo" | "whatsapp";
  destino: string | null;
  estado: "enviado" | "error" | "no_configurado";
  detalle: string | null;
}

const env = (k: string) => Deno.env.get(k) ?? "";

export function correoValido(c: string | null | undefined): boolean {
  return !!c && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(c.trim());
}

export async function enviarCorreo(o: {
  para: string | null;
  asunto: string;
  html: string;
  texto: string;
  adjunto: { nombre: string; bytes: Uint8Array };
}): Promise<ResultadoEnvio> {
  if (!correoValido(o.para)) {
    return { canal: "correo", destino: o.para, estado: "error", detalle: "El contacto y el cliente no tienen un correo válido" };
  }
  if (!env("SMTP_HOST")) {
    return { canal: "correo", destino: o.para, estado: "no_configurado", detalle: "Falta configurar SMTP_HOST" };
  }
  try {
    const puerto = Number(env("SMTP_PORT") || "587");
    const transporte = nodemailer.createTransport({
      host: env("SMTP_HOST"),
      port: puerto,
      secure: puerto === 465,
      auth: env("SMTP_USER") ? { user: env("SMTP_USER"), pass: env("SMTP_PASS") } : undefined,
      tls: { rejectUnauthorized: env("SMTP_TLS_INSEGURO") !== "true" },
    });
    const info = await transporte.sendMail({
      from: env("CORREO_REMITENTE") || "RP-TECH <reportes@rptech.test>",
      to: o.para!.trim(),
      cc: env("CORREO_COPIA") || undefined,
      subject: o.asunto,
      text: o.texto,
      html: o.html,
      attachments: [{ filename: o.adjunto.nombre, content: o.adjunto.bytes, contentType: "application/pdf" }],
    });
    return { canal: "correo", destino: o.para!.trim(), estado: "enviado", detalle: info.messageId ?? null };
  } catch (e) {
    return { canal: "correo", destino: o.para, estado: "error", detalle: String((e as Error).message ?? e).slice(0, 500) };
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
