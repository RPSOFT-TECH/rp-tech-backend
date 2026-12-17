// Arma el PDF del reporte técnico con el formato del reporte físico de la empresa:
// página 1 = el formulario (tamaño carta, mismos campos y casillas, firmas abajo);
// página 2 en adelante = anexo con fotos y el texto que no entró en los recuadros.
// Recibe los datos ya leídos de la base y las imágenes ya descargadas.
import { PDFDocument, PDFFont, PDFImage, PDFPage, rgb, RGB, StandardFonts } from "npm:pdf-lib@1.17.1";

export interface DatosPdf {
  empresa: { nombre: string; ruc: string | null; parametros: Record<string, any> };
  reporte: Record<string, any>;
  caso: Record<string, any>;
  repuestos: Array<Record<string, any>>;
  fotosIngreso: Uint8Array[];
  fotosSalida: Uint8Array[];
  firmaOperador: Uint8Array | null;
  firmaCliente: Uint8Array | null;
  logo: Uint8Array | null;
  // Franja de logos de marcas (izquierda y, si hay, derecha del logo).
  marcas?: Uint8Array[];
}

const TINTA = rgb(0.11, 0.11, 0.14);
const VALOR = rgb(0.07, 0.13, 0.25);
const GRIS = rgb(0.38, 0.38, 0.44);
const BORDE = rgb(0.42, 0.42, 0.47);
const RAYA = rgb(0.86, 0.86, 0.89);
const ROJO = rgb(0.75, 0.22, 0.17);
const BLANCO = rgb(1, 1, 1);

const ETQ: Record<string, Record<string, string>> = {
  estado_equipo: { operativo: "Operativo", inoperativo: "Inoperativo" },
  limpieza: { limpio: "Limpio", sucio: "Sucio" },
  estado_cabezales: { bueno: "Bueno", regular: "Regular", malo: "Malo" },
  sistema_proteccion: { estabilizador: "Estabilizador", ups: "UPS", otro: "Otro" },
  tipo: { venta: "Venta", descarte: "Descarte", garantia: "Garantía" },
  resultado: { resuelto: "Resuelto", parcial: "Parcial", pendiente: "Pendiente" },
};

// Las fuentes estándar solo tienen el juego WinAnsi: se reemplaza lo demás.
const EXTRA = "€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ";
export function limpiar(t: unknown): string {
  return String(t ?? "")
    .replace(/\r/g, "")
    .replace(/\t/g, "  ")
    .split("")
    .map((c) => (c === "\n" || (c.charCodeAt(0) >= 32 && c.charCodeAt(0) <= 255) || EXTRA.includes(c) ? c : ""))
    .join("");
}

