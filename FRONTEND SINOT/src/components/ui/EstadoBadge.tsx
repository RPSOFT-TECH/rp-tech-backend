import {
  AlertCircle,
  AlertTriangle,
  Ban,
  CheckCircle2,
  Clock,
  FileCheck2,
  HelpCircle,
  Printer,
  Send,
  ShieldAlert,
  ShieldOff,
} from 'lucide-react';
import type {
  AccionTardanza,
  EstadoMemorandum,
  EstadoTardanza,
  TramoTardanza,
} from '@/types/sinot';

const TRAMOS: Record<TramoTardanza, { label: string; cls: string; Icon: typeof Clock }> = {
  a_tiempo: {
    label: 'A tiempo',
    cls: 'bg-emerald-50 text-emerald-800 border-emerald-300',
    Icon: CheckCircle2,
  },
  leve: { label: 'Leve', cls: 'bg-amber-50 text-amber-900 border-amber-300', Icon: Clock },
  grave: {
    label: 'Grave',
    cls: 'bg-orange-50 text-orange-900 border-orange-300',
    Icon: AlertTriangle,
  },
  muy_grave: {
    label: 'Muy grave',
    cls: 'bg-rose-50 text-rose-900 border-rose-300',
    Icon: AlertCircle,
  },
  fuera_de_hora: {
    label: 'Fuera de hora',
    cls: 'bg-purple-50 text-purple-900 border-purple-300',
    Icon: HelpCircle,
  },
};

const ESTADOS_TARDANZA: Record<EstadoTardanza, { label: string; cls: string; Icon: typeof Clock }> =
  {
    vigente: {
      label: 'Vigente',
      cls: 'bg-slate-100 text-slate-800 border-slate-300',
      Icon: CheckCircle2,
    },
    por_decidir: {
      label: 'Por decidir',
      cls: 'bg-purple-50 text-purple-900 border-purple-300',
      Icon: HelpCircle,
    },
    autorizada: {
      label: 'Autorizado',
      cls: 'bg-blue-50 text-blue-900 border-blue-300',
      Icon: CheckCircle2,
    },
    no_autorizada: {
      label: 'Inasistencia (No autorizado)',
      cls: 'bg-rose-50 text-rose-900 border-rose-300',
      Icon: Ban,
    },
    anulada: {
      label: 'Anulada',
      cls: 'bg-slate-100 text-slate-600 border-slate-300',
      Icon: ShieldOff,
    },
  };

const ACCIONES: Record<AccionTardanza, { label: string; cls: string }> = {
  ninguna: { label: 'Sin acción', cls: 'bg-slate-100 text-slate-600 border-slate-300' },
  inasistencia: { label: 'Inasistencia', cls: 'bg-rose-50 text-rose-900 border-rose-300' },
  aviso: { label: 'Aviso', cls: 'bg-sky-50 text-sky-900 border-sky-300' },
  advertencia: { label: 'Advertencia', cls: 'bg-amber-50 text-amber-900 border-amber-300' },
  memorandum: { label: 'Memorándum', cls: 'bg-rose-50 text-rose-900 border-rose-300' },
};

const ESTADOS_MEM: Record<EstadoMemorandum, { label: string; cls: string; Icon: typeof Clock }> = {
  por_validar: {
    label: 'Por validar',
    cls: 'bg-amber-50 text-amber-900 border-amber-300',
    Icon: ShieldAlert,
  },
  por_imprimir: {
    label: 'Por imprimir',
    cls: 'bg-sky-50 text-sky-900 border-sky-300',
    Icon: Printer,
  },
  impreso: {
    label: 'Impreso',
    cls: 'bg-indigo-50 text-indigo-900 border-indigo-300',
    Icon: Printer,
  },
  entregado: { label: 'Entregado', cls: 'bg-blue-50 text-blue-900 border-blue-300', Icon: Send },
  firme: {
    label: 'Firme',
    cls: 'bg-emerald-50 text-emerald-900 border-emerald-300',
    Icon: FileCheck2,
  },
  sin_efecto: {
    label: 'Sin efecto',
    cls: 'bg-slate-100 text-slate-700 border-slate-300',
    Icon: ShieldOff,
  },
  anulado: { label: 'Anulado', cls: 'bg-rose-50 text-rose-900 border-rose-300', Icon: Ban },
};

export function TramoBadge({ tramo }: { tramo: TramoTardanza }) {
  const cfg = TRAMOS[tramo];
  const Icon = cfg.Icon;
  return (
    <span
      className={`inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs font-medium ${cfg.cls}`}
    >
      <Icon className="size-3.5 shrink-0" aria-hidden="true" />
      <span>{cfg.label}</span>
    </span>
  );
}

export function EstadoTardanzaBadge({ estado }: { estado: EstadoTardanza }) {
  const cfg = ESTADOS_TARDANZA[estado];
  const Icon = cfg.Icon;
  return (
    <span
      className={`inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs font-medium ${cfg.cls}`}
    >
      <Icon className="size-3.5 shrink-0" aria-hidden="true" />
      <span>{cfg.label}</span>
    </span>
  );
}

export function AccionBadge({ accion }: { accion: AccionTardanza }) {
  const cfg = ACCIONES[accion];
  return (
    <span
      className={`inline-flex items-center rounded-md border px-2 py-0.5 text-xs font-semibold ${cfg.cls}`}
    >
      {cfg.label}
    </span>
  );
}

export function EstadoMemorandumBadge({ estado }: { estado: EstadoMemorandum }) {
  const cfg = ESTADOS_MEM[estado];
  const Icon = cfg.Icon;
  return (
    <span
      className={`inline-flex items-center gap-1 rounded-full border px-2.5 py-0.5 text-xs font-semibold ${cfg.cls}`}
    >
      <Icon className="size-3.5 shrink-0" aria-hidden="true" />
      <span>{cfg.label}</span>
    </span>
  );
}
