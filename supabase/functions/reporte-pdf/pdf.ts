// Arma el PDF del reporte técnico con la estructura del formato físico.
// Recibe los datos ya leídos de la base y las imágenes ya descargadas.
import { PDFDocument, PDFFont, PDFPage, rgb, StandardFonts } from "npm:pdf-lib@1.17.1";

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
}

const TINTA = rgb(0.075, 0.13, 0.227);
const GRIS = rgb(0.36, 0.4, 0.47);
const LINEA = rgb(0.86, 0.89, 0.92);
const FONDO = rgb(0.95, 0.96, 0.97);

const ETQ: Record<string, Record<string, string>> = {
  estado_equipo: { operativo: "Operativo", inoperativo: "Inoperativo" },
  limpieza: { limpio: "Limpio", sucio: "Sucio" },
  estado_cabezales: { bueno: "Bueno", regular: "Regular", malo: "Malo" },
  sistema_proteccion: { estabilizador: "Estabilizador", ups: "UPS", otro: "Otro" },
  tipo: { venta: "Venta", descarte: "Descarte", garantia: "Garantía" },
  resultado: { resuelto: "Resuelto", pendiente: "Pendiente" },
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
  if (!iso) return "—";
  const [a, m, d] = iso.slice(0, 10).split("-");
  return `${d}/${m}/${a}`;
};
const hora = (ts?: string | null) =>
  ts ? new Intl.DateTimeFormat("es-PE", { timeZone: TZ, hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(ts)) : "—";
const v = (x: unknown) => (x === null || x === undefined || String(x).trim() === "" ? "—" : String(x));

class Lienzo {
  doc: PDFDocument;
  pagina!: PDFPage;
  f!: PDFFont;
  fb!: PDFFont;
  y = 0;
  readonly M = 40;
  readonly W = 595.28;
  readonly H = 841.89;
  pie = "";
  constructor(doc: PDFDocument) { this.doc = doc; }
  get ancho() { return this.W - this.M * 2; }
  nuevaPagina() {
    this.pagina = this.doc.addPage([this.W, this.H]);
    this.y = this.H - this.M;
  }
  espacio(alto: number) {
    if (this.y - alto < this.M + 20) this.nuevaPagina();
  }
  envolver(texto: string, fuente: PDFFont, tam: number, max: number): string[] {
    const lineas: string[] = [];
    for (const parrafo of limpiar(texto).split("\n")) {
      let actual = "";
      for (const palabra of parrafo.split(" ")) {
        const prueba = actual ? actual + " " + palabra : palabra;
        if (fuente.widthOfTextAtSize(prueba, tam) <= max) { actual = prueba; continue; }
        if (actual) lineas.push(actual);
        // Palabras más largas que la línea se cortan.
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
  texto(t: string, x: number, tam = 9, fuente?: PDFFont, color = TINTA) {
    this.pagina.drawText(limpiar(t), { x, y: this.y, size: tam, font: fuente ?? this.f, color });
  }
  titulo(t: string) {
    this.espacio(30);
    this.y -= 8;
    this.pagina.drawRectangle({ x: this.M, y: this.y - 4, width: this.ancho, height: 16, color: FONDO });
    this.texto(t.toUpperCase(), this.M + 6, 8.5, this.fb);
    this.y -= 20;
  }
  // Pares etiqueta/valor en columnas.
  campos(pares: Array<[string, string]>, columnas = 3) {
    const anchoCol = this.ancho / columnas;
    for (let i = 0; i < pares.length; i += columnas) {
      const fila = pares.slice(i, i + columnas);
      const envueltos = fila.map(([, val]) => this.envolver(val, this.f, 9, anchoCol - 10));
      const alto = 11 + Math.max(...envueltos.map((l) => l.length)) * 11;
      this.espacio(alto + 4);
      fila.forEach(([etq], j) => {
        const x = this.M + j * anchoCol;
        this.pagina.drawText(limpiar(etq), { x, y: this.y, size: 7.5, font: this.f, color: GRIS });
        envueltos[j].forEach((l, k) => this.pagina.drawText(l, { x, y: this.y - 11 - k * 11, size: 9, font: this.fb, color: TINTA }));
      });
      this.y -= alto + 4;
    }
  }
  parrafo(etq: string, t: string) {
    const lineas = this.envolver(v(t), this.f, 9.5, this.ancho);
    this.espacio(26);
    this.texto(etq, this.M, 7.5, this.f, GRIS);
    this.y -= 12;
    for (const l of lineas) {
      this.espacio(13);
      this.texto(l, this.M, 9.5);
      this.y -= 12.5;
    }
    this.y -= 4;
  }
  linea() {
    this.pagina.drawLine({ start: { x: this.M, y: this.y }, end: { x: this.W - this.M, y: this.y }, thickness: 0.6, color: LINEA });
  }
}

async function incrustar(doc: PDFDocument, bytes: Uint8Array) {
  // PNG empieza con 0x89 'P' 'N' 'G'; JPEG con 0xFF 0xD8.
  if (bytes[0] === 0x89 && bytes[1] === 0x50) return await doc.embedPng(bytes);
  if (bytes[0] === 0xff && bytes[1] === 0xd8) return await doc.embedJpg(bytes);
  return null;
}

export async function generarPdf(d: DatosPdf): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  const r = d.reporte, c = d.caso, P = d.empresa.parametros ?? {};
  doc.setTitle(`Reporte ${r.numero ?? ""}`);
  doc.setAuthor(d.empresa.nombre);
  doc.setCreator("RP-TECH");
  const L = new Lienzo(doc);
  L.f = await doc.embedFont(StandardFonts.Helvetica);
  L.fb = await doc.embedFont(StandardFonts.HelveticaBold);
  L.nuevaPagina();

  // ---------- Encabezado ----------
  let xTexto = L.M;
  if (d.logo) {
    const img = await incrustar(doc, d.logo).catch(() => null);
    if (img) {
      const s = img.scaleToFit(90, 44);
      L.pagina.drawImage(img, { x: L.M, y: L.y - s.height + 10, width: s.width, height: s.height });
      xTexto = L.M + s.width + 12;
    }
  }
  // Recuadro con los números a la derecha
  const xR = L.W - L.M - 170;
  const yTop = L.H - L.M + 4;
  const altoR = r.numero_fisico ? 64 : 54;
  L.pagina.drawRectangle({ x: xR, y: yTop - altoR + 4, width: 170, height: altoR, borderColor: TINTA, borderWidth: 1 });
  L.pagina.drawText("REPORTE DE SERVICIO TÉCNICO", { x: xR + 8, y: yTop - 12, size: 8, font: L.fb, color: TINTA });
  L.pagina.drawText(limpiar(`N° ${v(r.numero)}`), { x: xR + 8, y: yTop - 27, size: 12, font: L.fb, color: TINTA });
  L.pagina.drawText(limpiar(`Caso ${v(c.numero)} · Visita ${r.numero_visita}`), { x: xR + 8, y: yTop - 40, size: 8, font: L.f, color: GRIS });
  if (r.numero_fisico) L.pagina.drawText(limpiar(`N° de reporte físico: ${r.numero_fisico}`), { x: xR + 8, y: yTop - 52, size: 8, font: L.f, color: GRIS });
  // Nombre y datos de la empresa, sin invadir el recuadro
  const anchoEmp = xR - xTexto - 14;
  for (const l of L.envolver(d.empresa.nombre, L.fb, 13, anchoEmp)) { L.texto(l, xTexto, 13, L.fb); L.y -= 15; }
  const pdfDatos = P.pdf ?? {};
  const linEmp = [d.empresa.ruc ? `RUC ${d.empresa.ruc}` : null, pdfDatos.direccion, pdfDatos.telefonos, pdfDatos.correos, pdfDatos.redes]
    .filter(Boolean).join(" · ");
  if (linEmp) for (const l of L.envolver(linEmp, L.f, 8, anchoEmp)) { L.texto(l, xTexto, 8, L.f, GRIS); L.y -= 10; }
  L.y = Math.min(L.y - 4, yTop - altoR - 10);
  L.linea();
  L.y -= 6;

  // ---------- Datos del servicio ----------
  L.titulo("Datos del servicio");
  const eq = c.equipos ?? {};
  L.campos([
    ["Fecha", fecha(r.fecha_programada)],
    ["Técnico", v(r.tecnico?.nombre_completo)],
    ["Técnico adjunto", v(r.adjunto?.nombre_completo)],
    ["Empresa (cliente)", v(c.clientes?.razon_social)],
    ["RUC", v(c.clientes?.ruc)],
    ["Contacto y teléfono", `${v(c.contactos?.nombre)} · ${v(c.telefono)}`],
    ["Dirección", `${v(c.sedes?.direccion)}, ${v(c.sedes?.distrito)}`],
    ["Sede", v(c.sedes?.nombre)],
    ["Tipo de servicio", `${v(c.tipos_servicio?.nombre)} · ${v(c.modalidades?.nombre)}`],
    ["Equipo", `${v(eq.lineas_maquina?.nombre)} · ${v(eq.modelo)}`],
    ["N° de serie", v(eq.numero_serie)],
    ["Cabezales", `${eq.cabezal_cantidad ? eq.cabezal_cantidad + " × " : ""}${v(eq.modelos_cabezal?.nombre)}`],
  ]);
  L.parrafo("Motivo", c.incidencia);

  // ---------- Revisión inicial ----------
  L.titulo("Revisión inicial");
  const prot = r.sistema_proteccion ? ETQ.sistema_proteccion[r.sistema_proteccion] + (r.sistema_proteccion === "otro" && r.sistema_proteccion_otro ? `: ${r.sistema_proteccion_otro}` : "") : "—";
  L.campos([
    ["Estado del equipo", v(ETQ.estado_equipo[r.estado_equipo])],
    ["Último mantenimiento", fecha(r.ultimo_mantenimiento)],
    ["Limpieza del equipo", v(ETQ.limpieza[r.limpieza])],
    ["Cabezales", v(ETQ.estado_cabezales[r.estado_cabezales])],
    ["Sistema de protección", prot],
    ["Tinta", v(r.tinta)],
    ["Voltaje L+N / L+T / N+T", `${v(r.voltaje_ln)} / ${v(r.voltaje_lt)} / ${v(r.voltaje_nt)} V`],
    ["Operador", v(r.operador)],
  ], 4);

  // ---------- Desarrollo ----------
  L.titulo("Desarrollo");
  L.parrafo("Procedimiento", r.procedimiento);
  L.parrafo("Conclusión", r.conclusion);
  L.parrafo("Recomendaciones", r.recomendaciones);
  L.campos([
    ["Resultado", v(ETQ.resultado[r.resultado])],
    ["Se requiere", v(r.requerimiento)],
  ], 2);

  // ---------- Repuestos ----------
  if (d.repuestos.length) {
    L.titulo("Repuestos requeridos");
    const cols = [["Código", 90], ["Descripción", 270], ["Cant.", 50], ["Tipo", 105]] as const;
    L.espacio(16);
    let x = L.M;
    for (const [t, w] of cols) { L.texto(t, x, 7.5, L.f, GRIS); x += w; }
    L.y -= 12;
    for (const rp of d.repuestos) {
      const desc = L.envolver(rp.descripcion, L.f, 9, 262);
      L.espacio(desc.length * 11 + 4);
      x = L.M;
      L.texto(v(rp.codigo), x, 9); x += 90;
      desc.forEach((l, k) => L.pagina.drawText(l, { x, y: L.y - k * 11, size: 9, font: L.f, color: TINTA })); x += 270;
      L.texto(String(rp.cantidad), x, 9); x += 50;
      L.texto(ETQ.tipo[rp.tipo] ?? rp.tipo, x, 9);
      L.y -= desc.length * 11 + 4;
    }
  }

  // ---------- Información de la labor ----------
  L.titulo("Información de la labor");
  L.campos([
    ["Hora de llegada", hora(r.hora_llegada)],
    ["Hora de salida", hora(r.hora_salida)],
    ["N° de horas", v(r.horas)],
    ["Garantía o facturado", v(c.modo?.nombre)],
  ], 4);

  // ---------- Fotos ----------
  const fotos = async (titulo: string, lista: Uint8Array[]) => {
    if (!lista.length) return;
    const lado = (L.ancho - 3 * 8) / 4;
    L.espacio(lado + 40); // que el título no quede solo al final de la página
    L.titulo(titulo);
    for (let i = 0; i < lista.length; i += 4) {
      L.espacio(lado + 8);
      for (let j = 0; j < 4 && i + j < lista.length; j++) {
        const img = await incrustar(doc, lista[i + j]).catch(() => null);
        if (!img) continue;
        const s = img.scaleToFit(lado, lado);
        const x = L.M + j * (lado + 8) + (lado - s.width) / 2;
        L.pagina.drawImage(img, { x, y: L.y - lado + (lado - s.height) / 2, width: s.width, height: s.height });
      }
      L.y -= lado + 8;
    }
  };
  await fotos("Fotos de ingreso", d.fotosIngreso);
  await fotos("Fotos de salida", d.fotosSalida);

  // ---------- Conformidad ----------
  L.titulo("Conformidad");
  for (const l of L.envolver(P.texto_conformidad ?? "", L.fb, 9, L.ancho)) { L.espacio(12); L.texto(l, L.M, 9, L.fb); L.y -= 12; }
  L.y -= 6;
  L.espacio(110);
  const anchoF = (L.ancho - 30) / 2;
  const firmas: Array<[Uint8Array | null, string, string]> = [
    [d.firmaOperador, "Operador del equipo", r.nombre_operador_firma],
    [d.firmaCliente, "Cliente o administrador", r.nombre_cliente_firma],
  ];
  for (let i = 0; i < 2; i++) {
    const [bytes, etq, nombre] = firmas[i];
    const x = L.M + i * (anchoF + 30);
    if (bytes) {
      const img = await incrustar(doc, bytes).catch(() => null);
      if (img) {
        const s = img.scaleToFit(anchoF, 60);
        L.pagina.drawImage(img, { x: x + (anchoF - s.width) / 2, y: L.y - 62, width: s.width, height: s.height });
      }
    }
    L.pagina.drawLine({ start: { x, y: L.y - 66 }, end: { x: x + anchoF, y: L.y - 66 }, thickness: 0.8, color: TINTA });
    L.pagina.drawText(limpiar(v(nombre)), { x, y: L.y - 78, size: 9, font: L.fb, color: TINTA });
    L.pagina.drawText(limpiar(etq), { x, y: L.y - 89, size: 7.5, font: L.f, color: GRIS });
  }
  L.y -= 104;
  if (P.texto_legal) {
    for (const l of L.envolver(P.texto_legal, L.f, 7.5, L.ancho)) { L.espacio(10); L.texto(l, L.M, 7.5, L.f, GRIS); L.y -= 10; }
  }

  // Pie con número de página
  const paginas = doc.getPages();
  paginas.forEach((pg, i) => {
    pg.drawText(limpiar(`${d.empresa.nombre} · Reporte ${v(r.numero)} · Página ${i + 1} de ${paginas.length}`),
      { x: L.M, y: 22, size: 7, font: L.f, color: GRIS });
  });
  return await doc.save();
}
