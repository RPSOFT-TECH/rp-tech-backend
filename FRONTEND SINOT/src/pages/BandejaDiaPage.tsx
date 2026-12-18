import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react';
import { Plus, X } from 'lucide-react';
import { ConfirmarDialog } from '@/components/ui/ConfirmarDialog';
import { AccionBadge, EstadoTardanzaBadge, TramoBadge } from '@/components/ui/EstadoBadge';
import { VistaCargando, VistaError, VistaVacia } from '@/components/ui/EstadoVista';
import { botonPeligro, botonPrimario, botonSecundario } from '@/components/ui/botones';
import {
  decidirTardanzaFueraDeHora,
  esTelefonoWhatsAppValido,
  listarPersonasAsistencia,
  obtenerBandejaDia,
  obtenerCatalogosSinot,
  registrarNovedad,
  whatsappHabilitado,
} from '@/services/sinotService';
import { SeccionMensajesWhatsApp } from '@/components/sinot/WhatsAppPendiente';
import type {
  AsistenciaPersona,
  BandejaDiaRespuesta,
  CatalogosSinot,
  SinotTardanza,
  TipoNovedad,
} from '@/types/sinot';
import { esDiaLaboralLima, formatearFechaCortaLima, hoyLimaISO } from '@/utils/fechaLima';

type DecisionPendiente = { tardanza: SinotTardanza; decision: 'autorizada' | 'no_autorizada' };

const campo =
  'min-h-9 w-full rounded-lg border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900 focus-visible:outline-blue-700';
