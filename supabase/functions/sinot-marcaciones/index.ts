import { createClient } from "npm:@supabase/supabase-js@2.117.3";

interface MarcacionItem {
  id_externo?: string;
  codigo_huellero?: string;
  fecha?: string;
  hora?: string;
  tipo_original?: string | null;
  terminal?: string | null;
}

interface LotePayload {
  lote_id?: string;
  agente_id?: string;
  enviado_en?: string;
  procesar_automatico?: boolean;
  marcaciones?: MarcacionItem[];
}

interface ErrorFila {
  id_externo: string | null;
  codigo: string;
  mensaje: string;
}

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const FECHA_REGEX = /^\d{4}-\d{2}-\d{2}$/;
const HORA_REGEX = /^([01]\d|2[0-3]):[0-5]\d:[0-5]\d$/;

function jsonResponse(body: Record<string, unknown>, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

function mismaClave(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  const max = Math.max(x.length, y.length);
  for (let i = 0; i < max; i++) {
    dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  }
  return dif === 0;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") {
    return jsonResponse({ ok: false, error: "metodo_no_permitido" }, 405);
  }

  const expectedToken = (Deno.env.get("SINOT_INGESTA_TOKEN") ?? "").trim();
  const authHeader = req.headers.get("Authorization") ?? "";
  const bearerToken = authHeader.startsWith("Bearer ")
    ? authHeader.slice("Bearer ".length).trim()
    : "";

  if (!expectedToken || !bearerToken || !mismaClave(bearerToken, expectedToken)) {
    return jsonResponse({ ok: false, error: "no_autorizado" }, 401);
  }

  const empresaId = (req.headers.get("x-empresa-id") ?? "").trim();
  const allowedEmpresaId = (Deno.env.get("SINOT_EMPRESA_ID") ?? "").trim();

  if (!allowedEmpresaId) {
    return jsonResponse({ ok: false, error: "error_interno" }, 500);
  }

  if (
    !empresaId ||
    !UUID_REGEX.test(empresaId) ||
    empresaId.toLowerCase() !== allowedEmpresaId.toLowerCase()
  ) {
    return jsonResponse(
      { ok: false, error: "empresa_no_autorizada", mensaje: "x-empresa-id inválido o fuera del alcance del token" },
      403,
    );
  }

  const contentType = req.headers.get("Content-Type") ?? "";
  if (!contentType.toLowerCase().includes("application/json")) {
    return jsonResponse({ ok: false, error: "json_invalido" }, 400);
  }

  let payload: LotePayload;
  try {
    payload = await req.json();
  } catch {
    return jsonResponse({ ok: false, error: "json_invalido" }, 400);
  }

  const loteId = (payload.lote_id ?? "").trim();
  const marcaciones = Array.isArray(payload.marcaciones) ? payload.marcaciones : null;

  if (!loteId || !UUID_REGEX.test(loteId) || !marcaciones || marcaciones.length === 0 || marcaciones.length > 500) {
    return jsonResponse(
      {
        ok: false,
        error: "payload_invalido",
        mensaje: "lote_id debe ser UUID y marcaciones debe contener entre 1 y 500 registros",
      },
      422,
    );
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";

  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse({ ok: false, error: "error_interno" }, 500);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const codigosUnicos = Array.from(
    new Set(
      marcaciones
        .map((m) => (m.codigo_huellero ?? "").trim())
        .filter((c) => c.length > 0),
    ),
  );

  const personaPorCodigo = new Map<string, string>();
  if (codigosUnicos.length > 0) {
    const { data: personas, error: personaErr } = await supabase
      .from("asistencia_personas")
      .select("id, codigo_huellero")
      .eq("empresa_id", empresaId)
      .eq("estado", "activa")
      .in("codigo_huellero", codigosUnicos);

    if (personaErr) {
      return jsonResponse(
        { ok: false, error: "error_interno", detalle: personaErr.message },
        500,
      );
    }

    for (const p of personas ?? []) {
      if (p.codigo_huellero && p.id) {
        personaPorCodigo.set(String(p.codigo_huellero).trim(), String(p.id));
      }
    }
  }

  let insertadas = 0;
  let duplicadas = 0;
  const detalleErrores: ErrorFila[] = [];
  const fechasProcesar = new Set<string>();

  for (const item of marcaciones) {
    const idExterno = (item.id_externo ?? "").trim();
    const codigoHuellero = (item.codigo_huellero ?? "").trim();
    const fecha = (item.fecha ?? "").trim();
    const hora = (item.hora ?? "").trim();

    if (!idExterno) {
      detalleErrores.push({
        id_externo: null,
        codigo: "id_externo_faltante",
        mensaje: "id_externo es obligatorio",
      });
      continue;
    }

    if (!codigoHuellero) {
      detalleErrores.push({
        id_externo: idExterno,
        codigo: "codigo_huellero_faltante",
        mensaje: "codigo_huellero es obligatorio",
      });
      continue;
    }

    if (!FECHA_REGEX.test(fecha)) {
      detalleErrores.push({
        id_externo: idExterno,
        codigo: "fecha_invalida",
        mensaje: "fecha debe tener formato YYYY-MM-DD",
      });
      continue;
    }

    if (!HORA_REGEX.test(hora)) {
      detalleErrores.push({
        id_externo: idExterno,
        codigo: "hora_invalida",
        mensaje: "hora debe tener formato HH:MM:SS",
      });
      continue;
    }

    const personaId = personaPorCodigo.get(codigoHuellero);
    if (!personaId) {
      detalleErrores.push({
        id_externo: idExterno,
        codigo: "persona_no_encontrada",
        mensaje: `No existe persona activa con codigo_huellero '${codigoHuellero}'`,
      });
      continue;
    }

    const { data: inserted, error: insertErr } = await supabase
      .from("asistencia_marcaciones")
      .upsert(
        {
          empresa_id: empresaId,
          persona_id: personaId,
          fecha,
          hora,
          origen: "sinot",
          id_externo: idExterno,
          tipo_original: item.tipo_original ?? null,
          terminal: item.terminal ?? null,
        },
        {
          onConflict: "empresa_id,id_externo",
          ignoreDuplicates: true,
        },
      )
      .select("id");

    if (insertErr) {
      if (insertErr.code === "23505") {
        duplicadas += 1;
        fechasProcesar.add(fecha);
        continue;
      }
      return jsonResponse(
        { ok: false, error: "error_interno", detalle: insertErr.message },
        500,
      );
    }

    if (inserted && inserted.length > 0) {
      insertadas += 1;
    } else {
      duplicadas += 1;
    }
    fechasProcesar.add(fecha);
  }

  const debeProcesar = payload.procesar_automatico !== false;
  if (debeProcesar && fechasProcesar.size > 0) {
    for (const fecha of Array.from(fechasProcesar).sort()) {
      const { error: procErr } = await supabase.rpc("sinot_procesar", {
        p_empresa_id: empresaId,
        p_fecha: fecha,
      });

      if (procErr) {
        return jsonResponse(
          {
            ok: false,
            error: "error_procesamiento",
            fecha,
            detalle: procErr.message,
          },
          500,
        );
      }
    }
  }

  return jsonResponse(
    {
      ok: true,
      lote_id: loteId,
      empresa_id: empresaId,
      recibidas: marcaciones.length,
      insertadas,
      duplicadas,
      rechazadas: detalleErrores.length,
      detalle_errores: detalleErrores,
      procesado_en: new Date().toISOString(),
    },
    200,
  );
});
