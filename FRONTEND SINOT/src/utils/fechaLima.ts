import { addDays, format, getISODay, parseISO } from 'date-fns';
import { es } from 'date-fns/locale';
import { formatInTimeZone, toZonedTime } from 'date-fns-tz';

export const ZONA_HORARIA_LIMA = 'America/Lima';

export function ahoraLima(): Date {
  return toZonedTime(new Date(), ZONA_HORARIA_LIMA);
}

export function hoyLimaISO(): string {
  const hoy = formatInTimeZone(new Date(), ZONA_HORARIA_LIMA, 'yyyy-MM-dd');
  const fecha = parseISO(hoy);
  // Si es domingo (7), retrocede al sábado laboral más reciente
  if (getISODay(fecha) === 7) {
    return format(addDays(fecha, -1), 'yyyy-MM-dd');
  }
  return hoy;
}

export function esDiaLaboralLima(fechaISO: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(fechaISO)) return false;
  const dia = getISODay(parseISO(fechaISO));
  return dia >= 1 && dia <= 6;
}

export function sumarDiasISO(fechaISO: string, dias: number): string {
  return format(addDays(parseISO(fechaISO), dias), 'yyyy-MM-dd');
}

export function siguienteDiaLaboralISO(fechaISO: string): string {
  let siguiente = sumarDiasISO(fechaISO, 1);
  if (getISODay(parseISO(siguiente)) === 7) {
    siguiente = sumarDiasISO(siguiente, 1);
  }
  return siguiente;
}

export function formatearFechaCortaLima(valor: string | null | undefined): string {
  if (!valor) return '—';
  if (/^\d{4}-\d{2}-\d{2}$/.test(valor)) {
    return format(parseISO(valor), 'dd/MM/yyyy', { locale: es });
  }
  return formatInTimeZone(new Date(valor), ZONA_HORARIA_LIMA, 'dd/MM/yyyy', { locale: es });
}

export function formatearFechaHoraLima(valor: string | null | undefined): string {
  if (!valor) return '—';
  return formatInTimeZone(new Date(valor), ZONA_HORARIA_LIMA, 'dd/MM/yyyy HH:mm', { locale: es });
}

export function ahoraLimaISO(): string {
  return formatInTimeZone(new Date(), ZONA_HORARIA_LIMA, "yyyy-MM-dd'T'HH:mm:ssXXX");
}

export function horaActualLimaInput(): string {
  return formatInTimeZone(new Date(), ZONA_HORARIA_LIMA, "yyyy-MM-dd'T'HH:mm");
}

export function fechaHoraLimaInputAISO(valor: string): string {
  const fecha = new Date(`${valor}:00-05:00`);
  if (Number.isNaN(fecha.getTime())) {
    throw new Error('La fecha y hora de recepción no son válidas.');
  }
  return formatInTimeZone(fecha, ZONA_HORARIA_LIMA, "yyyy-MM-dd'T'HH:mm:ssXXX");
}

export function anioActualLima(): string {
  return formatInTimeZone(new Date(), ZONA_HORARIA_LIMA, 'yyyy');
}

export function periodoMesLima(fechaISO = hoyLimaISO()): string {
  return fechaISO.slice(0, 7);
}

export function rangoSemanaLima(fechaISO = hoyLimaISO()): { inicio: string; fin: string } {
  const fecha = parseISO(fechaISO);
  const dia = getISODay(fecha);
  const inicio = format(addDays(fecha, 1 - dia), 'yyyy-MM-dd');
  return { inicio, fin: format(addDays(parseISO(inicio), 5), 'yyyy-MM-dd') };
}

export function periodoSemanaLima(fechaISO = hoyLimaISO()): string {
  const { inicio, fin } = rangoSemanaLima(fechaISO);
  return `${formatearFechaCortaLima(inicio)} – ${formatearFechaCortaLima(fin)}`;
}
