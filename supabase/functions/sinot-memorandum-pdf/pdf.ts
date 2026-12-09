// =========================================================
// Plantilla del memorándum por tardanzas (A4).
//
// Se arma con pdf-lib, igual que reporte-pdf: recibe los datos ya
// leídos de la base y devuelve los bytes del PDF. No toca red ni
// Storage: eso lo hace index.ts (y calcula el SHA-256).
//
// Regla de una página: hasta 6 tardanzas y 4 avisos entran en una
// sola hoja A4. Con más filas, la tabla continúa en la hoja siguiente.
// =========================================================
import { PDFDocument, PDFFont, PDFPage, rgb, RGB, StandardFonts } from "npm:pdf-lib@1.17.1";

export interface MemorandumDatos {
  id: string;
  numero: string;
  estado: string;
  empresa: { id?: string; nombre: string; ruc: string | null };
  persona: {
    id?: string;
    nombre: string;
    nombre_corto?: string | null;
    cargo: string | null;
    area: string | null;
  };
  periodo: string;
  periodo_conteo: string;
  vez_periodo?: number | null;
  numero_acumulado: number;
  fecha_emision: string;
  validado_por_nombre: string | null;
  validado_en: string | null;
  entregado_en?: string | null;
  tardanzas: Array<{
    fecha: string;
    hora_ingreso: string | null;
    minutos: number;
    tramo: string;
    en_cliente?: boolean;
    vez?: number | null;
  }>;
  avisos: Array<{ fecha_hora: string; medio: string; tipo: string }>;
}

const ANCHO = 595.28; // A4 vertical: 210 mm
const ALTO = 841.89;  // A4 vertical: 297 mm
const M = 42;
const ANCHO_UTIL = ANCHO - M * 2;
const PIE = 24;

const TINTA = rgb(0.12, 0.13, 0.16);
const VALOR = rgb(0.08, 0.11, 0.2);
const GRIS = rgb(0.38, 0.4, 0.45);
const LINEA = rgb(0.78, 0.8, 0.84);
const ACENTO = rgb(0.09, 0.22, 0.45);
const FONDO = rgb(0.95, 0.96, 0.98);
const BLANCO = rgb(1, 1, 1);

const MESES = [
  "enero", "febrero", "marzo", "abril", "mayo", "junio",
  "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
];

/** Las fuentes estándar solo tienen WinAnsi: se reemplaza lo demás. */
export function limpiar(t: unknown): string {
  return String(t ?? "")
    .replace(/\r/g, "")
    .replace(/\t/g, "  ")
    .replace(/\u00a0/g, " ")
    .replace(/[\u2010\u2011\u2012\u2013\u2014]/g, "-")
    .replace(/[\u2018\u2019]/g, "'")
    .replace(/[\u201c\u201d]/g, '"')
    .replace(/\u2026/g, "...")
    .replace(/\u2022/g, "-")
    .split("")
    .map((c) => (c === "\n" || (c.charCodeAt(0) >= 32 && c.charCodeAt(0) <= 255) ? c : ""))
    .join("");
}

const txt = (x: unknown) => (x === null || x === undefined ? "" : String(x).trim());

export function periodoEtiqueta(periodo: string, tipo: string): string {
  const mes = /^(\d{4})-(\d{2})$/.exec(txt(periodo));
  if (mes) {
    const m = Number(mes[2]);
    if (m >= 1 && m <= 12) {
      const nombre = MESES[m - 1];
      return `${nombre[0].toUpperCase()}${nombre.slice(1)} ${mes[1]}`;
    }
  }
  const semana = /^(\d{4})-W(\d{1,2})$/.exec(txt(periodo));
  if (semana) return `Semana ${Number(semana[2])} de ${semana[1]}`;
  return txt(periodo) || (tipo === "semana" ? "Semana" : "Mes");
}

function areaEtiqueta(area: string | null): string {
  return {
    soporte_tecnico: "Soporte técnico",
    administracion: "Administración",
    ventas: "Ventas",
    otra: "Otra",
    por_confirmar: "Por confirmar",
  }[txt(area)] ?? (txt(area) || "Por confirmar");
}

function tramoEtiqueta(tramo: string): string {
  return {
    a_tiempo: "A tiempo",
    leve: "Leve",
    grave: "Grave",
    muy_grave: "Muy grave",
    fuera_de_hora: "Fuera de hora",
  }[txt(tramo)] ?? txt(tramo);
}

function tipoEtiqueta(tipo: string): string {
  return { aviso: "Aviso", advertencia: "Advertencia" }[txt(tipo)] ?? txt(tipo);
}

