import { useCallback, useEffect, useMemo, useState } from 'react';
import { RefreshCw } from 'lucide-react';
import { ConfirmarDialog } from '@/components/ui/ConfirmarDialog';
import { VistaCargando, VistaError, VistaVacia } from '@/components/ui/EstadoVista';
import { botonPeligro, botonPrimario, botonSecundario } from '@/components/ui/botones';
import {
  actualizarMensajeWhatsApp,
  esTelefonoWhatsAppValido,
  guardarPlantillaWhatsApp,
  listarMensajesWhatsApp,
  listarPlantillasWhatsApp,
  whatsappHabilitado,
} from '@/services/sinotService';
import type {
  AccionMensajeSinot,
  ColaMensajesSinot,
  EstadoMensajeSinot,
  SinotMensaje,
  SinotPlantilla,
  TipoMensajeSinot,
} from '@/types/sinot';
import { formatearFechaHoraLima } from '@/utils/fechaLima';

const TIPO_LABEL: Record<TipoMensajeSinot, string> = {
  aviso: 'Aviso',
  advertencia: 'Advertencia',
  memorandum: 'Memorándum',
  correccion: 'Corrección',
};

const ESTADO_LABEL: Record<EstadoMensajeSinot, string> = {
  por_aprobar: 'Por aprobar',
  por_enviar: 'Aprobado · por enviar',
  enviado: 'Enviado',
  fallido: 'Fallido',
  anulado: 'Anulado',
};

const EVENTO_LABEL: Record<string, string> = {
  mensaje_creado: 'Mensaje preparado',
  mensaje_estado_actualizado: 'Estado actualizado',
};

const ESTADOS: (EstadoMensajeSinot | 'todos')[] = [
  'todos',
  'por_aprobar',
  'por_enviar',
  'enviado',
  'fallido',
  'anulado',
];

const TIPOS: (TipoMensajeSinot | 'todos')[] = [
  'todos',
  'aviso',
  'advertencia',
  'memorandum',
  'correccion',
];

const VARIABLES_PLANTILLA: Record<TipoMensajeSinot, string[]> = {
  aviso: ['nombre', 'fecha', 'hora', 'minutos', 'tramo', 'vez', 'periodo'],
  advertencia: ['nombre', 'fecha', 'hora', 'minutos', 'tramo', 'vez', 'periodo'],
  memorandum: ['nombre', 'vez', 'periodo', 'fecha', 'hora', 'numero'],
  correccion: ['nombre', 'fecha', 'motivo', 'conteo', 'periodo'],
};

const campo =
  'min-h-9 w-full rounded-lg border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900 focus-visible:outline-blue-700';
const PAGE_SIZE = 25;

function crearEnlaceWhatsApp(mensaje: SinotMensaje): string | null {
  if (!esTelefonoWhatsAppValido(mensaje.telefono) || !mensaje.telefono) return null;
  const digitos = mensaje.telefono.replace(/\D/g, '');
  return `https://wa.me/${digitos}?text=${encodeURIComponent(mensaje.texto)}`;
}

function EstadoMensaje({ estado }: { estado: EstadoMensajeSinot }) {
  const clase =
    estado === 'enviado'
      ? 'border-emerald-300 bg-emerald-50 text-emerald-900'
      : estado === 'fallido'
        ? 'border-rose-300 bg-rose-50 text-rose-900'
        : estado === 'anulado'
          ? 'border-slate-300 bg-slate-100 text-slate-700'
          : estado === 'por_aprobar'
            ? 'border-amber-300 bg-amber-50 text-amber-900'
            : 'border-blue-300 bg-blue-50 text-blue-900';
  return (
    <span className={`inline-flex rounded-full border px-2 py-0.5 text-xs font-semibold ${clase}`}>
      {ESTADO_LABEL[estado]}
    </span>
  );
}

