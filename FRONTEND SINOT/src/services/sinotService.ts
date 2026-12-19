import {
  CATALOGOS_MOCK,
  EMPRESA_MOCK_ID,
  USUARIOS_MOCK,
  crearEstadoMockInicial,
} from '@/mocks/sinotMocks';
import type {
  AccionMensajeSinot,
  SinotWhatsappAccionRespuesta,
  AsistenciaNovedad,
  AsistenciaPersona,
  BandejaDiaRespuesta,
  CatalogosSinot,
  ColaMensajesSinot,
  EstadoMensajeSinot,
  FiltroMemorandum,
  HistorialPersonaRespuesta,
  PeriodoConteo,
  RolUsuario,
  SinotConfiguracion,
  SinotEvento,
  SinotMemorandum,
  SinotMemorandumDetalle,
  SinotMensaje,
  SinotPlantilla,
  SinotRegla,
  SinotTardanza,
  TipoMensajeSinot,
  TipoNovedad,
  UsuarioSesion,
} from '@/types/sinot';
import {
  ahoraLimaISO,
  hoyLimaISO,
  periodoMesLima,
  periodoSemanaLima,
  rangoSemanaLima,
  siguienteDiaLaboralISO,
} from '@/utils/fechaLima';
import { z } from 'zod';
import { obtenerSupabase } from './supabaseClient';

const BUCKET_DOCUMENTOS = 'sinot-documentos';
const MAX_BYTES_ARCHIVO = 5 * 1024 * 1024;
const TAMANO_PAGINA_MENSAJES = 25;
const TIPOS_MIME_PERMITIDOS = new Set(['image/jpeg', 'image/png', 'image/webp', 'application/pdf']);

/** Catálogo estándar del modelo 0000..0009: no existe la tabla `sinot_motivos`. */
const CATALOGOS_SINOT_LOCALES: CatalogosSinot = {
  motivos_decision: [
    { id: 'mot-dec-1', etiqueta: 'Comisión coordinada previamente' },
    { id: 'mot-dec-2', etiqueta: 'Emergencia médica acreditada' },
    { id: 'mot-dec-3', etiqueta: 'Sin justificación válida' },
    { id: 'mot-dec-4', etiqueta: 'Aviso tardío fuera de tolerancia' },
  ],
  motivos_novedad: [
    { id: 'mot-nov-1', etiqueta: 'Atención temprana en sede de cliente' },
    { id: 'mot-nov-2', etiqueta: 'Permiso personal aprobado' },
    { id: 'mot-nov-3', etiqueta: 'Vacaciones programadas' },
    { id: 'mot-nov-4', etiqueta: 'Licencia médica / descanso' },
  ],
  motivos_anulacion: [
    { id: 'mot-anu-1', etiqueta: 'Error de marcación en huellero' },
    { id: 'mot-anu-2', etiqueta: 'Novedad no registrada a tiempo' },
    { id: 'mot-anu-3', etiqueta: 'Feriado o suspensión de jornada' },
  ],
  tipos_novedad: [
    {
      id: 'ingreso_en_cliente',
      etiqueta: 'Ingreso en cliente',
      requiere_hora_llegada: true,
    },
    { id: 'falta', etiqueta: 'Falta', requiere_hora_llegada: false },
    { id: 'permiso', etiqueta: 'Permiso', requiere_hora_llegada: false },
    { id: 'vacaciones', etiqueta: 'Vacaciones', requiere_hora_llegada: false },
    { id: 'licencia', etiqueta: 'Licencia', requiere_hora_llegada: false },
    { id: 'feriado', etiqueta: 'Feriado', requiere_hora_llegada: false },
  ],
};

function mapearTardanzaDb(
  fila: Record<string, unknown>,
  novedades: AsistenciaNovedad[],
  telefonosPorPersona: Map<string, string>,
): SinotTardanza {
  const persona = fila.persona as
    | {
        nombre_mostrar: string;
        cargo: string | null;
        area: string;
        aplica_reglamento: boolean;
      }
    | undefined;
  const personaId = fila.persona_id as string;
  const novedadIngresoCliente = novedades.find(
    (novedad) =>
      novedad.tipo === 'ingreso_en_cliente' &&
      novedad.persona_id === personaId &&
      novedad.fecha <= (fila.fecha as string),
  );
  if (typeof fila.hora_ingreso !== 'string') {
    throw new Error(`Tardanza ${String(fila.id)} no tiene hora de ingreso.`);
  }
  const accion =
    fila.accion === 'inasistencia'
      ? 'inasistencia'
      : fila.accion === null || fila.accion === 'por_decidir'
        ? 'ninguna'
        : (fila.accion as SinotTardanza['accion']);
  return {
    id: fila.id as string,
    empresa_id: fila.empresa_id as string,
    persona_id: personaId,
    persona_nombre: persona?.nombre_mostrar ?? 'Persona por confirmar',
    cargo: persona?.cargo ?? 'Cargo pendiente',
    area: persona?.area ?? 'por_confirmar',
    fecha: fila.fecha as string,
    hora_ingreso: fila.hora_ingreso,
    minutos: fila.minutos as number,
    tramo: fila.tramo as SinotTardanza['tramo'],
    en_cliente: fila.en_cliente as boolean,
    hora_limite_cliente: novedadIngresoCliente?.hora_limite ?? null,
    periodo: fila.periodo as string,
    vez: (fila.vez as number | null) ?? null,
    accion,
    estado: fila.estado as SinotTardanza['estado'],
    motivo: (fila.motivo as string | null) ?? null,
    decidido_por: (fila.decidido_por as string | null) ?? null,
    aplica_reglamento: persona?.aplica_reglamento ? 'si' : 'no',
    telefono: telefonosPorPersona.get(personaId) ?? null,
    creado_en: fila.creado_en as string,
    actualizado_en: fila.actualizado_en as string,
  };
}

type FilaDb = Record<string, unknown>;

const SELECT_MEMORANDUM =
  '*, persona:asistencia_personas!sinot_memorandums_persona_fk(nombre_mostrar,nombre_corto,cargo,area)';

function mapearEventoDb(fila: FilaDb): SinotEvento {
  const despues =
    fila.despues && typeof fila.despues === 'object'
      ? (fila.despues as Record<string, unknown>)
      : null;
  return {
    id: fila.id as string,
    empresa_id: fila.empresa_id as string,
    tabla: fila.tabla as string,
    registro_id: fila.registro_id as string,
    accion: fila.accion as string,
    antes:
      fila.antes && typeof fila.antes === 'object' ? (fila.antes as Record<string, unknown>) : null,
    despues,
    usuario_id: (fila.usuario_id as string | null) ?? null,
    usuario_nombre: typeof despues?.actor_nombre === 'string' ? despues.actor_nombre : 'Sistema',
    creado_en: fila.creado_en as string,
  };
}

/**
 * El modelo 0000..0009 no persiste persona_nombre, cargo, area, se_nego_a_firmar,
 * motivo_anulacion ni el plazo de descargo: se derivan de la relación, los
 * eventos y entregado_en. La ruta de la foto de explicación se llama
 * `explicacion_ruta` en BD y `explicacion_foto_ruta` en la UI.
 */
function mapearMemorandumDb(fila: FilaDb, motivoAnulacion: string | null = null): SinotMemorandum {
  const persona = fila.persona as
    | { nombre_mostrar?: string; nombre_corto?: string; cargo?: string | null; area?: string }
    | undefined;
  const entregadoEn = typeof fila.entregado_en === 'string' ? fila.entregado_en : null;
  const plazoHasta = entregadoEn
    ? `${siguienteDiaLaboralISO(entregadoEn.slice(0, 10))}T18:00:00-05:00`
    : null;
  const testigo = typeof fila.testigo === 'string' ? fila.testigo : null;
  return {
    id: fila.id as string,
    empresa_id: fila.empresa_id as string,
    numero: fila.numero as string,
    persona_id: fila.persona_id as string,
    persona_nombre: persona?.nombre_mostrar ?? persona?.nombre_corto ?? 'Persona por confirmar',
    cargo: persona?.cargo ?? 'Cargo pendiente',
    area: persona?.area ?? 'por_confirmar',
    periodo: fila.periodo as string,
    numero_acumulado: fila.numero_acumulado as number,
    estado: fila.estado as SinotMemorandum['estado'],
    validado_por: (fila.validado_por as string | null) ?? null,
    validado_en: (fila.validado_en as string | null) ?? null,
    pdf_ruta: (fila.pdf_ruta as string | null) ?? null,
    pdf_sha256: (fila.pdf_sha256 as string | null) ?? null,
    impreso_en: (fila.impreso_en as string | null) ?? null,
    entregado_en: entregadoEn,
    foto_cargo_ruta: (fila.foto_cargo_ruta as string | null) ?? null,
    se_nego_a_firmar: Boolean(testigo),
    testigo,
    explicacion: (fila.explicacion as string | null) ?? null,
    explicacion_foto_ruta: (fila.explicacion_ruta as string | null) ?? null,
    plazo_explicacion_hasta: plazoHasta,
    plazo_explicacion_vencido: Boolean(plazoHasta && ahoraLimaISO() >= plazoHasta),
    resultado_por: (fila.resultado_por as string | null) ?? null,
    resultado_en: (fila.resultado_en as string | null) ?? null,
    motivo_anulacion: motivoAnulacion,
    creado_en: fila.creado_en as string,
    actualizado_en: fila.actualizado_en as string,
  };
}

function filtrarMemorandums(
  lista: SinotMemorandum[],
  filtro: FiltroMemorandum,
): SinotMemorandum[] {
  const ordenados = [...lista];
  switch (filtro) {
    case 'por_validar':
      return ordenados.filter((m) => m.estado === 'por_validar');
    case 'por_imprimir':
      return ordenados.filter((m) => m.estado === 'por_imprimir');
    case 'impresos':
      return ordenados.filter((m) => m.estado === 'impreso');
    case 'por_entregar':
      return ordenados.filter((m) => m.estado === 'impreso' && !m.entregado_en);
    case 'plazo_vencido':
      return ordenados.filter((m) => m.estado === 'entregado' && m.plazo_explicacion_vencido);
    case 'entregados':
      return ordenados.filter((m) => m.estado === 'entregado');
    case 'firme':
      return ordenados.filter((m) => m.estado === 'firme');
    case 'sin_efecto':
      return ordenados.filter((m) => m.estado === 'sin_efecto');
    case 'anulado':
      return ordenados.filter((m) => m.estado === 'anulado');
    default:
      return ordenados;
  }
}

