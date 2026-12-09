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

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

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
      {
        ok: false,
        error: "empresa_no_autorizada",
        mensaje: "x-empresa-id inválido o fuera del alcance del token",
      },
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

  if (
    !loteId ||
    !UUID_REGEX.test(loteId) ||
    !marcaciones ||
    marcaciones.length === 0 ||
    marcaciones.length > 500
  ) {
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
  const serviceRoleKey =
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
    Deno.env.get("SUPABASE_SECRET_KEY") ??
    "";

  if (!supabaseUrl || !serviceRoleKey) {
    return jsonResponse({ ok: false, error: "error_interno" }, 500);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data, error: rpcErr } = await supabase.rpc("sinot_ingestar_marcaciones", {
    p_empresa_id: empresaId,
    p_lote_id: loteId,
    p_marcaciones: marcaciones,
    p_procesar_automatico: payload.procesar_automatico !== false,
  });

  if (rpcErr) {
    return jsonResponse(
      {
        ok: false,
        error: "error_procesamiento",
        detalle: rpcErr.message,
      },
      500,
    );
  }

  return jsonResponse((data ?? { ok: true }) as Record<string, unknown>, 200);
});
