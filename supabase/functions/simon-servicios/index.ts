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
//   - Esta función solo llama a simon_servicios (lectura). No agregar aquí
//     otras llamadas: usa la clave de servicio.
//   - La empresa sale del secreto SIMON_EMPRESA_ID, no de la petición.
//   - Sin datos de contacto: solo lo que muestra la pantalla.
//
// GET ?cambios_desde=<ISO 8601 con zona>&despues_de=<numero_orden> (opcionales)
//   Sin cursor: carga inicial. Con cursor: solo lo que cambió después.
// Respuesta 200: { generado_en, servicios, hay_mas, siguiente }
//   - hay_mas = true: pedir de nuevo con `siguiente` (cambios_desde y despues_de).
//   - hay_mas = false: la próxima consulta usa generado_en como cambios_desde.
//   401 clave_invalida   422 cursor_invalido   500 error_interno
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;
const CLAVE_SIMON = Deno.env.get("SIMON_CLAVE") ?? "";
const EMPRESA = Deno.env.get("SIMON_EMPRESA_ID") ?? "";
const POR_PAGINA = 500;
// Fecha y hora ISO 8601 con zona (Z o ±hh:mm), hasta microsegundos como las da Postgres.
const ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d{1,6})?(Z|[+-]\d{2}:\d{2})$/;

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

// Comparación en tiempo constante: no revela cuántos caracteres de la clave acertó quien prueba.
function mismaClave(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return dif === 0 && b.length >= 32;
}

Deno.serve(async (req) => {
  if (req.method !== "GET") return json({ error: "usa_get" }, 405);
  // Primero la clave: sin clave válida no se revela nada, ni si falta configuración.
  if (!mismaClave(req.headers.get("x-simon-clave") ?? "", CLAVE_SIMON)) {
    if (CLAVE_SIMON.length < 32) console.error("simon-servicios: falta SIMON_CLAVE (32+ caracteres)");
    else console.warn("simon-servicios: intento con clave incorrecta");
    return json({ error: "clave_invalida" }, 401);
  }
  if (!EMPRESA) {
    console.error("simon-servicios: falta SIMON_EMPRESA_ID");
    return json({ error: "error_interno" }, 500);
  }

  const parametros = new URL(req.url).searchParams;
  const cursor = parametros.get("cambios_desde");
  const despuesDe = parametros.get("despues_de");
  if ((cursor !== null && !ISO.test(cursor)) || (despuesDe !== null && (cursor === null || despuesDe.length > 40))) {
    return json({ error: "cursor_invalido" }, 422);
  }

  // El instante se toma antes de leer: lo que cambie mientras tanto entra en la próxima consulta.
  const generado_en = new Date().toISOString();
  const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });
  // El cursor va tal cual a la base (con microsegundos): convertirlo con Date los perdería.
  const { data, error } = await admin.rpc("simon_servicios", {
    p_empresa: EMPRESA,
    p_cambios_desde: cursor,
    p_despues_de: despuesDe,
    p_limite: POR_PAGINA + 1,
  });
  if (error) {
    console.error("simon-servicios:", error.message);
    return json({ error: "error_interno" }, 500);
  }
  const filas = (data ?? []) as { numero_orden: string; actualizado_en: string }[];
  const hay_mas = filas.length > POR_PAGINA;
  const servicios = hay_mas ? filas.slice(0, POR_PAGINA) : filas;
  const ultima = servicios[servicios.length - 1];
  return json({
    generado_en,
    servicios,
    hay_mas,
    siguiente: hay_mas && ultima ? { cambios_desde: ultima.actualizado_en, despues_de: ultima.numero_orden } : null,
  });
});
