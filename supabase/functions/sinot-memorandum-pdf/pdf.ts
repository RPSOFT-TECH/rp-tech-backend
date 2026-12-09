// Genera el PDF A4 del memorándum SINOT con npm:pdf-lib@1.17.1.
// Diseño compacto: cabe en 1 sola página hasta 6 tardanzas y 4 avisos,
// incluyendo recuadros en blanco para llenar a mano al entregar.
import { PDFDocument, PDFFont, PDFPage, rgb, RGB, StandardFonts } from "npm:pdf-lib@1.17.1";

export interface TardanzaPdf {
  fecha: string;
  hora_ingreso: string | null;
  minutos: number;
  tramo: string;
  vez: number | null;
  estado: string;
  en_cliente?: boolean;
}

export interface AvisoPdf {
  tipo: string;
  estado: string;
  proveedor: string | null;
  enviado_en: string | null;
  texto: string;
}

export interface DatosMemorandumPdf {
  empresa: { nombre: string; ruc: string | null; parametros?: Record<string, unknown> };
  memorandum: {
    id: string;
    numero: string;
    periodo: string;
    numero_acumulado: number;
    validado_en: string;
  };
  trabajador: {
    nombre_mostrar: string;
    cargo: string;
    area: string;
  };
  gerente_nombre: string | null;
  tardanzas: TardanzaPdf[];
  avisos: AvisoPdf[];
}

const TINTA = rgb(0.11, 0.11, 0.14);
const VALOR = rgb(0.07, 0.13, 0.25);
const GRIS = rgb(0.38, 0.38, 0.44);
const BORDE = rgb(0.48, 0.48, 0.54);
const RAYA = rgb(0.86, 0.86, 0.9);
const FONDO_SUAVE = rgb(0.95, 0.96, 0.98);
const ROJO = rgb(0.72, 0.18, 0.16);
const BLANCO = rgb(1, 1, 1);

const AREA_ETQ: Record<string, string> = {
  soporte_tecnico: "Soporte Técnico",
  administracion: "Administración",
  ventas: "Ventas",
  otra: "Otra",
  por_confirmar: "Por confirmar",
};

const TRAMO_ETQ: Record<string, string> = {
  a_tiempo: "A tiempo",
  leve: "Leve",
  grave: "Grave",
  muy_grave: "Muy grave",
  fuera_de_hora: "Fuera de hora",
};

const EXTRA = "€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ";
function limpiar(t: unknown): string {
  return String(t ?? "")
    .replace(/\r/g, "")
    .replace(/\t/g, "  ")
    .split("")
    .map((c) => (c === "\n" || (c.charCodeAt(0) >= 32 && c.charCodeAt(0) <= 255) || EXTRA.includes(c) ? c : ""))
    .join("");
}

const TZ = "America/Lima";
function fechaCorta(iso?: string | null): string {
  if (!iso) return "—";
  if (/^\d{4}-\d{2}-\d{2}$/.test(iso)) {
    const [a, m, d] = iso.split("-");
    return `${d}/${m}/${a}`;
  }
  const dt = new Date(iso);
  if (Number.isNaN(dt.getTime())) return iso.slice(0, 10);
  return new Intl.DateTimeFormat("es-PE", {
    timeZone: TZ,
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
  }).format(dt);
}

function fechaHora(iso?: string | null): string {
  if (!iso) return "—";
  const dt = new Date(iso);
  if (Number.isNaN(dt.getTime())) return iso;
  return new Intl.DateTimeFormat("es-PE", {
    timeZone: TZ,
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  }).format(dt);
}

