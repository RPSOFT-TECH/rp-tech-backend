// =========================================================
// Edge Function "importar-historico" (RPT-S3-T04)
// SIREP envía aquí cada reporte en papel ya revisado en su
// bandeja. Contrato: docs/contrato-historico.md (versiones 1 y 2).
//
// Seguridad:
//   - SIREP no tiene usuario de RP-TECH, por eso esta función va
//     con verify_jwt = false (config.toml) y se protege con una
//     clave propia en la cabecera x-sirep-clave. Nunca se usa la
//     clave de servicio de RP-TECH fuera de este servidor.
//   - La empresa sale del secreto SIREP_EMPRESA_ID, no del JSON.
//   - Cada archivo se comprueba con su SHA-256 y sus primeros bytes
//     antes de guardarlo.
//
// Escaneo (escaneo.ts):
//   v1: un archivo (PDF, JPG o PNG) en escaneo.contenido_base64.
//   v2: una imagen por página (WebP o JPEG) en escaneo.imagenes.
//
// Un reenvío (mismo sirep_id) responde "ya_existia" sin subir nada,
// para no pisar ni duplicar archivos en Storage.
//
// POST con JSON (ver contrato). Respuestas:
//   201 { id, resultado: "creado" }      200 { id, resultado: "ya_existia" }
//   401 clave_invalida  409 talonario_duplicado  413 escaneo_muy_grande
//   422 datos_invalidos { campos }       500 error_interno
// =========================================================
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.117.3";
import { type Archivo, validarEscaneo } from "./escaneo.ts";

const URL_SB = Deno.env.get("SUPABASE_URL")!;
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;
const CLAVE_SIREP = Deno.env.get("SIREP_CLAVE") ?? "";
const EMPRESA = Deno.env.get("SIREP_EMPRESA_ID") ?? "";
const BUCKET = "historicos";

// 10 MB por petición (el escaneo en base64 ocupa ~33 % más que el archivo).
const MAX_PETICION = 10 * 1024 * 1024;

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

// Ruta por contenido: el mismo archivo siempre cae en el mismo lugar.
const rutaDe = (a: Archivo) => `${EMPRESA}/${a.sha256}.${a.extension}`;

// Borra los archivos subidos que ningún reporte usa (envío rechazado).
async function limpiar(sb: SupabaseClient, rutas: string[]) {
  for (const ruta of rutas) {
    const { count: porRuta } = await sb.from("reportes_historicos").select("id", { count: "exact", head: true }).eq("escaneo_ruta", ruta);
    const { count: porPagina } = await sb
      .from("reportes_historicos")
      .select("id", { count: "exact", head: true })
      .contains("escaneo_paginas_rutas", [ruta]);
    if (!porRuta && !porPagina) await sb.storage.from(BUCKET).remove([ruta]).catch(() => undefined);
  }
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

  const sb = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });

  // Reenvío: el mismo sirep_id ya está guardado. No se sube nada.
  const sirepId = typeof datos.sirep_id === "string" ? datos.sirep_id.trim() : "";
  if (sirepId) {
    const { data: previo, error: errPrevio } = await sb
      .from("reportes_historicos")
      .select("id")
      .eq("empresa_id", EMPRESA)
      .eq("sirep_id", sirepId)
      .maybeSingle();
    if (errPrevio) {
      console.error("Consulta de reenvío:", errPrevio.message);
      return json({ codigo: "error_interno" }, 500);
    }
    if (previo) return json({ id: previo.id, resultado: "ya_existia" }, 200);
  }

  const validado = await validarEscaneo(datos.escaneo);
  if (!validado.ok) return json({ codigo: "datos_invalidos", campos: validado.campos }, 422);
  const escaneo = validado.escaneo;

  // Archivos a guardar: uno (v1) o uno por página (v2).
  const archivos = escaneo.version === 1 ? [escaneo.archivo] : escaneo.paginas;
  const rutas = archivos.map(rutaDe);
  for (let i = 0; i < archivos.length; i++) {
    const { error: errSubida } = await sb.storage.from(BUCKET).upload(rutas[i], archivos[i].datos, {
      contentType: archivos[i].tipo,
      upsert: true,
    });
    if (errSubida) {
      console.error("Subida del escaneo:", errSubida.message);
      await limpiar(sb, rutas.slice(0, i));
      return json({ codigo: "error_interno" }, 500);
    }
  }

  // El escaneo viaja aparte; a la base van sus datos planos.
  const { escaneo: _omitido, ...resto } = datos;
  const { data: res, error } = escaneo.version === 1
    ? await sb.rpc("importar_historico", {
      p_empresa: EMPRESA,
      p_datos: {
        ...resto,
        escaneo_sha256: escaneo.archivo.sha256,
        escaneo_tipo: escaneo.archivo.tipo,
        escaneo_paginas: escaneo.paginas,
      },
      p_escaneo_ruta: rutas[0],
    })
    : await sb.rpc("importar_historico_paginas", {
      p_empresa: EMPRESA,
      p_datos: resto,
      p_rutas: rutas,
      p_sha256: escaneo.paginas.map((p) => p.sha256),
      p_tipo: escaneo.paginas[0].tipo,
    });
  if (error || !res) {
    console.error("importar_historico:", error?.message);
    await limpiar(sb, rutas);
    return json({ codigo: "error_interno" }, 500);
  }

  const r = res as { resultado: string; id?: string; codigo?: string; motivo?: string; campos?: unknown };
  if (r.resultado === "creado") return json({ id: r.id, resultado: "creado" }, 201);
  if (r.resultado === "ya_existia") return json({ id: r.id, resultado: "ya_existia" }, 200);

  // Rechazado: si ningún reporte usa esos archivos, se borran para no dejar sueltos.
  await limpiar(sb, rutas);

  if (r.codigo === "talonario_duplicado") return json({ codigo: r.codigo, motivo: r.motivo }, 409);
  if (r.codigo === "datos_invalidos") return json({ codigo: r.codigo, campos: r.campos }, 422);
  console.error("importar_historico devolvió:", r);
  return json({ codigo: "error_interno" }, 500);
});
