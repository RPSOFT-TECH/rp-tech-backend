// =========================================================
// Edge Function "correo-prueba"
// Envía un correo de prueba con el servidor guardado de la empresa
// para comprobar usuario, contraseña y puerto antes de usarlo.
//
// Llamada desde la app (Gerente o superadmin):
//   supabase.functions.invoke('correo-prueba', { body: { empresa_id, para: 'opcional@correo' } })
// Respuesta: { canal, destino, estado, detalle, origen }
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

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Usa POST" }, 405);

  const authorization = req.headers.get("Authorization") ?? "";
  const usuario = createClient(URL_SB, ANON, { global: { headers: { Authorization: authorization } } });
  const { data: { user } } = await usuario.auth.getUser(authorization.replace(/^Bearer /i, ""));
  if (!user) return json({ error: "Inicia sesión" }, 401);

  let cuerpo: { empresa_id?: string; para?: string } = {};
  try { cuerpo = await req.json(); } catch { /* sin cuerpo */ }
  if (!cuerpo.empresa_id) return json({ error: "Falta empresa_id" }, 400);
  const para = (cuerpo.para || user.email || "").trim();
  if (!correoValido(para)) return json({ error: "Indica un correo válido para la prueba" }, 400);

  const { data: puede } = await usuario.rpc("puede_configurar_correo", { p_empresa: cuerpo.empresa_id });
  if (!puede) return json({ error: "Solo el Gerente prueba el correo de su empresa" }, 403);

  const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });
  const [{ data: smtp }, { data: empresa }] = await Promise.all([
    admin.rpc("correo_config_envio", { p_empresa: cuerpo.empresa_id }),
    admin.from("empresas").select("nombre").eq("id", cuerpo.empresa_id).single(),
  ]);
  const config = elegirConfig(smtp);
  const nombre = empresa?.nombre ?? "RP-TECH";
  const resultado = await enviarCorreo({
    config,
    para,
    sinCopia: true,
    asunto: `${nombre} · Correo de prueba`,
    texto: `Este es un correo de prueba de ${nombre}.\n\nSi lo recibes, los reportes técnicos se enviarán correctamente a los clientes.`,
    html: `<p>Este es un correo de prueba de <b>${nombre}</b>.</p><p>Si lo recibes, los reportes técnicos se enviarán correctamente a los clientes.</p>`,
  });
  return json({ ...resultado, origen: config?.origen ?? null });
});