export function BandejaDiaPage() {
  const [fecha, setFecha] = useState(hoyLimaISO());
  const [bandeja, setBandeja] = useState<BandejaDiaRespuesta | null>(null);
  const [catalogos, setCatalogos] = useState<CatalogosSinot | null>(null);
  const [personas, setPersonas] = useState<AsistenciaPersona[]>([]);
  const [cargando, setCargando] = useState(true);
  const [procesando, setProcesando] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [mensaje, setMensaje] = useState<string | null>(null);
  const [decision, setDecision] = useState<DecisionPendiente | null>(null);
  const [motivoDecision, setMotivoDecision] = useState('');
  const [novedadAbierta, setNovedadAbierta] = useState(false);
  const [personaId, setPersonaId] = useState('');
  const [tipo, setTipo] = useState<TipoNovedad>('ingreso_en_cliente');
  const [fechaNovedad, setFechaNovedad] = useState(hoyLimaISO());
  const [horaLlegada, setHoraLlegada] = useState('08:30');
  const [horaLimite, setHoraLimite] = useState('09:30');
  const [motivoNovedad, setMotivoNovedad] = useState('');
  const [recargarMensajes, setRecargarMensajes] = useState(0);

  const cargar = useCallback(
    async (dia = fecha) => {
      setCargando(true);
      setError(null);
      try {
        const [respuesta, opciones, listaPersonas] = await Promise.all([
          obtenerBandejaDia(dia),
          obtenerCatalogosSinot(),
          listarPersonasAsistencia(),
        ]);
        setBandeja(respuesta);
        setCatalogos(opciones);
        setPersonas(listaPersonas);
        setMotivoDecision(opciones.motivos_decision[0]?.id ?? '');
        setMotivoNovedad(opciones.motivos_novedad[0]?.id ?? '');
        setPersonaId((actual) => actual || listaPersonas[0]?.id || '');
      } catch (e) {
        setError(e instanceof Error ? e.message : 'No se pudo cargar la Bandeja del día.');
      } finally {
        setCargando(false);
      }
    },
    [fecha],
  );

  useEffect(() => {
    void cargar(fecha);
  }, [cargar, fecha]);

  const pendientes = useMemo(
    () => bandeja?.tardanzas.filter((t) => t.estado === 'por_decidir') ?? [],
    [bandeja],
  );
  const filas = useMemo(() => bandeja?.tardanzas ?? [], [bandeja]);
  const mostrarAlertasWhatsApp = whatsappHabilitado();
  const personasSinTelefono = useMemo(() => {
    if (!mostrarAlertasWhatsApp) return [];
    const vistas = new Set<string>();
    const nombres: string[] = [];
    for (const tardanza of filas) {
      if (
        tardanza.estado !== 'anulada' &&
        tardanza.tramo !== 'a_tiempo' &&
        !esTelefonoWhatsAppValido(tardanza.telefono) &&
        !vistas.has(tardanza.persona_id)
      ) {
        vistas.add(tardanza.persona_id);
        nombres.push(tardanza.persona_nombre);
      }
    }
    return nombres;
  }, [filas, mostrarAlertasWhatsApp]);

  const cambiarFecha = (valor: string) => {
    if (!valor) return;
    if (!esDiaLaboralLima(valor)) {
      setError('Selecciona un día de lunes a sábado.');
      return;
    }
    setFecha(valor);
  };

  const confirmarDecision = async () => {
    if (!decision || !motivoDecision || procesando) return;
    setProcesando(true);
    setError(null);
    try {
      const motivo =
        catalogos?.motivos_decision.find((opcion) => opcion.id === motivoDecision)?.etiqueta ??
        motivoDecision;
      await decidirTardanzaFueraDeHora({
        tardanzaId: decision.tardanza.id,
        decision: decision.decision,
        motivo,
      });
      setDecision(null);
      setMensaje('La decisión quedó registrada.');
      await cargar(fecha);
      setRecargarMensajes((actual) => actual + 1);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo registrar la decisión.');
    } finally {
      setProcesando(false);
    }
  };

  const guardarNovedad = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!personaId || !motivoNovedad || procesando) return;
    if (!esDiaLaboralLima(fechaNovedad)) {
      setError('Selecciona una fecha de lunes a sábado para la novedad.');
      return;
    }
    setProcesando(true);
    setError(null);
    try {
      const motivo =
        catalogos?.motivos_novedad.find((opcion) => opcion.id === motivoNovedad)?.etiqueta ??
        motivoNovedad;
      await registrarNovedad({
        persona_id: personaId,
        tipo,
        fecha: fechaNovedad,
        hora_llegada: tipo === 'ingreso_en_cliente' ? horaLlegada : null,
        hora_limite: tipo === 'ingreso_en_cliente' ? horaLimite : null,
        motivo,
      });
      setNovedadAbierta(false);
      setMensaje('Novedad registrada y día recalculado.');
      if (fecha !== fechaNovedad) setFecha(fechaNovedad);
      else await cargar(fechaNovedad);
      setRecargarMensajes((actual) => actual + 1);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo registrar la novedad.');
    } finally {
      setProcesando(false);
    }
  };

  if (cargando && !bandeja) return <VistaCargando mensaje="Cargando Bandeja del día..." />;
  if (error && !bandeja) return <VistaError mensaje={error} onReintentar={() => void cargar()} />;

  const tipoSeleccionado = catalogos?.tipos_novedad.find((opcion) => opcion.id === tipo);

  return (
    <div className="space-y-2">
      <header className="flex flex-wrap items-end justify-between gap-2">
        <div>
          <h1 className="text-xl font-bold tracking-tight text-slate-950">Bandeja del día</h1>
          <p className="text-xs text-slate-600">Asistencia y tardanzas · horario de Lima</p>
        </div>
        <div className="flex flex-wrap items-end gap-2">
          <div>
            <label
              htmlFor="fecha-bandeja"
              className="mb-1 block text-xs font-semibold text-slate-700"
            >
              Fecha (lunes a sábado)
            </label>
            <input
              id="fecha-bandeja"
              type="date"
              value={fecha}
              onChange={(event) => cambiarFecha(event.target.value)}
              className={`${campo} w-40`}
            />
          </div>
          <button
            type="button"
            className={botonSecundario}
            onClick={() => {
              setFechaNovedad(fecha);
              setNovedadAbierta(true);
            }}
          >
            <Plus className="mr-1.5 size-4" aria-hidden="true" />
            Registrar novedad
          </button>
        </div>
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
      <div className="grid grid-cols-2 gap-2">
        <div className="rounded-lg border border-slate-200 bg-white px-3 py-1">
          <p className="text-[11px] font-medium text-slate-500">Tardanzas del día</p>
          <p className="text-lg font-bold text-slate-900">{bandeja?.total_tardanzas ?? 0}</p>
        </div>
        <div className="rounded-lg border border-slate-200 bg-white px-3 py-1">
          <p className="text-[11px] font-medium text-slate-500">Por decidir</p>
          <p className="text-lg font-bold text-slate-900">{bandeja?.total_por_decidir ?? 0}</p>
        </div>
      </div>

      {personasSinTelefono.length > 0 && (
        <div
          className="rounded-xl border border-rose-300 bg-rose-50 px-3 py-2 text-xs text-rose-950"
          role="alert"
        >
          <p className="font-bold">
            Personas sin teléfono registrado ({personasSinTelefono.length})
          </p>
          <p className="mt-0.5 text-rose-900">
            No se podrá aprobar ni enviar aviso de WhatsApp para: {personasSinTelefono.join(', ')}.
          </p>
        </div>
      )}

      {pendientes.length > 0 && (
        <section
          className="rounded-xl border border-purple-200 bg-purple-50 p-2"
          aria-labelledby="por-decidir"
        >
          <h2 id="por-decidir" className="text-sm font-bold text-purple-950">
            Por decidir
          </h2>
          <div className="mt-2 grid gap-2">
            {pendientes.map((tardanza) => {
              const sinTelefono =
                mostrarAlertasWhatsApp && !esTelefonoWhatsAppValido(tardanza.telefono);
              return (
                <div
                  key={tardanza.id}
                  className={`flex flex-wrap items-center justify-between gap-2 rounded-lg p-2 ${
                    sinTelefono ? 'border border-rose-300 bg-rose-50/70' : 'bg-white'
                  }`}
                >
                  <div className="min-w-0">
                    <div className="flex flex-wrap items-center gap-1.5">
                      <p className="truncate text-sm font-semibold text-slate-900">
                        {tardanza.persona_nombre}
                      </p>
                      {sinTelefono && (
                        <span className="inline-flex rounded-full border border-rose-300 bg-rose-100 px-2 py-0.5 text-[11px] font-semibold text-rose-900">
                          Sin teléfono
                        </span>
                      )}
                    </div>
                    <p className="text-xs text-slate-600">
                      {tardanza.hora_ingreso} · {tardanza.minutos} min · Fuera de hora
                    </p>
                  </div>
                  <div className="flex gap-2">
                    <button
                      type="button"
                      className={botonPrimario}
                      disabled={procesando}
                      onClick={() => setDecision({ tardanza, decision: 'autorizada' })}
                    >
                      Autorizado
                    </button>
                    <button
                      type="button"
                      className={botonPeligro}
                      disabled={procesando}
                      onClick={() => setDecision({ tardanza, decision: 'no_autorizada' })}
                    >
                      No autorizado
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        </section>
      )}

      {filas.length === 0 ? (
        <VistaVacia
          titulo="No hay marcaciones para esta fecha."
          detalle={formatearFechaCortaLima(fecha)}
        />
      ) : (
        <section className="overflow-hidden rounded-xl border border-slate-200 bg-white">
          <div className="flex items-center justify-between border-b border-slate-200 px-3 py-2">
            <h2 className="text-sm font-bold text-slate-900">
              Marcaciones del {formatearFechaCortaLima(fecha)}
            </h2>
            <span className="text-xs text-slate-500">{filas.length} registros</span>
          </div>
          <div className="hidden overflow-x-auto md:block">
            <table className="w-full border-collapse text-left text-xs">
              <thead className="bg-slate-50 text-[11px] uppercase tracking-wide text-slate-600">
                <tr>
                  <th className="px-3 py-2">Trabajador</th>
                  <th className="px-3 py-2">Hora</th>
                  <th className="px-3 py-2">Minutos</th>
                  <th className="px-3 py-2">Tramo / estado</th>
                  <th className="px-3 py-2">Vez</th>
                  <th className="px-3 py-2">Acción</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-100">
                {filas.map((tardanza) => {
                  const sinTelefono =
                    mostrarAlertasWhatsApp &&
                    tardanza.estado !== 'anulada' &&
                    tardanza.tramo !== 'a_tiempo' &&
                    !esTelefonoWhatsAppValido(tardanza.telefono);
                  return (
                    <tr key={tardanza.id} className={sinTelefono ? 'bg-rose-50/70' : undefined}>
                      <td className="px-3 py-0.5 font-medium text-slate-900">
                        <div className="flex flex-wrap items-center gap-1.5">
                          <span>{tardanza.persona_nombre}</span>
                          {sinTelefono && (
                            <span className="inline-flex rounded-full border border-rose-300 bg-rose-100 px-2 py-0.5 text-[11px] font-semibold text-rose-900">
                              Sin teléfono
                            </span>
                          )}
                        </div>
                      </td>
                      <td className="px-3 py-0.5 tabular-nums">{tardanza.hora_ingreso}</td>
                      <td className="px-3 py-0.5 tabular-nums">{tardanza.minutos}</td>
                      <td className="px-3 py-0.5">
                        <div className="flex flex-wrap gap-1">
                          <TramoBadge tramo={tardanza.tramo} />
                          <EstadoTardanzaBadge estado={tardanza.estado} />
                        </div>
                      </td>
                      <td className="px-3 py-0.5">{tardanza.vez ?? '—'}</td>
                      <td className="px-3 py-0.5">
                        <AccionBadge accion={tardanza.accion} />
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          <div className="divide-y divide-slate-100 md:hidden">
            {filas.map((tardanza) => {
              const sinTelefono =
                mostrarAlertasWhatsApp &&
                tardanza.estado !== 'anulada' &&
                tardanza.tramo !== 'a_tiempo' &&
                !esTelefonoWhatsAppValido(tardanza.telefono);
              return (
                <article
                  key={tardanza.id}
                  className={`space-y-2 p-3 ${sinTelefono ? 'bg-rose-50/70' : ''}`}
                >
                  <div className="flex items-start justify-between gap-2">
                    <div className="flex flex-wrap items-center gap-1.5">
                      <p className="text-sm font-semibold text-slate-900">
                        {tardanza.persona_nombre}
                      </p>
                      {sinTelefono && (
                        <span className="inline-flex rounded-full border border-rose-300 bg-rose-100 px-2 py-0.5 text-[11px] font-semibold text-rose-900">
                          Sin teléfono
                        </span>
                      )}
                    </div>
                    <span className="shrink-0 text-xs tabular-nums">{tardanza.hora_ingreso}</span>
                  </div>
                  <div className="flex flex-wrap items-center gap-1.5 text-xs">
                    <span>{tardanza.minutos} min</span>
                    <TramoBadge tramo={tardanza.tramo} />
                    <EstadoTardanzaBadge estado={tardanza.estado} />
                    <AccionBadge accion={tardanza.accion} />
                  </div>
                </article>
              );
            })}
          </div>
        </section>
      )}
      {whatsappHabilitado() && (
        <section className="rounded-xl border border-dashed border-slate-300 bg-white p-3">
          <h2 className="text-sm font-bold">Mensajes</h2>
          <SeccionMensajesWhatsApp refreshKey={recargarMensajes} />
        </section>
      )}

      <ConfirmarDialog
        abierto={Boolean(decision)}
        titulo={
          decision?.decision === 'autorizada' ? 'Autorizar tardanza' : 'Registrar inasistencia'
        }
        descripcion="Confirma la decisión y selecciona el motivo del catálogo."
        textoConfirmar="Confirmar decisión"
        procesando={procesando}
        detalle={
          <div>
            <label htmlFor="motivo-decision" className="mb-1 block text-sm font-semibold">
              Motivo
            </label>
            <select
              id="motivo-decision"
              required
              disabled={!catalogos?.motivos_decision.length}
              value={motivoDecision}
              onChange={(e) => setMotivoDecision(e.target.value)}
              className={campo}
            >
              {!catalogos?.motivos_decision.length && (
                <option value="">No hay motivos disponibles</option>
              )}
              {catalogos?.motivos_decision.map((opcion) => (
                <option key={opcion.id} value={opcion.id}>
                  {opcion.etiqueta}
                </option>
              ))}
            </select>
          </div>
        }
        onCancelar={() => setDecision(null)}
        onConfirmar={() => void confirmarDecision()}
      />

      {novedadAbierta && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center overflow-y-auto bg-slate-950/50 p-3"
          role="presentation"
        >
          <form
            onSubmit={(event) => void guardarNovedad(event)}
            className="my-auto w-full max-w-lg space-y-3 rounded-xl bg-white p-4 shadow-xl"
            aria-label="Registrar novedad"
          >
            <div className="flex items-center justify-between">
              <h2 className="text-lg font-bold">Registrar novedad</h2>
              <button
                type="button"
                aria-label="Cerrar"
                className={botonSecundario}
                onClick={() => setNovedadAbierta(false)}
              >
                <X className="size-4" />
              </button>
            </div>
            <div>
              <label htmlFor="persona-novedad" className="mb-1 block text-sm font-semibold">
                Persona
              </label>
              <select
                id="persona-novedad"
                required
                value={personaId}
                onChange={(e) => setPersonaId(e.target.value)}
                className={campo}
              >
                {!personas.length && <option value="">No hay personas disponibles</option>}
                {personas.map((persona) => (
                  <option key={persona.id} value={persona.id}>
                    {persona.nombre_mostrar}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="tipo-novedad" className="mb-1 block text-sm font-semibold">
                Tipo
              </label>
              <select
                id="tipo-novedad"
                required
                value={tipo}
                onChange={(e) => setTipo(e.target.value as TipoNovedad)}
                className={campo}
              >
                {!catalogos?.tipos_novedad.length && (
                  <option value="">No hay tipos de novedad disponibles</option>
                )}
                {catalogos?.tipos_novedad.map((opcion) => (
                  <option key={opcion.id} value={opcion.id}>
                    {opcion.etiqueta}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="fecha-novedad" className="mb-1 block text-sm font-semibold">
                Fecha (lunes a sábado)
              </label>
              <input
                id="fecha-novedad"
                type="date"
                required
                value={fechaNovedad}
                onChange={(e) => setFechaNovedad(e.target.value)}
                className={campo}
              />
            </div>
            {tipoSeleccionado?.requiere_hora_llegada && (
              <div>
                <label htmlFor="hora-llegada" className="mb-1 block text-sm font-semibold">
                  Hora de llegada al cliente
                </label>
                <input
                  id="hora-llegada"
                  type="time"
                  required
                  value={horaLlegada}
                  onChange={(e) => setHoraLlegada(e.target.value)}
                  className={campo}
                />
              </div>
            )}
            {tipo === 'ingreso_en_cliente' && (
              <div>
                <label htmlFor="hora-limite" className="mb-1 block text-sm font-semibold">
                  Hora límite del cliente (opcional)
                </label>
                <input
                  id="hora-limite"
                  type="time"
                  value={horaLimite}
                  onChange={(e) => setHoraLimite(e.target.value)}
                  className={campo}
                />
              </div>
            )}
            <div>
              <label htmlFor="motivo-novedad" className="mb-1 block text-sm font-semibold">
                Motivo
              </label>
              <select
                id="motivo-novedad"
                required
                disabled={!catalogos?.motivos_novedad.length}
                value={motivoNovedad}
                onChange={(e) => setMotivoNovedad(e.target.value)}
                className={campo}
              >
                {!catalogos?.motivos_novedad.length && (
                  <option value="">No hay motivos disponibles</option>
                )}
                {catalogos?.motivos_novedad.map((opcion) => (
                  <option key={opcion.id} value={opcion.id}>
                    {opcion.etiqueta}
                  </option>
                ))}
              </select>
            </div>
            <p className="text-xs text-slate-600">
              Fecha de aplicación: {formatearFechaCortaLima(fechaNovedad)}
            </p>
            {error && (
              <p className="text-sm text-rose-800" role="alert">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              <button
                type="button"
                disabled={procesando}
                className={botonSecundario}
                onClick={() => setNovedadAbierta(false)}
              >
                Cancelar
              </button>
              <button type="submit" disabled={procesando} className={botonPrimario}>
                Guardar novedad
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