export function SeccionMensajesWhatsApp({ refreshKey = 0 }: { refreshKey?: number } = {}) {
  const habilitado = whatsappHabilitado();
  const [cola, setCola] = useState<ColaMensajesSinot | null>(null);
  const [pagina, setPagina] = useState(0);
  const [estado, setEstado] = useState<EstadoMensajeSinot | 'todos'>('todos');
  const [tipo, setTipo] = useState<TipoMensajeSinot | 'todos'>('todos');
  const [cargando, setCargando] = useState(true);
  const [procesando, setProcesando] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [mensaje, setMensaje] = useState<string | null>(null);
  const [confirmarEnviado, setConfirmarEnviado] = useState<SinotMensaje | null>(null);
  const [registrarFallo, setRegistrarFallo] = useState<SinotMensaje | null>(null);
  const [detalleFallo, setDetalleFallo] = useState('');

  const cargar = useCallback(async () => {
    if (!habilitado) return;
    setCargando(true);
    setError(null);
    try {
      setCola(await listarMensajesWhatsApp({ pagina, estado, tipo }));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo cargar la cola de mensajes.');
    } finally {
      setCargando(false);
    }
  }, [estado, habilitado, pagina, tipo]);

  useEffect(() => {
    if (!habilitado) return;
    void cargar();
  }, [cargar, habilitado, refreshKey]);

  const habilitarEnvioManual =
    cola?.modo_envio === 'revision' && cola.proveedor_whatsapp === 'manual';
  const totalPaginas = cola ? Math.max(1, Math.ceil(cola.total / PAGE_SIZE)) : 1;

  const ejecutarAccion = async (
    mensajeId: string,
    accion: AccionMensajeSinot,
    detalle?: string,
  ) => {
    if (procesando) return;
    setProcesando(true);
    setError(null);
    setMensaje(null);
    try {
      await actualizarMensajeWhatsApp({ mensajeId, accion, error: detalle });
      setConfirmarEnviado(null);
      setRegistrarFallo(null);
      setDetalleFallo('');
      setMensaje(
        accion === 'aprobar'
          ? 'Mensaje aprobado; ya puedes abrir WhatsApp.'
          : accion === 'enviado'
            ? 'Se registró el envío manual.'
            : 'Se registró el fallo del envío.',
      );
      await cargar();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo actualizar el mensaje.');
    } finally {
      setProcesando(false);
    }
  };

  if (!habilitado) return null;
  if (cargando && !cola) return <VistaCargando mensaje="Cargando cola de WhatsApp..." />;
  if (error && !cola) return <VistaError mensaje={error} onReintentar={() => void cargar()} />;

  return (
    <section className="space-y-3" aria-labelledby="mensajes-whatsapp-titulo">
      <header className="flex flex-wrap items-end justify-between gap-2">
        <div>
          <h2 id="mensajes-whatsapp-titulo" className="text-sm font-bold">
            Cola e historial de WhatsApp
          </h2>
          <p className="mt-1 text-xs text-slate-600">
            {cola?.modo_envio === 'automatico'
              ? 'Modo automático: seguimiento de estados; esta pantalla no aprueba ni envía.'
              : habilitarEnvioManual
                ? 'Modo revisión: coordinación aprueba, abre WhatsApp y registra el resultado.'
                : 'El envío manual requiere modo revisión y proveedor manual.'}
          </p>
        </div>
        <button
          type="button"
          className={botonSecundario}
          onClick={() => void cargar()}
          disabled={cargando}
        >
          <RefreshCw className="size-4" aria-hidden="true" />
          Actualizar
        </button>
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

      <div className="grid gap-2 sm:grid-cols-2">
        <div>
          <label htmlFor="filtro-mensaje-estado" className="mb-1 block text-xs font-semibold">
            Estado
          </label>
          <select
            id="filtro-mensaje-estado"
            className={campo}
            value={estado}
            onChange={(event) => {
              setPagina(0);
              setEstado(event.target.value as EstadoMensajeSinot | 'todos');
            }}
          >
            {ESTADOS.map((opcion) => (
              <option key={opcion} value={opcion}>
                {opcion === 'todos' ? 'Todos los estados' : ESTADO_LABEL[opcion]}
              </option>
            ))}
          </select>
        </div>
        <div>
          <label htmlFor="filtro-mensaje-tipo" className="mb-1 block text-xs font-semibold">
            Tipo de mensaje
          </label>
          <select
            id="filtro-mensaje-tipo"
            className={campo}
            value={tipo}
            onChange={(event) => {
              setPagina(0);
              setTipo(event.target.value as TipoMensajeSinot | 'todos');
            }}
          >
            {TIPOS.map((opcion) => (
              <option key={opcion} value={opcion}>
                {opcion === 'todos' ? 'Todos los tipos' : TIPO_LABEL[opcion]}
              </option>
            ))}
          </select>
        </div>
      </div>

      {!cola?.mensajes.length ? (
        <VistaVacia titulo="No hay mensajes para estos filtros." />
      ) : (
        <div className="space-y-2">
          {cola.mensajes.map((item) => {
            const eventos = cola.eventos
              .filter((evento) => evento.registro_id === item.id)
              .sort((a, b) => a.creado_en.localeCompare(b.creado_en));
            const urlWhatsApp = crearEnlaceWhatsApp(item);
            const telefonoInvalido = !urlWhatsApp;
            return (
              <article
                key={item.id}
                className={`space-y-2 rounded-xl border p-3 ${
                  telefonoInvalido ? 'border-rose-300 bg-rose-50/40' : 'border-slate-200 bg-white'
                }`}
              >
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <p className="text-sm font-bold text-slate-900">{item.persona_nombre}</p>
                    <p className="text-xs text-slate-600">
                      {TIPO_LABEL[item.tipo]} · Preparado {formatearFechaHoraLima(item.creado_en)}
                    </p>
                  </div>
                  <EstadoMensaje estado={item.estado} />
                </div>

                {telefonoInvalido ? (
                  <p
                    className="rounded-lg border border-rose-300 bg-rose-50 px-3 py-2 text-sm font-semibold text-rose-900"
                    role="alert"
                  >
                    Falta un teléfono válido para esta persona. No se puede aprobar ni abrir el
                    enlace de WhatsApp.
                  </p>
                ) : (
                  <p className="text-xs text-slate-600">Teléfono: {item.telefono}</p>
                )}

                <p className="whitespace-pre-wrap break-words rounded-lg bg-slate-50 p-2.5 text-sm text-slate-800">
                  {item.texto}
                </p>

                {item.enviado_en && (
                  <p className="text-xs text-emerald-800">
                    Enviado {formatearFechaHoraLima(item.enviado_en)}
                  </p>
                )}
                {item.error && (
                  <p className="rounded-lg bg-rose-50 px-2.5 py-2 text-xs text-rose-900">
                    Detalle del fallo: {item.error}
                  </p>
                )}

                {habilitarEnvioManual && (
                  <div className="flex flex-wrap gap-2">
                    {(item.estado === 'por_aprobar' || item.estado === 'fallido') && (
                      <button
                        type="button"
                        className={botonPrimario}
                        disabled={procesando || telefonoInvalido}
                        onClick={() => void ejecutarAccion(item.id, 'aprobar')}
                      >
                        {item.estado === 'fallido' ? 'Reaprobar y reintentar' : 'Aprobar'}
                      </button>
                    )}
                    {item.estado === 'por_enviar' && urlWhatsApp && (
                      <>
                        <a
                          href={urlWhatsApp}
                          target="_blank"
                          rel="noopener noreferrer"
                          className={botonPrimario}
                        >
                          Abrir WhatsApp
                        </a>
                        <button
                          type="button"
                          className={botonSecundario}
                          disabled={procesando}
                          onClick={() => setConfirmarEnviado(item)}
                        >
                          Registrar como enviado
                        </button>
                        <button
                          type="button"
                          className={botonPeligro}
                          disabled={procesando}
                          onClick={() => {
                            setDetalleFallo('');
                            setRegistrarFallo(item);
                          }}
                        >
                          Registrar fallo
                        </button>
                      </>
                    )}
                  </div>
                )}

                <details className="border-t border-slate-100 pt-2">
                  <summary className="cursor-pointer text-xs font-semibold text-blue-800">
                    Historial del mensaje ({eventos.length})
                  </summary>
                  {eventos.length ? (
                    <ol className="mt-2 space-y-2 border-l-2 border-slate-200 pl-3">
                      {eventos.map((evento) => {
                        const estadoNuevo = evento.despues?.estado;
                        const estadoAnterior = evento.antes?.estado;
                        return (
                          <li key={evento.id} className="text-xs">
                            <p className="font-semibold">
                              {EVENTO_LABEL[evento.accion] ?? evento.accion.replaceAll('_', ' ')}
                              {typeof estadoAnterior === 'string' &&
                                typeof estadoNuevo === 'string' &&
                                `: ${ESTADO_LABEL[estadoAnterior as EstadoMensajeSinot] ?? estadoAnterior} → ${ESTADO_LABEL[estadoNuevo as EstadoMensajeSinot] ?? estadoNuevo}`}
                            </p>
                            <p className="text-slate-600">
                              {evento.usuario_nombre} · {formatearFechaHoraLima(evento.creado_en)}
                            </p>
                          </li>
                        );
                      })}
                    </ol>
                  ) : (
                    <p className="mt-2 text-xs text-slate-600">
                      No hay eventos auditados para este mensaje todavía.
                    </p>
                  )}
                </details>
              </article>
            );
          })}
        </div>
      )}

      {cola && cola.total > PAGE_SIZE && (
        <div className="flex items-center justify-between text-xs text-slate-600">
          <span>
            Página {pagina + 1} de {totalPaginas} · {cola.total} mensajes
          </span>
          <div className="flex gap-2">
            <button
              type="button"
              className={botonSecundario}
              disabled={pagina === 0 || cargando}
              onClick={() => setPagina((actual) => Math.max(0, actual - 1))}
            >
              Anterior
            </button>
            <button
              type="button"
              className={botonSecundario}
              disabled={pagina + 1 >= totalPaginas || cargando}
              onClick={() => setPagina((actual) => actual + 1)}
            >
              Siguiente
            </button>
          </div>
        </div>
      )}

      <ConfirmarDialog
        abierto={Boolean(confirmarEnviado)}
        titulo="Registrar mensaje enviado"
        descripcion="Confirma solo si ya enviaste el mensaje desde WhatsApp. La pantalla no puede verificar el envío externo."
        textoConfirmar="Sí, ya fue enviado"
        procesando={procesando}
        onCancelar={() => setConfirmarEnviado(null)}
        onConfirmar={() => {
          if (confirmarEnviado) void ejecutarAccion(confirmarEnviado.id, 'enviado');
        }}
      />
      <ConfirmarDialog
        abierto={Boolean(registrarFallo)}
        titulo="Registrar fallo de envío"
        descripcion="Describe el problema ocurrido al intentar enviar el mensaje."
        textoConfirmar="Guardar fallo"
        variante="peligro"
        procesando={procesando}
        confirmarDeshabilitado={!detalleFallo.trim() || detalleFallo.trim().length > 500}
        detalle={
          <div>
            <label htmlFor="detalle-fallo-whatsapp" className="mb-1 block text-sm font-semibold">
              Detalle (máximo 500 caracteres)
            </label>
            <textarea
              id="detalle-fallo-whatsapp"
              required
              maxLength={500}
              value={detalleFallo}
              onChange={(event) => setDetalleFallo(event.target.value)}
              className={campo}
              rows={3}
            />
          </div>
        }
        onCancelar={() => setRegistrarFallo(null)}
        onConfirmar={() => {
          if (registrarFallo) {
            void ejecutarAccion(registrarFallo.id, 'fallido', detalleFallo);
          }
        }}
      />
    </section>
  );
}

