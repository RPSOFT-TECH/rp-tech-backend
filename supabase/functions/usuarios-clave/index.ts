// =========================================================
// Edge Function "usuarios-clave": restablece la contraseña de una cuenta.
// Cambiar la clave de otra persona necesita la clave de servicio, que
// nunca va al navegador; por eso se hace aquí.
//
// Pueden llamarla:
//   - el superadmin, para cualquier cuenta;
//   - el Gerente, solo para cuentas de su empresa que no son superadmin.
// Nadie restablece su propia clave por aquí: para eso está Cambiar contraseña.
//
// supabase.functions.invoke('usuarios-clave', { body: { usuario_id } })
// Respuesta: { password_temporal }. La persona debe cambiarla al entrar
// (perfiles.debe_cambiar_clave) y queda registro en restablecimientos_clave.
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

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
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function claveTemporal(): string {
  const letras = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(12));
  return Array.from(bytes, (b) => letras[b % letras.length]).join("") + "!";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Usa POST" }, 405);

  // 1. Quién llama y con qué roles
  const authorization = req.headers.get("Authorization") ?? "";
  const usuario = createClient(URL_SB, ANON, { global: { headers: { Authorization: authorization } } });
  const { data: { user } } = await usuario.auth.getUser(authorization.replace(/^Bearer /i, ""));
  if (!user) return json({ error: "Inicia sesión" }, 401);
  const [{ data: esSuper }, { data: esGerente }, { data: miEmpresa }] = await Promise.all([
    usuario.rpc("es_superadmin"),
    usuario.rpc("tiene_rol", { p_codigo: "gerente" }),
    usuario.rpc("empresa_actual"),
  ]);
  if (!esSuper && !esGerente) return json({ error: "Solo el superadmin o el Gerente restablecen contraseñas" }, 403);

  // 2. A quién
  let b: { usuario_id?: string } = {};
  try { b = await req.json(); } catch { /* sin cuerpo */ }
  const id = (b.usuario_id ?? "").trim();
  if (!UUID.test(id)) return json({ error: "Indica la cuenta" }, 400);
  if (id === user.id) return json({ error: "Para tu propia contraseña usa Cambiar contraseña" }, 400);

  const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });
  const { data: perfil } = await admin.from("perfiles").select("id, empresa_id, email, activo").eq("id", id).maybeSingle();
  if (!perfil) return json({ error: "La cuenta no existe" }, 404);
  if (!esSuper) {
    if (perfil.empresa_id !== miEmpresa) return json({ error: "Solo puedes restablecer cuentas de tu empresa" }, 403);
    const { data: rolesSuper } = await admin
      .from("usuario_roles").select("id, roles!inner(codigo)")
      .eq("perfil_id", id).eq("roles.codigo", "superadmin").limit(1);
    if ((rolesSuper ?? []).length) return json({ error: "Solo el superadmin restablece la clave de un superadmin" }, 403);
  }

  // 3. Clave temporal y cambio obligatorio al entrar
  const password = claveTemporal();
  const { error } = await admin.auth.admin.updateUserById(id, { password });
  if (error) return json({ error: "No se pudo restablecer: " + error.message }, 400);
  const marca = await admin.from("perfiles").update({ debe_cambiar_clave: true }).eq("id", id);
  if (marca.error) return json({ error: "La clave cambió, pero no se pudo pedir el cambio al entrar: " + marca.error.message }, 500);
  await admin.from("restablecimientos_clave").insert({ empresa_id: perfil.empresa_id, perfil_id: id, restablecido_por: user.id });

  return json({ email: perfil.email, password_temporal: password });
});
