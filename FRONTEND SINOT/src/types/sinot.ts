export type RolUsuario =
  'superadmin' | 'gerente' | 'coordinador' | 'tecnico' | 'consulta' | 'ventas' | 'pantalla';

export type PeriodoConteo = 'mes' | 'semana';
export type ConductaRegla = 'tardanza';
export type AccionRegla = 'aviso' | 'advertencia' | 'memorandum';
export type AccionTardanza = 'ninguna' | 'inasistencia' | AccionRegla;

export type TramoTardanza = 'a_tiempo' | 'leve' | 'grave' | 'muy_grave' | 'fuera_de_hora';

export type EstadoTardanza = 'vigente' | 'por_decidir' | 'autorizada' | 'no_autorizada' | 'anulada';

export type EstadoMemorandum =
  'por_validar' | 'por_imprimir' | 'impreso' | 'entregado' | 'firme' | 'sin_efecto' | 'anulado';

export type FiltroMemorandum =
  | 'todos'
  | 'por_validar'
  | 'por_imprimir'
  | 'impresos'
  | 'por_entregar'
  | 'plazo_vencido'
  | 'entregados'
  | 'firme'
  | 'sin_efecto'
  | 'anulado';

export type AplicaReglamento = 'si' | 'no' | 'por_revisar';

export type TipoNovedad =
  'falta' | 'permiso' | 'vacaciones' | 'licencia' | 'feriado' | 'ingreso_en_cliente';
export type TipoMensajeSinot = 'aviso' | 'advertencia' | 'memorandum' | 'correccion';
export type EstadoMensajeSinot =
  | 'por_aprobar'
  | 'por_enviar'
  | 'enviando'
  | 'enviado'
  | 'fallido'
  | 'incierto'
  | 'anulado';
export type AccionMensajeSinot = 'aprobar' | 'preparar_manual' | 'confirmar_manual' | 'enviar';

export interface UsuarioSesion {
  id: string;
  nombre_completo: string;
  email: string;
  rol: RolUsuario;
  empresa_id: string;
  empresa_nombre: string;
}

export interface TramoConfig {
  tramo: TramoTardanza;
  etiqueta: string;
  min_desde: number;
  min_hasta: number | null;
  descripcion: string;
}

export interface SinotConfiguracion {
  id: string;
  empresa_id: string;
  periodo_conteo: PeriodoConteo;
  hora_envio: string;
  modo_envio: string;
  proveedor_whatsapp: string;
  formato_numeracion: string;
  hora_ingreso_estandar: string;
  hora_corte_ingreso: string;
  tramos: TramoConfig[];
  creado_en: string;
  actualizado_en: string;
}

export interface SinotRegla {
  id: string;
  empresa_id: string;
  conducta: ConductaRegla;
  vez: 1 | 2 | 3 | 4;
  accion: AccionRegla;
  dias_descuento: number;
  creado_en: string;
  actualizado_en: string;
}

export interface AsistenciaPersona {
  id: string;
  empresa_id: string;
  nombre_mostrar: string;
  cargo: string | null;
  area: string;
  aplica_reglamento: boolean;
  telefono?: string | null;
}

export interface AsistenciaNovedad {
  id: string;
  empresa_id: string;
  persona_id: string | null;
  persona_nombre: string;
  tipo: TipoNovedad;
  fecha: string;
  hora_llegada: string | null;
  hora_limite: string | null;
  motivo: string;
  creado_por: string;
  creado_en: string;
}

export interface SinotTardanza {
  id: string;
  empresa_id: string;
  persona_id: string;
  persona_nombre: string;
  cargo: string;
  area: string;
  fecha: string;
  hora_ingreso: string;
  minutos: number;
  tramo: TramoTardanza;
  en_cliente: boolean;
  hora_limite_cliente: string | null;
  periodo: string;
  vez: number | null;
  accion: AccionTardanza;
  estado: EstadoTardanza;
  motivo: string | null;
  decidido_por: string | null;
  aplica_reglamento: AplicaReglamento;
  telefono?: string | null;
  creado_en: string;
  actualizado_en: string;
}

export interface SinotEvento {
  id: string;
  empresa_id: string;
  tabla: string;
  registro_id: string;
  accion: string;
  antes: Record<string, unknown> | null;
  despues: Record<string, unknown> | null;
  usuario_id: string | null;
  usuario_nombre: string;
  creado_en: string;
}