export function ConfiguracionWhatsApp() {
  const habilitado = whatsappHabilitado();
  const [plantillas, setPlantillas] = useState<SinotPlantilla[]>([]);
  const [borradores, setBorradores] = useState<Record<string, string>>({});
  const [cargando, setCargando] = useState(true);
  const [guardando, setGuardando] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [mensaje, setMensaje] = useState<string | null>(null);

  const cargar = useCallback(async () => {
    if (!habilitado) return;
    setCargando(true);
    setError(null);
    try {
      const resultado = await listarPlantillasWhatsApp();
      setPlantillas(resultado);
      setBorradores(
        Object.fromEntries(resultado.map((plantilla) => [plantilla.id, plantilla.texto_plantilla])),
      );
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudieron cargar las plantillas.');
    } finally {
      setCargando(false);
    }
  }, [habilitado]);

  useEffect(() => {
    if (!habilitado) return;
    void cargar();
  }, [cargar, habilitado]);

  const guardar = async (plantilla: SinotPlantilla) => {
    const texto = borradores[plantilla.id] ?? '';
    const variablesPermitidas = VARIABLES_PLANTILLA[plantilla.tipo];
    const variables = Array.from(texto.matchAll(/\{\{?([^{}\s]+)\}?\}/g)).map(
      (coincidencia) => coincidencia[1],
    );
    const desconocidas = [
      ...new Set(variables.filter((variable) => !variablesPermitidas.includes(variable))),
    ];
    if (!texto.trim()) {
      setError('El texto de la plantilla no puede estar vacío.');
      return;
    }
    if (desconocidas.length) {
      setError(
        `Variables no admitidas para ${TIPO_LABEL[plantilla.tipo]}: ${desconocidas.join(', ')}.`,
      );
      return;
    }

    setGuardando(plantilla.id);
    setError(null);
    setMensaje(null);
    try {
      await guardarPlantillaWhatsApp({ plantillaId: plantilla.id, texto });
      setMensaje(`Plantilla de ${TIPO_LABEL[plantilla.tipo]} guardada.`);
      await cargar();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo guardar la plantilla.');
    } finally {
      setGuardando(null);
    }
  };

  const plantillasOrdenadas = useMemo(
    () => [...plantillas].sort((a, b) => TIPOS.indexOf(a.tipo) - TIPOS.indexOf(b.tipo)),
    [plantillas],
  );

  if (!habilitado) return null;
  if (cargando && !plantillas.length) {
    return <VistaCargando mensaje="Cargando plantillas de WhatsApp..." />;
  }
  if (error && !plantillas.length) {
    return <VistaError mensaje={error} onReintentar={() => void cargar()} />;
  }

  return (
    <section className="space-y-3" aria-labelledby="plantillas-whatsapp-titulo">
      <header>
        <h2 id="plantillas-whatsapp-titulo" className="text-sm font-bold">
          Plantillas de WhatsApp
        </h2>
        <p className="mt-1 text-xs text-slate-600">
          Edita los textos base. Los cambios se aplican a mensajes nuevos; no reescriben los que ya
          están en la cola.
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
      {plantillasOrdenadas.map((plantilla) => {
        const texto = borradores[plantilla.id] ?? '';
        const modificado = texto !== plantilla.texto_plantilla;
        return (
          <article
            key={plantilla.id}
            className="space-y-2 rounded-lg border border-slate-200 bg-white p-3"
          >
            <label htmlFor={`plantilla-${plantilla.tipo}`} className="block text-sm font-semibold">
              {TIPO_LABEL[plantilla.tipo]}
            </label>
            <p className="text-xs text-slate-500">
              Variables disponibles:{' '}
              {VARIABLES_PLANTILLA[plantilla.tipo].map((variable) => `{${variable}}`).join(', ')}
            </p>
            <textarea
              id={`plantilla-${plantilla.tipo}`}
              required
              value={texto}
              onChange={(event) =>
                setBorradores((actual) => ({ ...actual, [plantilla.id]: event.target.value }))
              }
              className={campo}
              rows={4}
            />
            <div className="flex justify-end">
              <button
                type="button"
                className={botonPrimario}
                disabled={!modificado || guardando !== null || cargando}
                onClick={() => void guardar(plantilla)}
              >
                {guardando === plantilla.id ? 'Guardando...' : 'Guardar plantilla'}
              </button>
            </div>
          </article>
        );
      })}
    </section>
  );
}