async function cargarMemorandums(empresaId: string): Promise<SinotMemorandum[]> {
  const sb = obtenerSupabase();
  const { data, error } = await sb
    .from('sinot_memorandums')
    .select(SELECT_MEMORANDUM)
    .eq('empresa_id', empresaId)
    .order('creado_en', { ascending: false });
  if (error) throw new Error(error.message);
  const filas = (data ?? []) as FilaDb[];
  const ids = filas.map((fila) => fila.id as string);
  const motivos = new Map<string, string>();
  if (ids.length > 0) {
    const { data: eventos, error: errorEventos } = await sb
      .from('sinot_eventos')
      .select('registro_id, accion, despues')
      .eq('empresa_id', empresaId)
      .eq('accion', 'memorandum_anulado')
      .in('registro_id', ids);
    if (errorEventos) throw new Error(errorEventos.message);
    for (const evento of (eventos ?? []) as FilaDb[]) {
      const despues = evento.despues as Record<string, unknown> | null;
      if (typeof despues?.motivo === 'string') {
        motivos.set(evento.registro_id as string, despues.motivo);
      }
    }
  }
  return filas.map((fila) => mapearMemorandumDb(fila, motivos.get(fila.id as string) ?? null));
}

async function cargarMemorandumPorId(id: string, empresaId: string): Promise<SinotMemorandum> {
  const lista = await cargarMemorandums(empresaId);
  const memorandum = lista.find((item) => item.id === id);
  if (!memorandum) throw new Error('Memorándum no encontrado.');
  return memorandum;
}

type SupabaseClientLocal = ReturnType<typeof obtenerSupabase>;

async function cargarConfiguracionSinot(
  sb: SupabaseClientLocal,
  empresaId: string,
): Promise<SinotConfiguracion> {
  const [configuracionResultado, asistenciaResultado] = await Promise.all([
    sb.from('sinot_configuracion').select('*').eq('empresa_id', empresaId).maybeSingle(),
    sb
      .from('asistencia_configuracion')
      .select(
        'hora_entrada, tolerancia_minutos, ingreso_hasta, limite_en_cliente, leve_hasta, grave_hasta, muy_grave_hasta',
      )
      .eq('empresa_id', empresaId)
      .maybeSingle(),
  ]);
  if (configuracionResultado.error) throw new Error(configuracionResultado.error.message);
  if (asistenciaResultado.error) throw new Error(asistenciaResultado.error.message);
  const configuracionDb = configuracionResultado.data;
  if (!configuracionDb) throw new Error('La empresa no tiene configuracion SINOT.');
  const asistenciaDb = asistenciaResultado.data;
  if (!asistenciaDb) throw new Error('La empresa no tiene configuracion de asistencia.');

  const tolerancia = asistenciaDb.tolerancia_minutos;
  const leveHasta = asistenciaDb.leve_hasta;
  const graveHasta = asistenciaDb.grave_hasta;
  const muyGraveHasta = asistenciaDb.muy_grave_hasta;
  return {
    id: configuracionDb.id,
    empresa_id: configuracionDb.empresa_id,
    periodo_conteo: configuracionDb.periodo_conteo,
    hora_envio: configuracionDb.hora_envio,
    modo_envio: configuracionDb.modo_envio,
    proveedor_whatsapp: configuracionDb.proveedor_whatsapp,
    formato_numeracion: configuracionDb.formato_numeracion,
    hora_ingreso_estandar: asistenciaDb.hora_entrada,
    hora_corte_ingreso: asistenciaDb.ingreso_hasta,
    tramos: [
      {
        tramo: 'a_tiempo',
        etiqueta: 'A tiempo',
        min_desde: 0,
        min_hasta: tolerancia,
        descripcion: `Hasta ${tolerancia} minutos de tolerancia.`,
      },
      {
        tramo: 'leve',
        etiqueta: 'Leve',
        min_desde: tolerancia + 1,
        min_hasta: leveHasta,
        descripcion: `De ${tolerancia + 1} a ${leveHasta} minutos.`,
      },
      {
        tramo: 'grave',
        etiqueta: 'Grave',
        min_desde: leveHasta + 1,
        min_hasta: graveHasta,
        descripcion: `De ${leveHasta + 1} a ${graveHasta} minutos.`,
      },
      {
        tramo: 'muy_grave',
        etiqueta: 'Muy grave',
        min_desde: graveHasta + 1,
        min_hasta: muyGraveHasta,
        descripcion: `De ${graveHasta + 1} a ${muyGraveHasta} minutos.`,
      },
      {
        tramo: 'fuera_de_hora',
        etiqueta: 'Fuera de hora',
        min_desde: muyGraveHasta + 1,
        min_hasta: null,
        descripcion: `Más de ${muyGraveHasta} minutos.`,
      },
    ],
    creado_en: configuracionDb.creado_en,
    actualizado_en: configuracionDb.actualizado_en,
  };
}

/** Los documentos privados viven bajo <empresa_id>/... en `sinot-documentos`. */
async function subirArchivoDocumento(
  archivo: File,
  prefijo: string,
  empresaId: string,
): Promise<string> {
  const error = validarArchivoDocumento(archivo);
  if (error) throw new Error(error);
  if (usarMocks()) {
    return `${BUCKET_DOCUMENTOS}/demo/${prefijo}-${Date.now()}-${archivo.name}`;
  }
  const nombre = archivo.name.replace(/[^A-Za-z0-9._-]/g, '-');
  const carpeta = prefijo.replace(/[^A-Za-z0-9._-]/g, '-');
  const ruta = `${empresaId}/${carpeta}/${Date.now()}-${nombre}`;
  const { error: uploadErr } = await obtenerSupabase()
    .storage.from(BUCKET_DOCUMENTOS)
    .upload(ruta, archivo, { contentType: archivo.type, upsert: false });
  if (uploadErr) throw new Error(uploadErr.message);
  return ruta;
}

/** Invoca una Edge Function con la sesión del usuario; nunca con claves de servicio. */
async function invocarFuncionConSesion(
  nombre: string,
  body: Record<string, unknown>,
): Promise<Record<string, unknown>> {
  const sb = obtenerSupabase();
  const { data: sesionData, error: sesionError } = await sb.auth.getSession();
  if (sesionError || !sesionData.session) {
    throw new Error('No hay una sesión activa para ejecutar esta acción.');
  }
  const respuesta = await sb.functions.invoke(nombre, {
    body,
    headers: { Authorization: `Bearer ${sesionData.session.access_token}` },
  });
  if (respuesta.error) throw new Error(respuesta.error.message);
  const datos = respuesta.data as Record<string, unknown> | null;
  if (!datos) throw new Error('La Edge Function no devolvió respuesta.');
  if (datos.ok === false) {
    throw new Error(typeof datos.error === 'string' ? datos.error : 'No se pudo completar la acción.');
  }
  return datos;
}

const PerfilSesionSchema = z.object({
  id: z.string().uuid(),
  empresa_id: z.string().uuid(),
  nombre_completo: z.string().min(1),
  email: z.string().email(),
  activo: z.boolean(),
});
const RolSesionSchema = z.object({
  codigo: z.enum([
    'superadmin',
    'gerente',
    'coordinador',
    'tecnico',
    'consulta',
    'ventas',
    'pantalla',
  ]),
  activo: z.boolean(),
});
const AsignacionRolSesionSchema = z.object({
  desde: z.string(),
  hasta: z.string().nullable(),
  roles: z.union([RolSesionSchema, z.array(RolSesionSchema)]),
});
const EmpresaSesionSchema = z.object({
  nombre: z.string().min(1),
  activo: z.boolean(),
});

let estadoMock = crearEstadoMockInicial();
let sesionActualMock: UsuarioSesion = USUARIOS_MOCK[0];

export function usarMocks(): boolean {
  return import.meta.env.VITE_USAR_MOCKS === 'true';
}

export function whatsappHabilitado(): boolean {
  return import.meta.env.VITE_SINOT_WHATSAPP === 'true';
}

export function esTelefonoWhatsAppValido(telefono: string | null | undefined): boolean {
  return Boolean(telefono && /^\+?[0-9]{9,15}$/.test(telefono));
}