/** "DD/MM/YYYY HH:MM" en hora de Lima; vacío si no es una fecha válida. */
function fechaHora(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  const p = new Intl.DateTimeFormat("es-PE", {
    timeZone: "America/Lima",
    day: "2-digit", month: "2-digit", year: "numeric",
    hour: "2-digit", minute: "2-digit", hour12: false,
  }).formatToParts(d);
  const v = (tipo: string) => p.find((x) => x.type === tipo)?.value ?? "";
  return `${v("day")}/${v("month")}/${v("year")} ${v("hour")}:${v("minute")}`;
}

/** "DD/MM/YYYY" en hora de Lima; vacío si no es una fecha válida. */
function fechaDia(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  const p = new Intl.DateTimeFormat("es-PE", {
    timeZone: "America/Lima",
    day: "2-digit", month: "2-digit", year: "numeric",
  }).formatToParts(d);
  const v = (tipo: string) => p.find((x) => x.type === tipo)?.value ?? "";
  return `${v("day")}/${v("month")}/${v("year")}`;
}

class Hoja {
  pagina!: PDFPage;
  y = 0;

  constructor(
    public doc: PDFDocument,
    public f: PDFFont,
    public fb: PDFFont,
    public fi: PDFFont,
    public numero: string,
    public empresa: string,
  ) {}

  nueva(continuacion = false) {
    this.pagina = this.doc.addPage([ANCHO, ALTO]);
    if (continuacion) {
      this.texto(`${this.empresa} - Memorándum ${this.numero} (continuación)`, M, 38, 8.5, this.fb, GRIS);
      this.linea(M, 46, ANCHO - M, 46);
      this.y = 64;
    } else {
      this.y = M;
    }
    return this.pagina;
  }

  Y(top: number) {
    return ALTO - top;
  }

  texto(t: string, x: number, top: number, tam: number, fuente = this.f, c = TINTA) {
    const s = limpiar(t);
    if (s) this.pagina.drawText(s, { x, y: this.Y(top), size: tam, font: fuente, color: c });
  }

  ancho(t: string, tam: number, fuente = this.f) {
    return fuente.widthOfTextAtSize(limpiar(t), tam);
  }

  ajustado(t: string, x: number, top: number, max: number, tam = 9, fuente = this.f, c = VALOR) {
    let s = limpiar(t), z = tam;
    while (z > 6.5 && fuente.widthOfTextAtSize(s, z) > max) z -= 0.5;
    while (s.length > 3 && fuente.widthOfTextAtSize(s, z) > max) s = s.slice(0, -4) + "...";
    this.texto(s, x, top, z, fuente, c);
  }

  linea(x1: number, top1: number, x2: number, top2: number, grosor = 0.6, c = LINEA) {
    this.pagina.drawLine({
      start: { x: x1, y: this.Y(top1) },
      end: { x: x2, y: this.Y(top2) },
      thickness: grosor,
      color: c,
    });
  }

  rect(x: number, top: number, w: number, h: number, c = FONDO, borde?: RGB) {
    this.pagina.drawRectangle({
      x, y: this.Y(top + h), width: w, height: h, color: c,
      borderColor: borde, borderWidth: borde ? 0.7 : 0,
    });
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

  parrafo(texto: string, tam = 9, altoLinea = 12.2, max = ANCHO_UTIL) {
    for (const l of this.envolver(texto, this.f, tam, max)) {
      this.texto(l, M, this.y, tam, this.f, TINTA);
      this.y += altoLinea;
    }
  }

  disponible() {
    return ALTO - PIE - 10 - this.y;
  }

  asegurar(alto: number): boolean {
    if (this.disponible() >= alto) return false;
    this.nueva(true);
    return true;
  }

  tituloSeccion(titulo: string) {
    this.texto(titulo.toUpperCase(), M, this.y, 8.5, this.fb, ACENTO);
    this.y += 4;
    this.linea(M, this.y, ANCHO - M, this.y, 0.9, ACENTO);
    this.y += 10;
  }

  tabla(
    titulo: string,
    columnas: Array<{ titulo: string; ancho: number }>,
    filas: string[][],
    vacio: string,
  ) {
    this.asegurar(4 + 4 + 10 + 16 + 15);
    this.tituloSeccion(titulo);

    const dibujarCabecera = () => {
      this.rect(M, this.y, ANCHO_UTIL, 15, ACENTO);
      let x = M + 6;
      for (const col of columnas) {
        this.texto(col.titulo, x, this.y + 10, 7.2, this.fb, BLANCO);
        x += col.ancho;
      }
      this.y += 15;
    };

    dibujarCabecera();

    if (!filas.length) {
      this.asegurar(15);
      this.rect(M, this.y, ANCHO_UTIL, 15, BLANCO, LINEA);
      this.ajustado(vacio, M + 6, this.y + 10, ANCHO_UTIL - 12, 8.2, this.fi, GRIS);
      this.y += 15;
      this.y += 10;
      return;
    }

    for (const fila of filas) {
      if (this.asegurar(14)) dibujarCabecera();
      this.rect(M, this.y, ANCHO_UTIL, 14, BLANCO, LINEA);
      let x = M + 6;
      for (let i = 0; i < columnas.length; i++) {
        this.ajustado(fila[i] ?? "", x, this.y + 9.4, columnas[i].ancho - 10, 8.2, this.f, VALOR);
        x += columnas[i].ancho;
      }
      this.y += 14;
    }
    this.y += 10;
  }

  pie(pagina: number, total: number) {
    this.pagina.drawRectangle({ x: 0, y: 0, width: ANCHO, height: PIE, color: FONDO });
    this.linea(0, ALTO - PIE, ANCHO, ALTO - PIE, 0.6, LINEA);
    this.texto("RP-TECH - SINOT - Memorándum por tardanzas", M, ALTO - 14, 7, this.f, GRIS);
    const p = `Página ${pagina} de ${total}`;
    this.texto(p, ANCHO - M - this.ancho(p, 7, this.f), ALTO - 14, 7, this.f, GRIS);
  }
}

export async function generarPdf(d: MemorandumDatos): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  doc.setTitle(`Memorándum ${d.numero}`);
  doc.setAuthor(txt(d.empresa?.nombre) || "RP-TECH");
  doc.setCreator("RP-TECH - SINOT");
  doc.setProducer("RP-TECH");

