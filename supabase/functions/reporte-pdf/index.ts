// =========================================================
// Edge Function "reporte-pdf"
// Genera el PDF de un reporte CERRADO, lo guarda en Storage
// (bucket "reportes") y lo envía al cliente por correo
// (y por WhatsApp si la empresa lo activó y está configurado).
//
// Llamada desde la app (con la sesión del usuario):
//   supabase.functions.invoke('reporte-pdf', { body: { reporte_id, enviar: true, para: 'opcional@correo' } })
// Pueden llamarla el técnico de la visita, el Coordinador y el Gerente.
// Respuesta: { pdf, url, envios: [{ canal, destino, estado, detalle }] }
// =========================================================
import { createClient } from "npm:@supabase/supabase-js@2.117.3";
import { generarPdf } from "./pdf.ts";
import { correoValido, elegirConfig, enviarCorreo, enviarWhatsApp, type ResultadoEnvio } from "./envio.ts";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (cuerpo: unknown, status = 200) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const URL_SB = Deno.env.get("SUPABASE_URL")!;
// Supabase entrega estas variables a la función (local y en la nube).
const ANON = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY")!;
const SERVICIO = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? Deno.env.get("SUPABASE_SECRET_KEY")!;

const SELECT = `*, tecnico:perfiles!reportes_tecnico_id_fkey(nombre_completo), adjunto:perfiles!reportes_tecnico_adjunto_id_fkey(nombre_completo),
  reporte_repuestos(*), adjuntos(*), causas(nombre),
  casos(numero, incidencia, telefono, empresa_id,
    clientes(razon_social, ruc, email), sedes(nombre, direccion, distrito), contactos(nombre, email, telefono),
    equipos(numero_serie, modelo, cabezal_cantidad, lineas_maquina(nombre), modelos_cabezal(nombre)),
    tipos_servicio(nombre), modalidades(nombre), modo:modos_servicio!casos_modo_servicio_id_fkey(nombre))`;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "Usa POST" }, 405);

  // 1. Quién llama. RPT-S4-T11: la función "conformidad" llama con la clave
  // de servicio cuando el cliente firma a distancia (no hay usuario en la app).
  // Esa clave solo existe en el servidor.
  const authorization = req.headers.get("Authorization") ?? "";
  const esSistema = authorization === `Bearer ${SERVICIO}`;
  const usuario = createClient(URL_SB, esSistema ? SERVICIO : ANON, { global: { headers: { Authorization: authorization } } });
  const user = esSistema
    ? null
    : (await usuario.auth.getUser(authorization.replace(/^Bearer /i, ""))).data.user;
  if (!esSistema && !user) return json({ error: "Inicia sesión" }, 401);

  let cuerpo: { reporte_id?: string; enviar?: boolean; para?: string } = {};
  try { cuerpo = await req.json(); } catch { /* sin cuerpo */ }
  if (!cuerpo.reporte_id) return json({ error: "Falta reporte_id" }, 400);
  if (cuerpo.para && !correoValido(cuerpo.para)) return json({ error: "El correo de destino no es válido" }, 400);

  // 2. Puede verlo (RLS) y puede enviarlo (técnico de la visita, Coordinador o Gerente)
  const { data: visible } = await usuario.from("reportes").select("id, empresa_id, tecnico_id, cerrado").eq("id", cuerpo.reporte_id).maybeSingle();
  if (!visible) return json({ error: "Reporte no encontrado" }, 404);
  const [{ data: esCoord }, { data: esGerente }] = esSistema
    ? [{ data: true }, { data: true }]
    : await Promise.all([
      usuario.rpc("es_coordinador_de", { p_empresa: visible.empresa_id }),
      usuario.rpc("tiene_rol", { p_codigo: "gerente" }),
    ]);
  if (!(visible.tecnico_id === user?.id || esCoord || esGerente)) {
    return json({ error: "Solo el técnico de la visita, el Coordinador o el Gerente envían el reporte" }, 403);
  }
  if (!visible.cerrado) return json({ error: "El PDF se genera cuando el reporte está cerrado" }, 409);

  // 3. Datos completos (con la clave de servicio, ya validado el permiso)
  const admin = createClient(URL_SB, SERVICIO, { auth: { persistSession: false } });
  const { data: r, error } = await admin.from("reportes").select(SELECT).eq("id", cuerpo.reporte_id).single();
  if (error || !r) return json({ error: error?.message ?? "No se pudo leer el reporte" }, 500);
  const c = r.casos;
  const { data: empresa } = await admin.from("empresas").select("nombre, ruc, parametros").eq("id", r.empresa_id).single();
  const P = empresa?.parametros ?? {};
  const bajar = async (ruta: string | null | undefined, bucket = "reportes") => {
    if (!ruta) return null;
    const { data } = await admin.storage.from(bucket).download(ruta);
    return data ? new Uint8Array(await data.arrayBuffer()) : null;
  };

  // 4. PDF: se genera una sola vez; después se reutiliza (el reporte cerrado no cambia)
  const nombreArchivo = `reporte-${r.numero ?? r.id}.pdf`;
  let ruta: string = r.pdf;
  let bytes: Uint8Array | null = ruta ? await bajar(ruta) : null;
  if (!bytes) {
    const fotos = (t: string) => Promise.all((r.adjuntos ?? []).filter((a: any) => a.tipo === t).slice(0, 8).map((a: any) => bajar(a.ruta)));
    // Franja de logos de marcas: una ruta o una lista [izquierda, derecha] en el bucket "empresas".
    const rutasMarcas: string[] = (Array.isArray(P.pdf?.marcas) ? P.pdf.marcas : [P.pdf?.marcas]).filter(Boolean).slice(0, 2);
    const [ing, sal, fo, fc, logo, marcas] = await Promise.all([
      fotos("foto_ingreso"), fotos("foto_salida"), bajar(r.firma_operador), bajar(r.firma_cliente),
      // El logo lo sube el Gerente al bucket "empresas" (<empresa_id>/logo.png).
      P.pdf?.logo ? bajar(P.pdf.logo, "empresas") : Promise.resolve(null),
      Promise.all(rutasMarcas.map((ruta) => bajar(ruta, "empresas"))),
    ]);
    bytes = await generarPdf({
      empresa: { nombre: empresa?.nombre ?? "", ruc: empresa?.ruc ?? null, parametros: P },
      reporte: r, caso: c, repuestos: r.reporte_repuestos ?? [],
      fotosIngreso: ing.filter(Boolean) as Uint8Array[], fotosSalida: sal.filter(Boolean) as Uint8Array[],
      firmaOperador: fo, firmaCliente: fc, logo,
      marcas: marcas.filter(Boolean) as Uint8Array[],
    });
    ruta = `${r.id}/${nombreArchivo}`;
    const subida = await admin.storage.from("reportes").upload(ruta, new Blob([bytes], { type: "application/pdf" }), { contentType: "application/pdf", upsert: true });
    if (subida.error) return json({ error: "No se pudo guardar el PDF: " + subida.error.message }, 500);
    if (!r.pdf) {
      const act = await admin.from("reportes").update({ pdf: ruta }).eq("id", r.id);
      if (act.error) return json({ error: "No se pudo registrar el PDF: " + act.error.message }, 500);
    }
  }
  const { data: firmada } = await admin.storage.from("reportes").createSignedUrl(ruta, 60 * 60 * 24);
  const url = firmada?.signedUrl ?? null;

  // 5. Envío al cliente
  const envios: ResultadoEnvio[] = [];
  if (cuerpo.enviar !== false) {
    const resumen = `Reporte ${r.numero} del caso ${c.numero} (${c.equipos?.lineas_maquina?.nombre ?? ""} serie ${c.equipos?.numero_serie ?? ""}). Resultado: ${r.resultado === "resuelto" ? "Resuelto" : r.resultado === "parcial" ? "Parcial" : "Pendiente"}.`;
    if (P.envio_correo !== false) {
      const para = cuerpo.para || c.contactos?.email || c.clientes?.email || null;
      // Servidor de correo de la empresa (si lo configuró en la app) o el de Supabase.
      const { data: smtpEmpresa } = await admin.rpc("correo_config_envio", { p_empresa: r.empresa_id });
      envios.push(await enviarCorreo({
        config: elegirConfig(smtpEmpresa),
        para,
        asunto: `${empresa?.nombre ?? "RP-TECH"} · Reporte de servicio ${r.numero}`,
        texto: `Estimado(a) ${c.contactos?.nombre ?? "cliente"}:\n\nAdjuntamos el reporte de servicio técnico.\n${resumen}\n\n${empresa?.nombre ?? ""}`,
        html: `<p>Estimado(a) ${c.contactos?.nombre ?? "cliente"}:</p><p>Adjuntamos el reporte de servicio técnico.</p><p>${resumen}</p><p>${empresa?.nombre ?? ""}</p>`,
        adjunto: { nombre: nombreArchivo, bytes },
      }));
    }
    if (P.envio_whatsapp === true) {
      envios.push(await enviarWhatsApp({
        telefono: c.contactos?.telefono || c.telefono, urlPdf: url ?? "", nombreArchivo,
        texto: `${empresa?.nombre ?? ""}: ${resumen}`,
      }));
    }
    if (envios.length) {
      await admin.from("envios_reporte").insert(envios.map((e) => ({
        empresa_id: r.empresa_id, reporte_id: r.id, canal: e.canal, destino: e.destino, estado: e.estado, detalle: e.detalle, enviado_por: user?.id ?? r.tecnico_id,
      })));
    }
  }

  return json({ pdf: ruta, url, envios });
});