export interface SinotMensaje {
  id: string;
  empresa_id: string;
  persona_id: string;
  persona_nombre: string;
  tardanza_id: string | null;
  memorandum_id: string | null;
  tipo: TipoMensajeSinot;
  texto: string;
  telefono: string | null;
  estado: EstadoMensajeSinot;
  proveedor: 'manual' | 'api_meta' | null;
  id_externo: string | null;
  enviado_en: string | null;
  enviado_por: string | null;
  error: string | null;
  creado_en: string;
  actualizado_en: string;
  aprobado_por: string | null;
  aprobado_en: string | null;
  intentos: number;
  reclamado_en: string | null;
  clave_idempotencia: string | null;
  parametros_meta: Record<string, unknown>;
  estado_meta: string | null;
  entregado_en: string | null;
  leido_en: string | null;
  error_meta: string | null;
}

export interface SinotPlantilla {
  id: string;
  empresa_id: string;
  tipo: TipoMensajeSinot;
  texto_plantilla: string;
  plantilla_meta_nombre: string | null;
  plantilla_meta_idioma: string | null;
  plantilla_meta_variables: string[];
  creado_en: string;
  actualizado_en: string;
}

export interface ColaMensajesSinot {
  modo_envio: 'revision' | 'automatico';
  proveedor_whatsapp: 'manual' | 'api_meta';
  mensajes: SinotMensaje[];
  eventos: SinotEvento[];
  total: number;
  pagina: number;
  tamano_pagina: number;
}

export interface SinotMemorandum {
  id: string;
  empresa_id: string;
  numero: string;
  persona_id: string;
  persona_nombre: string;
  cargo: string;
  area: string;
  periodo: string;
  numero_acumulado: number;
  estado: EstadoMemorandum;
  validado_por: string | null;
  validado_en: string | null;
  pdf_ruta: string | null;
  pdf_sha256: string | null;
  impreso_en: string | null;
  entregado_en: string | null;
  foto_cargo_ruta: string | null;
  se_nego_a_firmar: boolean;
  testigo: string | null;
  explicacion: string | null;
  explicacion_foto_ruta: string | null;
  plazo_explicacion_hasta: string | null;
  plazo_explicacion_vencido: boolean;
  resultado_por: string | null;
  resultado_en: string | null;
  motivo_anulacion: string | null;
  creado_en: string;
  actualizado_en: string;
}

export interface SinotMemorandumDetalle {
  memorandum: SinotMemorandum;
  tardanzas: SinotTardanza[];
  novedades: AsistenciaNovedad[];
  eventos: SinotEvento[];
  pdf_url_firmada: string | null;
  foto_cargo_url_firmada: string | null;
  explicacion_foto_url_firmada: string | null;
}

export interface CatalogoOpcion {
  id: string;
  etiqueta: string;
}

export interface CatalogosSinot {
  motivos_decision: CatalogoOpcion[];
  motivos_novedad: CatalogoOpcion[];
  motivos_anulacion: CatalogoOpcion[];
  tipos_novedad: { id: TipoNovedad; etiqueta: string; requiere_hora_llegada: boolean }[];
}

export interface BandejaDiaRespuesta {
  fecha: string;
  configuracion: SinotConfiguracion;
  tardanzas: SinotTardanza[];
  novedades: AsistenciaNovedad[];
  total_tardanzas: number;
  total_por_decidir: number;
}

export interface HistorialPersonaRespuesta {
  persona: AsistenciaPersona;
  periodo_actual: string;
  conteo_periodo: number;
  tardanzas: SinotTardanza[];
  memorandums: SinotMemorandum[];
  eventos: SinotEvento[];
}

export interface SinotWhatsappAccionRespuesta {
  ok: boolean;
  accion?: string;
  proveedor?: 'manual' | 'api_meta';
  duplicado?: boolean;
  motivo?: string;
  mock?: boolean;
  resultado?: Record<string, unknown>;
  mensaje?: {
    id?: string;
    estado?: string;
    estado_meta?: string | null;
    id_externo?: string | null;
    enviado_en?: string | null;
    telefono_enmascarado?: string | null;
    wa_link?: string | null;
    reintentable?: boolean;
    requiere_verificacion?: boolean;
  };
  error?: string;
  detalle?: unknown;
}
