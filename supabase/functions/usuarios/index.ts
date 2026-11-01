// =========================================================
// Edge Function "usuarios": crea usuarios desde la app.
// Crear un usuario necesita la clave de servicio, que nunca va
// al navegador; por eso se hace aquí.
//
// Pueden llamarla:
//   - el superadmin, para cualquier empresa;
//   - el Gerente, solo para su empresa y sin el rol superadmin.
//
// supabase.functions.invoke('usuarios', { body: {
//   email, nombre_completo, telefono?, password?, empresa_id?,
//   roles: [{ codigo: 'coordinador', desde: '2026-11-01', hasta: '2026-11-30' }]
// } })
// Respuesta: { id, email, password_temporal? }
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

const FECHA = /^\d{4}-\d{2}-\d{2}$/;
const hoyLima = () => new Intl.DateTimeFormat("en-CA", { timeZone: "America/Lima" }).format(new Date());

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
  if (!esSuper && !esGerente) return json({ error: "Solo el superadmin o el Gerente crean usuarios" }, 403);

  // 2. Datos del nuevo usuario
  let b: {
    email?: string; nombre_completo?: string; telefono?: string; password?: string; empresa_id?: string;
    roles?: Array<{ codigo: string; desde?: string; hasta?: string | null }>;
  } = {};
  try { b = await req.json(); } catch { /* sin cuerpo */ }
  const email = (b.email ?? "").trim().toLowerCase();
  const nombre = (b.nombre_completo ?? "").trim();
  const empresa = esSuper ? (b.empresa_id || miEmpresa) : miEmpresa;
  const roles = b.roles ?? [];
  const errores: Record<string, string> = {};
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) errores.email = "Escribe un correo válido";
  if (!nombre) errores.nombre_completo = "Escribe el nombre completo";
  if (b.password && b.password.length < 8) errores.password = "La contraseña debe tener al menos 8 caracteres";
  if (!esSuper && b.empresa_id && b.empresa_id !== miEmpresa) errores.empresa_id = "Solo puedes crear usuarios de tu empresa";
  for (const r of roles) {
    if (!r.codigo) errores.roles = "Cada rol necesita su código";
    if (r.codigo === "superadmin" && !esSuper) errores.roles = "Solo el superadmin asigna el rol superadmin";
    if (r.desde && !FECHA.test(r.desde)) errores.roles = "Fecha de inicio inválida";
    if (r.hasta && (!FECHA.test(r.hasta) || r.hasta < (r.desde ?? hoyLima()))) errores.roles = "La fecha de fin no puede ser anterior a la de inicio";
  }
  if (Object.keys(errores).length) return json({ error: Object.values(errores)[0], errores }, 400);

  const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });
  const { data: rolesBd } = await admin.from("roles").select("id, codigo").in("codigo", roles.map((r) => r.codigo));
  if ((rolesBd ?? []).length !== new Set(roles.map((r) => r.codigo)).size) return json({ error: "Hay un rol que no existe" }, 400);
  const { data: emp } = await admin.from("empresas").select("id").eq("id", empresa).maybeSingle();
  if (!emp) return json({ error: "La empresa no existe" }, 400);

  // 3. Crear el usuario (el trigger crea su perfil con la empresa de app_metadata)
  const password = b.password || claveTemporal();
  const { data: creado, error } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    app_metadata: { empresa_id: empresa },
    user_metadata: { nombre_completo: nombre, telefono: b.telefono ?? null },
  });
  if (error || !creado.user) {
    const m = /already|registered|exists/i.test(error?.message ?? "") ? "Ya existe un usuario con ese correo" : (error?.message ?? "No se pudo crear el usuario");
    return json({ error: m }, 400);
  }

  // 4. Roles con vigencia, registrando quién los asignó
  if (roles.length) {
    const filas = roles.map((r) => ({
      perfil_id: creado.user!.id,
      empresa_id: empresa,
      rol_id: rolesBd!.find((x) => x.codigo === r.codigo)!.id,
      desde: r.desde || hoyLima(),
      hasta: r.hasta || null,
      asignado_por: user.id,
    }));
    const { error: e2 } = await admin.from("usuario_roles").insert(filas);
    if (e2) {
      await admin.auth.admin.deleteUser(creado.user.id); // no dejar un usuario a medias
      return json({ error: "No se pudieron asignar los roles: " + e2.message }, 400);
    }
  }

  return json({ id: creado.user.id, email, password_temporal: b.password ? undefined : password });
});