  const [f, fb, fi] = await Promise.all([
    doc.embedFont(StandardFonts.Helvetica),
    doc.embedFont(StandardFonts.HelveticaBold),
    doc.embedFont(StandardFonts.HelveticaOblique),
  ]);

  const H = new Hoja(doc, f, fb, fi, txt(d.numero), txt(d.empresa?.nombre));
  H.nueva();

  // ---------------- Encabezado ----------------
  H.texto(d.empresa?.nombre ?? "", M, M + 10, 11.5, fb, ACENTO);
  H.texto(d.empresa?.ruc ? `RUC ${d.empresa.ruc}` : "", M, M + 24, 7.8, f, GRIS);
  const nro = `N.º ${txt(d.numero)}`;
  H.texto(nro, ANCHO - M - H.ancho(nro, 12, fb), M + 10, 12, fb, TINTA);
  const fe = `Fecha: ${txt(d.fecha_emision)}`;
  H.texto(fe, ANCHO - M - H.ancho(fe, 8.5, f), M + 24, 8.5, f, GRIS);
  H.texto(
    "MEMORÁNDUM POR TARDANZAS",
    M + (ANCHO_UTIL - H.ancho("MEMORÁNDUM POR TARDANZAS", 14, fb)) / 2,
    M + 52, 14, fb, TINTA,
  );
  H.linea(M, M + 62, ANCHO - M, M + 62, 1.4, ACENTO);
  H.y = M + 78;

  // ---------------- Destinatario ----------------
  H.texto("Señor(a):", M, H.y, 8.5, fb, TINTA);
  H.ajustado(d.persona?.nombre ?? "", M + 54, H.y, ANCHO_UTIL - 54, 9.5, f, VALOR);
  H.y += 15;

  const cargo = txt(d.persona?.cargo) || "No registrado";
  const area = areaEtiqueta(d.persona?.area ?? null);
  H.texto("Cargo:", M, H.y, 8.5, fb, TINTA);
  H.ajustado(cargo, M + 40, H.y, 205, 9, f, VALOR);
  H.texto("Área:", M + 265, H.y, 8.5, fb, TINTA);
  H.ajustado(area, M + 297, H.y, ANCHO_UTIL - 297, 9, f, VALOR);
  H.y += 15;

  H.texto("Asunto:", M, H.y, 8.5, fb, TINTA);
  H.texto("Memorándum por tardanzas", M + 48, H.y, 9, f, VALOR);
  H.y += 15;

  const periodo = periodoEtiqueta(d.periodo, d.periodo_conteo);
  H.texto("Periodo:", M, H.y, 8.5, fb, TINTA);
  H.texto(periodo, M + 48, H.y, 9, f, VALOR);
  const vez = Number(d.vez_periodo ?? 0);
  if (vez > 0) {
    const etq = `Tardanza N.º ${vez} del periodo`;
    H.texto(etq, M + 220, H.y, 9, f, VALOR);
  }
  const acum = `Memorándum acumulado: N.º ${Number(d.numero_acumulado ?? 0)}`;
  H.texto(acum, ANCHO - M - H.ancho(acum, 8.5, fb), H.y, 8.5, fb, ACENTO);
  H.y += 17;