export async function listarMensajesWhatsApp(input: {
  pagina: number;
  estado: EstadoMensajeSinot | 'todos';
  tipo: TipoMensajeSinot | 'todos';
}): Promise<ColaMensajesSinot> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'ver la cola de mensajes');
    const filtrados = estadoMock.mensajes
      .filter((mensaje) => input.estado === 'todos' || mensaje.estado === input.estado)
      .filter((mensaje) => input.tipo === 'todos' || mensaje.tipo === input.tipo)
      .sort((a, b) => b.creado_en.localeCompare(a.creado_en));
    const inicio = input.pagina * TAMANO_PAGINA_MENSAJES;
    const mensajes = filtrados.slice(inicio, inicio + TAMANO_PAGINA_MENSAJES);
    const ids = new Set(mensajes.map((mensaje) => mensaje.id));
    return {
      modo_envio: estadoMock.configuracion.modo_envio as 'revision' | 'automatico',
      proveedor_whatsapp: estadoMock.configuracion.proveedor_whatsapp as 'manual' | 'api_meta',
      mensajes,
      eventos: estadoMock.eventos
        .filter((evento) => evento.tabla === 'sinot_mensajes' && ids.has(evento.registro_id))
        .sort((a, b) => a.creado_en.localeCompare(b.creado_en)),
      total: filtrados.length,
      pagina: input.pagina,
      tamano_pagina: TAMANO_PAGINA_MENSAJES,
    };
  }

  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const [configuracionResultado, mensajesResultado] = await Promise.all([
    sb
      .from('sinot_configuracion')
      .select('modo_envio, proveedor_whatsapp')
      .eq('empresa_id', sesion.empresa_id)
      .maybeSingle(),
    (async () => {
      let query = sb
        .from('sinot_mensajes')
        .select(
          'id, empresa_id, persona_id, tardanza_id, memorandum_id, tipo, texto, telefono, estado, proveedor, id_externo, enviado_en, enviado_por, error, creado_en, actualizado_en, aprobado_por, aprobado_en, intentos, reclamado_en, clave_idempotencia, parametros_meta, estado_meta, entregado_en, leido_en, error_meta, persona:asistencia_personas!sinot_mensajes_persona_fk(nombre_mostrar)',
          { count: 'exact' },
        )
        .eq('empresa_id', sesion.empresa_id);
      if (input.estado !== 'todos') query = query.eq('estado', input.estado);
      if (input.tipo !== 'todos') query = query.eq('tipo', input.tipo);
      return query
        .order('creado_en', { ascending: false })
        .range(
          input.pagina * TAMANO_PAGINA_MENSAJES,
          (input.pagina + 1) * TAMANO_PAGINA_MENSAJES - 1,
        );
    })(),
  ]);
  if (configuracionResultado.error) throw new Error(configuracionResultado.error.message);
  if (mensajesResultado.error) throw new Error(mensajesResultado.error.message);
  const configuracion = configuracionResultado.data;
  if (!configuracion) throw new Error('No se encontró la configuración de SINOT para la empresa.');
  if (
    (configuracion.modo_envio !== 'revision' && configuracion.modo_envio !== 'automatico') ||
    (configuracion.proveedor_whatsapp !== 'manual' &&
      configuracion.proveedor_whatsapp !== 'api_meta')
  ) {
    throw new Error('La configuración de WhatsApp tiene valores no reconocidos.');
  }

  const filas = mensajesResultado.data ?? [];
  const mensajes = filas.map((fila: Record<string, unknown>) => {
    const relacion = fila.persona as
      { nombre_mostrar?: string } | { nombre_mostrar?: string }[] | null;
    const persona = Array.isArray(relacion) ? relacion[0] : relacion;
    return {
      id: fila.id as string,
      empresa_id: fila.empresa_id as string,
      persona_id: fila.persona_id as string,
      persona_nombre: persona?.nombre_mostrar ?? 'Persona sin nombre',
      tardanza_id: (fila.tardanza_id as string | null) ?? null,
      memorandum_id: (fila.memorandum_id as string | null) ?? null,
      tipo: fila.tipo as TipoMensajeSinot,
      texto: fila.texto as string,
      telefono: (fila.telefono as string | null) ?? null,
      estado: fila.estado as EstadoMensajeSinot,
      proveedor: (fila.proveedor as SinotMensaje['proveedor']) ?? null,
      id_externo: (fila.id_externo as string | null) ?? null,
      enviado_en: (fila.enviado_en as string | null) ?? null,
      enviado_por: (fila.enviado_por as string | null) ?? null,
      error: (fila.error as string | null) ?? null,
      creado_en: fila.creado_en as string,
      actualizado_en: fila.actualizado_en as string,
      aprobado_por: (fila.aprobado_por as string | null) ?? null,
      aprobado_en: (fila.aprobado_en as string | null) ?? null,
      intentos: Number(fila.intentos ?? 0),
      reclamado_en: (fila.reclamado_en as string | null) ?? null,
      clave_idempotencia: (fila.clave_idempotencia as string | null) ?? null,
      parametros_meta:
        fila.parametros_meta && typeof fila.parametros_meta === 'object'
          ? (fila.parametros_meta as Record<string, unknown>)
          : {},
      estado_meta: (fila.estado_meta as string | null) ?? null,
      entregado_en: (fila.entregado_en as string | null) ?? null,
      leido_en: (fila.leido_en as string | null) ?? null,
      error_meta: (fila.error_meta as string | null) ?? null,
    } satisfies SinotMensaje;
  });

  let eventos: SinotEvento[] = [];
  if (mensajes.length) {
    const { data, error } = await sb
      .from('sinot_eventos')
      .select('id, empresa_id, tabla, registro_id, accion, antes, despues, usuario_id, creado_en')
      .eq('empresa_id', sesion.empresa_id)
      .eq('tabla', 'sinot_mensajes')
      .in(
        'registro_id',
        mensajes.map((mensaje) => mensaje.id),
      )
      .order('creado_en', { ascending: true });
    if (error) throw new Error(error.message);
    eventos = (data ?? []).map((fila: Record<string, unknown>) => {
      const despues =
        fila.despues && typeof fila.despues === 'object'
          ? (fila.despues as Record<string, unknown>)
          : null;
      return {
        id: fila.id as string,
        empresa_id: fila.empresa_id as string,
        tabla: fila.tabla as string,
        registro_id: fila.registro_id as string,
        accion: fila.accion as string,
        antes:
          fila.antes && typeof fila.antes === 'object'
            ? (fila.antes as Record<string, unknown>)
            : null,
        despues,
        usuario_id: (fila.usuario_id as string | null) ?? null,
        usuario_nombre:
          typeof despues?.actor_nombre === 'string' ? despues.actor_nombre : 'Sistema',
        creado_en: fila.creado_en as string,
      };
    });
  }

  return {
    modo_envio: configuracion.modo_envio,
    proveedor_whatsapp: configuracion.proveedor_whatsapp,
    mensajes,
    eventos,
    total: mensajesResultado.count ?? 0,
    pagina: input.pagina,
    tamano_pagina: TAMANO_PAGINA_MENSAJES,
  };
}

export async function ejecutarAccionWhatsApp(input: {
  mensajeId: string;
  accion: AccionMensajeSinot;
  idExterno?: string;
  mock?: boolean;
}): Promise<SinotWhatsappAccionRespuesta> {
  const body: Record<string, unknown> = {
    accion: input.accion,
    mensaje_id: input.mensajeId,
  };
  if (input.accion === 'confirmar_manual' && input.idExterno?.trim()) {
    body.id_externo = input.idExterno.trim();
  }
  if (input.accion === 'enviar' && input.mock) body.mock = true;

  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'gestionar mensajes de WhatsApp');
    const mensaje = estadoMock.mensajes.find((item) => item.id === input.mensajeId);
    if (!mensaje) throw new Error('Mensaje no encontrado.');
    if (input.accion === 'aprobar') {
      if (mensaje.estado !== 'por_aprobar') {
        throw new Error('Solo se puede aprobar un mensaje pendiente.');
      }
      const antes = { estado: mensaje.estado };
      mensaje.estado = 'por_enviar';
      mensaje.aprobado_por = sesionActualMock.id;
      mensaje.aprobado_en = ahoraLimaISO();
      mensaje.error = null;
      mensaje.actualizado_en = ahoraLimaISO();
      registrarEventoMock('sinot_mensajes', mensaje.id, 'whatsapp_aprobado', antes, {
        estado: mensaje.estado,
        aprobado_por: sesionActualMock.id,
        actor_nombre: sesionActualMock.nombre_completo,
      });
      return { ok: true, accion: 'aprobar', mensaje: { id: mensaje.id, estado: mensaje.estado } };
    }
    if (input.accion === 'preparar_manual') {
      if (mensaje.estado !== 'por_enviar') {
        throw new Error('Solo se puede preparar un mensaje aprobado.');
      }
      if (!esTelefonoWhatsAppValido(mensaje.telefono)) {
        throw new Error('La persona no tiene un teléfono válido registrado.');
      }
      const digitos = (mensaje.telefono ?? '').replace(/\D/g, '');
      registrarEventoMock('sinot_mensajes', mensaje.id, 'whatsapp_enlace_preparado', {
        estado: mensaje.estado,
      }, {
        estado: mensaje.estado,
        proveedor: 'manual',
        telefono_enmascarado: enmascararTelefono(digitos),
        marcado_enviado: false,
        actor_nombre: sesionActualMock.nombre_completo,
      });
      return {
        ok: true,
        accion: 'preparar_manual',
        proveedor: 'manual',
        mensaje: {
          id: mensaje.id,
          estado: mensaje.estado,
          telefono_enmascarado: enmascararTelefono(digitos),
          wa_link: `https://wa.me/${digitos}?text=${encodeURIComponent(mensaje.texto)}`,
        },
      };
    }
    if (input.accion === 'confirmar_manual') {
      if (mensaje.estado !== 'por_enviar') throw new Error('Solo se puede confirmar un mensaje aprobado.');
      const antes = { estado: mensaje.estado };
      mensaje.estado = 'enviado';
      mensaje.error = null;
      mensaje.enviado_en = ahoraLimaISO();
      mensaje.enviado_por = sesionActualMock.id;
      mensaje.id_externo = input.idExterno?.trim() ?? `manual:${mensaje.id}`;
      mensaje.intentos += 1;
      mensaje.actualizado_en = ahoraLimaISO();
      registrarEventoMock('sinot_mensajes', mensaje.id, 'whatsapp_confirmado_manual', antes, {
        estado: mensaje.estado,
        id_externo: mensaje.id_externo,
        actor_nombre: sesionActualMock.nombre_completo,
      });
      return {
        ok: true,
        accion: 'confirmar_manual',
        proveedor: 'manual',
        mensaje: {
          id: mensaje.id,
          estado: mensaje.estado,
          id_externo: mensaje.id_externo,
          enviado_en: mensaje.enviado_en,
        },
      };
    }
    if (mensaje.estado !== 'por_enviar') throw new Error('Solo se puede enviar un mensaje aprobado.');
    const antes = { estado: mensaje.estado };
    mensaje.estado = 'enviado';
    mensaje.error = null;
    mensaje.enviado_en = ahoraLimaISO();
    mensaje.id_externo = `mock-${Date.now()}`;
    mensaje.actualizado_en = ahoraLimaISO();
    registrarEventoMock('sinot_mensajes', mensaje.id, 'whatsapp_enviado_meta', antes, {
      estado: mensaje.estado,
      mock: true,
      actor_nombre: sesionActualMock.nombre_completo,
    });
    return {
      ok: true,
      accion: 'enviar',
      proveedor: 'api_meta',
      mock: true,
      mensaje: {
        id: mensaje.id,
        estado: mensaje.estado,
        id_externo: mensaje.id_externo,
        enviado_en: mensaje.enviado_en,
      },
    };
  }

  const sb = obtenerSupabase();
  const { data: sesionData, error: sesionError } = await sb.auth.getSession();
  if (sesionError || !sesionData.session) {
    throw new Error('No hay una sesión activa para invocar WhatsApp.');
  }

  const respuesta = await sb.functions.invoke('sinot-whatsapp', {
    body,
    headers: { Authorization: `Bearer ${sesionData.session.access_token}` },
  });
  if (respuesta.error) throw new Error(respuesta.error.message);
  const datos = respuesta.data as SinotWhatsappAccionRespuesta | null;
  if (!datos) throw new Error('La Edge Function no devolvió respuesta.');
  if (!datos.ok) {
    const detalle = typeof datos.detalle === 'string' ? datos.detalle : undefined;
    throw new Error(detalle || datos.error || 'No se pudo ejecutar la acción de WhatsApp.');
  }
  return datos;
}

