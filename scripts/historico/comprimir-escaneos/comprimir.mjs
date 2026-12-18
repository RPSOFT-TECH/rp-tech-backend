// =========================================================
// Convierte los escaneos PDF del histórico de RP-TECH a páginas WebP
// (el formato del contrato v2), para liberar el Storage.
//
//   npm run ensayo                      (por defecto: no cambia nada)
//   npm run aplicar -- --limite 5       (prueba con 5 reportes)
//   npm run aplicar                     (todos)
//
// Opciones: --aplicar  --limite N  --id <uuid>  --dpi 170  --calidad 75
//           --respaldo <carpeta>  (copia local de cada PDF antes de cambiarlo)
//
// Por cada reporte con escaneo PDF que todavía no se convirtió:
//   1. Descarga el PDF y guarda una copia local (respaldo).
//   2. Dibuja cada página a --dpi y la pasa a WebP (calidad --calidad).
//   3. Comprueba que hay tantas imágenes como páginas tiene el PDF y que
//      cada una se puede abrir.
//   4. Con --aplicar: sube las páginas, llama a historico_escaneo_a_paginas
//      (cambia el reporte en la base) y, si salió bien, borra el PDF.
//      Si algo falla, borra las páginas que subió y deja el PDF como estaba.
// Deja un CSV con talonario, ruta, KB antes, KB después, páginas y resultado.
// =========================================================
import { createHash } from 'node:crypto';
import { mkdirSync, writeFileSync, appendFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { createClient } from '@supabase/supabase-js';
import sharp from 'sharp';

const BUCKET = 'historicos';

function opcion(nombre, porDefecto) {
  const i = process.argv.indexOf(`--${nombre}`);
  return i >= 0 && process.argv[i + 1] && !process.argv[i + 1].startsWith('--') ? process.argv[i + 1] : porDefecto;
}
const APLICAR = process.argv.includes('--aplicar');
const LIMITE = Number(opcion('limite', '0')) || 0;
const SOLO_ID = opcion('id', null);
const DPI = Number(opcion('dpi', '170'));
const CALIDAD = Number(opcion('calidad', '75'));
const RESPALDO = opcion('respaldo', 'respaldo');

const URL = process.env.RPTECH_URL;
const CLAVE = process.env.RPTECH_SERVICE_KEY;
if (!URL || !CLAVE) {
  console.error('Faltan RPTECH_URL o RPTECH_SERVICE_KEY en el archivo .env (ver .env.example).');
  process.exit(1);
}
const sb = createClient(URL, CLAVE, { auth: { persistSession: false } });

const sha256 = (b) => createHash('sha256').update(b).digest('hex');
const kb = (n) => Math.round(n / 1024);

/** Dibuja cada página del PDF como PNG (mismo método que SIREP: el canvas del propio pdfjs). */
async function paginasDelPdf(pdf) {
  const pdfjs = await import('pdfjs-dist/legacy/build/pdf.mjs');
  const doc = await pdfjs.getDocument({ data: new Uint8Array(pdf), useSystemFonts: true, isEvalSupported: false, verbosity: 0 }).promise;
  try {
    const paginas = [];
    for (let n = 1; n <= doc.numPages; n++) {
      const pagina = await doc.getPage(n);
      const viewport = pagina.getViewport({ scale: DPI / 72 });
      const fabrica = doc.canvasFactory;
      const lienzo = fabrica.create(Math.ceil(viewport.width), Math.ceil(viewport.height));
      try {
        await pagina.render({ canvasContext: lienzo.context, viewport }).promise;
        paginas.push(Buffer.from(lienzo.canvas.toBuffer('image/png')));
      } finally {
        fabrica.destroy(lienzo);
        pagina.cleanup();
      }
    }
    return { paginas, total: doc.numPages };
  } finally {
    await doc.destroy();
  }
}

async function reportesPorConvertir() {
  const filas = [];
  for (let desde = 0; ; desde += 500) {
    let q = sb
      .from('reportes_historicos')
      .select('id, empresa_id, numero_talonario, escaneo_ruta')
      .eq('escaneo_tipo', 'application/pdf')
      .is('escaneo_comprimido_en', null)
      .order('importado_en')
      .range(desde, desde + 499);
    if (SOLO_ID) q = q.eq('id', SOLO_ID);
    const { data, error } = await q;
    if (error) throw new Error(`No se pudo leer reportes_historicos: ${error.message}`);
    filas.push(...data);
    if (data.length < 500) break;
  }
  return LIMITE > 0 ? filas.slice(0, LIMITE) : filas;
}

async function enUso(ruta) {
  const a = await sb.from('reportes_historicos').select('id', { count: 'exact', head: true }).eq('escaneo_ruta', ruta);
  const b = await sb.from('reportes_historicos').select('id', { count: 'exact', head: true }).contains('escaneo_paginas_rutas', [ruta]);
  return (a.count ?? 0) + (b.count ?? 0) > 0;
}

async function convertir(r) {
  const { data: blob, error } = await sb.storage.from(BUCKET).download(r.escaneo_ruta);
  if (error || !blob) return { resultado: `error: no se pudo descargar (${error?.message ?? 'sin datos'})` };
  const pdf = Buffer.from(await blob.arrayBuffer());
  if (pdf.subarray(0, 4).toString() !== '%PDF') return { antes: pdf.length, resultado: 'error: el archivo no es un PDF' };

  // Respaldo local antes de tocar nada.
  const copia = join(RESPALDO, r.escaneo_ruta);
  mkdirSync(dirname(copia), { recursive: true });
  writeFileSync(copia, pdf);

  let render;
  try {
    render = await paginasDelPdf(pdf);
  } catch (e) {
    return { antes: pdf.length, resultado: `error: no se pudo abrir el PDF (${e.message})` };
  }
  if (render.total < 1 || render.total > 20) return { antes: pdf.length, resultado: `error: ${render.total} páginas (máximo 20)` };

  const paginas = [];
  for (const png of render.paginas) {
    const webp = await sharp(png).webp({ quality: CALIDAD, effort: 4 }).toBuffer();
    const meta = await sharp(webp).metadata(); // se puede abrir
    if (meta.format !== 'webp' || !meta.width) return { antes: pdf.length, resultado: 'error: una página no quedó como WebP' };
    const huella = sha256(webp);
    paginas.push({ datos: webp, sha256: huella, ruta: `${r.empresa_id}/${huella}.webp` });
  }
  if (paginas.length !== render.total) return { antes: pdf.length, resultado: 'error: faltan páginas' };
  const despues = paginas.reduce((s, p) => s + p.datos.length, 0);

  if (!APLICAR) return { antes: pdf.length, despues, paginas: paginas.length, resultado: 'ensayo' };

  const subidas = [];
  try {
    for (const p of paginas) {
      const { error: e } = await sb.storage.from(BUCKET).upload(p.ruta, p.datos, { contentType: 'image/webp', upsert: true });
      if (e) throw new Error(`subida: ${e.message}`);
      subidas.push(p.ruta);
    }
    const { data: res, error: e } = await sb.rpc('historico_escaneo_a_paginas', {
      p_id: r.id,
      p_rutas: paginas.map((p) => p.ruta),
      p_sha256: paginas.map((p) => p.sha256),
    });
    if (e) throw new Error(`base: ${e.message}`);
    if (!res?.ok) throw new Error(`base: ${res?.motivo ?? 'sin respuesta'}`);
  } catch (e) {
    for (const ruta of subidas) if (!(await enUso(ruta))) await sb.storage.from(BUCKET).remove([ruta]);
    return { antes: pdf.length, despues, paginas: paginas.length, resultado: `error: ${e.message}` };
  }

  // El reporte ya apunta a sus páginas: el PDF se borra si nadie más lo usa.
  if (!(await enUso(r.escaneo_ruta))) {
    const { error: e } = await sb.storage.from(BUCKET).remove([r.escaneo_ruta]);
    if (e) return { antes: pdf.length, despues, paginas: paginas.length, resultado: `convertido (no se pudo borrar el PDF: ${e.message})` };
  }
  return { antes: pdf.length, despues, paginas: paginas.length, resultado: 'convertido' };
}

const reportes = await reportesPorConvertir();
const csv = `resultado-${APLICAR ? 'aplicar' : 'ensayo'}-${new Date().toISOString().replace(/[:.]/g, '-')}.csv`;
writeFileSync(csv, 'talonario,ruta,kb_antes,kb_despues,paginas,resultado\n');
console.log(`${APLICAR ? 'APLICANDO' : 'ENSAYO (no cambia nada)'}: ${reportes.length} reportes con escaneo PDF. ${DPI} dpi, WebP calidad ${CALIDAD}.`);

let antes = 0;
let despues = 0;
let ok = 0;
let errores = 0;
for (const [i, r] of reportes.entries()) {
  const x = await convertir(r);
  const esError = x.resultado.startsWith('error');
  if (esError) errores++;
  else {
    ok++;
    antes += x.antes ?? 0;
    despues += x.despues ?? 0;
  }
  const texto = String(x.resultado).replace(/[",\n]/g, ' ');
  appendFileSync(csv, `${r.numero_talonario ?? ''},${r.escaneo_ruta},${kb(x.antes ?? 0)},${kb(x.despues ?? 0)},${x.paginas ?? ''},"${texto}"\n`);
  console.log(`[${i + 1}/${reportes.length}] ${r.numero_talonario ?? 's/n'}: ${kb(x.antes ?? 0)} KB → ${kb(x.despues ?? 0)} KB (${x.paginas ?? '?'} pág.) ${x.resultado}`);
}

console.log(`\nListos: ${ok}  Con error: ${errores}`);
console.log(`Antes: ${(antes / 1048576).toFixed(1)} MB  Después: ${(despues / 1048576).toFixed(1)} MB  ${APLICAR ? 'Liberado' : 'Se liberaría'}: ${((antes - despues) / 1048576).toFixed(1)} MB`);
console.log(`Detalle: ${csv}${APLICAR ? `  Respaldo de los PDF: ${RESPALDO}/` : ''}`);