const TZ = "America/Lima";
const fecha = (iso?: string | null) => {
  if (!iso) return "";
  const [a, m, d] = iso.slice(0, 10).split("-");
  return `${d}/${m}/${a}`;
};
// La hora llega como "HH:MM[:SS]" o como fecha completa.
const hora = (t?: string | null) => {
  if (!t) return "";
  if (/^\d{2}:\d{2}/.test(t)) return t.slice(0, 5);
  return new Intl.DateTimeFormat("es-PE", { timeZone: TZ, hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(t));
};
const txt = (x: unknown) => (x === null || x === undefined ? "" : String(x).trim());
const lista = (x: unknown): string => (Array.isArray(x) ? x.filter(Boolean).join(" · ") : txt(x));

function color(hex: unknown, defecto: RGB): RGB {
  const m = /^#?([0-9a-f]{6})$/i.exec(txt(hex));
  if (!m) return defecto;
  const n = parseInt(m[1], 16);
  return rgb(((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255);
}

async function incrustar(doc: PDFDocument, bytes: Uint8Array | null | undefined): Promise<PDFImage | null> {
  if (!bytes || bytes.length < 4) return null;
  try {
    // PNG empieza con 0x89 'P' 'N' 'G'; JPEG con 0xFF 0xD8.
    if (bytes[0] === 0x89 && bytes[1] === 0x50) return await doc.embedPng(bytes);
    if (bytes[0] === 0xff && bytes[1] === 0xd8) return await doc.embedJpg(bytes);
  } catch { /* imagen dañada: se omite */ }
  return null;
}

// Dibuja en coordenadas "desde arriba" (como se lee el formulario).
class Hoja {
  readonly W = 612;
  readonly H = 792;
  readonly M = 30;
  pagina!: PDFPage;
  constructor(public doc: PDFDocument, public f: PDFFont, public fb: PDFFont, public fi: PDFFont, public acento: RGB, public oscuro: RGB) {}
  nueva() { this.pagina = this.doc.addPage([this.W, this.H]); return this.pagina; }
  Y(top: number) { return this.H - top; }

  texto(t: string, x: number, base: number, tam: number, fuente = this.f, c = TINTA) {
    const limpio = limpiar(t);
    if (limpio) this.pagina.drawText(limpio, { x, y: this.Y(base), size: tam, font: fuente, color: c });
  }
  ancho(t: string, tam: number, fuente = this.f) { return fuente.widthOfTextAtSize(limpiar(t), tam); }

  // Texto en una línea que se achica hasta 6.5 pt y, si aún no entra, se corta con "…".
  ajustado(t: string, x: number, base: number, max: number, tam = 9.5, fuente = this.fb, c = VALOR) {
    let s = limpiar(t), z = tam;
    while (z > 6.5 && fuente.widthOfTextAtSize(s, z) > max) z -= 0.5;
    while (s.length > 1 && fuente.widthOfTextAtSize(s, z) > max) s = s.slice(0, -2) + "…";
    this.texto(s, x, base, z, fuente, c);
  }

  caja(x: number, top: number, w: number, h: number, r = 6, borde = BORDE, relleno?: RGB) {
    r = Math.min(r, h / 2, w / 2);
    const d = `M ${r} 0 H ${w - r} Q ${w} 0 ${w} ${r} V ${h - r} Q ${w} ${h} ${w - r} ${h} H ${r} Q 0 ${h} 0 ${h - r} V ${r} Q 0 0 ${r} 0 Z`;
    this.pagina.drawSvgPath(d, { x, y: this.Y(top), borderColor: borde, borderWidth: 0.8, color: relleno });
  }

  etiqueta(t: string, x: number, base: number, tam = 8) {
    this.texto(t.toUpperCase(), x, base, tam, this.fi, TINTA);
    return this.ancho(t.toUpperCase(), tam, this.fi);
  }

  // ETIQUETA: [ valor ]  — una fila del formulario.
  campo(etq: string, valor: string, x: number, top: number, w: number, h = 17) {
    const lw = this.etiqueta(etq + ":", x, top + h / 2 + 3);
    const bx = x + lw + 5;
    this.caja(bx, top, w - lw - 5, h, 7);
    this.ajustado(valor, bx + 7, top + h / 2 + 3.3, w - lw - 19);
  }

  casilla(etq: string, marcada: boolean, x: number, top: number): number {
    this.texto(etq, x, top + 8, 8, this.fi);
    const cx = x + this.ancho(etq, 8, this.fi) + 4;
    this.caja(cx, top, 10, 10, 2.5);
    if (marcada) {
      const p = this.pagina, y0 = this.Y(top);
      p.drawLine({ start: { x: cx + 2.2, y: y0 - 2.2 }, end: { x: cx + 7.8, y: y0 - 7.8 }, thickness: 1.4, color: VALOR });
      p.drawLine({ start: { x: cx + 7.8, y: y0 - 2.2 }, end: { x: cx + 2.2, y: y0 - 7.8 }, thickness: 1.4, color: VALOR });
    }
    return cx + 10 + 9;
  }

  envolver(texto: string, fuente: PDFFont, tam: number, max: number): string[] {
    const lineas: string[] = [];
    for (const parrafo of limpiar(texto).split("\n")) {
      let actual = "";
      for (const palabra of parrafo.split(" ")) {
        const prueba = actual ? actual + " " + palabra : palabra;
        if (fuente.widthOfTextAtSize(prueba, tam) <= max) { actual = prueba; continue; }
        if (actual) lineas.push(actual);
        let resto = palabra;
        while (fuente.widthOfTextAtSize(resto, tam) > max) {
          let i = resto.length;
          while (i > 1 && fuente.widthOfTextAtSize(resto.slice(0, i), tam) > max) i--;
          lineas.push(resto.slice(0, i));
          resto = resto.slice(i);
        }
        actual = resto;
      }
      lineas.push(actual);
    }
    return lineas;
  }

  // Recuadro grande con renglones (Procedimiento, Conclusión...). Devuelve true si el texto no entró.
  recuadro(etq: string, valor: string, top: number, h: number): boolean {
    const x = this.M, w = this.W - this.M * 2, col = 112, interlinea = 13.5;
    this.caja(x, top, w, h, 9);
    this.etiqueta(etq, x + 9, top + 15, 8.5);
    const xt = x + col, wt = w - col - 10;
    const renglones = Math.max(1, Math.floor((h - 8) / interlinea));
    for (let i = 1; i <= renglones; i++) {
      const yb = top + 4 + i * interlinea;
      if (yb < top + h - 3) this.pagina.drawLine({ start: { x: xt, y: this.Y(yb + 2) }, end: { x: x + w - 10, y: this.Y(yb + 2) }, thickness: 0.4, color: RAYA });
    }
    let tam = 9.5, lineas = this.envolver(valor, this.f, tam, wt);
    while (lineas.length > renglones && tam > 7.5) { tam -= 0.5; lineas = this.envolver(valor, this.f, tam, wt); }
    let corto = false;
    if (lineas.length > renglones) {
      corto = true;
      lineas = lineas.slice(0, renglones);
      lineas[renglones - 1] = (lineas[renglones - 1] + " … (continúa en el anexo)").slice(-200);
      while (this.ancho(lineas[renglones - 1], tam) > wt) lineas[renglones - 1] = "…" + lineas[renglones - 1].slice(2);
    }
    lineas.forEach((l, i) => this.texto(l, xt, top + 4 + (i + 1) * interlinea, tam, this.f, VALOR));
    return corto;
  }

  franjaSuperior() {
    this.pagina.drawRectangle({ x: 0, y: this.Y(16), width: this.W, height: 16, color: this.oscuro });
    this.pagina.drawRectangle({ x: 0, y: this.Y(20), width: this.W, height: 4, color: this.acento });
  }

  pie(P: Record<string, any>, nombre: string, numero: string, pagina: number, total: number) {
    const alto = 52;
    this.pagina.drawRectangle({ x: 0, y: 0, width: this.W, height: alto, color: this.oscuro });
    this.pagina.drawRectangle({ x: 0, y: alto, width: this.W, height: 3, color: this.acento });
    const pdf = P.pdf ?? {};
    const filas = [lista(pdf.telefonos), lista(pdf.correos), txt(pdf.direccion)].filter(Boolean);
    if (!filas.length) filas.push(nombre);
    filas.slice(0, 3).forEach((l, i) => this.ajustado(l, this.M, this.H - alto + 14 + i * 12, 380, 8, this.f, BLANCO));
    const redes = lista(pdf.redes);
    if (redes) {
      const z = 9;
      const w = Math.min(this.ancho(redes, z, this.fb), 190);
      this.ajustado(redes, this.W - this.M - w, this.H - alto + 20, 190, z, this.fb, BLANCO);
    }
    const pag = `Reporte ${numero} · Página ${pagina} de ${total}`;
    this.texto(pag, this.W - this.M - this.ancho(pag, 7), this.H - 12, 7, this.f, rgb(0.8, 0.8, 0.84));
  }
}

export async function generarPdf(d: DatosPdf): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  const r = d.reporte, c = d.caso, P = d.empresa.parametros ?? {};
  const pdfP = P.pdf ?? {};
  doc.setTitle(`Reporte ${r.numero ?? ""}`);
  doc.setAuthor(d.empresa.nombre);
  doc.setCreator("RP-TECH");
  const [f, fb, fi] = await Promise.all([
    doc.embedFont(StandardFonts.Helvetica),
    doc.embedFont(StandardFonts.HelveticaBold),
    doc.embedFont(StandardFonts.HelveticaBoldOblique),
  ]);
  const acento = color(pdfP.color, rgb(0.54, 0.24, 0.56));
  const oscuro = color(pdfP.color_oscuro, rgb(0.23, 0.23, 0.28));
  const H = new Hoja(doc, f, fb, fi, acento, oscuro);
  const M = H.M, ancho = H.W - M * 2;
  const numero = txt(r.numero) || "—";
  const anexo: Array<{ titulo: string; texto: string }> = [];

  // ================= PÁGINA 1: el formulario =================
  H.nueva();
  H.franjaSuperior();

  // ---- Encabezado: marcas · logo · marcas ----
  const logo = await incrustar(doc, d.logo);
  const marcas = await Promise.all((d.marcas ?? []).slice(0, 2).map((b) => incrustar(doc, b)));
  const anchoLogo = 120, altoLogo = 96, topCab = 26;
  const xLogo = (H.W - anchoLogo) / 2;
  if (logo) {
    const s = logo.scaleToFit(anchoLogo, altoLogo);
    H.pagina.drawImage(logo, { x: xLogo + (anchoLogo - s.width) / 2, y: H.Y(topCab + (altoLogo + s.height) / 2), width: s.width, height: s.height });
  } else {
    const lineas = H.envolver(d.empresa.nombre, fb, 15, anchoLogo + 40);
    lineas.slice(0, 3).forEach((l, i) => H.texto(l, (H.W - H.ancho(l, 15, fb)) / 2, topCab + 40 + i * 18, 15, fb, acento));
  }
  const zonaMarca = xLogo - M - 12;
  const [mIzq, mDer] = marcas;
  if (mIzq) {
    const s = mIzq.scaleToFit(zonaMarca, 46);
    H.pagina.drawImage(mIzq, { x: M, y: H.Y(topCab + 6 + s.height), width: s.width, height: s.height });
  } else if (!logo) {
    H.ajustado([d.empresa.ruc ? `RUC ${d.empresa.ruc}` : ""].join(""), M, topCab + 18, zonaMarca, 8, f, GRIS);
  }
  if (mDer) {
    const s = mDer.scaleToFit(zonaMarca, 46);
    H.pagina.drawImage(mDer, { x: H.W - M - s.width, y: H.Y(topCab + 6 + s.height), width: s.width, height: s.height });
  }

  // ---- Título, N° y técnico ----
  const tituloTop = topCab + altoLogo + 4;
  const tit = "REPORTE TÉCNICO";
  H.texto(tit, (H.W - H.ancho(tit, 13, fb)) / 2, tituloTop + 12, 13, fb);
  const no = `N° ${numero}`;
  H.texto(no, H.W - M - H.ancho(no, 15, fb), tituloTop + 13, 15, fb, ROJO);
  if (r.numero_fisico) {
    const nf = `Reporte físico N° ${r.numero_fisico}`;
    H.texto(nf, H.W - M - H.ancho(nf, 7.5), tituloTop + 24, 7.5, f, GRIS);
  }
  const tecnicos = [txt(r.tecnico?.nombre_completo), txt(r.adjunto?.nombre_completo)].filter(Boolean).join(" / ");
  H.campo("Técnico", tecnicos, H.W - M - 210, topCab + 62, 210);

  // ---- Datos del cliente ----
  const eq = c.equipos ?? {};
  const sede = c.sedes ?? {};
  let top = tituloTop + 30;
  const fila = 22;
  H.campo("Empresa", txt(c.clientes?.razon_social), M, top, 330);
  H.campo("Fecha", fecha(r.fecha_programada), M + 340, top, 105);
  H.campo("Telf", txt(c.telefono || c.contactos?.telefono), M + 455, top, ancho - 455);
  top += fila;
  const direccion = [txt(sede.direccion), txt(sede.distrito)].filter(Boolean).join(", ") + (sede.nombre ? ` (${sede.nombre})` : "");
  H.campo("Dirección", direccion, M, top, 340);
  const equipo = [txt(eq.lineas_maquina?.nombre), txt(eq.modelo)].filter(Boolean).join(" ") + (eq.numero_serie ? ` · ${eq.numero_serie}` : "");
  H.campo("Equipo", equipo, M + 350, top, ancho - 350);
  top += fila;
  H.campo("Contacto", txt(c.contactos?.nombre), M, top, 230);
  // Motivo de esta visita; sin motivo propio (visita 1), la incidencia del caso.
  const motivo = txt(r.motivo) || txt(c.incidencia);
  H.campo("Motivo", motivo, M + 240, top, ancho - 240);
  if (motivo.length > 70) anexo.push({ titulo: "Motivo de la visita", texto: motivo });
  top += fila + 1;
  const legal = txt(P.texto_legal);
  if (legal) {
    const ll = H.envolver(legal, f, 6.8, ancho).slice(0, 3);
    ll.forEach((l, i) => H.texto(l, M, top + 6 + i * 8.5, 6.8, f, GRIS));
    top += ll.length * 8.5 + 4;
  }

  // ---- Revisión inicial ----
  top += 6;
  H.texto("REVISIÓN INICIAL", M, top + 9, 9, fi);
  top += 16;
  let x = H.etiqueta("Estado del equipo:", M, top + 8) + M + 6;
  x = H.casilla("Operativo", r.estado_equipo === "operativo", x, top);
  x = H.casilla("Inoperativo", r.estado_equipo === "inoperativo", x, top);
  H.campo("Último mant.", fecha(r.ultimo_mantenimiento), x + 2, top - 3, 150);
  x = x + 162;
  x = H.etiqueta("Limpieza:", x, top + 8) + x + 6;
  x = H.casilla("Limpio", r.limpieza === "limpio", x, top);
  H.casilla("Sucio", r.limpieza === "sucio", x, top);
  top += fila;
  x = H.etiqueta("Cabezales:", M, top + 8) + M + 6;
  x = H.casilla("Bueno", r.estado_cabezales === "bueno", x, top);
  x = H.casilla("Regular", r.estado_cabezales === "regular", x, top);
  x = H.casilla("Malo", r.estado_cabezales === "malo", x, top);
  x = H.etiqueta("Sist. de protección:", x + 2, top + 8) + x + 8;
  x = H.casilla("Estab.", r.sistema_proteccion === "estabilizador", x, top);
  x = H.casilla("UPS", r.sistema_proteccion === "ups", x, top);
  x = H.casilla("Otro", r.sistema_proteccion === "otro", x, top);
  H.campo("Tinta", txt(r.tinta) + (r.sistema_proteccion === "otro" && r.sistema_proteccion_otro ? ` · Prot.: ${r.sistema_proteccion_otro}` : ""), x, top - 3, M + ancho - x);
  top += fila;
  x = H.etiqueta("Revisión de líneas:", M, top + 8) + M + 6;
  const volt = (v: unknown) => (v === null || v === undefined || v === "" ? "" : `${v} V`);
  H.campo("L+N", volt(r.voltaje_ln), x, top - 3, 72); x += 80;
  H.campo("L+T", volt(r.voltaje_lt), x, top - 3, 72); x += 80;
  H.campo("N+T", volt(r.voltaje_nt), x, top - 3, 72); x += 80;
  H.campo("Operador", txt(r.operador), x, top - 3, M + ancho - x);
  top += fila + 2;

  // ---- Procedimiento, conclusión y recomendaciones ----
  if (H.recuadro("Procedimiento", txt(r.procedimiento), top, 122)) anexo.push({ titulo: "Procedimiento", texto: txt(r.procedimiento) });
  top += 128;
  // S6-T08: causa y resultado en el PDF; con Parcial va la limitación.
  const conclusion = [
    r.causas?.nombre ? `Causa: ${txt(r.causas.nombre)}.` : "",
    txt(r.conclusion),
    r.resultado === "pendiente" && r.requerimiento ? `Se requiere: ${txt(r.requerimiento)}` : "",
    r.resultado === "parcial" && r.requerimiento ? `Limitación: ${txt(r.requerimiento)}` : "",
  ].filter(Boolean).join(" ");
  if (H.recuadro("Conclusión", conclusion, top, 36)) anexo.push({ titulo: "Conclusión", texto: conclusion });
  if (ETQ.resultado[r.resultado]) {
    H.texto(ETQ.resultado[r.resultado].toUpperCase(), M + 9, top + 28, 7.5, fb, r.resultado === "resuelto" ? rgb(0.13, 0.5, 0.3) : r.resultado === "parcial" ? rgb(0.72, 0.45, 0.05) : ROJO);
  }
  top += 42;
  if (H.recuadro("Recomendaciones", txt(r.recomendaciones), top, 36)) anexo.push({ titulo: "Recomendaciones", texto: txt(r.recomendaciones) });
  top += 44;

  // ---- Repuestos (izquierda) e información de la labor (derecha) ----
  const anchoRep = 318, xLab = M + anchoRep + 14, anchoLab = ancho - anchoRep - 14;
  x = H.etiqueta("Repuestos requeridos:", M, top + 8) + M + 6;
  const tipos = new Set(d.repuestos.map((rp) => rp.tipo));
  x = H.casilla("Venta", tipos.has("venta"), x, top);
  x = H.casilla("Descarte", tipos.has("descarte"), x, top);
  H.casilla("Garantía", tipos.has("garantia"), x, top);
  H.etiqueta("Información de la labor:", xLab, top + 8);
  top += 15;
  const filasRep = 4, altoFila = 15, altoTabla = 16 + filasRep * altoFila;
  H.caja(M, top, anchoRep, altoTabla, 8);
  H.pagina.drawRectangle({ x: M + 0.6, y: H.Y(top + 15), width: anchoRep - 1.2, height: 14.4, color: acento });
  H.caja(M, top, anchoRep, altoTabla, 8); // borde por encima del relleno
  const cCod = M + 8, cDes = M + 82, cCan = M + anchoRep - 34;
  H.texto("CÓDIGO", cCod, top + 10.5, 7, fb, BLANCO);
  H.texto("DESCRIPCIÓN", cDes, top + 10.5, 7, fb, BLANCO);
  H.texto("CANT", cCan, top + 10.5, 7, fb, BLANCO);
  const visibles = d.repuestos.length > filasRep ? d.repuestos.slice(0, filasRep - 1) : d.repuestos;
  for (let i = 0; i < filasRep; i++) {
    const yb = top + 16 + i * altoFila;
    if (i > 0) H.pagina.drawLine({ start: { x: M + 1, y: H.Y(yb) }, end: { x: M + anchoRep - 1, y: H.Y(yb) }, thickness: 0.4, color: RAYA });
    const rp = visibles[i];
    if (rp) {
      H.ajustado(txt(rp.codigo), cCod, yb + 11, cDes - cCod - 6, 8, f, VALOR);
      H.ajustado(`${txt(rp.descripcion)} (${ETQ.tipo[rp.tipo] ?? rp.tipo})`, cDes, yb + 11, cCan - cDes - 8, 8, f, VALOR);
      H.texto(String(rp.cantidad ?? ""), cCan + 4, yb + 11, 8, fb, VALOR);
    } else if (i === filasRep - 1 && d.repuestos.length > filasRep) {
      H.texto(`+ ${d.repuestos.length - visibles.length} repuestos más en el anexo`, cDes, yb + 11, 7.5, fi, GRIS);
    }
  }
  if (d.repuestos.length > filasRep) {
    anexo.push({
      titulo: "Repuestos (lista completa)",
      texto: d.repuestos.map((rp) => `${rp.cantidad} × ${txt(rp.descripcion)} · ${txt(rp.codigo)} · ${ETQ.tipo[rp.tipo] ?? rp.tipo}`).join("\n"),
    });
  }
  // Información de la labor
  H.caja(xLab, top, anchoLab, altoTabla, 8);
  const campoLab = (etq: string, valor: string, t: number) => {
    const lw = H.ancho(etq.toUpperCase(), 7.5, fi);
    const bx = xLab + anchoLab - 10 - 66;
    H.texto(etq.toUpperCase(), bx - 6 - lw, t + 11, 7.5, fi);
    H.caja(bx, t, 66, 16, 7);
    H.ajustado(valor, bx + 8, t + 11.5, 52, 9.5, fb, VALOR);
  };
  campoLab("Hora de llegada cliente", hora(r.hora_llegada), top + 8);
  campoLab("Hora de salida cliente", hora(r.hora_salida), top + 30);
  const modo = txt(c.modo?.nombre).toLowerCase();
  let xl = xLab + anchoLab - 10 - H.ancho("GARANTÍA", 8, fi) - H.ancho("FACTURADO", 8, fi) - 46;
  xl = H.casilla("GARANTÍA", modo.includes("garant"), xl, top + 55);
  H.casilla("FACTURADO", modo.includes("factur"), xl, top + 55);
  top += altoTabla + 12;

  // ---- Conformidad y firmas ----
  const conf = txt(P.texto_conformidad) || "Con el VB° doy la conformidad de que el servicio se realizó tal como indica este informe";
  H.envolver(conf, f, 7.5, ancho).slice(0, 2).forEach((l, i) => H.texto(l, (H.W - H.ancho(l, 7.5)) / 2, top + 6 + i * 9, 7.5, f, GRIS));
  top += 14;
  const anchoF = (ancho - 50) / 2;
  const firmas: Array<[Uint8Array | null, string, string]> = [
    [d.firmaOperador, "Firma del Operador del Equipo", txt(r.nombre_operador_firma)],
    [d.firmaCliente, "Firma del Cliente o Administrador", txt(r.nombre_cliente_firma)],
  ];
  const lineaFirma = Math.min(top + 62, H.H - 52 - 34);
  for (let i = 0; i < 2; i++) {
    const [bytes, etq, nombre] = firmas[i];
    const xf = M + i * (anchoF + 50);
    const img = await incrustar(doc, bytes);
    if (img) {
      const s = img.scaleToFit(anchoF - 40, lineaFirma - top - 4);
      H.pagina.drawImage(img, { x: xf + (anchoF - s.width) / 2, y: H.Y(lineaFirma - 2), width: s.width, height: s.height });
    }
    H.pagina.drawLine({ start: { x: xf, y: H.Y(lineaFirma) }, end: { x: xf + anchoF, y: H.Y(lineaFirma) }, thickness: 0.7, color: TINTA });
    if (nombre) H.texto(nombre, xf + (anchoF - H.ancho(nombre, 8.5, fb)) / 2, lineaFirma + 11, 8.5, fb, VALOR);
    H.texto(etq, xf + (anchoF - H.ancho(etq, 7.5)) / 2, lineaFirma + (nombre ? 21 : 11), 7.5, f, GRIS);
  }

  // ================= ANEXO =================
  const fotosAnexo: Array<{ titulo: string; fotos: Uint8Array[]; nota: string }> = [];
  if (d.fotosIngreso.length) fotosAnexo.push({ titulo: "Fotos de ingreso", fotos: d.fotosIngreso, nota: hora(r.hora_llegada) ? `al llegar, ${hora(r.hora_llegada)}` : "al llegar" });
  if (d.fotosSalida.length) fotosAnexo.push({ titulo: "Fotos de salida", fotos: d.fotosSalida, nota: hora(r.hora_salida) ? `al cerrar, ${hora(r.hora_salida)}` : "al cerrar" });

  if (fotosAnexo.length || anexo.length) {
    const limite = H.H - 52 - 18;
    let y = 0;
    const paginaAnexo = () => {
      H.nueva();
      H.franjaSuperior();
      H.texto("ANEXO DEL REPORTE", M, 48, 13, fb);
      H.texto(no, H.W - M - H.ancho(no, 12, fb), 48, 12, fb, ROJO);
      const sub = [txt(c.clientes?.razon_social), equipo, fecha(r.fecha_programada)].filter(Boolean).join(" · ");
      H.ajustado(sub, M, 62, ancho, 8.5, f, GRIS);
      y = 78;
    };
    paginaAnexo();
    const tituloSeccion = (t: string, nota = "") => {
      if (y + 40 > limite) paginaAnexo();
      H.pagina.drawRectangle({ x: M, y: H.Y(y + 16), width: ancho, height: 16, color: rgb(0.95, 0.94, 0.96) });
      H.texto(t.toUpperCase(), M + 8, y + 11.5, 8.5, fb, acento);
      if (nota) H.texto(`(${nota})`, M + 12 + H.ancho(t.toUpperCase(), 8.5, fb), y + 11.5, 8, f, GRIS);
      y += 24;
    };
    for (const sec of anexo) {
      tituloSeccion(sec.titulo);
      for (const l of H.envolver(sec.texto, f, 9.5, ancho)) {
        if (y + 13 > limite) { paginaAnexo(); tituloSeccion(sec.titulo, "continúa"); }
        H.texto(l, M, y + 10, 9.5, f, VALOR);
        y += 13;
      }
      y += 10;
    }
    const col = 3, sep = 10, lado = (ancho - sep * (col - 1)) / col, alto = lado * 0.75;
    for (const grupo of fotosAnexo) {
      if (y + 24 + alto > limite) paginaAnexo();
      tituloSeccion(grupo.titulo, grupo.nota);
      for (let i = 0; i < grupo.fotos.length; i += col) {
        if (y + alto + 14 > limite) { paginaAnexo(); tituloSeccion(grupo.titulo, "continúa"); }
        for (let j = 0; j < col && i + j < grupo.fotos.length; j++) {
          const xf = M + j * (lado + sep);
          H.pagina.drawRectangle({ x: xf, y: H.Y(y + alto), width: lado, height: alto, color: rgb(0.96, 0.96, 0.97) });
          const img = await incrustar(doc, grupo.fotos[i + j]);
          if (img) {
            const s = img.scaleToFit(lado, alto);
            H.pagina.drawImage(img, { x: xf + (lado - s.width) / 2, y: H.Y(y + (alto + s.height) / 2), width: s.width, height: s.height });
          } else {
            H.texto("Formato de imagen no soportado", xf + 8, y + alto / 2, 7.5, f, GRIS);
          }
        }
        y += alto + 12;
      }
      y += 6;
    }
  }

  // Pie en todas las páginas
  const paginas = doc.getPages();
  paginas.forEach((pg, i) => {
    H.pagina = pg;
    H.pie(P, d.empresa.nombre, numero, i + 1, paginas.length);
  });
  return await doc.save();
}
