import { Loader2 } from 'lucide-react';
import type { ReactNode } from 'react';
import { botonPeligro, botonPrimario, botonSecundario } from './botones';

interface ConfirmarDialogProps {
  abierto: boolean;
  titulo: string;
  descripcion: string;
  textoConfirmar?: string;
  variante?: 'peligro' | 'primario';
  procesando?: boolean;
  confirmarDeshabilitado?: boolean;
  detalle?: ReactNode;
  onConfirmar: () => void;
  onCancelar: () => void;
}

export function ConfirmarDialog({
  abierto,
  titulo,
  descripcion,
  textoConfirmar = 'Confirmar',
  variante = 'primario',
  procesando = false,
  confirmarDeshabilitado = false,
  detalle,
  onConfirmar,
  onCancelar,
}: ConfirmarDialogProps) {
  if (!abierto) return null;

  const btnCls = variante === 'peligro' ? botonPeligro : botonPrimario;

  return (
    <div
      className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4"
      role="dialog"
      aria-modal="true"
      aria-labelledby="confirmar-titulo"
    >
      <div className="w-full max-w-md rounded-xl border border-slate-200 bg-white p-5 shadow-xl">
        <h2 id="confirmar-titulo" className="text-base font-bold text-slate-900">
          {titulo}
        </h2>
        <p className="mt-2 text-sm text-slate-600">{descripcion}</p>
        {detalle && <div className="mt-3">{detalle}</div>}
        <div className="mt-5 flex flex-col-reverse gap-2 sm:flex-row sm:justify-end">
          <button
            type="button"
            disabled={procesando}
            onClick={onCancelar}
            className={botonSecundario}
          >
            Cancelar
          </button>
          <button
            type="button"
            disabled={procesando || confirmarDeshabilitado}
            onClick={onConfirmar}
            className={btnCls}
          >
            {procesando && <Loader2 className="size-4 animate-spin" aria-hidden="true" />}
            <span>{textoConfirmar}</span>
          </button>
        </div>
      </div>
    </div>
  );
}
