import { useCallback, useEffect, useMemo, useState, type FormEvent } from 'react';
import { X } from 'lucide-react';
import { ConfirmarDialog } from '@/components/ui/ConfirmarDialog';
import {
  EstadoMemorandumBadge,
  EstadoTardanzaBadge,
  TramoBadge,
} from '@/components/ui/EstadoBadge';
import { VistaCargando, VistaError, VistaVacia } from '@/components/ui/EstadoVista';
import { ROLES_GERENCIA } from '@/components/layout/permisos';
import { botonExito, botonPeligro, botonPrimario, botonSecundario } from '@/components/ui/botones';
import { useSesion } from '@/contexts/useSesion';
import {
  anularMemorandum,
  cerrarMemorandum,
  listarMemorandums,
  marcarImpresoMemorandum,
  obtenerCatalogosSinot,
  obtenerMemorandumDetalle,
  registrarEntregaMemorandum,
  registrarExplicacionMemorandum,
  validarArchivoDocumento,
  validarMemorandum,
} from '@/services/sinotService';
import type { CatalogosSinot, FiltroMemorandum, SinotMemorandumDetalle } from '@/types/sinot';
import {
  ahoraLimaISO,
  formatearFechaCortaLima,
  formatearFechaHoraLima,
  horaActualLimaInput,
  fechaHoraLimaInputAISO,
} from '@/utils/fechaLima';

const filtros: { id: FiltroMemorandum; label: string }[] = [
  { id: 'por_validar', label: 'Por validar' },
  { id: 'por_imprimir', label: 'Por imprimir' },
  { id: 'impresos', label: 'Impresos' },
  { id: 'por_entregar', label: 'Por entregar' },
  { id: 'plazo_vencido', label: 'Plazo vencido' },
  { id: 'entregados', label: 'Entregados' },
  { id: 'firme', label: 'Firme' },
  { id: 'sin_efecto', label: 'Sin efecto' },
  { id: 'anulado', label: 'Anulado' },
];

const campo =
  'min-h-9 w-full rounded-lg border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900 focus-visible:outline-blue-700';
type MensajeAccion = { memorandumId: string; texto: string };

