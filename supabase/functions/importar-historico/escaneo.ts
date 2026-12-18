// Validación del escaneo que manda SIREP (docs/contrato-historico.md).
//   v1: escaneo = { tipo, sha256, paginas?, contenido_base64 }  (un archivo: PDF, JPG o PNG)
//   v2: escaneo = { imagenes: [{ tipo, sha256, contenido_base64 }, ...] }  (una imagen por página)
// Sin red ni base de datos: se prueba sola (escaneo_test.ts).

export const TIPOS_V1: Record<string, string> = { "application/pdf": "pdf", "image/jpeg": "jpg", "image/png": "png" };
export const TIPOS_V2: Record<string, string> = { "image/webp": "webp", "image/jpeg": "jpg" };
export const MAX_PAGINAS = 20;

export interface Archivo {
  tipo: string;
  extension: string;
  sha256: string;
  datos: Uint8Array;
}

export type Escaneo =
  | { version: 1; archivo: Archivo; paginas: number | null }
  | { version: 2; paginas: Archivo[] };

export type ResultadoEscaneo = { ok: true; escaneo: Escaneo } | { ok: false; campos: Record<string, string> };

export function desdeBase64(texto: string): Uint8Array | null {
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

export async function sha256(datos: Uint8Array): Promise<string> {
  const h = new Uint8Array(await crypto.subtle.digest("SHA-256", datos));
  return Array.from(h, (b) => b.toString(16).padStart(2, "0")).join("");
}

// Los primeros bytes dicen qué es el archivo; no se confía solo en el tipo declarado.
export function tipoReal(d: Uint8Array): string | null {
  if (d[0] === 0x25 && d[1] === 0x50 && d[2] === 0x44 && d[3] === 0x46) return "application/pdf"; // %PDF
  if (d[0] === 0xff && d[1] === 0xd8 && d[2] === 0xff) return "image/jpeg";
  if (d[0] === 0x89 && d[1] === 0x50 && d[2] === 0x4e && d[3] === 0x47) return "image/png";
  // RIFF....WEBP
  if (
    d[0] === 0x52 && d[1] === 0x49 && d[2] === 0x46 && d[3] === 0x46 &&
    d[8] === 0x57 && d[9] === 0x45 && d[10] === 0x42 && d[11] === 0x50
  ) return "image/webp";
  return null;
}

async function validarArchivo(
  obj: Record<string, unknown>,
  tipos: Record<string, string>,
  prefijo: string,
  campos: Record<string, string>,
): Promise<Archivo | null> {
  const tipo = String(obj.tipo ?? "");
  const huella = String(obj.sha256 ?? "").toLowerCase();
  const antes = Object.keys(campos).length;
  if (!tipos[tipo]) campos[`${prefijo}.tipo`] = Object.keys(tipos).join(" o ");
  if (!/^[0-9a-f]{64}$/.test(huella)) campos[`${prefijo}.sha256`] = "64 caracteres hexadecimales";
  const datos = typeof obj.contenido_base64 === "string" ? desdeBase64(obj.contenido_base64) : null;
  if (!datos || datos.length === 0) campos[`${prefijo}.contenido_base64`] = "obligatorio, en base64";
  if (datos && datos.length > 0 && tipos[tipo] && tipoReal(datos) !== tipo) {
    campos[`${prefijo}.tipo`] = "no coincide con el contenido del archivo";
  }
  if (datos && datos.length > 0 && campos[`${prefijo}.sha256`] === undefined && (await sha256(datos)) !== huella) {
    campos[`${prefijo}.sha256`] = "no coincide con el archivo recibido";
  }
  if (Object.keys(campos).length > antes || !datos) return null;
  return { tipo, extension: tipos[tipo], sha256: huella, datos };
}

/** Valida el escaneo del envío (v1 o v2) sin tocar Storage ni la base. */
export async function validarEscaneo(valor: unknown): Promise<ResultadoEscaneo> {
  const esc = (valor && typeof valor === "object" && !Array.isArray(valor) ? valor : {}) as Record<string, unknown>;
  const campos: Record<string, string> = {};

  if (esc.imagenes !== undefined) {
    if (!Array.isArray(esc.imagenes) || esc.imagenes.length === 0 || esc.imagenes.length > MAX_PAGINAS) {
      return { ok: false, campos: { "escaneo.imagenes": `de 1 a ${MAX_PAGINAS} páginas` } };
    }
    const paginas: Archivo[] = [];
    for (let i = 0; i < esc.imagenes.length; i++) {
      const item = esc.imagenes[i];
      const obj = (item && typeof item === "object" ? item : {}) as Record<string, unknown>;
      const archivo = await validarArchivo(obj, TIPOS_V2, `escaneo.imagenes[${i}]`, campos);
      if (archivo) paginas.push(archivo);
    }
    if (Object.keys(campos).length) return { ok: false, campos };
    // Todas las páginas del mismo tipo: el reporte guarda un solo escaneo_tipo.
    if (new Set(paginas.map((p) => p.tipo)).size > 1) {
      return { ok: false, campos: { "escaneo.imagenes": "todas las páginas deben ser del mismo tipo" } };
    }
    return { ok: true, escaneo: { version: 2, paginas } };
  }

  const archivo = await validarArchivo(esc, TIPOS_V1, "escaneo", campos);
  if (!archivo) return { ok: false, campos };
  const paginas = typeof esc.paginas === "number" ? esc.paginas : null;
  return { ok: true, escaneo: { version: 1, archivo, paginas } };
}
