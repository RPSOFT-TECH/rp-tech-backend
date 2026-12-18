import { useCallback, useEffect, useMemo, useState } from 'react';
import {
  EstadoMemorandumBadge,
  EstadoTardanzaBadge,
  TramoBadge,
} from '@/components/ui/EstadoBadge';
import { VistaCargando, VistaError, VistaVacia } from '@/components/ui/EstadoVista';
import { botonPrimario } from '@/components/ui/botones';
import { listarPersonasAsistencia, obtenerHistorialPersona } from '@/services/sinotService';
import type { AsistenciaPersona, HistorialPersonaRespuesta } from '@/types/sinot';
import { formatearFechaCortaLima, formatearFechaHoraLima } from '@/utils/fechaLima';

const campo =
  'min-h-10 w-full rounded-lg border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900 focus-visible:outline-blue-700';

export function HistorialPage() {
  const [personas, setPersonas] = useState<AsistenciaPersona[]>([]);
  const [busqueda, setBusqueda] = useState('');
  const [personaId, setPersonaId] = useState('');
  const [historial, setHistorial] = useState<HistorialPersonaRespuesta | null>(null);
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const cargarPersonas = useCallback(async () => {
    setCargando(true);
    setError(null);
    try {
      const resultado = await listarPersonasAsistencia();
      setPersonas(resultado);
      setPersonaId((actual) => actual || resultado[0]?.id || '');
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo cargar la lista de personas.');
    } finally {
      setCargando(false);
    }
  }, []);

  useEffect(() => {
    void cargarPersonas();
  }, [cargarPersonas]);

  const personasFiltradas = useMemo(() => {
    const termino = busqueda.trim().toLocaleLowerCase('es');
    if (!termino) return personas;
    return personas.filter((persona) =>
      persona.nombre_mostrar.toLocaleLowerCase('es').includes(termino),
    );
  }, [busqueda, personas]);

  const consultar = useCallback(async () => {
    if (!personaId) return;
    setCargando(true);
    setError(null);
    try {
      setHistorial(await obtenerHistorialPersona(personaId));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo cargar el historial de la persona.');
      setHistorial(null);
    } finally {
      setCargando(false);
    }
  }, [personaId]);

  useEffect(() => {
    if (personaId) void consultar();
  }, [consultar, personaId]);

  return (
    <div className="space-y-3">
      <header>
        <h1 className="text-xl font-bold tracking-tight text-slate-950">Historial por persona</h1>
        <p className="text-xs text-slate-600">
          Consulta tardanzas, memorándums y eventos relacionados.
        </p>
      </header>
      {error && (
        <VistaError
          mensaje={error}
          onReintentar={() => void (personas.length ? consultar() : cargarPersonas())}
        />
      )}
      <section className="grid gap-2 rounded-xl border border-slate-200 bg-white p-3 sm:grid-cols-[minmax(0,1fr)_minmax(220px,0.7fr)_auto] sm:items-end">
        <div>
          <label
            htmlFor="buscar-persona"
            className="mb-1 block text-xs font-semibold text-slate-700"
          >
            Buscar persona
          </label>
          <input
            id="buscar-persona"
            value={busqueda}
            onChange={(event) => setBusqueda(event.target.value)}
            className={campo}
            placeholder="Filtrar la lista"
          />
        </div>
        <div>
          <label
            htmlFor="seleccionar-persona"
            className="mb-1 block text-xs font-semibold text-slate-700"
          >
            Persona (selecciona de la lista)
          </label>
          <select
            id="seleccionar-persona"
            value={personasFiltradas.some((persona) => persona.id === personaId) ? personaId : ''}
            disabled={!personasFiltradas.length}
            onChange={(event) => setPersonaId(event.target.value)}
            className={campo}
          >
            {!personasFiltradas.length && (
              <option value="">No hay coincidencias para la búsqueda</option>
            )}
            {personasFiltradas.map((persona) => (
              <option key={persona.id} value={persona.id}>
                {persona.nombre_mostrar}
              </option>
            ))}
          </select>
        </div>
        <button
          type="button"
          className={botonPrimario}
          onClick={() => void consultar()}
          disabled={!personaId || cargando}
        >
          Consultar
        </button>
      </section>

      {cargando && !historial ? <VistaCargando mensaje="Cargando historial..." /> : null}
      {!cargando && personas.length === 0 && !error ? (
        <VistaVacia titulo="No hay personas disponibles." />
      ) : null}
      {historial && (
        <div className="space-y-3">
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="text-base font-bold">{historial.persona.nombre_mostrar}</h2>
            <p className="text-xs text-slate-600">
              {historial.persona.cargo ?? 'Cargo pendiente'} · {historial.persona.area} · Aplica
              reglamento: {historial.persona.aplica_reglamento ? 'Sí' : 'No'}
            </p>
            <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-3">
              <div className="rounded-lg bg-slate-50 p-2">
                <p className="text-xs text-slate-500">Periodo actual</p>
                <p className="text-sm font-bold">{historial.periodo_actual}</p>
              </div>
              <div className="rounded-lg bg-slate-50 p-2">
                <p className="text-xs text-slate-500">Conteo del periodo</p>
                <p className="text-sm font-bold">{historial.conteo_periodo}</p>
              </div>
              <div className="rounded-lg bg-slate-50 p-2">
                <p className="text-xs text-slate-500">Memorándums acumulados</p>
                <p className="text-sm font-bold">
                  {
                    historial.memorandums.filter(
                      (memo) => memo.estado !== 'sin_efecto' && memo.estado !== 'anulado',
                    ).length
                  }
                </p>
              </div>
            </div>
          </section>
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="mb-2 text-sm font-bold">Tardanzas</h2>
            {historial.tardanzas.length === 0 ? (
              <VistaVacia titulo="No hay tardanzas registradas." />
            ) : (
              <>
                <div className="overflow-x-auto">
                  <table className="hidden w-full text-left text-xs md:table">
                    <thead className="bg-slate-50">
                      <tr>
                        <th className="px-2 py-2">Fecha</th>
                        <th className="px-2 py-2">Hora</th>
                        <th className="px-2 py-2">Min.</th>
                        <th className="px-2 py-2">Tramo</th>
                        <th className="px-2 py-2">Vez / acción</th>
                        <th className="px-2 py-2">Estado</th>
                      </tr>
                    </thead>
                    <tbody className="divide-y divide-slate-100">
                      {historial.tardanzas.map((tardanza) => (
                        <tr key={tardanza.id}>
                          <td className="px-2 py-2">{formatearFechaCortaLima(tardanza.fecha)}</td>
                          <td className="px-2 py-2">{tardanza.hora_ingreso}</td>
                          <td className="px-2 py-2">{tardanza.minutos}</td>
                          <td className="px-2 py-2">
                            <TramoBadge tramo={tardanza.tramo} />
                          </td>
                          <td className="px-2 py-2">
                            {tardanza.vez ?? '—'} · {tardanza.accion}
                          </td>
                          <td className="px-2 py-2">
                            <EstadoTardanzaBadge estado={tardanza.estado} />
                          </td>
                        </tr>
                      ))}
                    </tbody>
                  </table>
                </div>
                <ul className="space-y-2 md:hidden" aria-label="Tardanzas">
                  {historial.tardanzas.map((tardanza) => (
                    <li
                      key={tardanza.id}
                      className="space-y-1 rounded-lg border border-slate-200 p-3 text-xs"
                    >
                      <p className="font-semibold text-slate-900">
                        {formatearFechaCortaLima(tardanza.fecha)} · {tardanza.hora_ingreso}
                      </p>
                      <p className="text-slate-700">
                        {tardanza.minutos} min · {tardanza.vez ?? 'Sin ocurrencia'} ·{' '}
                        {tardanza.accion}
                      </p>
                      <div className="flex flex-wrap gap-1">
                        <TramoBadge tramo={tardanza.tramo} />
                        <EstadoTardanzaBadge estado={tardanza.estado} />
                      </div>
                    </li>
                  ))}
                </ul>
              </>
            )}
          </section>
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="mb-2 text-sm font-bold">Memorándums acumulados</h2>
            {historial.memorandums.length === 0 ? (
              <VistaVacia titulo="No hay memorándums relacionados." />
            ) : (
              <ul className="grid gap-2 sm:grid-cols-2">
                {historial.memorandums.map((memo) => (
                  <li
                    key={memo.id}
                    className="flex items-center justify-between gap-2 rounded-lg border border-slate-200 p-2"
                  >
                    <span>
                      <span className="block text-xs font-bold">{memo.numero}</span>
                      <span className="text-xs text-slate-600">
                        {memo.periodo} · acumulado {memo.numero_acumulado}
                      </span>
                    </span>
                    <EstadoMemorandumBadge estado={memo.estado} />
                  </li>
                ))}
              </ul>
            )}
          </section>
          <section className="rounded-xl border border-slate-200 bg-white p-3">
            <h2 className="mb-2 text-sm font-bold">Línea de eventos</h2>
            {historial.eventos.length === 0 ? (
              <VistaVacia titulo="No hay eventos relacionados." />
            ) : (
              <ol className="space-y-2 border-l-2 border-slate-200 pl-3">
                {historial.eventos.map((evento) => (
                  <li key={evento.id} className="relative text-xs">
                    <span
                      className="absolute -left-[1.05rem] top-1 size-2 rounded-full bg-blue-700"
                      aria-hidden="true"
                    />
                    <p className="font-semibold">{evento.accion.replaceAll('_', ' ')}</p>
                    <p className="text-slate-600">
                      {evento.usuario_nombre} · {formatearFechaHoraLima(evento.creado_en)}
                    </p>
                  </li>
                ))}
              </ol>
            )}
          </section>
        </div>
      )}
    </div>
  );
}