export async function reintentarMensajeWhatsApp(
  mensajeId: string,
): Promise<SinotWhatsappAccionRespuesta> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'reintentar mensajes de WhatsApp');
    const mensaje = estadoMock.mensajes.find((item) => item.id === mensajeId);
    if (!mensaje) throw new Error('Mensaje no encontrado.');
    if (mensaje.estado !== 'fallido') throw new Error('Solo se puede reintentar un mensaje fallido.');
    if (mensaje.id_externo) throw new Error('El mensaje ya tiene un envío registrado.');
    if (mensaje.intentos >= 2) throw new Error('Límite de reintentos alcanzado.');

    const antes = { estado: mensaje.estado, intentos: mensaje.intentos };
    mensaje.estado = 'por_enviar';
    mensaje.error = null;
    mensaje.reclamado_en = null;
    mensaje.clave_idempotencia = null;
    mensaje.actualizado_en = ahoraLimaISO();
    registrarEventoMock('sinot_mensajes', mensaje.id, 'whatsapp_reintento_habilitado', antes, {
      estado: mensaje.estado,
      intentos: mensaje.intentos,
      actor_nombre: sesionActualMock.nombre_completo,
    });
    return {
      ok: true,
      accion: 'reintentar',
      mensaje: { id: mensaje.id, estado: mensaje.estado },
    };
  }

  const { data, error } = await obtenerSupabase().rpc('sinot_mensaje_reintentar', {
    p_mensaje_id: mensajeId,
  });
  if (error) throw new Error(error.message);
  const resultado = data as Record<string, unknown> | null;
  if (!resultado?.ok) throw new Error('No se pudo habilitar el reintento.');
  return {
    ok: true,
    accion: 'reintentar',
    mensaje: { id: String(resultado.mensaje_id ?? mensajeId), estado: String(resultado.estado ?? 'por_enviar') },
  };
}

function enmascararTelefono(digitos: string): string | null {
  if (!digitos) return null;
  if (digitos.length <= 4) return '*'.repeat(digitos.length);
  return `+${'*'.repeat(Math.max(digitos.length - 4, 2))}${digitos.slice(-4)}`;
}

export async function listarPlantillasWhatsApp(): Promise<SinotPlantilla[]> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'editar plantillas de WhatsApp');
    return [...estadoMock.plantillas].sort((a, b) => a.tipo.localeCompare(b.tipo));
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const { data, error } = await sb
    .from('sinot_plantillas')
    .select(
      'id, empresa_id, tipo, texto_plantilla, plantilla_meta_nombre, creado_en, actualizado_en',
    )
    .eq('empresa_id', sesion.empresa_id)
    .order('tipo');
  if (error) throw new Error(error.message);
  const plantillas = (data ?? []) as SinotPlantilla[];
  const tiposRequeridos: TipoMensajeSinot[] = ['aviso', 'advertencia', 'memorandum', 'correccion'];
  const faltantes = tiposRequeridos.filter(
    (tipo) => !plantillas.some((plantilla) => plantilla.tipo === tipo),
  );
  if (faltantes.length) {
    throw new Error(`Faltan plantillas SINOT: ${faltantes.join(', ')}.`);
  }
  return plantillas;
}

export async function guardarPlantillaWhatsApp(input: {
  plantillaId: string;
  texto: string;
}): Promise<void> {
  const texto = input.texto.trim();
  if (!texto) throw new Error('El texto de la plantilla no puede estar vacío.');
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'editar plantillas de WhatsApp');
    const plantilla = estadoMock.plantillas.find((item) => item.id === input.plantillaId);
    if (!plantilla) throw new Error('Plantilla no encontrada.');
    plantilla.texto_plantilla = texto;
    plantilla.actualizado_en = ahoraLimaISO();
    return;
  }
  const sesion = await obtenerSesionActual();
  const { data, error } = await obtenerSupabase()
    .from('sinot_plantillas')
    .update({ texto_plantilla: texto })
    .eq('id', input.plantillaId)
    .eq('empresa_id', sesion.empresa_id)
    .select('id')
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data) throw new Error('No se guardó la plantilla. Verifica tu rol y la empresa activa.');
}

export function reiniciarMocks(): void {
  estadoMock = crearEstadoMockInicial();
}

export function validarArchivoDocumento(archivo: File): string | null {
  if (!TIPOS_MIME_PERMITIDOS.has(archivo.type)) {
    return 'Formato no permitido. Usa JPG, PNG, WEBP o PDF.';
  }
  if (archivo.size > MAX_BYTES_ARCHIVO) {
    return 'El archivo supera el máximo permitido de 5 MB.';
  }
  return null;
}

function exigirRol(rolesPermitidos: RolUsuario[], accion: string): void {
  if (!rolesPermitidos.includes(sesionActualMock.rol)) {
    throw new Error(`Permiso denegado (RLS): tu rol no puede ${accion}.`);
  }
}

function registrarEventoMock(
  tabla: string,
  registroId: string,
  accion: string,
  antes: Record<string, unknown> | null,
  despues: Record<string, unknown> | null,
): void {
  const nuevo: SinotEvento = {
    id: `ev-${estadoMock.eventos.length + 1}`,
    empresa_id: sesionActualMock.empresa_id,
    tabla,
    registro_id: registroId,
    accion,
    antes,
    despues,
    usuario_id: sesionActualMock.id,
    usuario_nombre: sesionActualMock.nombre_completo,
    creado_en: ahoraLimaISO(),
  };
  estadoMock.eventos.unshift(nuevo);
}

export async function obtenerSesionActual(): Promise<UsuarioSesion> {
  if (usarMocks()) {
    return sesionActualMock;
  }
  const sb = obtenerSupabase();
  const { data, error } = await sb.auth.getUser();
  if (error || !data.user) {
    throw new Error('No hay una sesión activa.');
  }
  return cargarPerfilSesion(data.user.id);
}

function traducirErrorAuth(codigo: string | undefined, mensaje: string): string {
  if (codigo === 'invalid_credentials') return 'Correo o contraseña incorrectos.';
  if (codigo === 'email_not_confirmed') return 'Confirma tu correo antes de iniciar sesión.';
  if (codigo === 'user_banned') return 'La cuenta está deshabilitada. Contacta al administrador.';
  if (/fetch|network/i.test(mensaje)) {
    return 'No se pudo conectar con Supabase. Revisa la URL y la configuración del proyecto.';
  }
  return 'No se pudo iniciar sesión. Verifica tus datos y vuelve a intentar.';
}

async function cargarPerfilSesion(usuarioId: string): Promise<UsuarioSesion> {
  const sb = obtenerSupabase();
  const { data: perfilData, error: perfilError } = await sb
    .from('perfiles')
    .select('id, empresa_id, nombre_completo, email, activo')
    .eq('id', usuarioId)
    .maybeSingle();

  if (perfilError) {
    if (perfilError.code === '42501') {
      throw new Error(
        'Tu cuenta no tiene permiso para consultar su perfil. Revisa el rol y las políticas de acceso.',
      );
    }
    throw new Error(`No se pudo consultar el perfil: ${perfilError.message}`);
  }
  const perfilResultado = PerfilSesionSchema.safeParse(perfilData);
  if (!perfilResultado.success) {
    throw new Error('No se encontró un perfil válido para esta cuenta.');
  }
  const perfil = perfilResultado.data;
  if (!perfil.activo) throw new Error('Tu perfil está deshabilitado. Contacta al administrador.');

  const { data: rolesData, error: rolesError } = await sb
    .from('usuario_roles')
    .select('desde, hasta, roles!inner(codigo, activo)')
    .eq('perfil_id', usuarioId)
    .eq('empresa_id', perfil.empresa_id);

  if (rolesError) {
    if (rolesError.code === '42501') {
      throw new Error(
        'Tu cuenta no puede consultar sus roles vigentes. Revisa las políticas de acceso.',
      );
    }
    throw new Error(`No se pudieron consultar tus roles: ${rolesError.message}`);
  }
  const rolesResultado = z.array(AsignacionRolSesionSchema).safeParse(rolesData);
  if (!rolesResultado.success) {
    throw new Error('La asignación de rol recibida no tiene un formato válido.');
  }

  const hoy = hoyLimaISO();
  const rolesVigentes = rolesResultado.data.flatMap((asignacion) => {
    const rol = Array.isArray(asignacion.roles) ? asignacion.roles[0] : asignacion.roles;
    if (
      !rol?.activo ||
      asignacion.desde > hoy ||
      (asignacion.hasta !== null && asignacion.hasta < hoy)
    ) {
      return [];
    }
    return [rol.codigo];
  });
  if (rolesVigentes.length === 0) {
    throw new Error('Tu cuenta no tiene un rol activo asignado en esta empresa.');
  }
  if (rolesVigentes.length > 1) {
    throw new Error(
      'Tu cuenta tiene varios roles vigentes. Un administrador debe dejar una asignación activa para este módulo.',
    );
  }

  const { data: empresaData, error: empresaError } = await sb
    .from('empresas')
    .select('nombre, activo')
    .eq('id', perfil.empresa_id)
    .maybeSingle();
  if (empresaError) {
    throw new Error(`No se pudo consultar la empresa del perfil: ${empresaError.message}`);
  }
  const empresaResultado = EmpresaSesionSchema.safeParse(empresaData);
  if (!empresaResultado.success || !empresaResultado.data.activo) {
    throw new Error('La empresa asociada a esta cuenta no existe o está deshabilitada.');
  }

  return {
    id: perfil.id,
    nombre_completo: perfil.nombre_completo,
    email: perfil.email,
    rol: rolesVigentes[0],
    empresa_id: perfil.empresa_id,
    empresa_nombre: empresaResultado.data.nombre,
  };
}

export async function iniciarSesionSupabase(
  email: string,
  password: string,
): Promise<UsuarioSesion> {
  if (usarMocks())
    throw new Error('El inicio de sesión por contraseña no está disponible en modo demostración.');
  const sb = obtenerSupabase();
  const { data, error } = await sb.auth.signInWithPassword({ email: email.trim(), password });
  if (error || !data.user) {
    throw new Error(traducirErrorAuth(error?.code, error?.message ?? ''));
  }
  try {
    return await cargarPerfilSesion(data.user.id);
  } catch (e) {
    const motivo = e instanceof Error ? e.message : 'No se pudo validar el perfil y el rol.';
    const { error: cerrarError } = await sb.auth.signOut();
    if (cerrarError) {
      throw new Error(
        `${motivo} Además, no se pudo cerrar la sesión incompleta: ${cerrarError.message}`,
      );
    }
    throw new Error(motivo);
  }
}

export async function cerrarSesionSupabase(): Promise<void> {
  if (usarMocks()) return;
  const { error } = await obtenerSupabase().auth.signOut();
  if (error) throw new Error(`No se pudo cerrar la sesión: ${error.message}`);
}

export async function listarUsuariosPruebaMock(): Promise<UsuarioSesion[]> {
  return USUARIOS_MOCK;
}

export async function cambiarUsuarioMock(usuarioId: string): Promise<UsuarioSesion> {
  const hallado = USUARIOS_MOCK.find((u) => u.id === usuarioId);
  if (!hallado) throw new Error('Usuario de prueba no encontrado.');
  sesionActualMock = hallado;
  return sesionActualMock;
}

