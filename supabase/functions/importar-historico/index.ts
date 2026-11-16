// =========================================================
// Edge Function "importar-historico" (RPT-S3-T04)
// SIREP envía aquí cada reporte en papel ya revisado en su
// bandeja. Contrato: docs/contrato-historico.md (versión 1).
//
// Seguridad:
//   - SIREP no tiene usuario de RP-TECH, por eso esta función va
//     con verify_jwt = false (config.toml) y se protege con una
//     clave propia en la cabecera x-sirep-clave. Nunca se usa la
//     clave de servicio de RP-TECH fuera de este servidor.
//   - La empresa sale del secreto SIREP_EMPRESA_ID, no del JSON.
//   - El escaneo se comprueba con su SHA-256 antes de guardarlo.
//
// POST con JSON (ver contrato). Respuestas:
//   201 { id, resultado: "creado" }      200 { id, resultado: "ya_existia" }
//   401 clave_invalida  409 talonario_duplicado  413 escaneo_muy_grande
//   422 datos_invalidos { campos }       500 error_interno
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;
const CLAVE_SIREP = Deno.env.get("SIREP_CLAVE") ?? "";
const EMPRESA = Deno.env.get("SIREP_EMPRESA_ID") ?? "";

// 10 MB por petición (el escaneo en base64 ocupa ~33 % más que el archivo).
const MAX_PETICION = 10 * 1024 * 1024;
const TIPOS: Record<string, string> = { "application/pdf": "pdf", "image/jpeg": "jpg", "image/png": "png" };

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { "Content-Type": "application/json" } });

// Comparación en tiempo constante: no revela cuántos caracteres de la clave acertó quien prueba.
function mismaClave(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return dif === 0 && b.length > 0;
}

function desdeBase64(texto: string): Uint8Array | null {
  try {
    const limpio = texto.replace(/^data:[^,]*,/, "").replace(/\s/g, "");
    const bin = atob(limpio);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

async function sha256(datos: Uint8Array): Promise<string> {
  const h = new Uint8Array(await crypto.subtle.digest("SHA-256", datos));
  return Array.from(h, (b) => b.toString(16).padStart(2, "0")).join("");
}

// Los primeros bytes dicen qué es el archivo; no se confía solo en el tipo declarado.
function tipoReal(d: Uint8Array): string | null {
  if (d[0] === 0x25 && d[1] === 0x50 && d[2] === 0x44 && d[3] === 0x46) return "application/pdf"; // %PDF
  if (d[0] === 0xff && d[1] === 0xd8 && d[2] === 0xff) return "image/jpeg";
  if (d[0] === 0x89 && d[1] === 0x50 && d[2] === 0x4e && d[3] === 0x47) return "image/png";
  return null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ codigo: "metodo_no_permitido" }, 405);

  if (!CLAVE_SIREP || !EMPRESA) {
    console.error("Faltan los secretos SIREP_CLAVE o SIREP_EMPRESA_ID");
    return json({ codigo: "error_interno" }, 500);
  }
  if (!mismaClave(req.headers.get("x-sirep-clave") ?? "", CLAVE_SIREP)) {
    return json({ codigo: "clave_invalida" }, 401);
  }

  const largo = Number(req.headers.get("content-length") ?? "0");
  if (largo > MAX_PETICION) return json({ codigo: "escaneo_muy_grande" }, 413);
  const crudo = new Uint8Array(await req.arrayBuffer());
  if (crudo.length > MAX_PETICION) return json({ codigo: "escaneo_muy_grande" }, 413);

  let datos: Record<string, unknown>;
  try {
    datos = JSON.parse(new TextDecoder().decode(crudo));
    if (!datos || typeof datos !== "object" || Array.isArray(datos)) throw new Error();
  } catch {
    return json({ codigo: "datos_invalidos", campos: { cuerpo: "JSON no válido" } }, 422);
  }

  // ---- Escaneo ----
  const esc = (datos.escaneo ?? {}) as Record<string, unknown>;
  const campos: Record<string, string> = {};
  const tipo = String(esc.tipo ?? "");
  const huella = String(esc.sha256 ?? "").toLowerCase();
  if (!TIPOS[tipo]) campos["escaneo.tipo"] = "application/pdf, image/jpeg o image/png";
  if (!/^[0-9a-f]{64}$/.test(huella)) campos["escaneo.sha256"] = "64 caracteres hexadecimales";
  const archivo = typeof esc.contenido_base64 === "string" ? desdeBase64(esc.contenido_base64) : null;
  if (!archivo || archivo.length === 0) campos["escaneo.contenido_base64"] = "obligatorio, en base64";
  if (archivo && TIPOS[tipo] && tipoReal(archivo) !== tipo) campos["escaneo.tipo"] = "no coincide con el contenido del archivo";
  if (archivo && campos["escaneo.sha256"] === undefined && (await sha256(archivo)) !== huella) {
    campos["escaneo.sha256"] = "no coincide con el archivo recibido";
  }
  if (Object.keys(campos).length) return json({ codigo: "datos_invalidos", campos }, 422);

  const sb = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });

  // Ruta por contenido: el mismo archivo siempre cae en el mismo lugar,
  // así un reenvío no deja copias sueltas.
  const ruta = `${EMPRESA}/${huella}.${TIPOS[tipo]}`;
  const { error: errSubida } = await sb.storage.from("historicos").upload(ruta, archivo!, { contentType: tipo, upsert: true });
  if (errSubida) {
    console.error("Subida del escaneo:", errSubida.message);
    return json({ codigo: "error_interno" }, 500);
  }

  // El escaneo viaja aparte; a la base van sus datos planos.
  const { escaneo: _omitido, ...resto } = datos;
  const { data: res, error } = await sb.rpc("importar_historico", {
    p_empresa: EMPRESA,
    p_datos: { ...resto, escaneo_sha256: huella, escaneo_tipo: tipo, escaneo_paginas: esc.paginas ?? null },
    p_escaneo_ruta: ruta,
  });
  if (error || !res) {
    console.error("importar_historico:", error?.message);
    return json({ codigo: "error_interno" }, 500);
  }

  const r = res as { resultado: string; id?: string; codigo?: string; motivo?: string; campos?: unknown };
  if (r.resultado === "creado") return json({ id: r.id, resultado: "creado" }, 201);
  if (r.resultado === "ya_existia") return json({ id: r.id, resultado: "ya_existia" }, 200);

  // Rechazado: si ningún reporte usa ese escaneo, se borra para no dejar archivos sueltos.
  const { count } = await sb.from("reportes_historicos").select("id", { count: "exact", head: true }).eq("escaneo_ruta", ruta);
  if (!count) await sb.storage.from("historicos").remove([ruta]).catch(() => undefined);

  if (r.codigo === "talonario_duplicado") return json({ codigo: r.codigo, motivo: r.motivo }, 409);
  if (r.codigo === "datos_invalidos") return json({ codigo: r.codigo, campos: r.campos }, 422);
  console.error("importar_historico devolvió:", r);
  return json({ codigo: "error_interno" }, 500);
});