export function MemorandumsPage() {
  const { usuario } = useSesion();
  const esGerencia = Boolean(usuario && ROLES_GERENCIA.includes(usuario.rol));
  const [filtro, setFiltro] = useState<FiltroMemorandum>('por_validar');
  const [lista, setLista] = useState<Awaited<ReturnType<typeof listarMemorandums>>>([]);
  const [detalle, setDetalle] = useState<SinotMemorandumDetalle | null>(null);
  const [catalogos, setCatalogos] = useState<CatalogosSinot | null>(null);
  const [seleccionado, setSeleccionado] = useState<string | null>(null);
  const [cargando, setCargando] = useState(true);
  const [procesando, setProcesando] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [confirmacion, setConfirmacion] = useState<
    'validar' | 'anular' | 'imprimir' | 'firme' | 'sin_efecto' | null
  >(null);
  const [motivoAnulacion, setMotivoAnulacion] = useState('');
  const [entregaAbierta, setEntregaAbierta] = useState(false);
  const [entregadoEn, setEntregadoEn] = useState(horaActualLimaInput());
  const [seNego, setSeNego] = useState(false);
  const [testigo, setTestigo] = useState('');
  const [fotoCargo, setFotoCargo] = useState<File | null>(null);
  const [explicacion, setExplicacion] = useState('');
  const [fotoExplicacion, setFotoExplicacion] = useState<File | null>(null);
  const [explicacionAbierta, setExplicacionAbierta] = useState(false);
  const [mensaje, setMensaje] = useState<MensajeAccion | null>(null);

  const cargarLista = useCallback(
    async (valor = filtro, conservarSeleccion = false) => {
      setCargando(true);
      setError(null);
      try {
        const [memos, opciones] = await Promise.all([
          listarMemorandums(valor),
          obtenerCatalogosSinot(),
        ]);
        setLista(memos);
        setCatalogos(opciones);
        setMotivoAnulacion(opciones.motivos_anulacion[0]?.id ?? '');
        if (!conservarSeleccion) {
          setSeleccionado((actual) =>
            !actual || !memos.some((memo) => memo.id === actual) ? (memos[0]?.id ?? null) : actual,
          );
        }
        return memos;
      } catch (e) {
        setError(e instanceof Error ? e.message : 'No se pudieron cargar los memorándums.');
        return null;
      } finally {
        setCargando(false);
      }
    },
    [filtro],
  );

  const cargarDetalle = useCallback(async (id: string) => {
    try {
      setDetalle(await obtenerMemorandumDetalle(id));
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo cargar el detalle.');
      setDetalle(null);
    }
  }, []);

  useEffect(() => {
    void cargarLista(filtro);
  }, [cargarLista, filtro]);

  useEffect(() => {
    if (seleccionado) void cargarDetalle(seleccionado);
    else setDetalle(null);
  }, [cargarDetalle, seleccionado]);

  useEffect(() => {
    if (!mensaje) return;
    const timer = window.setTimeout(() => setMensaje(null), 5000);
    return () => window.clearTimeout(timer);
  }, [mensaje]);

  useEffect(() => {
    if (mensaje && mensaje.memorandumId !== seleccionado) setMensaje(null);
  }, [mensaje, seleccionado]);

  const memo = detalle?.memorandum;
  const puedeCerrar =
    memo?.estado === 'entregado' &&
    Boolean(
      memo.explicacion?.trim() || memo.explicacion_foto_ruta || memo.plazo_explicacion_vencido,
    );
  const archivoSeleccionado = useMemo(() => {
    if (!fotoCargo || !fotoCargo.type.startsWith('image/')) return null;
    return URL.createObjectURL(fotoCargo);
  }, [fotoCargo]);

  useEffect(
    () => () => {
      if (archivoSeleccionado) URL.revokeObjectURL(archivoSeleccionado);
    },
    [archivoSeleccionado],
  );

  const actualizar = async (accion: () => Promise<unknown>, texto: string) => {
    if (procesando) return;
    const memorandumId = memo?.id;
    if (!memorandumId) return;
    setProcesando(true);
    setError(null);
    try {
      await accion();
      setConfirmacion(null);
      setEntregaAbierta(false);
      setExplicacionAbierta(false);
      setMensaje({ memorandumId, texto });
      const memosActualizados = await cargarLista(filtro, true);
      if (memosActualizados) await cargarDetalle(memorandumId);
    } catch (e) {
      setError(e instanceof Error ? e.message : 'No se pudo guardar el cambio.');
    } finally {
      setProcesando(false);
    }
  };

  const guardarEntrega = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!memo || procesando) return;
    const errorArchivo = fotoCargo ? validarArchivoDocumento(fotoCargo) : null;
    const errorExplicacion = fotoExplicacion ? validarArchivoDocumento(fotoExplicacion) : null;
    if (errorArchivo || errorExplicacion) {
      setError(errorArchivo ?? errorExplicacion);
      return;
    }
    if (seNego && !testigo.trim()) {
      setError('Si el trabajador se negó a firmar, indica el nombre del testigo.');
      return;
    }
    if (!seNego && !fotoCargo) {
      setError('Adjunta la foto del cargo firmado o indica que se negó a firmar.');
      return;
    }
    await actualizar(
      () =>
        registrarEntregaMemorandum({
          id: memo.id,
          entregado_en: fechaHoraLimaInputAISO(entregadoEn),
          se_nego_a_firmar: seNego,
          testigo: seNego ? testigo : null,
          foto_cargo: fotoCargo,
          explicacion: explicacion.trim() || null,
          explicacion_foto: fotoExplicacion,
        }),
      'Entrega registrada.',
    );
  };

  const guardarExplicacion = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!memo || (!explicacion.trim() && !fotoExplicacion)) {
      setError('Escribe la explicación o adjunta una foto.');
      return;
    }
    if (fotoExplicacion) {
      const fallo = validarArchivoDocumento(fotoExplicacion);
      if (fallo) {
        setError(fallo);
        return;
      }
    }
    await actualizar(
      () =>
        registrarExplicacionMemorandum({
          id: memo.id,
          explicacion: explicacion.trim() || null,
          explicacion_foto: fotoExplicacion,
        }),
      'Explicación registrada.',
    );
  };

  const confirmarAccion = async () => {
    if (!memo || !confirmacion) return;
    const motivo =
      catalogos?.motivos_anulacion.find((opcion) => opcion.id === motivoAnulacion)?.etiqueta ??
      motivoAnulacion;
    if (confirmacion === 'anular' && !motivo.trim()) {
      setError('Selecciona un motivo de anulación antes de continuar.');
      return;
    }
    if (confirmacion === 'validar') {
      await actualizar(
        () => validarMemorandum(memo.id),
        'Memorándum validado. Ya puede imprimirse.',
      );
    } else if (confirmacion === 'anular') {
      await actualizar(() => anularMemorandum(memo.id, motivo), 'Memorándum anulado.');
    } else if (confirmacion === 'imprimir') {
      await actualizar(
        () => marcarImpresoMemorandum(memo.id, ahoraLimaISO()),
        'Impresión registrada.',
      );
    } else if ((confirmacion === 'firme' || confirmacion === 'sin_efecto') && memo) {
      const tieneDescargo = Boolean(memo.explicacion?.trim() || memo.explicacion_foto_ruta);
      if (!tieneDescargo && !memo.plazo_explicacion_vencido) {
        setError('Registra la explicación o espera a que venza el plazo antes de cerrar.');
        setConfirmacion(null);
        return;
      }
      await actualizar(
        () => cerrarMemorandum(memo.id, confirmacion),
        `Memorándum marcado ${confirmacion === 'firme' ? 'Firme' : 'Sin efecto'}.`,
      );
    }
  };

  if (cargando && !lista.length) return <VistaCargando mensaje="Cargando memorándums..." />;
  if (error && !lista.length && !memo)
    return <VistaError mensaje={error} onReintentar={() => void cargarLista()} />;

  return (
    <div className="space-y-3">
      <header>
        <h1 className="text-xl font-bold tracking-tight text-slate-950">Memorándums</h1>
        <p className="text-xs text-slate-600">
          Revisa el estado, los documentos y el registro de eventos.
        </p>
      </header>
      {error && <VistaError mensaje={error} onReintentar={() => void cargarLista()} />}
      {mensaje?.memorandumId === seleccionado && (
        <div
          className="flex items-start justify-between gap-3 rounded-lg border border-emerald-300 bg-emerald-50 px-3 py-2 text-sm text-emerald-950"
          role="status"
        >
          <span>{mensaje.texto}</span>
          <button
            type="button"
            className="shrink-0 rounded p-1 text-emerald-950 hover:bg-emerald-100 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-700"
            aria-label="Cerrar mensaje"
            onClick={() => setMensaje(null)}
          >
            <X className="size-4" aria-hidden="true" />
          </button>
        </div>
      )}
      <div
        className="flex gap-1 overflow-x-auto pb-1"
        role="tablist"
        aria-label="Filtrar memorándums"
      >
        {filtros.map((opcion) => (
          <button
            key={opcion.id}
            type="button"
            role="tab"
            aria-selected={filtro === opcion.id}
            onClick={() => {
              if (filtro !== opcion.id) setMensaje(null);
              setFiltro(opcion.id);
            }}
            className={`min-h-9 shrink-0 rounded-lg border px-3 text-xs font-semibold focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-700 ${filtro === opcion.id ? 'border-blue-700 bg-blue-700 text-white' : 'border-slate-400 bg-white text-slate-800 hover:bg-slate-100'}`}
          >
            {opcion.label}
          </button>
        ))}
      </div>
      {(filtro === 'impresos' || filtro === 'por_entregar') && (
        <p className="text-xs text-slate-700" role="note">
          {filtro === 'impresos'
            ? 'Impresos: todos los memorándums cuyo estado es Impreso.'
            : 'Por entregar: memorándums Impresos que aún no tienen fecha de entrega.'}
        </p>
      )}

      <div className="grid gap-3 lg:grid-cols-[minmax(220px,0.32fr)_minmax(0,1fr)]">
        <section
          className="space-y-1 rounded-xl border border-slate-200 bg-white p-2"
          aria-label="Lista de memorándums"
        >
          {lista.length === 0 ? (
            <VistaVacia titulo="No hay memorándums en este estado." />
          ) : (
            lista.map((item) => (
              <button
                type="button"
                key={item.id}
                title={`${item.numero} — ${item.persona_nombre}`}
                aria-label={`${item.numero} — ${item.persona_nombre}, ${item.estado}`}
                onClick={() => {
                  setMensaje(null);
                  setSeleccionado(item.id);
                }}
                className={`w-full rounded-lg border p-2.5 text-left focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-700 ${seleccionado === item.id ? 'border-blue-500 bg-blue-50' : 'border-transparent hover:bg-slate-50'}`}
              >
                <span className="block text-sm font-bold text-slate-900">{item.numero}</span>
                <span className="mt-0.5 line-clamp-2 block break-words text-xs leading-4 text-slate-700">
                  {item.persona_nombre}
                </span>
                <span className="mt-1 block">
                  <EstadoMemorandumBadge estado={item.estado} />
                </span>
              </button>
            ))
          )}
        </section>

        {!detalle ? (
          <VistaVacia titulo="Selecciona un memorándum para ver el detalle." />
        ) : (
          <section className="space-y-3 rounded-xl border border-slate-200 bg-white p-3 sm:p-4">
            {memo?.estado === 'por_validar' && esGerencia && (
              <div className="sticky top-2 z-10 flex gap-2 rounded-xl border border-amber-200 bg-amber-50 p-2">
                <button
                  type="button"
                  className={`${botonExito} min-h-12 flex-1 px-4 text-base`}
                  onClick={() => setConfirmacion('validar')}
                  disabled={procesando}
                >
                  Validar
                </button>
                <button
                  type="button"
                  className={`${botonPeligro} min-h-12 flex-1 px-4 text-base`}
                  onClick={() => setConfirmacion('anular')}
                  disabled={procesando}
                >
                  Anular
                </button>
              </div>
            )}
            <div className="flex flex-wrap items-start justify-between gap-2">
              <div>
                <h2 className="text-lg font-bold text-slate-950">{memo?.numero}</h2>
                <p className="text-sm font-semibold text-slate-800">{memo?.persona_nombre}</p>
                <p className="text-xs text-slate-600">
                  {memo?.cargo} · {memo?.area}
                </p>
              </div>
              {memo && <EstadoMemorandumBadge estado={memo.estado} />}
            </div>
            {memo && (
              <dl className="grid grid-cols-2 gap-2 rounded-lg bg-slate-50 p-3 text-xs sm:grid-cols-4">
                <div>
                  <dt className="text-slate-500">Periodo</dt>
                  <dd className="font-semibold">{memo.periodo}</dd>
                </div>
                <div>
                  <dt className="text-slate-500">Acumulado</dt>
                  <dd className="font-semibold">{memo.numero_acumulado}</dd>
                </div>
                <div>
                  <dt className="text-slate-500">Validado</dt>
                  <dd className="font-semibold">{formatearFechaHoraLima(memo.validado_en)}</dd>
                </div>
                <div>
                  <dt className="text-slate-500">Entregado</dt>
                  <dd className="font-semibold">{formatearFechaHoraLima(memo.entregado_en)}</dd>
                </div>
              </dl>
            )}

            {memo && (
              <div className="flex flex-wrap gap-2">
                {memo.pdf_ruta && detalle.pdf_url_firmada && (
                  <a
                    className={botonSecundario}
                    href={detalle.pdf_url_firmada}
                    target="_blank"
                    rel="noreferrer"
                  >
                    Abrir PDF
                  </a>
                )}
                {memo.estado === 'por_imprimir' && (
                  <button
                    type="button"
                    className={botonPrimario}
                    onClick={() => setConfirmacion('imprimir')}
                    disabled={procesando}
                  >
                    Registrar impresión
                  </button>
                )}
                {memo.estado === 'impreso' && (
                  <button
                    type="button"
                    className={botonPrimario}
                    onClick={() => {
                      setError(null);
                      setEntregaAbierta(true);
                    }}
                  >
                    Registrar entrega
                  </button>
                )}
                {memo.estado === 'entregado' && (
                  <>
                    <button
                      type="button"
                      className={botonSecundario}
                      onClick={() => setExplicacionAbierta(true)}
                    >
                      Registrar explicación
                    </button>
                    {esGerencia && puedeCerrar && (
                      <button
                        type="button"
                        className={botonExito}
                        onClick={() => setConfirmacion('firme')}
                        disabled={procesando}
                      >
                        Firme
                      </button>
                    )}
                    {esGerencia && puedeCerrar && (
                      <button
                        type="button"
                        className={botonSecundario}
                        onClick={() => setConfirmacion('sin_efecto')}
                        disabled={procesando}
                      >
                        Sin efecto
                      </button>
                    )}
                  </>
                )}
                {esGerencia && memo.estado === 'por_imprimir' && (
                  <button
                    type="button"
                    className={botonPeligro}
                    onClick={() => setConfirmacion('anular')}
                    disabled={procesando}
                  >
                    Anular
                  </button>
                )}
              </div>
            )}
            {memo?.estado === 'sin_efecto' && (
              <p className="rounded-lg border border-slate-300 bg-slate-100 p-2 text-sm text-slate-800">
                Sin efecto: deja de contar para el art. 28.
              </p>
            )}

            <section>
              <h3 className="mb-1.5 text-sm font-bold">Tardanzas relacionadas</h3>
              {detalle.tardanzas.length === 0 ? (
                <p className="text-xs text-slate-500">No hay tardanzas asociadas.</p>
              ) : (
                <>
                  <div className="hidden overflow-x-auto rounded-lg border border-slate-200 md:block">
                    <table className="w-full text-left text-xs">
                      <thead className="bg-slate-50">
                        <tr>
                          <th className="px-2 py-2">Fecha</th>
                          <th className="px-2 py-2">Hora</th>
                          <th className="px-2 py-2">Min.</th>
                          <th className="px-2 py-2">Tramo</th>
                          <th className="px-2 py-2">Estado</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-slate-100">
                        {detalle.tardanzas.map((tardanza) => (
                          <tr key={tardanza.id}>
                            <td className="px-2 py-2">{formatearFechaCortaLima(tardanza.fecha)}</td>
                            <td className="px-2 py-2">{tardanza.hora_ingreso}</td>
                            <td className="px-2 py-2">{tardanza.minutos}</td>
                            <td className="px-2 py-2">
                              <TramoBadge tramo={tardanza.tramo} />
                            </td>
                            <td className="px-2 py-2">
                              <EstadoTardanzaBadge estado={tardanza.estado} />
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  </div>
                  <ul className="space-y-2 md:hidden" aria-label="Tardanzas relacionadas">
                    {detalle.tardanzas.map((tardanza) => (
                      <li
                        key={tardanza.id}
                        className="space-y-1 rounded-lg border border-slate-200 p-3 text-xs"
                      >
                        <p className="font-semibold text-slate-900">
                          {formatearFechaCortaLima(tardanza.fecha)} · {tardanza.hora_ingreso}
                        </p>
                        <p className="text-slate-700">{tardanza.minutos} minutos</p>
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
            <section>
              <h3 className="mb-1.5 text-sm font-bold">Novedades relevantes</h3>
              {detalle.novedades.length === 0 ? (
                <p className="text-xs text-slate-500">Sin novedades.</p>
              ) : (
                <ul className="space-y-1 text-xs">
                  {detalle.novedades.map((novedad) => (
                    <li key={novedad.id}>
                      {formatearFechaCortaLima(novedad.fecha)} · {novedad.tipo} · {novedad.motivo}
                    </li>
                  ))}
                </ul>
              )}
            </section>
            <section>
              <h3 className="mb-1.5 text-sm font-bold">Línea de eventos</h3>
              {detalle.eventos.length === 0 ? (
                <p className="text-xs text-slate-500">Sin eventos registrados.</p>
              ) : (
                <ol className="space-y-2 border-l-2 border-slate-200 pl-3">
                  {detalle.eventos.map((evento) => (
                    <li key={evento.id} className="relative text-xs">
                      <span
                        className="absolute -left-[1.05rem] top-1 size-2 rounded-full bg-blue-700"
                        aria-hidden="true"
                      />
                      <p className="font-semibold text-slate-800">
                        {evento.accion.replaceAll('_', ' ')}
                      </p>
                      <p className="text-slate-600">
                        {evento.usuario_nombre} · {formatearFechaHoraLima(evento.creado_en)}
                      </p>
                    </li>
                  ))}
                </ol>
              )}
            </section>
          </section>
        )}
      </div>

      {confirmacion && (
        <ConfirmarDialog
          abierto
          titulo={
            confirmacion === 'validar'
              ? 'Validar memorándum'
              : confirmacion === 'anular'
                ? 'Anular memorándum'
                : confirmacion === 'imprimir'
                  ? 'Registrar impresión'
                  : `Cerrar como ${confirmacion === 'firme' ? 'Firme' : 'Sin efecto'}`
          }
          descripcion={
            confirmacion === 'validar'
              ? 'Confirma que el Gerente Técnico revisó el memorándum. Se generará el PDF y pasará a Por imprimir.'
              : confirmacion === 'anular'
                ? 'Esta acción anula el registro y recalcula el conteo. Confirma el motivo.'
                : confirmacion === 'imprimir'
                  ? 'Confirma que el documento validado fue impreso.'
                  : confirmacion === 'sin_efecto'
                    ? 'El memorándum dejará de contar para el art. 28.'
                    : 'Confirma el resultado del memorándum.'
          }
          textoConfirmar="Confirmar"
          variante={
            confirmacion === 'anular' || confirmacion === 'sin_efecto' ? 'peligro' : 'primario'
          }
          procesando={procesando}
          confirmarDeshabilitado={confirmacion === 'anular' && !catalogos?.motivos_anulacion.length}
          detalle={
            confirmacion === 'anular' ? (
              <div>
                <label htmlFor="motivo-anulacion" className="mb-1 block text-sm font-semibold">
                  Motivo de anulación
                </label>
                <select
                  id="motivo-anulacion"
                  className={campo}
                  required
                  disabled={!catalogos?.motivos_anulacion.length}
                  value={motivoAnulacion}
                  onChange={(event) => setMotivoAnulacion(event.target.value)}
                >
                  {!catalogos?.motivos_anulacion.length && (
                    <option value="">No hay motivos de anulación disponibles</option>
                  )}
                  {catalogos?.motivos_anulacion.map((opcion) => (
                    <option key={opcion.id} value={opcion.id}>
                      {opcion.etiqueta}
                    </option>
                  ))}
                </select>
              </div>
            ) : undefined
          }
          onCancelar={() => setConfirmacion(null)}
          onConfirmar={() => void confirmarAccion()}
        />
      )}

      {entregaAbierta && memo && (
        <div className="fixed inset-0 z-40 flex items-center justify-center overflow-y-auto bg-slate-950/50 p-3">
          <form
            onSubmit={(event) => void guardarEntrega(event)}
            className="my-auto w-full max-w-xl space-y-3 rounded-xl bg-white p-4 shadow-xl"
            aria-label="Registrar entrega"
          >
            <h2 className="text-lg font-bold">Registrar entrega · {memo.numero}</h2>
            <div>
              <label htmlFor="entregado-en" className="mb-1 block text-sm font-semibold">
                Fecha y hora de recepción
              </label>
              <input
                id="entregado-en"
                type="datetime-local"
                required
                value={entregadoEn}
                onChange={(event) => setEntregadoEn(event.target.value)}
                className={campo}
              />
            </div>
            <label className="flex items-center gap-2 text-sm font-medium">
              <input
                type="checkbox"
                checked={seNego}
                onChange={(event) => setSeNego(event.target.checked)}
              />
              El trabajador se negó a firmar
            </label>
            {seNego ? (
              <div key="testigo">
                <label htmlFor="testigo" className="mb-1 block text-sm font-semibold">
                  Testigo (obligatorio)
                </label>
                <input
                  id="testigo"
                  required
                  value={testigo}
                  onChange={(event) => setTestigo(event.target.value)}
                  className={campo}
                />
              </div>
            ) : (
              <div key="foto-cargo">
                <label htmlFor="foto-cargo" className="mb-1 block text-sm font-semibold">
                  Foto del cargo firmado (JPG, PNG, WEBP o PDF; máx. 5 MB)
                </label>
                <input
                  id="foto-cargo"
                  type="file"
                  accept="image/jpeg,image/png,image/webp,application/pdf"
                  required={!seNego}
                  onChange={(event) => setFotoCargo(event.target.files?.[0] ?? null)}
                  className="block w-full text-sm"
                />
                {archivoSeleccionado && (
                  <img
                    src={archivoSeleccionado}
                    alt="Vista previa del cargo firmado"
                    className="mt-2 max-h-40 rounded border object-contain"
                  />
                )}
              </div>
            )}
            <div>
              <label htmlFor="explicacion-entrega" className="mb-1 block text-sm font-semibold">
                Explicación del trabajador (opcional)
              </label>
              <textarea
                id="explicacion-entrega"
                value={explicacion}
                onChange={(event) => setExplicacion(event.target.value)}
                rows={3}
                className={campo}
              />
            </div>
            <div>
              <label htmlFor="foto-explicacion" className="mb-1 block text-sm font-semibold">
                Foto de explicación (opcional)
              </label>
              <input
                id="foto-explicacion"
                type="file"
                accept="image/jpeg,image/png,image/webp,application/pdf"
                onChange={(event) => setFotoExplicacion(event.target.files?.[0] ?? null)}
                className="block w-full text-sm"
              />
            </div>
            {error && (
              <p role="alert" className="text-sm text-rose-800">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              <button
                type="button"
                className={botonSecundario}
                disabled={procesando}
                onClick={() => setEntregaAbierta(false)}
              >
                Cancelar
              </button>
              <button type="submit" className={botonPrimario} disabled={procesando}>
                Guardar entrega
              </button>
            </div>
          </form>
        </div>
      )}
      {explicacionAbierta && memo && (
        <div className="fixed inset-0 z-40 flex items-center justify-center bg-slate-950/50 p-3">
          <form
            onSubmit={(event) => void guardarExplicacion(event)}
            className="w-full max-w-md space-y-3 rounded-xl bg-white p-4 shadow-xl"
            aria-label="Registrar explicación"
          >
            <h2 className="text-lg font-bold">Registrar explicación</h2>
            <label htmlFor="explicacion" className="block text-sm font-semibold">
              Texto de la explicación
            </label>
            <textarea
              id="explicacion"
              rows={4}
              value={explicacion}
              onChange={(event) => setExplicacion(event.target.value)}
              className={campo}
            />
            <label htmlFor="explicacion-imagen" className="block text-sm font-semibold">
              O foto de la explicación
            </label>
            <input
              id="explicacion-imagen"
              type="file"
              accept="image/jpeg,image/png,image/webp,application/pdf"
              onChange={(event) => setFotoExplicacion(event.target.files?.[0] ?? null)}
              className="block w-full text-sm"
            />
            {error && (
              <p role="alert" className="text-sm text-rose-800">
                {error}
              </p>
            )}
            <div className="flex justify-end gap-2">
              <button
                type="button"
                className={botonSecundario}
                onClick={() => setExplicacionAbierta(false)}
              >
                Cancelar
              </button>
              <button type="submit" className={botonPrimario} disabled={procesando}>
                Guardar explicación
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
