import { AlertCircle, Inbox, Loader2, RefreshCw } from 'lucide-react';
import { botonSecundario } from './botones';

export function VistaCargando({ mensaje = 'Cargando información...' }: { mensaje?: string }) {
  return (
    <div
      className="flex flex-col items-center justify-center gap-2 rounded-xl border border-slate-200 bg-white p-8 text-slate-600"
      role="status"
    >
      <Loader2 className="size-6 animate-spin text-blue-700" aria-hidden="true" />
      <p className="text-sm font-medium">{mensaje}</p>
    </div>
  );
}

export function VistaError({
  mensaje,
  onReintentar,
}: {
  mensaje: string;
  onReintentar?: () => void;
}) {
  return (
    <div
      className="flex flex-col items-start justify-between gap-3 rounded-xl border border-rose-200 bg-rose-50 p-4 text-rose-900 sm:flex-row sm:items-center"
      role="alert"
    >
      <div className="flex items-start gap-2.5">
        <AlertCircle className="mt-0.5 size-5 shrink-0 text-rose-700" aria-hidden="true" />
        <div>
          <p className="text-sm font-semibold">No se pudo completar la operación</p>
          <p className="text-xs text-rose-800">{mensaje}</p>
        </div>
      </div>
      {onReintentar && (
        <button type="button" onClick={onReintentar} className={botonSecundario}>
          <RefreshCw className="size-3.5" aria-hidden="true" />
          <span>Reintentar</span>
        </button>
      )}
    </div>
  );
}

export function VistaVacia({ titulo, detalle }: { titulo: string; detalle?: string }) {
  return (
    <div className="flex flex-col items-center justify-center gap-1.5 rounded-xl border border-dashed border-slate-300 bg-white p-8 text-center">
      <Inbox className="size-7 text-slate-400" aria-hidden="true" />
      <p className="text-sm font-semibold text-slate-700">{titulo}</p>
      {detalle && <p className="text-xs text-slate-500">{detalle}</p>}
    </div>
  );
}