export async function obtenerCatalogosSinot(): Promise<CatalogosSinot> {
  if (usarMocks()) {
    return CATALOGOS_MOCK;
  }
  return CATALOGOS_SINOT_LOCALES;
}

export async function recalcularDia(fecha: string): Promise<void> {
  if (usarMocks()) {
    // En mocks el backend simulado ya refleja el recálculo al registrar/borrar novedad o anular.
    void fecha;
    return;
  }
  const sb = obtenerSupabase();
  const { error } = await sb.rpc('sinot_reprocesar', { p_fecha: fecha });
  if (error) throw new Error(error.message);
}

export async function obtenerBandejaDia(fecha: string): Promise<BandejaDiaRespuesta> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'ver la Bandeja del día');
    const telefonosPorPersona = new Map(
      estadoMock.personas.map((persona) => [persona.id, persona.telefono ?? null]),
    );
    const tardanzas = estadoMock.tardanzas
      .filter((t) => t.fecha === fecha)
      .map((t) => ({
        ...t,
        telefono:
          t.telefono !== undefined ? t.telefono : (telefonosPorPersona.get(t.persona_id) ?? null),
      }));
    const novedades = estadoMock.novedades.filter((n) => n.fecha === fecha);
    return {
      fecha,
      configuracion: estadoMock.configuracion,
      tardanzas,
      novedades,
      total_tardanzas: tardanzas.filter((t) => t.tramo !== 'a_tiempo' && t.estado !== 'anulada')
        .length,
      total_por_decidir: tardanzas.filter((t) => t.estado === 'por_decidir').length,
    };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const [configuracion, tardanzasResultado, novedadesResultado, contactosResultado] =
    await Promise.all([
      cargarConfiguracionSinot(sb, sesion.empresa_id),
      sb
        .from('sinot_tardanzas')
        .select(
          '*, persona:asistencia_personas!sinot_tardanzas_persona_fk(nombre_mostrar,cargo,area,aplica_reglamento)',
        )
        .eq('empresa_id', sesion.empresa_id)
        .eq('fecha', fecha)
        .order('fecha'),
      sb
        .from('asistencia_novedades')
        .select(
          '*, persona:asistencia_personas!asistencia_novedades_persona_id_fkey(nombre_mostrar), registrador:perfiles!asistencia_novedades_registrado_por_fkey(nombre_completo)',
        )
        .eq('empresa_id', sesion.empresa_id)
        .lte('desde', fecha)
        .gte('hasta', fecha),
      sb
        .from('asistencia_personas_contacto')
        .select('persona_id, telefono_whatsapp')
        .eq('empresa_id', sesion.empresa_id),
    ]);
  if (tardanzasResultado.error) throw new Error(tardanzasResultado.error.message);
  if (novedadesResultado.error) throw new Error(novedadesResultado.error.message);
  if (contactosResultado.error) throw new Error(contactosResultado.error.message);

  const telefonosPorPersona = new Map(
    (contactosResultado.data ?? []).map(
      (contacto: { persona_id: string; telefono_whatsapp: string }) => [
        contacto.persona_id,
        contacto.telefono_whatsapp,
      ],
    ),
  );

  const novedades = (novedadesResultado.data ?? []).map((fila: Record<string, unknown>) => {
    const persona = fila.persona as { nombre_mostrar: string } | undefined;
    const registrador = fila.registrador as { nombre_completo: string } | undefined;
    return {
      id: fila.id as string,
      empresa_id: fila.empresa_id as string,
      persona_id: (fila.persona_id as string | null) ?? null,
      persona_nombre: persona?.nombre_mostrar ?? 'Toda la empresa',
      tipo: fila.tipo as TipoNovedad,
      fecha: fila.desde as string,
      hora_llegada: (fila.hora_llegada as string | null) ?? null,
      hora_limite: (fila.hora_limite as string | null) ?? null,
      motivo: (fila.detalle as string | null) ?? '',
      creado_por: registrador?.nombre_completo ?? 'Usuario sin nombre',
      creado_en: fila.creado_en as string,
    } satisfies AsistenciaNovedad;
  });

  const tardanzas = (tardanzasResultado.data ?? []).map((fila: Record<string, unknown>) =>
    mapearTardanzaDb(fila, novedades, telefonosPorPersona),
  );

  return {
    fecha,
    configuracion,
    tardanzas,
    novedades,
    total_tardanzas: tardanzas.filter(
      (tardanza) => tardanza.tramo !== 'a_tiempo' && tardanza.estado !== 'anulada',
    ).length,
    total_por_decidir: tardanzas.filter((tardanza) => tardanza.estado === 'por_decidir').length,
  };
}

export async function decidirTardanzaFueraDeHora(input: {
  tardanzaId: string;
  decision: 'autorizada' | 'no_autorizada';
  motivo: string;
}): Promise<void> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'decidir tardanzas fuera de hora');
    const tardanza = estadoMock.tardanzas.find((t) => t.id === input.tardanzaId);
    if (!tardanza) throw new Error('Tardanza no encontrada.');
    if (tardanza.estado !== 'por_decidir') {
      throw new Error('Esta marcación ya fue decidida.');
    }
    const antes = { estado: tardanza.estado, motivo: tardanza.motivo };
    tardanza.estado = input.decision;
    tardanza.motivo = input.motivo;
    tardanza.decidido_por = sesionActualMock.nombre_completo;
    tardanza.actualizado_en = ahoraLimaISO();
    if (input.decision === 'autorizada') {
      tardanza.tramo = 'muy_grave';
      const conteoPrevio = estadoMock.tardanzas.filter(
        (t) =>
          t.persona_id === tardanza.persona_id &&
          t.periodo === tardanza.periodo &&
          t.id !== tardanza.id &&
          t.estado !== 'anulada' &&
          t.estado !== 'por_decidir' &&
          t.tramo !== 'a_tiempo',
      ).length;
      tardanza.vez = conteoPrevio + 1;
      tardanza.accion =
        tardanza.vez === 1 ? 'aviso' : tardanza.vez === 2 ? 'advertencia' : 'memorandum';
    } else {
      tardanza.vez = null;
      tardanza.accion = 'ninguna';
    }
    registrarEventoMock('sinot_tardanzas', tardanza.id, 'decision_fuera_de_hora', antes, {
      estado: tardanza.estado,
      motivo: tardanza.motivo,
    });
    return;
  }
  const sb = obtenerSupabase();
  const { error } = await sb.rpc('sinot_decidir', {
    p_tardanza_id: input.tardanzaId,
    p_autorizado: input.decision === 'autorizada',
    p_motivo: input.motivo,
  });
  if (error) throw new Error(error.message);
}

export async function listarPersonasAsistencia(): Promise<AsistenciaPersona[]> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'listar personas de asistencia');
    return [...estadoMock.personas];
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const { data, error } = await sb
    .from('asistencia_personas')
    .select('id, empresa_id, nombre_mostrar, cargo, area, aplica_reglamento')
    .eq('empresa_id', sesion.empresa_id)
    .order('nombre_mostrar');
  if (error) throw new Error(error.message);
  return data ?? [];
}

export async function registrarNovedad(input: {
  persona_id: string;
  tipo: TipoNovedad;
  fecha: string;
  hora_llegada: string | null;
  hora_limite: string | null;
  motivo: string;
}): Promise<AsistenciaNovedad> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'registrar novedades');
    const persona = estadoMock.personas.find((p) => p.id === input.persona_id);
    if (!persona) throw new Error('Persona no encontrada.');
    const nueva: AsistenciaNovedad = {
      id: `nov-${estadoMock.novedades.length + 1}`,
      empresa_id: EMPRESA_MOCK_ID,
      persona_id: persona.id,
      persona_nombre: persona.nombre_mostrar,
      tipo: input.tipo,
      fecha: input.fecha,
      hora_llegada: input.tipo === 'ingreso_en_cliente' ? input.hora_llegada : null,
      hora_limite: input.tipo === 'ingreso_en_cliente' ? input.hora_limite : null,
      motivo: input.motivo,
      creado_por: sesionActualMock.nombre_completo,
      creado_en: ahoraLimaISO(),
    };
    estadoMock.novedades.unshift(nueva);

    // Simula el resultado de sinot_procesar tras guardar la novedad
    const tardanzaDia = estadoMock.tardanzas.find(
      (t) => t.persona_id === persona.id && t.fecha === input.fecha,
    );
    if (tardanzaDia) {
      if (input.tipo === 'permiso' || input.tipo === 'vacaciones' || input.tipo === 'licencia') {
        tardanzaDia.estado = 'anulada';
        tardanzaDia.motivo = input.motivo;
        tardanzaDia.vez = null;
        tardanzaDia.accion = 'ninguna';
      } else if (input.tipo === 'ingreso_en_cliente' && input.hora_limite) {
        tardanzaDia.en_cliente = true;
        tardanzaDia.hora_limite_cliente = input.hora_limite;
      }
      tardanzaDia.actualizado_en = ahoraLimaISO();
    }
    registrarEventoMock('asistencia_novedades', nueva.id, 'creada', null, {
      tipo: nueva.tipo,
      fecha: nueva.fecha,
      persona_id: nueva.persona_id,
    });
    await recalcularDia(input.fecha);
    return nueva;
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const { data: persona, error: personaError } = await sb
    .from('asistencia_personas')
    .select('nombre_mostrar')
    .eq('id', input.persona_id)
    .eq('empresa_id', sesion.empresa_id)
    .single();
  if (personaError) throw new Error(personaError.message);

  const esIngresoEnCliente = input.tipo === 'ingreso_en_cliente';
  const { data, error } = await sb
    .from('asistencia_novedades')
    .insert({
      empresa_id: sesion.empresa_id,
      persona_id: input.persona_id,
      tipo: input.tipo,
      desde: input.fecha,
      hasta: input.fecha,
      hora_llegada: esIngresoEnCliente ? input.hora_llegada : null,
      hora_limite: esIngresoEnCliente ? input.hora_limite : null,
      detalle: input.motivo,
    })
    .select(
      'id, empresa_id, persona_id, tipo, desde, hora_llegada, hora_limite, detalle, creado_en',
    )
    .single();
  if (error) throw new Error(error.message);
  await recalcularDia(input.fecha);
  return {
    id: data.id,
    empresa_id: data.empresa_id,
    persona_id: data.persona_id,
    persona_nombre: persona.nombre_mostrar,
    tipo: data.tipo,
    fecha: data.desde,
    hora_llegada: data.hora_llegada,
    hora_limite: data.hora_limite,
    motivo: data.detalle ?? '',
    creado_por: sesion.nombre_completo,
    creado_en: data.creado_en,
  };
}