function colorHex(hex: unknown, defecto: RGB): RGB {
  const m = /^#?([0-9a-f]{6})$/i.exec(String(hex ?? "").trim());
  if (!m) return defecto;
  const n = parseInt(m[1], 16);
  return rgb(((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255);
}

class HojaA4 {
  readonly W = 595.28;
  readonly H = 841.89;
  readonly M = 32;
  readonly PIE_H = 30;
  pagina!: PDFPage;

  constructor(
    public doc: PDFDocument,
    public f: PDFFont,
    public fb: PDFFont,
    public acento: RGB,
    public oscuro: RGB,
  ) {}

  nueva(): PDFPage {
    this.pagina = this.doc.addPage([this.W, this.H]);
    this.pagina.drawRectangle({ x: 0, y: this.H - 11, width: this.W, height: 11, color: this.oscuro });
    this.pagina.drawRectangle({ x: 0, y: this.H - 14, width: this.W, height: 3, color: this.acento });
    return this.pagina;
  }

  Y(top: number): number {
    return this.H - top;
  }

  texto(t: string, x: number, base: number, tam: number, fuente = this.f, c = TINTA) {
    const s = limpiar(t);
    if (s) this.pagina.drawText(s, { x, y: this.Y(base), size: tam, font: fuente, color: c });
  }

  ancho(t: string, tam: number, fuente = this.f): number {
    return fuente.widthOfTextAtSize(limpiar(t), tam);
  }

  ajustado(t: string, x: number, base: number, maxW: number, tam = 8.5, fuente = this.f, c = VALOR) {
    let s = limpiar(t);
    let z = tam;
    while (z > 6.5 && fuente.widthOfTextAtSize(s, z) > maxW) z -= 0.5;
    while (s.length > 1 && fuente.widthOfTextAtSize(s, z) > maxW) s = s.slice(0, -2) + "…";
    this.texto(s, x, base, z, fuente, c);
  }

  envolver(texto: string, fuente: PDFFont, tam: number, maxW: number): string[] {
    const out: string[] = [];
    for (const parrafo of limpiar(texto).split("\n")) {
      let linea = "";
      for (const pal of parrafo.split(" ")) {
        const p = linea ? `${linea} ${pal}` : pal;
        if (fuente.widthOfTextAtSize(p, tam) <= maxW) {
          linea = p;
        } else {
          if (linea) out.push(linea);
          linea = pal;
        }
      }
      if (linea) out.push(linea);
    }
    return out;
  }

  rect(x: number, top: number, w: number, h: number, relleno?: RGB, borde?: RGB, lw = 0.6) {
    this.pagina.drawRectangle({
      x,
      y: this.Y(top + h),
      width: w,
      height: h,
      color: relleno,
      borderColor: borde,
      borderWidth: borde ? lw : 0,
    });
  }

  linea(x1: number, top1: number, x2: number, top2: number, c = RAYA, lw = 0.5) {
    this.pagina.drawLine({
      start: { x: x1, y: this.Y(top1) },
      end: { x: x2, y: this.Y(top2) },
      thickness: lw,
      color: c,
    });
  }
}

export async function generarMemorandumPdf(d: DatosMemorandumPdf): Promise<{ bytes: Uint8Array; paginas: number }> {
  const doc = await PDFDocument.create();
  doc.setTitle(`Memorándum ${d.memorandum.numero}`);
  doc.setAuthor(d.empresa.nombre);
  doc.setCreator("RP-TECH SINOT");

  const [f, fb] = await Promise.all([
    doc.embedFont(StandardFonts.Helvetica),
    doc.embedFont(StandardFonts.HelveticaBold),
  ]);

  const pdfCfg = (d.empresa.parametros?.pdf ?? {}) as Record<string, unknown>;
  const acento = colorHex(pdfCfg.color, rgb(0.16, 0.34, 0.58));
  const oscuro = colorHex(pdfCfg.color_oscuro, rgb(0.15, 0.18, 0.24));

  const H = new HojaA4(doc, f, fb, acento, oscuro);
  const M = H.M;
  const ancho = H.W - M * 2;
  const limiteY = H.H - H.PIE_H - 14;

  H.nueva();
  let top = 24;

  // 1. Encabezado: empresa, número correlativo y número acumulado
  H.ajustado(d.empresa.nombre.toUpperCase(), M, top + 11, ancho * 0.58, 11.5, fb, oscuro);
  if (d.empresa.ruc) {
    H.texto(`RUC ${d.empresa.ruc}`, M, top + 22, 7.8, f, GRIS);
  }

  const numTxt = `N° ${d.memorandum.numero}`;
  H.texto(numTxt, H.W - M - H.ancho(numTxt, 12.5, fb), top + 11, 12.5, fb, ROJO);
  const acumTxt = `Memorándum acumulado N° ${d.memorandum.numero_acumulado}`;
  H.texto(acumTxt, H.W - M - H.ancho(acumTxt, 8.2, fb), top + 23, 8.2, fb, acento);

  top += 30;
  H.linea(M, top, H.W - M, top, acento, 1.0);
  top += 15;

  const titulo = "MEMORÁNDUM DE AMONESTACIÓN POR TARDANZAS";
  H.texto(titulo, (H.W - H.ancho(titulo, 12, fb)) / 2, top, 12, fb, oscuro);
  top += 10;

  // 2. Metadatos del trabajador y documento
  const boxH = 56;
  H.rect(M, top, ancho, boxH, FONDO_SUAVE, BORDE, 0.6);
  const colDer = M + ancho * 0.56;

  const filaMeta = (etq: string, val: string, x: number, y: number, maxW: number) => {
    H.texto(`${etq}:`, x, y, 7.8, fb, GRIS);
    const lw = H.ancho(`${etq}:`, 7.8, fb) + 5;
    H.ajustado(val, x + lw, y, maxW - lw, 8.3, fb, VALOR);
  };

  filaMeta("Trabajador", d.trabajador.nombre_mostrar, M + 9, top + 14, ancho * 0.54 - 12);
  filaMeta("Fecha", fechaCorta(d.memorandum.validado_en), colDer, top + 14, ancho * 0.44 - 9);

  filaMeta("Cargo", d.trabajador.cargo, M + 9, top + 30, ancho * 0.54 - 12);
  filaMeta("Periodo", d.memorandum.periodo, colDer, top + 30, ancho * 0.44 - 9);

  const areaNombre = AREA_ETQ[d.trabajador.area] ?? d.trabajador.area;
  filaMeta("Área", areaNombre, M + 9, top + 46, ancho * 0.54 - 12);
  filaMeta("N° Acumulado", String(d.memorandum.numero_acumulado), colDer, top + 46, ancho * 0.44 - 9);

  top += boxH + 10;

  // 3. Texto formal breve
  const cuerpo =
    `Por medio del presente documento se deja constancia del registro acumulado de tardanzas ` +
    `correspondientes al periodo ${d.memorandum.periodo}, conforme al Reglamento Interno de Trabajo ` +
    `y control de asistencia vigente. Se exhorta a cumplir estrictamente con el horario de ingreso ` +
    `establecido para evitar medidas disciplinarias adicionales.`;

  for (const l of H.envolver(cuerpo, f, 8.4, ancho)) {
    H.texto(l, M, top + 8.5, 8.4, f, TINTA);
    top += 11.2;
  }
  top += 8;

  const asegurarEspacio = (necesario: number) => {
    if (top + necesario > limiteY) {
      H.nueva();
      top = 30;
    }
  };

  // 4. Tabla de tardanzas
  const dibujarCabeceraTardanzas = () => {
    H.texto("1. DETALLE DE TARDANZAS REGISTRADAS", M, top + 8.5, 8.5, fb, oscuro);
    top += 12;
    H.rect(M, top, ancho, 16, oscuro);
    H.texto("#", M + 6, top + 11, 7.3, fb, BLANCO);
    H.texto("FECHA", M + 26, top + 11, 7.3, fb, BLANCO);
    H.texto("INGRESO", M + 100, top + 11, 7.3, fb, BLANCO);
    H.texto("MIN.", M + 162, top + 11, 7.3, fb, BLANCO);
    H.texto("TRAMO", M + 210, top + 11, 7.3, fb, BLANCO);
    H.texto("VEZ", M + 308, top + 11, 7.3, fb, BLANCO);
    H.texto("ESTADO / OBS.", M + 348, top + 11, 7.3, fb, BLANCO);
    top += 16;
  };

  asegurarEspacio(44);
  dibujarCabeceraTardanzas();

  const tardanzas = Array.isArray(d.tardanzas) ? d.tardanzas : [];
  if (!tardanzas.length) {
    H.rect(M, top, ancho, 16, undefined, RAYA, 0.5);
    H.texto("Sin registros de tardanza vinculados.", M + 8, top + 11, 7.8, f, GRIS);
    top += 16;
  } else {
    tardanzas.forEach((t, idx) => {
      if (top + 15 > limiteY) {
        H.nueva();
        top = 30;
        dibujarCabeceraTardanzas();
      }
      const rowBg = idx % 2 === 1 ? FONDO_SUAVE : undefined;
      H.rect(M, top, ancho, 15, rowBg, RAYA, 0.4);
      H.texto(String(idx + 1), M + 6, top + 10.5, 7.8, f, GRIS);
      H.texto(fechaCorta(t.fecha), M + 26, top + 10.5, 7.8, f, VALOR);
      H.texto(t.hora_ingreso ?? "—", M + 100, top + 10.5, 7.8, f, VALOR);
      H.texto(`${t.minutos} min`, M + 162, top + 10.5, 7.8, fb, VALOR);
      H.texto(TRAMO_ETQ[t.tramo] ?? t.tramo, M + 210, top + 10.5, 7.8, f, VALOR);
      H.texto(t.vez ? String(t.vez) : "—", M + 312, top + 10.5, 7.8, f, VALOR);
      const obs = `${t.estado}${t.en_cliente ? " (en cliente)" : ""}`;
      H.ajustado(obs, M + 348, top + 10.5, ancho - 354, 7.8, f, VALOR);
      top += 15;
    });
  }
  top += 10;

  // 5. Tabla de avisos enviados (si viene vacío -> "Pendiente de activación")
  const dibujarCabeceraAvisos = () => {
    H.texto("2. AVISOS Y NOTIFICACIONES ENVIADAS", M, top + 8.5, 8.5, fb, oscuro);
    top += 12;
    H.rect(M, top, ancho, 16, acento);
    H.texto("#", M + 6, top + 11, 7.3, fb, BLANCO);
    H.texto("FECHA ENVÍO", M + 26, top + 11, 7.3, fb, BLANCO);
    H.texto("TIPO", M + 124, top + 11, 7.3, fb, BLANCO);
    H.texto("CANAL", M + 198, top + 11, 7.3, fb, BLANCO);
    H.texto("RESUMEN", M + 258, top + 11, 7.3, fb, BLANCO);
    top += 16;
  };

  asegurarEspacio(44);
  dibujarCabeceraAvisos();

  const avisos = Array.isArray(d.avisos) ? d.avisos : [];
  if (!avisos.length) {
    H.rect(M, top, ancho, 16, undefined, RAYA, 0.5);
    H.texto("Pendiente de activación", M + 8, top + 11, 7.8, f, GRIS);
    top += 16;
  } else {
    avisos.forEach((a, idx) => {
      if (top + 15 > limiteY) {
        H.nueva();
        top = 30;
        dibujarCabeceraAvisos();
      }
      const rowBg = idx % 2 === 1 ? FONDO_SUAVE : undefined;
      H.rect(M, top, ancho, 15, rowBg, RAYA, 0.4);
      H.texto(String(idx + 1), M + 6, top + 10.5, 7.8, f, GRIS);
      H.texto(fechaHora(a.enviado_en), M + 26, top + 10.5, 7.6, f, VALOR);
      H.texto(a.tipo.toUpperCase(), M + 124, top + 10.5, 7.6, fb, VALOR);
      H.texto(a.proveedor ?? "manual", M + 198, top + 10.5, 7.6, f, GRIS);
      H.ajustado(a.texto, M + 258, top + 10.5, ancho - 264, 7.6, f, VALOR);
      top += 15;
    });
  }
  top += 12;

  // 6. Validación del Gerente Técnico + Constancia de entrega y explicación a mano
  asegurarEspacio(185);
  H.rect(M, top, ancho, 22, FONDO_SUAVE, BORDE, 0.5);
  const valTxt = `Validado por Gerencia Técnica${d.gerente_nombre ? ` (${d.gerente_nombre})` : ""} el ${fechaHora(d.memorandum.validado_en)}`;
  H.ajustado(valTxt, M + 9, top + 14, ancho - 18, 8.2, fb, oscuro);
  top += 30;

  H.texto("3. CONSTANCIA DE ENTREGA Y EXPLICACIÓN DEL TRABAJADOR (LLENAR A MANO AL ENTREGAR)", M, top + 8, 8, fb, oscuro);
  top += 12;

  // Recuadro en blanco para explicación / descargos del trabajador (3 renglones)
  const expH = 66;
  H.rect(M, top, ancho, expH, undefined, BORDE, 0.6);
  H.texto("Explicación / descargos del trabajador:", M + 8, top + 12, 7.6, fb, GRIS);
  H.linea(M + 8, top + 28, M + ancho - 8, top + 28, RAYA, 0.6);
  H.linea(M + 8, top + 44, M + ancho - 8, top + 44, RAYA, 0.6);
  H.linea(M + 8, top + 60, M + ancho - 8, top + 60, RAYA, 0.6);
  top += expH + 10;

  // Recuadro en blanco para fecha y hora de recepción
  const recH = 22;
  H.rect(M, top, ancho, recH, FONDO_SUAVE, BORDE, 0.5);
  H.texto("Fecha de recepción:  ____ / ____ / ________", M + 10, top + 14, 8, fb, TINTA);
  H.texto("Hora de recepción:  ____ : ____", M + ancho * 0.54, top + 14, 8, fb, TINTA);
  top += recH + 42;

  // Líneas de firma: Gerente Técnico y Trabajador
  const anchoFirma = (ancho - 44) / 2;
  const xIzq = M;
  const xDer = M + anchoFirma + 44;

  H.linea(xIzq, top, xIzq + anchoFirma, top, TINTA, 0.7);
  const gLbl = d.gerente_nombre || "Gerente Técnico";
  H.texto(gLbl, xIzq + (anchoFirma - H.ancho(gLbl, 8.2, fb)) / 2, top + 11, 8.2, fb, VALOR);
  H.texto("Validación · Gerencia Técnica", xIzq + (anchoFirma - H.ancho("Validación · Gerencia Técnica", 7.3)) / 2, top + 20, 7.3, f, GRIS);

  H.linea(xDer, top, xDer + anchoFirma, top, TINTA, 0.7);
  H.ajustado(
    d.trabajador.nombre_mostrar,
    xDer + Math.max(0, (anchoFirma - H.ancho(d.trabajador.nombre_mostrar, 8.2, fb)) / 2),
    top + 11,
    anchoFirma,
    8.2,
    fb,
    VALOR,
  );
  const rLbl = "Firma del Trabajador";
  H.texto(rLbl, xDer + (anchoFirma - H.ancho(rLbl, 7.3)) / 2, top + 20, 7.3, f, GRIS);

  // Pie en todas las páginas
  const paginas = doc.getPages();
  paginas.forEach((pg, idx) => {
    H.pagina = pg;
    H.linea(M, H.H - H.PIE_H, H.W - M, H.H - H.PIE_H, RAYA, 0.6);
    const izq = `${d.empresa.nombre} · SINOT · Memorándum ${d.memorandum.numero}`;
    H.ajustado(izq, M, H.H - 12, ancho * 0.74, 7.3, f, GRIS);
    const der = `Página ${idx + 1} de ${paginas.length}`;
    H.texto(der, H.W - M - H.ancho(der, 7.3), H.H - 12, 7.3, f, GRIS);
  });

  return { bytes: await doc.save(), paginas: paginas.length };
}