  // ---------------- Cuerpo ----------------
  H.parrafo(
    "Por medio del presente se deja constancia de las tardanzas registradas en el periodo indicado, " +
    "conforme al Reglamento Interno de Soporte Técnico (artículos 12, 13, 27 y 28). Los minutos de " +
    "tardanza se calculan desde la hora de ingreso establecida, en minutos completos, según la " +
    "marcación registrada en el control de asistencia.",
    9, 12.4,
  );
  H.y += 4;

  // ---------------- Tabla de tardanzas ----------------
  const filasTardanzas = (d.tardanzas ?? []).map((t) => [
    txt(t.fecha),
    txt(t.hora_ingreso) || "-",
    `${t.minutos} min`,
    `${tramoEtiqueta(t.tramo)}${t.en_cliente ? " (cliente)" : ""}`,
  ]);
  H.tabla(
    "Tardanzas del periodo",
    [
      { titulo: "FECHA", ancho: 90 },
      { titulo: "HORA DE INGRESO", ancho: 130 },
      { titulo: "MINUTOS", ancho: 80 },
      { titulo: "TRAMO", ancho: ANCHO_UTIL - 300 },
    ],
    filasTardanzas,
    "Sin tardanzas registradas en el periodo.",
  );

  // ---------------- Tabla de avisos ----------------
  const filasAvisos = (d.avisos ?? []).map((a) => [
    txt(a.fecha_hora),
    txt(a.medio),
    tipoEtiqueta(a.tipo),
  ]);
  H.tabla(
    "Avisos enviados",
    [
      { titulo: "FECHA Y HORA", ancho: 170 },
      { titulo: "MEDIO", ancho: 160 },
      { titulo: "TIPO", ancho: ANCHO_UTIL - 330 },
    ],
    filasAvisos,
    "Sin avisos enviados en el periodo.",
  );

  // ---------------- Plazo y validación ----------------
  H.asegurar(48);
  H.parrafo(
    "De acuerdo con el artículo 28 del Reglamento, el trabajador puede presentar su explicación por " +
    "escrito o por el medio que corresponda hasta el final de su siguiente día de trabajo después de " +
    "recibido este memorándum.",
    8.8, 11.8,
  );
  H.y += 4;

  H.asegurar(46);
  H.rect(M, H.y, ANCHO_UTIL, 44, FONDO);
  H.texto("VALIDACIÓN DEL GERENTE TÉCNICO", M + 8, H.y + 12, 7.5, fb, ACENTO);
  const validador = txt(d.validado_por_nombre) || "Pendiente de validación";
  H.texto(`Validado por: ${validador}`, M + 8, H.y + 26, 8.5, f, VALOR);
  H.texto(`Fecha de validación: ${fechaDia(d.validado_en) || "Pendiente"}`, M + 8, H.y + 38, 8.5, f, VALOR);
  H.y += 54;

  // ---------------- Recepción y firmas (a mano) ----------------
  H.asegurar(118);
  H.tituloSeccion("Constancia de recepción");
  H.texto("Se llena a mano al entregar el memorándum.", M, H.y, 7.5, fi, GRIS);
  H.y += 13;
  H.texto("Fecha y hora de recepción:", M, H.y, 8.3, f, TINTA);
  H.linea(M + 150, H.y + 1, ANCHO - M, H.y + 1);
  H.y += 16;
  H.texto("Explicación del trabajador:", M, H.y, 8.3, f, TINTA);
  H.linea(M + 150, H.y + 1, ANCHO - M, H.y + 1);
  H.y += 15;
  H.linea(M + 150, H.y + 1, ANCHO - M, H.y + 1);
  H.y += 15;
  H.linea(M + 150, H.y + 1, ANCHO - M, H.y + 1);
  H.y += 16;

  const anchoFirma = (ANCHO_UTIL - 40) / 2;
  const topFirma = H.y + 22;
  H.linea(M, topFirma, M + anchoFirma, topFirma, 0.7, TINTA);
  H.linea(ANCHO - M - anchoFirma, topFirma, ANCHO - M, topFirma, 0.7, TINTA);
  H.texto("Firma del trabajador", M + (anchoFirma - H.ancho("Firma del trabajador", 7.5, f)) / 2, topFirma + 10, 7.5, f, GRIS);
  H.texto(
    "Firma de quien entrega",
    ANCHO - M - anchoFirma + (anchoFirma - H.ancho("Firma de quien entrega", 7.5, f)) / 2,
    topFirma + 10, 7.5, f, GRIS,
  );
  H.y = topFirma + 24;

  H.asegurar(20);
  H.texto("Si el trabajador se negó a firmar, nombre del testigo:", M, H.y, 7.8, f, TINTA);
  H.linea(M + 225, H.y + 1, ANCHO - M, H.y + 1);

  // ---------------- Pie de todas las páginas ----------------
  const paginas = doc.getPages();
  paginas.forEach((pg, i) => {
    H.pagina = pg;
    H.pie(i + 1, paginas.length);
  });

  return await doc.save();
}