export async function listarMemorandums(
  filtro: FiltroMemorandum = 'todos',
): Promise<SinotMemorandum[]> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'ver memorándums');
    return filtrarMemorandums(estadoMock.memorandums, filtro);
  }
  const sesion = await obtenerSesionActual();
  return filtrarMemorandums(await cargarMemorandums(sesion.empresa_id), filtro);
}

export async function obtenerMemorandumDetalle(id: string): Promise<SinotMemorandumDetalle> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'ver detalle de memorándum');
    const memorandum = estadoMock.memorandums.find((m) => m.id === id);
    if (!memorandum) throw new Error('Memorándum no encontrado.');
    const idsTardanzas = estadoMock.memorandumDetalles[id] ?? [];
    const tardanzas = estadoMock.tardanzas.filter((t) => idsTardanzas.includes(t.id));
    const novedades = estadoMock.novedades.filter((n) => n.persona_id === memorandum.persona_id);
    const eventos = estadoMock.eventos.filter((e) => e.registro_id === id);
    const firmarSimulado = (ruta: string | null) =>
      ruta
        ? ruta.startsWith('blob:') || ruta.startsWith('data:')
          ? ruta
          : `https://ejemplo-sinot.invalid/signed/${encodeURIComponent(ruta)}?token=demo`
        : null;
    return {
      memorandum: { ...memorandum },
      tardanzas,
      novedades,
      eventos,
      pdf_url_firmada: firmarSimulado(memorandum.pdf_ruta),
      foto_cargo_url_firmada: firmarSimulado(memorandum.foto_cargo_ruta),
      explicacion_foto_url_firmada: firmarSimulado(memorandum.explicacion_foto_ruta),
    };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const memorandum = await cargarMemorandumPorId(id, sesion.empresa_id);
  const [detalleResultado, novedadesResultado, contactoResultado, eventosResultado] =
    await Promise.all([
      sb
        .from('sinot_memorandum_detalle')
        .select('tardanza_id')
        .eq('empresa_id', sesion.empresa_id)
        .eq('memorandum_id', id),
      sb
        .from('asistencia_novedades')
        .select(
          '*, persona:asistencia_personas!asistencia_novedades_persona_id_fkey(nombre_mostrar), registrador:perfiles!asistencia_novedades_registrado_por_fkey(nombre_completo)',
        )
        .eq('empresa_id', sesion.empresa_id)
        .eq('persona_id', memorandum.persona_id)
        .order('desde', { ascending: false }),
      sb
        .from('asistencia_personas_contacto')
        .select('telefono_whatsapp')
        .eq('empresa_id', sesion.empresa_id)
        .eq('persona_id', memorandum.persona_id)
        .maybeSingle(),
      sb
        .from('sinot_eventos')
        .select('id, empresa_id, tabla, registro_id, accion, antes, despues, usuario_id, creado_en')
        .eq('empresa_id', sesion.empresa_id)
        .eq('registro_id', id)
        .order('creado_en', { ascending: false }),
    ]);
  if (detalleResultado.error) throw new Error(detalleResultado.error.message);
  if (novedadesResultado.error) throw new Error(novedadesResultado.error.message);
  if (contactoResultado.error) throw new Error(contactoResultado.error.message);
  if (eventosResultado.error) throw new Error(eventosResultado.error.message);

  const novedades: AsistenciaNovedad[] = (novedadesResultado.data ?? []).map(
    (fila: FilaDb) => {
      const persona = fila.persona as { nombre_mostrar: string } | undefined;
      const registrador = fila.registrador as { nombre_completo: string } | undefined;
      return {
        id: fila.id as string,
        empresa_id: fila.empresa_id as string,
        persona_id: (fila.persona_id as string | null) ?? null,
        persona_nombre: persona?.nombre_mostrar ?? memorandum.persona_nombre,
        tipo: fila.tipo as TipoNovedad,
        fecha: fila.desde as string,
        hora_llegada: (fila.hora_llegada as string | null) ?? null,
        hora_limite: (fila.hora_limite as string | null) ?? null,
        motivo: (fila.detalle as string | null) ?? '',
        creado_por: registrador?.nombre_completo ?? 'Usuario sin nombre',
        creado_en: fila.creado_en as string,
      };
    },
  );
  const telefonosPorPersona = new Map<string, string>(
    typeof contactoResultado.data?.telefono_whatsapp === 'string'
      ? [[memorandum.persona_id, contactoResultado.data.telefono_whatsapp]]
      : [],
  );

  const idsTardanzas = (detalleResultado.data ?? [])
    .map((fila: FilaDb) => fila.tardanza_id as string | null)
    .filter((valor): valor is string => Boolean(valor));
  let tardanzas: SinotTardanza[] = [];
  if (idsTardanzas.length > 0) {
    const { data, error } = await sb
      .from('sinot_tardanzas')
      .select(
        '*, persona:asistencia_personas!sinot_tardanzas_persona_fk(nombre_mostrar,cargo,area,aplica_reglamento)',
      )
      .eq('empresa_id', sesion.empresa_id)
      .in('id', idsTardanzas)
      .order('fecha', { ascending: false });
    if (error) throw new Error(error.message);
    tardanzas = (data ?? []).map((fila: FilaDb) =>
      mapearTardanzaDb(fila, novedades, telefonosPorPersona),
    );
  }

  const firmar = async (ruta: string | null): Promise<string | null> => {
    if (!ruta) return null;
    if (ruta.startsWith('blob:') || ruta.startsWith('data:')) return ruta;
    const { data, error } = await sb.storage.from(BUCKET_DOCUMENTOS).createSignedUrl(ruta, 600);
    if (error) throw new Error(error.message);
    return data.signedUrl;
  };

  return {
    memorandum,
    tardanzas,
    novedades,
    eventos: (eventosResultado.data ?? []).map((fila: FilaDb) => mapearEventoDb(fila)),
    pdf_url_firmada: await firmar(memorandum.pdf_ruta),
    foto_cargo_url_firmada: await firmar(memorandum.foto_cargo_ruta),
    explicacion_foto_url_firmada: await firmar(memorandum.explicacion_foto_ruta),
  };
}

export async function validarMemorandum(id: string): Promise<SinotMemorandum> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'validar memorándums');
    const mem = estadoMock.memorandums.find((m) => m.id === id);
    if (!mem) throw new Error('Memorándum no encontrado.');
    if (mem.estado !== 'por_validar')
      throw new Error('Solo se pueden validar memorándums Por validar.');
    const antes = { estado: mem.estado };
    mem.estado = 'por_imprimir';
    mem.validado_por = sesionActualMock.nombre_completo;
    mem.validado_en = ahoraLimaISO();
    mem.pdf_ruta = `${BUCKET_DOCUMENTOS}/demo/${mem.numero}.pdf`;
    mem.pdf_sha256 = 'sha256-demo-generado-por-backend';
    mem.actualizado_en = ahoraLimaISO();
    registrarEventoMock('sinot_memorandums', mem.id, 'validado', antes, {
      estado: mem.estado,
      pdf_ruta: mem.pdf_ruta,
    });
    return { ...mem };
  }
  const sesion = await obtenerSesionActual();
  // La Edge Function genera el PDF en sinot-documentos y llama a
  // sinot_memorandum_por_imprimir con la sesión del Gerente Técnico.
  await invocarFuncionConSesion('sinot-memorandum-pdf', { memorandum_id: id });
  return cargarMemorandumPorId(id, sesion.empresa_id);
}

export async function anularMemorandum(id: string, motivo: string): Promise<SinotMemorandum> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'anular memorándums');
    const mem = estadoMock.memorandums.find((m) => m.id === id);
    if (!mem) throw new Error('Memorándum no encontrado.');
    if (mem.estado !== 'por_validar' && mem.estado !== 'por_imprimir') {
      throw new Error('Solo se puede anular un memorándum antes de imprimir.');
    }
    const antes = { estado: mem.estado };
    mem.estado = 'anulado';
    mem.motivo_anulacion = motivo;
    mem.resultado_por = sesionActualMock.nombre_completo;
    mem.resultado_en = ahoraLimaISO();
    mem.actualizado_en = ahoraLimaISO();
    const ids = estadoMock.memorandumDetalles[id] ?? [];
    const fechasARecalcular = new Set<string>();
    for (const t of estadoMock.tardanzas) {
      if (ids.includes(t.id)) {
        t.estado = 'anulada';
        t.motivo = motivo;
        fechasARecalcular.add(t.fecha);
      }
    }
    registrarEventoMock('sinot_memorandums', mem.id, 'anulado', antes, {
      estado: mem.estado,
      motivo_anulacion: motivo,
    });
    for (const fecha of fechasARecalcular) await recalcularDia(fecha);
    return { ...mem };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const motivoLimpio = motivo.trim();
  if (!motivoLimpio) throw new Error('Indica el motivo de la anulación.');
  const { data, error } = await sb.rpc('sinot_memorandum_anular', {
    p_memorandum_id: id,
    p_motivo: motivoLimpio,
  });
  if (error) throw new Error(error.message);
  if (!(data as Record<string, unknown> | null)?.ok) {
    throw new Error('No se pudo anular el memorándum.');
  }
  // La RPC anula la tardanza origen y recalcula el conteo del art. 28.
  return cargarMemorandumPorId(id, sesion.empresa_id);
}

export async function marcarImpresoMemorandum(
  id: string,
  fechaHora: string,
): Promise<SinotMemorandum> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'marcar memorándums como impresos');
    const mem = estadoMock.memorandums.find((m) => m.id === id);
    if (!mem) throw new Error('Memorándum no encontrado.');
    if (mem.estado !== 'por_imprimir') {
      throw new Error('Solo se pueden imprimir memorándums validados (Por imprimir).');
    }
    const antes = { estado: mem.estado };
    mem.estado = 'impreso';
    mem.impreso_en = fechaHora || ahoraLimaISO();
    mem.actualizado_en = ahoraLimaISO();
    registrarEventoMock('sinot_memorandums', mem.id, 'impreso', antes, {
      estado: mem.estado,
      impreso_en: mem.impreso_en,
    });
    return { ...mem };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  // La vía canónica es el agente de recepción con `sinot-impresion`
  // (sinot_impresion_confirmar es service_role). Sin clave de agente en el
  // cliente, solo Gerencia puede registrarlo manualmente por RLS.
  if (!['superadmin', 'gerente'].includes(sesion.rol)) {
    throw new Error(
      'La confirmación de impresión la registra el agente de recepción. Solo Gerencia puede registrarla manualmente.',
    );
  }
  const impresoEn = fechaHora || ahoraLimaISO();
  const { data, error } = await sb
    .from('sinot_memorandums')
    .update({
      estado: 'impreso',
      impreso_en: impresoEn,
      actualizado_en: ahoraLimaISO(),
    })
    .eq('empresa_id', sesion.empresa_id)
    .eq('id', id)
    .eq('estado', 'por_imprimir')
    .select(SELECT_MEMORANDUM)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data) throw new Error('No se pudo registrar la impresión. Revisa el estado del memorándum.');
  const { error: errorEvento } = await sb.from('sinot_eventos').insert({
    empresa_id: sesion.empresa_id,
    tabla: 'sinot_memorandums',
    registro_id: id,
    accion: 'memorandum_impreso_manual',
    antes: { estado: 'por_imprimir' },
    despues: { estado: 'impreso', impreso_en: impresoEn, actor_nombre: sesion.nombre_completo },
    usuario_id: sesion.id,
    creado_en: ahoraLimaISO(),
  });
  if (errorEvento) throw new Error(errorEvento.message);
  return mapearMemorandumDb(data as FilaDb);
}

