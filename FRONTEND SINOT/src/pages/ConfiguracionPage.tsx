import { useEffect, useState } from 'react';
import { ConfirmarDialog } from '@/components/ui/ConfirmarDialog';
import { VistaCargando, VistaError } from '@/components/ui/EstadoVista';
import { botonPrimario } from '@/components/ui/botones';
import { ConfiguracionWhatsAppPlaceholder } from '@/components/sinot/WhatsAppPendiente';
import {
  guardarConfiguracionSinot,
  obtenerConfiguracionSinot,
  whatsappHabilitado,
} from '@/services/sinotService';
import type { AccionRegla, PeriodoConteo, SinotConfiguracion, SinotRegla } from '@/types/sinot';
import { anioActualLima } from '@/utils/fechaLima';

const acciones: { id: AccionRegla; etiqueta: string }[] = [
  { id: 'aviso', etiqueta: 'Aviso' },
  { id: 'advertencia', etiqueta: 'Advertencia' },
  { id: 'memorandum', etiqueta: 'Memorándum' },
];
const campo =
  'min-h-9 w-full rounded-lg border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900 focus-visible:outline-blue-700';
export function ConfiguracionPage() {
  const [configuracion, setConfiguracion] = useState<SinotConfiguracion | null>(null);
  const [reglas, setReglas] = useState<SinotRegla[]>([]);
  const [periodo, setPeriodo] = useState<PeriodoConteo>('mes');
  const [formato, setFormato] = useState('MEM-AAAA-NNNN');
  const [cargando, setCargando] = useState(true);
  const [procesando, setProcesando] = useState(false);
  const [confirmacion, setConfirmacion] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [mensaje, setMensaje] = useState<string | null>(null);

  const cargar = async () => {
    setCargando(true);
    setError(null);
    try {
      const respuesta = await obtenerConfiguracionSinot();
      setConfiguracion(respuesta.configuracion);
      setReglas(respuesta.reglas.sort((a, b) => a.vez - b.vez));
      setPeriodo(respuesta.configuracion.periodo_conteo);
      setFormato(respuesta.configuracion.formato_numeracion);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo cargar la configuración.');
    } finally {
      setCargando(false);
    }
  };

  useEffect(() => {
    void cargar();
  }, []);

  const actualizarAccion = (id: string, accion: AccionRegla) => {
    setReglas((actuales) =>
      actuales.map((regla) => (regla.id === id ? { ...regla, accion } : regla)),
    );
  };

  const guardar = async () => {
    setError(null);
    setProcesando(true);
    try {
      await guardarConfiguracionSinot({
        periodo_conteo: periodo,
        formato_numeracion: formato.trim(),
        reglas: reglas.map(({ id, vez, accion }) => ({ id, vez, accion })),
      });
      setMensaje('Configuración guardada.');
      setConfirmacion(false);
      await cargar();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo guardar la configuración.');
    } finally {
      setProcesando(false);
    }
  };

  const vistaPrevia = formato.replaceAll('AAAA', anioActualLima()).replaceAll('NNNN', '0001');
  if (cargando) return <VistaCargando mensaje="Cargando configuración..." />;
  if (error && !configuracion)
    return <VistaError mensaje={error} onReintentar={() => void cargar()} />;

  return (
    <div className="space-y-3">
      <header>
        <h1 className="text-xl font-bold tracking-tight text-slate-950">Configuración</h1>
        <p className="text-xs text-slate-600">
          Cambios de periodo o reglas pueden afectar el conteo.
        </p>
      </header>
      {error && <VistaError mensaje={error} onReintentar={() => void cargar()} />}
      {mensaje && (
        <p
          className="rounded-lg border border-emerald-300 bg-emerald-50 px-3 py-2 text-sm text-emerald-900"
          role="status"
        >
          {mensaje}
        </p>
      )}
      {configuracion && (
        <form
          onSubmit={(event) => {
            event.preventDefault();
            setConfirmacion(true);
          }}
          className="space-y-3"
        >
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="mb-3 text-sm font-bold">Periodo y numeración</h2>
            <div className="grid gap-3 sm:grid-cols-2">
              <div>
                <label htmlFor="periodo-conteo" className="mb-1 block text-xs font-semibold">
                  Periodo de conteo
                </label>
                <select
                  id="periodo-conteo"
                  value={periodo}
                  onChange={(event) => setPeriodo(event.target.value as PeriodoConteo)}
                  className={campo}
                >
                  <option value="mes">Mes calendario</option>
                  <option value="semana">Semana (lunes a sábado)</option>
                </select>
              </div>
              <div>
                <label htmlFor="formato-numero" className="mb-1 block text-xs font-semibold">
                  Formato de numeración
                </label>
                <input
                  id="formato-numero"
                  required
                  value={formato}
                  onChange={(event) => setFormato(event.target.value)}
                  className={campo}
                />
                <p className="mt-1 text-xs text-slate-600">
                  Vista previa: <span className="font-semibold">{vistaPrevia}</span>
                </p>
              </div>
            </div>
          </section>
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="mb-2 text-sm font-bold">Reglas por vez</h2>
            {reglas.length ? (
              <>
                <div className="overflow-x-auto">
                  <table className="hidden w-full text-left text-sm md:table">
                    <thead className="bg-slate-50 text-xs">
                      <tr>
                        <th className="px-2 py-2">Ocurrencia</th>
                        <th className="px-2 py-2">Acción</th>
                        <th className="px-2 py-2">Días descuento</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {reglas.map((regla) => (
                        <tr key={regla.id}>
                          <td className="px-2 py-2">
                            {regla.vez === 4 ? '4.ª o más' : `${regla.vez}.ª`}
                          </td>
                          <td className="px-2 py-2">
                            <label className="sr-only" htmlFor={`accion-regla-${regla.id}`}>
                              Acción para {regla.vez === 4 ? '4.ª o más' : `${regla.vez}.ª`}
                            </label>
                            <select
                              id={`accion-regla-${regla.id}`}
                              value={regla.accion}
                              onChange={(event) =>
                                actualizarAccion(regla.id, event.target.value as AccionRegla)
                              }
                              className={campo}
                            >
                              {acciones.map((accion) => (
                                <option key={accion.id} value={accion.id}>
                                  {accion.etiqueta}
                                </option>
                              ))}
                            </select>
                          </td>
                          <td className="px-2 py-2">
                            <input
                              aria-label={`Días descuento vez ${regla.vez}`}
                              readOnly
                              value={0}
                              className={`${campo} w-20 bg-slate-50`}
                            />
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                <ul className="space-y-2 md:hidden" aria-label="Reglas por vez">
                  {reglas.map((regla) => (
                    <li
                      key={regla.id}
                      className="grid grid-cols-2 items-center gap-2 rounded-lg border border-slate-200 p-3"
                    >
                      <div>
                        <p className="text-sm font-semibold">
                          {regla.vez === 4 ? '4.ª o más' : `${regla.vez}.ª ocurrencia`}
                        </p>
                        <label
                          htmlFor={`accion-regla-movil-${regla.id}`}
                          className="text-xs text-slate-600"
                        >
                          Acción
                        </label>
                      </div>
                      <select
                        id={`accion-regla-movil-${regla.id}`}
                        value={regla.accion}
                        onChange={(event) =>
                          actualizarAccion(regla.id, event.target.value as AccionRegla)
                        }
                        className={campo}
                      >
                        {acciones.map((accion) => (
                          <option key={accion.id} value={accion.id}>
                            {accion.etiqueta}
                          </option>
                        ))}
                      </select>
                      <label
                        htmlFor={`descuento-regla-movil-${regla.id}`}
                        className="text-xs text-slate-600"
                      >
                        Días descuento
                      </label>
                      <input
                        id={`descuento-regla-movil-${regla.id}`}
                        readOnly
                        value={0}
                        className={`${campo} bg-slate-50`}
                      />
                    </li>
                  ))}
                </ul>
              </>
            ) : (
              <p className="text-sm text-slate-600">No hay reglas configuradas.</p>
            )}
          </section>
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="text-sm font-bold">Límites de tramos (solo lectura)</h2>
            <p className="mb-2 text-xs text-slate-600">
              Valores suministrados por la configuración del núcleo; esta pantalla no los calcula.
            </p>
            <ul className="grid gap-1 sm:grid-cols-2">
              {configuracion.tramos.map((tramo) => (
                <li key={tramo.tramo} className="rounded-lg bg-slate-50 px-2.5 py-2 text-xs">
                  <span className="font-semibold">{tramo.etiqueta}</span> · {tramo.min_desde}–
                  {tramo.min_hasta ?? 'más'} min
                </li>
              ))}
            </ul>
          </section>
          {whatsappHabilitado() && (
            <section className="rounded-xl border border-dashed border-slate-300 bg-white p-3">
              <h2 className="text-sm font-bold">Plantillas y proveedor</h2>
              <ConfiguracionWhatsAppPlaceholder />
            </section>
          )}
          <div className="flex justify-end">
            <button type="submit" disabled={procesando || cargando} className={botonPrimario}>
              Guardar configuración
            </button>
          </div>
        </form>
      )}
      <ConfirmarDialog
        abierto={confirmacion}
        titulo="Confirmar cambios de configuración"
        descripcion="Cambiar el periodo de conteo o las reglas puede afectar los resultados. ¿Deseas continuar?"
        textoConfirmar="Guardar cambios"
        procesando={procesando}
        onCancelar={() => setConfirmacion(false)}
        onConfirmar={() => void guardar()}
      />
    </div>
  );
}
