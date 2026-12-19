// Pruebas de la validación del escaneo (contrato v1 y v2).
// deno test supabase/functions/importar-historico/escaneo_test.ts
import { assert, assertEquals } from "jsr:@std/assert@1.0.8";
import { sha256, tipoReal, validarEscaneo } from "./escaneo.ts";

// Encabezados mínimos de cada formato (lo que mira tipoReal).
const WEBP = new Uint8Array([0x52, 0x49, 0x46, 0x46, 0x10, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20]);
const JPEG = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46]);
const PDF = new TextEncoder().encode("%PDF-1.7\n");

const b64 = (d: Uint8Array) => btoa(String.fromCharCode(...d));
const imagen = async (d: Uint8Array, tipo: string) => ({ tipo, sha256: await sha256(d), contenido_base64: b64(d) });

Deno.test("tipoReal reconoce WebP, JPEG y PDF", () => {
  assertEquals(tipoReal(WEBP), "image/webp");
  assertEquals(tipoReal(JPEG), "image/jpeg");
  assertEquals(tipoReal(PDF), "application/pdf");
  assertEquals(tipoReal(new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])), null);
});

Deno.test("v2: dos páginas WebP válidas", async () => {
  const otra = new Uint8Array([...WEBP, 1, 2, 3]);
  const r = await validarEscaneo({ imagenes: [await imagen(WEBP, "image/webp"), await imagen(otra, "image/webp")] });
  assert(r.ok);
  if (r.ok && r.escaneo.version === 2) {
    assertEquals(r.escaneo.paginas.length, 2);
    assertEquals(r.escaneo.paginas[0].extension, "webp");
  } else {
    throw new Error("debía ser v2");
  }
});

Deno.test("v2: rechaza un PDF como página", async () => {
  const r = await validarEscaneo({ imagenes: [await imagen(PDF, "application/pdf")] });
  assert(!r.ok);
  if (!r.ok) assertEquals(r.campos["escaneo.imagenes[0].tipo"], "image/webp o image/jpeg");
});

Deno.test("v2: rechaza un tipo que no coincide con el contenido", async () => {
  const r = await validarEscaneo({ imagenes: [await imagen(JPEG, "image/webp")] });
  assert(!r.ok);
  if (!r.ok) assertEquals(r.campos["escaneo.imagenes[0].tipo"], "no coincide con el contenido del archivo");
});

Deno.test("v2: rechaza una huella que no coincide", async () => {
  const pagina = { ...(await imagen(WEBP, "image/webp")), sha256: "a".repeat(64) };
  const r = await validarEscaneo({ imagenes: [pagina] });
  assert(!r.ok);
  if (!r.ok) assertEquals(r.campos["escaneo.imagenes[0].sha256"], "no coincide con el archivo recibido");
});

Deno.test("v2: de 1 a 20 páginas", async () => {
  const vacia = await validarEscaneo({ imagenes: [] });
  assert(!vacia.ok);
  const p = await imagen(WEBP, "image/webp");
  const muchas = await validarEscaneo({ imagenes: Array.from({ length: 21 }, () => p) });
  assert(!muchas.ok);
});

Deno.test("v2: todas las páginas del mismo tipo", async () => {
  const r = await validarEscaneo({ imagenes: [await imagen(WEBP, "image/webp"), await imagen(JPEG, "image/jpeg")] });
  assert(!r.ok);
  if (!r.ok) assertEquals(r.campos["escaneo.imagenes"], "todas las páginas deben ser del mismo tipo");
});

Deno.test("v1 sigue igual: un PDF con su huella", async () => {
  const r = await validarEscaneo({ ...(await imagen(PDF, "application/pdf")), paginas: 2 });
  assert(r.ok);
  if (r.ok && r.escaneo.version === 1) {
    assertEquals(r.escaneo.archivo.extension, "pdf");
    assertEquals(r.escaneo.paginas, 2);
  } else {
    throw new Error("debía ser v1");
  }
});

Deno.test("v1 no acepta WebP (es solo de v2)", async () => {
  const r = await validarEscaneo(await imagen(WEBP, "image/webp"));
  assert(!r.ok);
});