export async function registrarEntregaMemorandum(input: {
  id: string;
  entregado_en: string;
  se_nego_a_firmar: boolean;
  testigo: string | null;
  foto_cargo?: File | null;
  explicacion: string | null;
  explicacion_foto?: File | null;
}): Promise<SinotMemorandum> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'registrar la entrega');
    const mem = estadoMock.memorandums.find((m) => m.id === input.id);
    if (!mem) throw new Error('Memorándum no encontrado.');
    if (mem.estado !== 'impreso') {
      throw new Error('Solo se puede entregar un memorándum que ya fue impreso.');
    }
    if (input.se_nego_a_firmar && !input.testigo?.trim()) {
      throw new Error('Si el trabajador se negó a firmar, debes indicar un testigo.');
    }
    if (!input.se_nego_a_firmar && !input.foto_cargo) {
      throw new Error('Adjunta la foto del cargo firmado o marca "Se negó a firmar".');
    }
    const fotoCargoRuta = input.foto_cargo
      ? await subirArchivoDocumento(input.foto_cargo, `cargo-${mem.numero}`, sesionActualMock.empresa_id)
      : null;
    const explicacionFotoRuta = input.explicacion_foto
      ? await subirArchivoDocumento(
          input.explicacion_foto,
          `explicacion-${mem.numero}`,
          sesionActualMock.empresa_id,
        )
      : null;

    const antes = { estado: mem.estado };
    mem.estado = 'entregado';
    mem.entregado_en = input.entregado_en || ahoraLimaISO();
    mem.se_nego_a_firmar = input.se_nego_a_firmar;
    mem.testigo = input.se_nego_a_firmar ? input.testigo?.trim() || null : null;
    mem.foto_cargo_ruta = fotoCargoRuta;
    mem.explicacion = input.explicacion?.trim() || null;
    mem.explicacion_foto_ruta = explicacionFotoRuta;
    const fechaBase = mem.entregado_en.slice(0, 10);
    mem.plazo_explicacion_hasta = `${siguienteDiaLaboralISO(fechaBase)}T18:00:00-05:00`;
    mem.plazo_explicacion_vencido = false;
    mem.actualizado_en = ahoraLimaISO();
    registrarEventoMock('sinot_memorandums', mem.id, 'entregado', antes, {
      estado: mem.estado,
      se_nego_a_firmar: mem.se_nego_a_firmar,
      testigo: mem.testigo,
    });
    return { ...mem };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const mem = await cargarMemorandumPorId(input.id, sesion.empresa_id);
  if (mem.estado !== 'impreso') {
    throw new Error('Solo se puede entregar un memorándum que ya fue impreso.');
  }
  if (input.se_nego_a_firmar && !input.testigo?.trim()) {
    throw new Error('Si el trabajador se negó a firmar, debes indicar un testigo.');
  }
  if (!input.se_nego_a_firmar && !input.foto_cargo) {
    throw new Error('Adjunta la foto del cargo firmado o marca "Se negó a firmar".');
  }
  const fotoCargoRuta =
    !input.se_nego_a_firmar && input.foto_cargo
      ? await subirArchivoDocumento(input.foto_cargo, `cargo-${mem.numero}`, sesion.empresa_id)
      : null;
  const testigo = input.se_nego_a_firmar ? input.testigo!.trim() : null;
  const { data, error } = await sb.rpc('sinot_memorandum_entregar', {
    p_memorandum_id: input.id,
    p_foto_cargo_ruta: fotoCargoRuta,
    p_testigo: testigo,
  });
  if (error) throw new Error(error.message);
  if (!(data as Record<string, unknown> | null)?.ok) {
    throw new Error('No se pudo registrar la entrega.');
  }

  if (input.explicacion?.trim() || input.explicacion_foto) {
    const explicacionRuta = input.explicacion_foto
      ? await subirArchivoDocumento(
          input.explicacion_foto,
          `explicacion-${mem.numero}`,
          sesion.empresa_id,
        )
      : null;
    const { data: explicacion, error: errorExplicacion } = await sb.rpc(
      'sinot_memorandum_explicacion',
      {
        p_memorandum_id: input.id,
        p_explicacion: input.explicacion?.trim() || null,
        p_explicacion_ruta: explicacionRuta,
      },
    );
    if (errorExplicacion) throw new Error(errorExplicacion.message);
    if (!(explicacion as Record<string, unknown> | null)?.ok) {
      throw new Error('La entrega se registró, pero no se pudo guardar la explicación.');
    }
  }
  return cargarMemorandumPorId(input.id, sesion.empresa_id);
}

export async function registrarExplicacionMemorandum(input: {
  id: string;
  explicacion: string | null;
  explicacion_foto?: File | null;
}): Promise<SinotMemorandum> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'registrar explicación');
    const mem = estadoMock.memorandums.find((m) => m.id === input.id);
    if (!mem) throw new Error('Memorándum no encontrado.');
    if (mem.estado !== 'entregado') {
      throw new Error('La explicación solo se registra cuando el memorándum fue entregado.');
    }
    if (!input.explicacion?.trim() && !input.explicacion_foto) {
      throw new Error('Ingresa la explicación en texto o adjunta una foto.');
    }
    const ruta = input.explicacion_foto
      ? await subirArchivoDocumento(
          input.explicacion_foto,
          `explicacion-${mem.numero}`,
          sesionActualMock.empresa_id,
        )
      : mem.explicacion_foto_ruta;
    mem.explicacion = input.explicacion?.trim() || mem.explicacion;
    mem.explicacion_foto_ruta = ruta;
    mem.actualizado_en = ahoraLimaISO();
    registrarEventoMock('sinot_memorandums', mem.id, 'explicacion_registrada', null, {
      explicacion: mem.explicacion,
    });
    return { ...mem };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const mem = await cargarMemorandumPorId(input.id, sesion.empresa_id);
  if (mem.estado !== 'entregado') {
    throw new Error('La explicación solo se registra cuando el memorándum fue entregado.');
  }
  if (!input.explicacion?.trim() && !input.explicacion_foto) {
    throw new Error('Ingresa la explicación en texto o adjunta una foto.');
  }
  const explicacionRuta = input.explicacion_foto
    ? await subirArchivoDocumento(
        input.explicacion_foto,
        `explicacion-${mem.numero}`,
        sesion.empresa_id,
      )
    : null;
  const { data, error } = await sb.rpc('sinot_memorandum_explicacion', {
    p_memorandum_id: input.id,
    p_explicacion: input.explicacion?.trim() || null,
    p_explicacion_ruta: explicacionRuta,
  });
  if (error) throw new Error(error.message);
  if (!(data as Record<string, unknown> | null)?.ok) {
    throw new Error('No se pudo registrar la explicación.');
  }
  return cargarMemorandumPorId(input.id, sesion.empresa_id);
}

export async function cerrarMemorandum(
  id: string,
  resultado: 'firme' | 'sin_efecto',
): Promise<SinotMemorandum> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'cerrar memorándums (Firme o Sin efecto)');
    const mem = estadoMock.memorandums.find((m) => m.id === id);
    if (!mem) throw new Error('Memorándum no encontrado.');
    if (mem.estado !== 'entregado') {
      throw new Error('Solo se puede cerrar un memorándum que ya fue entregado.');
    }
    if (!mem.explicacion?.trim() && !mem.explicacion_foto_ruta && !mem.plazo_explicacion_vencido) {
      throw new Error('Registra la explicación o espera a que venza el plazo antes de cerrar.');
    }
    const antes = { estado: mem.estado };
    mem.estado = resultado;
    mem.resultado_por = sesionActualMock.nombre_completo;
    mem.resultado_en = ahoraLimaISO();
    mem.actualizado_en = ahoraLimaISO();
    if (resultado === 'sin_efecto') {
      mem.numero_acumulado = 0;
    }
    registrarEventoMock('sinot_memorandums', mem.id, 'cierre', antes, {
      estado: mem.estado,
      resultado_por: mem.resultado_por,
    });
    return { ...mem };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const mem = await cargarMemorandumPorId(id, sesion.empresa_id);
  if (mem.estado !== 'entregado') {
    throw new Error('Solo se puede cerrar un memorándum que ya fue entregado.');
  }
  if (!mem.explicacion?.trim() && !mem.explicacion_foto_ruta && !mem.plazo_explicacion_vencido) {
    throw new Error('Registra la explicación o espera a que venza el plazo antes de cerrar.');
  }
  // sinot_memorandum_resultado persiste Firme / Sin efecto y deja de contar
  // el memorándum "sin efecto" en el art. 28 (lo excluyen las RPC que calculan).
  const { data, error } = await sb.rpc('sinot_memorandum_resultado', {
    p_memorandum_id: id,
    p_resultado: resultado,
    p_explicacion: null,
    p_explicacion_ruta: null,
  });
  if (error) throw new Error(error.message);
  if (!(data as Record<string, unknown> | null)?.ok) {
    throw new Error('No se pudo cerrar el memorándum.');
  }
  return cargarMemorandumPorId(id, sesion.empresa_id);
}

