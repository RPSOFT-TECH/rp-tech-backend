// =========================================================
// Edge Function "simon-servicios"
// Entrega a SIMON (pantalla informativa de Soporte Técnico) los servicios
// de RP-TECH para su vista "Servicios de hoy". Solo lectura.
// Contrato: docs/contrato-simon.md
//
// Seguridad:
//   - SIMON no tiene usuario de RP-TECH: va con verify_jwt = false
//     (config.toml) y se protege con la clave propia SIMON_CLAVE en la
//     cabecera x-simon-clave. La clave de servicio nunca sale de aquí.
//   - La empresa sale del secreto SIMON_EMPRESA_ID, no de la petición.
//   - Sin datos de contacto: solo lo que muestra la pantalla.
//
// GET ?cambios_desde=<ISO 8601> (opcional)
//   Sin cursor: carga inicial (servicios abiertos y cerrados/anulados del
//   último día). Con cursor: solo lo que cambió desde ese instante, para
//   gastar poca transferencia aunque SIMON consulte cada pocos segundos.
// Respuesta 200: { generado_en, servicios: [...] }
//   401 clave_invalida   422 cursor_invalido   500 error_interno
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;
const CLAVE_SIMON = Deno.env.get("SIMON_CLAVE") ?? "";
const EMPRESA = Deno.env.get("SIMON_EMPRESA_ID") ?? "";

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

// Comparación en tiempo constante: no revela cuántos caracteres de la clave acertó quien prueba.
function mismaClave(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return dif === 0 && b.length > 0;
}

Deno.serve(async (req) => {
  if (req.method !== "GET") return json({ error: "usa_get" }, 405);
  if (!CLAVE_SIMON || CLAVE_SIMON.length < 32 || !EMPRESA) {
    console.error("simon-servicios: faltan SIMON_CLAVE (32+ caracteres) o SIMON_EMPRESA_ID");
    return json({ error: "error_interno" }, 500);
  }
  if (!mismaClave(req.headers.get("x-simon-clave") ?? "", CLAVE_SIMON)) return json({ error: "clave_invalida" }, 401);

  const cursor = new URL(req.url).searchParams.get("cambios_desde");
  if (cursor !== null && Number.isNaN(Date.parse(cursor))) return json({ error: "cursor_invalido" }, 422);

  // El instante se toma antes de leer: lo que cambie mientras tanto entra en la próxima consulta.
  const generado_en = new Date().toISOString();
  const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });
  const { data, error } = await admin.rpc("simon_servicios", {
    p_empresa: EMPRESA,
    p_cambios_desde: cursor ? new Date(cursor).toISOString() : null,
  });
  if (error) {
    console.error("simon-servicios:", error.message);
    return json({ error: "error_interno" }, 500);
  }
  return json({ generado_en, servicios: data ?? [] });
});
