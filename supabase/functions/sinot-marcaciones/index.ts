// =========================================================
// Edge Function "sinot-marcaciones" (SINOT-S1-T07, contrato 1)
//
// El agente de recepción (BioTime) la llama por ciclo con su clave
// propia en la cabecera x-sinot-clave. Este endpoint hace exactamente
// lo que dice el contrato:
//
//   POST /functions/v1/sinot-marcaciones
//   headers: x-sinot-clave, content-type, x-empresa-id
//   body: { "agente": "...", "enviado_en": "...", "marcaciones": [...] }
//
//   marcaciones[].id_biotime   identificador de BioTime (dedup).
//   marcaciones[].codigo      código del huellero.
//   marcaciones[].nombre      nombre registrado en BioTime.
//   marcaciones[].fecha_hora "YYYY-MM-DD HH:MM:SS" (hora local de Lima).
//   marcaciones[].tipo        valor de punch_state de BioTime.
//   marcaciones[].terminal    terminal / PC de recepción.
//
// Lote: máximo 500 marcaciones; el agente envía los últimos 3 días por
// ciclo y la carga inicial desde el 1 de noviembre.
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";

interface MarcacionItem {
  id_biotime?: string | number | null;
  codigo?: string | null;
  nombre?: string | null;
  fecha_hora?: string | null;
  tipo?: string | null;
  terminal?: string | null;
}

interface LotePayload {
  agente?: string;
  enviado_en?: string;
  marcaciones?: MarcacionItem[];
}

interface MarcacionInterna {
  id_externo: string;
  codigo_huellero: string;
  fecha: string | null;
  hora: string | null;
  tipo_original: string | null;
  terminal: string | null;
}

interface ErrorItem {
  indice: number;
  motivo: string;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const FECHA_HORA = /^(\d{4})-(\d{2})-(\d{2}) ([01]\d|2[0-3]):([0-5]\d):([0-5]\d)$/;
const ID_EXTERNO = /^\d+$/;

const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });

function mismaClave(a: string, b: string): boolean {
  if (!a || !b) return false;
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  const max = Math.max(x.length, y.length);
  for (let i = 0; i < max; i++) {
    dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  }
  return dif === 0;
}

function sugerirNombres(nombreRaw: string, codigo: string): {
  nombre_mostrar: string;
  nombre_corto: string;
  nombre_huellero: string | null;
} {
  const original = nombreRaw.trim();
  const base = original.includes("/")
    ? (() => {
      const [apellido, ...resto] = original.split("/");
      return `${resto.join(" ")} ${apellido}`;
    })()
    : original;
  const limpio = base.replaceAll("/", " ").replace(/\s+/g, " ").trim();

  if (limpio.length >= 2) {
    const formateado = limpio
      .toLowerCase()
      .split(" ")
      .filter(Boolean)
      .map((p) => p.charAt(0).toUpperCase() + p.slice(1))
      .join(" ");
    const nombreMostrar = formateado.slice(0, 80).trim();
    if (nombreMostrar.length >= 2) {
      const primeraPalabra = nombreMostrar.split(" ")[0] || nombreMostrar;
      return {
        nombre_mostrar: nombreMostrar,
        nombre_corto: primeraPalabra.slice(0, 30),
        nombre_huellero: original ? original.slice(0, 120) : null,
      };
    }
  }

  const codigoSeguro = codigo.replaceAll("/", "-").trim() || "SinCodigo";
  return {
    nombre_mostrar: `Persona ${codigoSeguro}`.slice(0, 80).trim(),
    nombre_corto: codigoSeguro.slice(0, 30),
    nombre_huellero: original ? original.slice(0, 120) : null,
  };
}

const URL_SB = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
const CLAVE = (Deno.env.get("SINOT_INGESTA_CLAVE") ?? Deno.env.get("SINOT_INGESTA_TOKEN") ?? "").trim();
const EMPRESA = (Deno.env.get("SINOT_EMPRESA_ID") ?? "").trim();