export async function obtenerHistorialPersona(
  personaId: string,
): Promise<HistorialPersonaRespuesta> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente', 'coordinador'], 'ver historial por persona');
    const persona = estadoMock.personas.find((p) => p.id === personaId);
    if (!persona) throw new Error('Persona no encontrada.');
    const hoy = hoyLimaISO();
    const periodoConfigurado = estadoMock.configuracion.periodo_conteo;
    const rango = periodoConfigurado === 'semana' ? rangoSemanaLima(hoy) : null;
    const periodo = periodoConfigurado === 'semana' ? periodoSemanaLima(hoy) : periodoMesLima(hoy);
    const perteneceAlPeriodo = (fecha: string) =>
      rango ? fecha >= rango.inicio && fecha <= rango.fin : fecha.startsWith(periodo);
    const tardanzas = estadoMock.tardanzas
      .filter((t) => t.persona_id === personaId)
      .sort((a, b) => b.fecha.localeCompare(a.fecha));
    const memorandums = estadoMock.memorandums.filter((m) => m.persona_id === personaId);
    const idsRelacionados = new Set<string>([
      ...tardanzas.map((t) => t.id),
      ...memorandums.map((m) => m.id),
    ]);
    const eventos = estadoMock.eventos.filter((e) => idsRelacionados.has(e.registro_id));
    const conteoPeriodo = tardanzas.filter(
      (t) =>
        perteneceAlPeriodo(t.fecha) &&
        t.tramo !== 'a_tiempo' &&
        t.estado !== 'anulada' &&
        t.estado !== 'por_decidir' &&
        t.estado !== 'no_autorizada',
    ).length;
    return {
      persona,
      periodo_actual: periodo,
      conteo_periodo: conteoPeriodo,
      tardanzas,
      memorandums,
      eventos,
    };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const [personaResultado, configuracionResultado, contactoResultado] = await Promise.all([
    sb
      .from('asistencia_personas')
      .select('id, empresa_id, nombre_mostrar, cargo, area, aplica_reglamento')
      .eq('id', personaId)
      .eq('empresa_id', sesion.empresa_id)
      .maybeSingle(),
    sb
      .from('sinot_configuracion')
      .select('periodo_conteo')
      .eq('empresa_id', sesion.empresa_id)
      .maybeSingle(),
    sb
      .from('asistencia_personas_contacto')
      .select('telefono_whatsapp')
      .eq('empresa_id', sesion.empresa_id)
      .eq('persona_id', personaId)
      .maybeSingle(),
  ]);
  if (personaResultado.error) throw new Error(personaResultado.error.message);
  if (!personaResultado.data) throw new Error('Persona no encontrada.');
  if (configuracionResultado.error) throw new Error(configuracionResultado.error.message);
  if (contactoResultado.error) throw new Error(contactoResultado.error.message);

  const telefonoContacto =
    typeof contactoResultado.data?.telefono_whatsapp === 'string'
      ? contactoResultado.data.telefono_whatsapp
      : null;
  const persona: AsistenciaPersona = {
    ...personaResultado.data,
    telefono: telefonoContacto,
  };
  const telefonosPorPersona = new Map<string, string>(
    telefonoContacto ? [[personaId, telefonoContacto]] : [],
  );

  const { data: tardanzasData, error: tardanzasError } = await sb
    .from('sinot_tardanzas')
    .select(
      '*, persona:asistencia_personas!sinot_tardanzas_persona_fk(nombre_mostrar,cargo,area,aplica_reglamento)',
    )
    .eq('empresa_id', sesion.empresa_id)
    .eq('persona_id', personaId)
    .order('fecha', { ascending: false });
  if (tardanzasError) throw new Error(tardanzasError.message);

  const { data: novedadesData, error: novedadesError } = await sb
    .from('asistencia_novedades')
    .select('id, empresa_id, persona_id, tipo, desde, hora_llegada, hora_limite, detalle, creado_en')
    .eq('empresa_id', sesion.empresa_id)
    .eq('persona_id', personaId)
    .eq('tipo', 'ingreso_en_cliente')
    .order('desde', { ascending: false });
  if (novedadesError) throw new Error(novedadesError.message);

  const novedades: AsistenciaNovedad[] = (novedadesData ?? []).map(
    (fila: Record<string, unknown>) => ({
      id: fila.id as string,
      empresa_id: fila.empresa_id as string,
      persona_id: (fila.persona_id as string | null) ?? null,
      persona_nombre: persona.nombre_mostrar,
      tipo: fila.tipo as TipoNovedad,
      fecha: fila.desde as string,
      hora_llegada: (fila.hora_llegada as string | null) ?? null,
      hora_limite: (fila.hora_limite as string | null) ?? null,
      motivo: (fila.detalle as string | null) ?? '',
      creado_por: 'Usuario sin nombre',
      creado_en: fila.creado_en as string,
    }),
  );
  const tardanzas = (tardanzasData ?? []).map((fila: Record<string, unknown>) =>
    mapearTardanzaDb(fila, novedades, telefonosPorPersona),
  );

  const { data: memorandumsData, error: memorandumsError } = await sb
    .from('sinot_memorandums')
    .select(SELECT_MEMORANDUM)
    .eq('empresa_id', sesion.empresa_id)
    .eq('persona_id', personaId)
    .order('creado_en', { ascending: false });
  if (memorandumsError) throw new Error(memorandumsError.message);
  const filasMemorandum = (memorandumsData ?? []) as FilaDb[];

  const idsRelacionados = [
    ...tardanzas.map((tardanza) => tardanza.id),
    ...filasMemorandum.map((fila) => fila.id as string),
  ];
  let eventos: SinotEvento[] = [];
  const motivosAnulacion = new Map<string, string>();
  if (idsRelacionados.length > 0) {
    const { data: eventosData, error: eventosError } = await sb
      .from('sinot_eventos')
      .select('id, empresa_id, tabla, registro_id, accion, antes, despues, usuario_id, creado_en')
      .eq('empresa_id', sesion.empresa_id)
      .in('registro_id', idsRelacionados)
      .order('creado_en', { ascending: false });
    if (eventosError) throw new Error(eventosError.message);
    eventos = (eventosData ?? []).map((fila: FilaDb) => mapearEventoDb(fila));
    for (const evento of eventos) {
      const motivo = evento.despues?.motivo;
      if (evento.accion === 'memorandum_anulado' && typeof motivo === 'string') {
        motivosAnulacion.set(evento.registro_id, motivo);
      }
    }
  }
  const memorandums = filasMemorandum.map((fila) =>
    mapearMemorandumDb(fila, motivosAnulacion.get(fila.id as string) ?? null),
  );

  const hoy = hoyLimaISO();
  const periodoConfigurado = (configuracionResultado.data?.periodo_conteo ?? 'mes') as PeriodoConteo;
  const rango = periodoConfigurado === 'semana' ? rangoSemanaLima(hoy) : null;
  const periodo = periodoConfigurado === 'semana' ? periodoSemanaLima(hoy) : periodoMesLima(hoy);
  const perteneceAlPeriodo = (fecha: string) =>
    rango ? fecha >= rango.inicio && fecha <= rango.fin : fecha.startsWith(periodo);
  const conteoPeriodo = tardanzas.filter(
    (tardanza) =>
      perteneceAlPeriodo(tardanza.fecha) &&
      tardanza.tramo !== 'a_tiempo' &&
      tardanza.estado !== 'anulada' &&
      tardanza.estado !== 'por_decidir' &&
      tardanza.estado !== 'no_autorizada',
  ).length;

  return {
    persona,
    periodo_actual: periodo,
    conteo_periodo: conteoPeriodo,
    tardanzas,
    memorandums,
    eventos,
  };
}

export async function obtenerConfiguracionSinot(): Promise<{
  configuracion: SinotConfiguracion;
  reglas: SinotRegla[];
}> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'acceder a Configuración');
    return {
      configuracion: { ...estadoMock.configuracion, tramos: [...estadoMock.configuracion.tramos] },
      reglas: estadoMock.reglas.map((r) => ({ ...r })),
    };
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  const [configuracion, reglasResultado] = await Promise.all([
    cargarConfiguracionSinot(sb, sesion.empresa_id),
    sb
      .from('sinot_reglas')
      .select('id, empresa_id, conducta, vez, accion, dias_descuento, creado_en, actualizado_en')
      .eq('empresa_id', sesion.empresa_id)
      .order('vez'),
  ]);
  if (reglasResultado.error) throw new Error(reglasResultado.error.message);
  return {
    configuracion,
    reglas: (reglasResultado.data ?? []) as SinotRegla[],
  };
}

export async function guardarConfiguracionSinot(input: {
  periodo_conteo: PeriodoConteo;
  formato_numeracion: string;
  reglas: Pick<SinotRegla, 'id' | 'vez' | 'accion'>[];
}): Promise<void> {
  if (usarMocks()) {
    exigirRol(['superadmin', 'gerente'], 'guardar Configuración');
    const antes = {
      periodo_conteo: estadoMock.configuracion.periodo_conteo,
      formato_numeracion: estadoMock.configuracion.formato_numeracion,
    };
    estadoMock.configuracion.periodo_conteo = input.periodo_conteo;
    estadoMock.configuracion.formato_numeracion = input.formato_numeracion.trim();
    estadoMock.configuracion.actualizado_en = ahoraLimaISO();
    for (const r of input.reglas) {
      const target = estadoMock.reglas.find((item) => item.id === r.id);
      if (target) {
        target.accion = r.accion;
        target.dias_descuento = 0; // Fuera del sprint: siempre 0
        target.actualizado_en = ahoraLimaISO();
      }
    }
    registrarEventoMock('sinot_configuracion', estadoMock.configuracion.id, 'actualizada', antes, {
      periodo_conteo: input.periodo_conteo,
      formato_numeracion: input.formato_numeracion,
    });
    return;
  }
  const sb = obtenerSupabase();
  const sesion = await obtenerSesionActual();
  if (!['superadmin', 'gerente'].includes(sesion.rol)) {
    throw new Error('Solo Gerencia puede guardar la configuración SINOT.');
  }
  const formato = input.formato_numeracion.trim();
  if (!formato) throw new Error('El formato de numeración es obligatorio.');
  const ahora = ahoraLimaISO();
  const { error: errorConfiguracion } = await sb
    .from('sinot_configuracion')
    .update({ periodo_conteo: input.periodo_conteo, formato_numeracion: formato, actualizado_en: ahora })
    .eq('empresa_id', sesion.empresa_id);
  if (errorConfiguracion) throw new Error(errorConfiguracion.message);

  for (const regla of input.reglas) {
    const { error: errorRegla } = await sb
      .from('sinot_reglas')
      .update({ accion: regla.accion, dias_descuento: 0, actualizado_en: ahora })
      .eq('empresa_id', sesion.empresa_id)
      .eq('id', regla.id);
    if (errorRegla) throw new Error(errorRegla.message);
  }

  const { error: errorEvento } = await sb.from('sinot_eventos').insert({
    empresa_id: sesion.empresa_id,
    tabla: 'sinot_configuracion',
    registro_id: (await cargarConfiguracionSinot(sb, sesion.empresa_id)).id,
    accion: 'actualizada',
    antes: null,
    despues: {
      periodo_conteo: input.periodo_conteo,
      formato_numeracion: formato,
      actor_nombre: sesion.nombre_completo,
    },
    usuario_id: sesion.id,
    creado_en: ahora,
  });
  if (errorEvento) throw new Error(errorEvento.message);
}