function validar(m: MarcacionItem): { ok: true; valor: MarcacionInterna } | { ok: false; motivo: string } {
  const idExterno = String(m?.id_biotime ?? "").trim();
  const codigo = String(m?.codigo ?? "").trim();
  const fechaHora = String(m?.fecha_hora ?? "").trim();

  if (!ID_EXTERNO.test(idExterno)) {
    return { ok: false, motivo: idExterno === "" ? "id_biotime faltante" : "id_biotime inválido" };
  }
  if (!codigo || codigo.length > 20) {
    return { ok: false, motivo: "codigo_huellero_faltante" };
  }
  const mfe = FECHA_HORA.exec(fechaHora);
  if (!mfe) {
    return { ok: false, motivo: "fecha_hora inválida" };
  }
  const [, anio, mes, dia, hora, minu, seg] = mfe;
  const fecha = `${anio}-${mes}-${dia}`;
  const ahora = new Date(
    Date.UTC(Number(anio), Number(mes) - 1, Number(dia), Number(hora), Number(minu), Number(seg)),
  );
  if (
    ahora.getUTCFullYear() !== Number(anio) ||
    ahora.getUTCMonth() !== Number(mes) - 1 ||
    ahora.getUTCDate() !== Number(dia) ||
    ahora.getUTCHours() !== Number(hora) ||
    ahora.getUTCMinutes() !== Number(minu) ||
    ahora.getUTCSeconds() !== Number(seg)
  ) {
    return { ok: false, motivo: "fecha_hora inválida" };
  }

  return {
    ok: true,
    valor: {
      id_externo: idExterno,
      codigo_huellero: codigo,
      fecha,
      hora: `${hora}:${minu}:${seg}`,
      tipo_original: m?.tipo !== null && m?.tipo !== undefined ? String(m.tipo).trim() || null : null,
      terminal: m?.terminal !== null && m?.terminal !== undefined ? String(m.terminal).trim() || null : null,
    },
  };
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") {
    return json({ ok: false, error: "metodo_no_permitido" }, 405);
  }

  if (!URL_SB || !SERVICIO || !CLAVE || !EMPRESA || !UUID.test(EMPRESA)) {
    return json({ ok: false, error: "error_interno" }, 500);
  }

  const porCabecera = req.headers.get("x-sinot-clave") ?? "";
  const authHeader = req.headers.get("Authorization") ?? "";
  const bearerToken = authHeader.startsWith("Bearer ") ? authHeader.slice(7).trim() : "";
  if (!porCabecera && !bearerToken) {
    return json({ ok: false, error: "no_autorizado" }, 401);
  }
  if (!mismaClave(porCabecera, CLAVE) && !mismaClave(bearerToken, CLAVE)) {
    return json({ ok: false, error: "no_autorizado" }, 401);
  }

  const empresaId = (req.headers.get("x-empresa-id") ?? "").trim();
  if (!empresaId || !UUID.test(empresaId) || empresaId.toLowerCase() !== EMPRESA.toLowerCase()) {
    return json(
      { ok: false, error: "empresa_no_autorizada", mensaje: "x-empresa-id inválido o fuera del alcance del token" },
      403,
    );
  }

  const contentType = req.headers.get("Content-Type") ?? "";
  if (!contentType.toLowerCase().includes("application/json")) {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  let payload: LotePayload;
  try {
    payload = await req.json();
  } catch {
    return json({ ok: false, error: "json_invalido" }, 400);
  }

  const agent = typeof payload.agente === "string" ? payload.agente.trim() : "";
  const enviadoEn = typeof payload.enviado_en === "string" ? payload.enviado_en.trim() : "";
  const marcaciones = Array.isArray(payload.marcaciones) ? payload.marcaciones : null;

  if (!marcaciones || marcaciones.length === 0 || marcaciones.length > 500) {
    return json(
      { ok: false, error: "payload_invalido", mensaje: "marcaciones debe contener entre 1 y 500 registros" },
      422,
    );
  }

  if (!agent) {
    return json({ ok: false, error: "payload_invalido", mensaje: "agente es obligatorio" }, 422);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceRoleKey =
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY") ?? "";
  if (!supabaseUrl || !serviceRoleKey) {
    return json({ ok: false, error: "error_interno" }, 500);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Personas nuevas detectadas en el lote: se registran como por_revisar.
  const nombrePorCodigo = new Map<string, string>();
  for (const m of marcaciones) {
    const codigo = String(m?.codigo ?? "").trim();
    if (!codigo || codigo.length > 20) continue;
    const nombre = String(m?.nombre ?? "").trim();
    if (!nombrePorCodigo.has(codigo) || (!nombrePorCodigo.get(codigo) && nombre)) {
      nombrePorCodigo.set(codigo, nombre);
    }
  }
  const codigos = Array.from(nombrePorCodigo.keys());
  let personasNuevas = 0;
  if (codigos.length > 0) {
    const { data: existentes, error: errorPersonas } = await supabase
      .from("asistencia_personas")
      .select("codigo_huellero")
      .eq("empresa_id", empresaId)
      .in("codigo_huellero", codigos);
    if (errorPersonas) {
      return json({ ok: false, error: "error_personas", detalle: errorPersonas.message }, 500);
    }
    const conocidos = new Set<string>((existentes ?? []).map((p) => p.codigo_huellero));
    for (const codigo of codigos) {
      if (conocidos.has(codigo)) continue;
      const nombres = sugerirNombres(nombrePorCodigo.get(codigo) ?? "", codigo);
      const { error: errorCrear } = await supabase.from("asistencia_personas").insert({
        empresa_id: empresaId,
        nombre_mostrar: nombres.nombre_mostrar,
        nombre_corto: nombres.nombre_corto,
        nombre_huellero: nombres.nombre_huellero,
        codigo_huellero: codigo,
        area: "por_confirmar",
        cargo: null,
        estado: "por_revisar",
        aplica_reglamento: true,
      });
      if (errorCrear) {
        if (errorCrear.code === "23505") continue;
        return json({ ok: false, error: "error_personas", detalle: errorCrear.message }, 500);
      }
      personasNuevas += 1;
    }
  }

  const errores: ErrorItem[] = [];
  const validas: MarcacionInterna[] = [];
  const indicesPorIdExterno = new Map<string, number[]>();
  marcaciones.forEach((m, i) => {
    const indice = i + 1;
    const r = validar(m ?? {});
    if (r.ok) {
      validas.push(r.valor);
      const lista = indicesPorIdExterno.get(r.valor.id_externo) ?? [];
      lista.push(indice);
      indicesPorIdExterno.set(r.valor.id_externo, lista);
    } else {
      errores.push({ indice, motivo: r.motivo });
    }
  });

  if (validas.length === 0) {
    return json({
      ok: true,
      lote_id: null,
      empresa_id: empresaId,
      agente: agent,
      enviado_en: enviadoEn,
      recibidas: marcaciones.length,
      insertadas: 0,
      repetidas: 0,
      personas_nuevas: personasNuevas,
      errores,
      procesado_en: null,
    });
  }

  const { data, error: rpcErr } = await supabase.rpc("sinot_ingestar_marcaciones", {
    p_empresa_id: empresaId,
    p_lote_id: crypto.randomUUID(),
    p_marcaciones: validas,
    p_procesar_automatico: true,
  });

  if (rpcErr) {
    return json({ ok: false, error: "error_procesamiento", detalle: rpcErr.message }, 500);
  }

  const res = (data ?? {}) as Record<string, unknown>;
  const insertadas = Number(res?.insertadas ?? 0);
  const repetidas = Number(res?.duplicadas ?? 0);
  const detalleErrores = Array.isArray(res?.detalle_errores)
    ? (res.detalle_errores as Array<{ id_externo?: string | null; codigo?: string; mensaje?: string }>)
    : [];
  for (const det of detalleErrores) {
    const idExt = String(det?.id_externo ?? "");
    const indices = indicesPorIdExterno.get(idExt);
    const indice = indices && indices.length > 0 ? indices.shift()! : 0;
    errores.push({
      indice,
      motivo: det?.codigo || det?.mensaje || "error_marcacion",
    });
  }
  errores.sort((a, b) => a.indice - b.indice);

  return json({
    ok: true,
    lote_id: (res?.lote_id as string) ?? null,
    empresa_id: (res?.empresa_id as string) ?? empresaId,
    agente: agent,
    enviado_en: enviadoEn,
    recibidas: marcaciones.length,
    insertadas,
    repetidas,
    personas_nuevas: personasNuevas,
    errores,
    procesado_en: (res?.procesado_en as string) ?? null,
  });
});
