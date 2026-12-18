# Contrato SINOT — Trazabilidad y acceso a datos (versiones vigentes)

> Fuente de referencia: SINOT Sprint 1 — *Avisos y memorándum por tardanzas*.
> Este documento consolida los contratos vigentes entre el agente de recepción
> (BioTime) y el backend RP-TECH para que ningún frente implemente una variante.

## 1. Visión general del flujo

1. El huellero K14 BioTime (PC de recepción) genera marcaciones.
2. El agente lee BioTime y envía las marcaciones a RP-TECH (**contrato 1**).
3. RP-TECH guarda las marcaciones sin duplicarlas y calcula la asistencia del
   día con una sola regla (`asistencia_dia`).
4. SINOT registra cada tardanza, la cuenta en el periodo y decide la acción:
   aviso, advertencia o memorándum.
5. La coordinación revisa la bandeja del día y envía los mensajes por WhatsApp.
6. En la tercera tardanza se genera el memorándum en PDF. El Gerente Técnico lo
   valida.
7. El agente descarga los memorándums validados y los imprime en recepción
   (**contrato 2**).
8. La secretaría entrega el memorándum, el trabajador firma y se registra la
   entrega, la explicación y el resultado.

Los dos frentes se conectan solo por los contratos de este documento. Cualquier
cambio de contrato exige una nueva versión publicada y aprobada por Coordinación.

## 2. Contrato 1 — Envío de marcaciones

### 2.1 Endpoint

```
POST https://{proyecto}.supabase.co/functions/v1/sinot-marcaciones
```

### 2.2 Autenticación

Cabecera `x-sinot-clave` con la clave propia del agente (entregada por
Coordinación, nunca publicada). Se acepta `Authorization: Bearer <clave>` solo
como legado cuando `x-sinot-clave` no está presente.

Clave incorrecta o ausente: `401 {"ok":false,"error":"no_autorizado"}`.

### 2.3 Alcance de empresa

La empresa queda fijada por la variable de entorno `SINOT_EMPRESA_ID` en el
servidor. Si el agente envía la cabecera opcional `x-empresa-id`, debe ser un
UUID válido y coincidir con `SINOT_EMPRESA_ID`; en caso contrario →
`403 {"ok":false,"error":"empresa_no_autorizada","mensaje":"x-empresa-id no coincide con la empresa del agente"}`.

### 2.4 Cuerpo

```json
{
  "agente": "RECEPCION-01",
  "enviado_en": "2026-12-07T10:20:00-05:00",
  "marcaciones": [
    {
      "id_biotime": 15873,
      "codigo": "3",
      "nombre": "Persona/Ejemplo",
      "fecha_hora": "2026-12-07 08:52:14",
      "tipo": "0",
      "terminal": "K14"
    }
  ]
}
```

Campos del cuerpo:

| Campo | Obligatorio | Descripción |
| --- | :---: | --- |
| `agente` | Sí | Identificador legible del agente (texto no vacío). |
| `marcaciones` | Sí | Arreglo de **1 a 500** marcaciones por ciclo. |
| `enviado_en` | No | Timestamp ISO-8601 con zona (se devuelve como eco en la respuesta). |
| `procesar_automatico` | No | Booleano (por defecto `true`); si es `false`, omite `sinot_procesar`. |

> **`lote_id` lo genera el servidor** (`crypto.randomUUID()`) al recibir el envío
> y lo devuelve en la respuesta; el agente no necesita enviarlo en el cuerpo.

Campos por marcación:

| Campo | Descripción |
| --- | --- |
| `id_biotime` | Identificador numérico de la marcación en BioTime (`^\d+$`). Garantiza deduplicación en reenvíos. |
| `codigo` | Código del huellero (1 a 20 caracteres). |
| `nombre` | Nombre registrado en BioTime (opcional; se usa para crear personas nuevas en estado `por_revisar`). |
| `fecha_hora` | Hora local de Lima, sin zona: `YYYY-MM-DD HH:MM:SS` (no puede ser posterior a hoy en Lima). |
| `tipo` | Valor de `punch_state` de BioTime, sin interpretación (opcional). |
| `terminal` | Terminal / PC de recepción, p. ej. `K14` (opcional). |

### 2.5 Lotes y comportamiento ante lotes parciales

- El agente parte los envíos en lotes de hasta **500 marcaciones** (validado en
  el agente y en el servidor).
- La deduplicación por marcación se aplica en `asistencia_marcaciones` por
  `(empresa_id, id_externo)` y `(persona_id, fecha, hora)`; un reenvío no
  inserta duplicados y se contabiliza en `repetidas`.
- **Lotes parciales:** en el servidor, una fila inválida no aborta el lote
  completo: las filas válidas se insertan y las inválidas se informan en
  `errores`. Sin embargo, el agente BioTime (`enviar_sinot.py`) **exige que
  `ok === true`, que `errores` sea una lista válida y que `errores` esté vacía
  (`[]`)** para avanzar `ultimo_id_biotime`. Si hay errores individuales o falta
  la lista `errores`, el agente detiene el ciclo con código `1` sin avanzar el
  estado; al corregir el registro y reintentar, las filas ya aceptadas se
  reportan en `repetidas` sin duplicarse.

### 2.6 Respuesta y códigos HTTP (`sinot-marcaciones`)

```json
{
  "ok": true,
  "lote_id": "550e8400-e29b-41d4-a716-446655440000",
  "agente": "RECEPCION-01",
  "enviado_en": "2026-12-07T10:20:00-05:00",
  "recibidas": 120,
  "insertadas": 7,
  "repetidas": 113,
  "personas_nuevas": 0,
  "errores": [
    { "indice": 4, "motivo": "fecha_hora inválida" }
  ]
}
```

| Campo | Significado |
| --- | --- |
| `lote_id` | UUID generado por el servidor y registrado en `asistencia_importaciones`. |
| `recibidas` | Marcaciones que el agente envió en el lote. |
| `insertadas` | Marcaciones nuevas grabadas (`origen = 'huellero'`). |
| `repetidas` | Marcaciones ya existentes (misma `id_biotime` o misma persona/fecha/hora). |
| `personas_nuevas` | Personas nuevas creadas en estado `por_revisar`. |
| `errores` | Lista siempre presente (`[]` si todo fue válido) con `{ indice, motivo }` (índice base 0). |

Motivos reales emitidos por `sinot_ingestar_marcaciones`:
- `formato de marcación inválido`
- `id_biotime faltante` / `id_biotime inválido`
- `código del huellero faltante` / `código del huellero inválido`
- `fecha_hora inválida`
- `fecha posterior a hoy en Lima`

Códigos HTTP de error de `sinot-marcaciones`:

| HTTP | `error` | Cuándo |
| :---: | --- | --- |
| `400` | `json_invalido` | `Content-Type` no es `application/json` o el cuerpo no es un objeto JSON válido. |
| `401` | `no_autorizado` | Falta `x-sinot-clave` (o legado `Bearer`) o la clave no coincide. |
| `403` | `empresa_no_autorizada` | `x-empresa-id` no es UUID válido o no coincide con `SINOT_EMPRESA_ID`. |
| `405` | `metodo_no_permitido` | Método distinto de `POST`. |
| `422` | `payload_invalido` | Falta `agente`, o `marcaciones` está vacío o supera 500 elementos. |
| `500` | `error_interno` / `error_procesamiento` | Faltan variables del servidor o falló la RPC `sinot_ingestar_marcaciones`. |

## 3. Contrato 2 — Documentos por imprimir

### 3.1 Endpoint

```
GET  https://{proyecto}.supabase.co/functions/v1/sinot-impresion
POST https://{proyecto}.supabase.co/functions/v1/sinot-impresion
```

Ambas con la cabecera `x-sinot-clave`.

Clave incorrecta o ausente: `401 {"ok":false,"error":"no_autorizado"}`.
Método distinto de `GET`/`POST`: `405 {"ok":false,"error":"metodo_no_permitido"}`.

### 3.2 `GET` — Lista de documentos en estado `por_imprimir`

Respuesta:

```json
{
  "ok": true,
  "documentos": [
    {
      "id": "uuid",
      "numero": "MEM-2026-0007",
      "nombre_archivo": "MEM-2026-0007.pdf",
      "url": "https://.../storage/v1/object/sign/sinot-documentos/<empresa_id>/MEM-2026-0007.pdf?token=...",
      "expira_en": 600,
      "sha256": "...",
      "copias": 1,
      "persona": "Trabajador",
      "intentos": 0
    }
  ]
}
```

- `expira_en` está en segundos: firma válida 10 minutos.
- La URL firmada apunta al bucket privado `sinot-documentos` con ruta
  `<empresa_id>/<numero>.pdf`.
- El agente comprueba la huella SHA-256 antes de imprimir.
- Los documentos con error de impresión no salen de la lista.
- Error en listado: `500 {"ok":false,"error":"error_listado","detalle":"..."}`.

### 3.3 `POST` — Confirmación del resultado

```json
{
  "id": "uuid-del-memorándum",
  "resultado": "impreso",
  "detalle": "Impresora 1 · hoja 2 de 2 · ok"
}
```

`resultado`: `impreso` | `error`.

- `impreso`: el documento sale de la lista, registra `impreso_en`, suma un intento
  y limpia el error.
- `error`: el documento queda en `por_imprimir` para el siguiente ciclo y guarda
  `ultimo_error_impresion` + el evento correspondiente.

Con `resultado: "error"` se exige `detalle` (máx. 500 caracteres).

Códigos HTTP de error de `sinot-impresion`:
- `400`: `json_invalido`, `id_invalido`, `resultado_invalido`, `detalle_requerido`, `detalle_largo`.
- `401`: `no_autorizado`.
- `404`: `no_encontrado`.
- `405`: `metodo_no_permitido`.
- `409`: `estado_invalido`, `sin_pdf`.
- `500`: `error_interno`, `error_listado`, `error_confirmacion`.

### 3.4 Regla de no reimpresión

Un documento confirmado como `impreso` nunca vuelve a la lista. Un documento con
error vuelve al ciclo siguiente para reintentar.

### 3.5 Edge Function `sinot-memorandum-pdf` (validación por Gerencia)

`POST /functions/v1/sinot-memorandum-pdf` con `Authorization: Bearer <jwt_gerente>` y cuerpo `{"memorandum_id":"<uuid>"}`.
Devuelve `200 {"ok":true, ..., "url":"<signed_url_10min>"}`. Sus errores devuelven `{"error":"<mensaje>"}` (sin campo `ok`):
- `400`: cuerpo no JSON o `memorandum_id` inválido.
- `401`: sesión ausente o inválida (`Inicia sesión`).
- `403`: rol distinto de `superadmin` / `gerente`.
- `404`: memorándum no encontrado.
- `405`: método distinto de `POST`.
- `409`: el memorándum ya no está en estado `por_validar` o fallo al registrar validación.
- `500`: variables faltantes o error al generar/subir el PDF.

## 4. Modelo de datos SINOT

Tablas nuevas con prefijo `sinot_` (migraciones `2026*` de SINOT):

| Tabla | Contenido |
| --- | --- |
| `sinot_configuracion` | Una fila por empresa: periodo de conteo, hora de envío, modo, proveedor, formato. |
| `sinot_reglas` | Por conducta (`tardanza`) y `vez`: acción (`aviso`, `advertencia`, `memorandum`) y días de descuento. |
| `sinot_tardanzas` | Tardanza: persona, fecha, hora ingreso, minutos, tramo, `en_cliente`, periodo, `vez`, acción, estado (`vigente`, `por_decidir`, `autorizada`, `no_autorizada`, `anulada`). |
| `sinot_mensajes` | Mensaje de WhatsApp: persona, tardanza, memorándum, tipo, texto, teléfono, estado, proveedor, `enviado_en`. |
| `sinot_plantillas` | Plantillas por tipo (`aviso`, `advertencia`, `memorandum`, `correccion`). |
| `sinot_memorandums` | Memorándum: número correlativo, persona, periodo, acumulado, estados, validación, PDF, entrega, resultado. |
| `sinot_memorandum_detalle` | Relación memorándum → tardanza → mensaje. |
| `sinot_eventos` | Registro de eventos (insert-only): empresa, tabla, registro, acción, antes, después, usuario. |
| `sinot_motivos` | Catálogo de motivos por empresa: tipo (`decision`, `novedad`, `anulacion`), nombre, orden y activo. |

Estados de memorándum: `por_validar`, `por_imprimir`, `impreso`, `entregado`,
`firme`, `sin_efecto`, `anulado`.

## 5. Reglas de seguridad

- Funciones `sinot_*`: `security definer` y `set search_path = ''`.
- RLS activo en todas las tablas `sinot_*`; lectura para `superadmin`, `gerente`
  y `coordinador` según empresa; escritura de gerencia solo para `superadmin` y
  `gerente`.
- Las funciones de administración restringen a Gerente Técnico / Coordinación
  según la operación.
- El bucket privado `sinot-documentos` guarda el PDF con ruta `<empresa_id>/<numero>.pdf`.

## 6. Desviaciones vigentes registradas

- `sinot-marcaciones` se despliega con `verify_jwt = false` y se protege con la
  clave propia (`SINOT_INGESTA_CLAVE` / `SINOT_INGESTA_TOKEN`) y `x-sinot-clave`.
- La función de base `sinot_ingestar_marcaciones` es exclusiva de
  `service_role`.
- El contrato 1 del agente usa `x-sinot-clave`; la cabecera `Authorization: Bearer`
  con token compartido se acepta como legado mientras no se corte la integración.
- Las migraciones SINOT no alteran las tablas existentes de RP-TECH ni del núcleo
  `asistencia_*`. La aplicación reutiliza `asistencia_personas` y registra
  novedades en `asistencia_novedades` conforme a su esquema vigente.

## 7. Variables de entorno (funciones)

| Función | Variable | Uso |
| --- | --- | --- |
| `sinot-marcaciones` | `SINOT_INGESTA_CLAVE` | Clave del agente (misma que `x-sinot-clave`). |
| `sinot-marcaciones` | `SINOT_EMPRESA_ID` | Empresa restringida del agente. |
| `sinot-impresion` | `SINOT_IMPRESION_CLAVE` | Clave del agente de recepción. |
| `sinot-impresion` | `SINOT_IMPRESION_EMPRESA_ID` | Empresa que imprime ese agente (si no se define, usa `SINOT_EMPRESA_ID`). |
| `sinot-memorandum-pdf` | `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `SUPABASE_SERVICE_ROLE_KEY` | Sesión del Gerente + almacenamiento + SHA-256. |

> Ninguna clave se guarda en el repositorio. Los valores reales se configuran en el
> entorno del agente y en los secretos de las funciones del servidor.

## 8. Catálogo de motivos por empresa

`public.sinot_motivos` contiene las opciones de motivo que define cada empresa.
Sus campos de contrato son `empresa_id`, `tipo`, `nombre`, `orden` y `activo`,
además del identificador y timestamps. `tipo` solo acepta `decision`, `novedad`
o `anulacion`; cada `nombre` es único dentro de la empresa y tipo. No se cargan
motivos iniciales: cada empresa define los suyos, sin inventar opciones
predeterminadas.

Gerencia y superadmin pueden crear, editar, ordenar y desactivar motivos de su
empresa mediante la API autenticada. Coordinación puede leerlos. La tabla usa
RLS para aislar empresas y no permite eliminación física; los registros se
desactivan con `activo = false`.
La pantalla consume solo registros activos ordenados por `orden` y los agrupa
por `tipo`.

Los tipos de novedad no pertenecen a este catálogo. Son los valores fijos que
acepta `asistencia_novedades.tipo`: `falta`, `permiso`, `vacaciones`, `licencia`,
`feriado` e `ingreso_en_cliente`. Este último requiere `hora_llegada`; `hora_limite`
es opcional.

La migración de este catálogo es `20261217090700_sinot_motivos.sql`; la prueba
de políticas y restricciones es `supabase/tests/database/sinot_motivos.test.sql`.

## 9. Cola de WhatsApp T09

`sinot_mensajes` conserva los estados `por_aprobar`, `por_enviar`, `enviado`,
`fallido` y `anulado`. En modo `revision` con proveedor `manual`, coordinación
o gerencia puede aprobar un mensaje con teléfono válido. La aprobación lo deja
en `por_enviar`; el frontend ofrece un enlace `wa.me` para abrir WhatsApp y
permite registrar después el resultado manual. El registro de “enviado” es una
confirmación del usuario: RP-TECH no puede verificar la entrega externa. Un
mensaje sin teléfono válido no se puede aprobar.

En modo `automatico`, el frontend solo muestra el estado y no ofrece acciones
manuales. El envío automático requiere un proceso backend; esta entrega no
incluye una función de envío de WhatsApp.

Las plantillas `aviso`, `advertencia`, `memorandum` y `correccion` pueden ser
editadas por gerencia. Solo afectan mensajes nuevos; no reescriben el texto de
los mensajes ya preparados.

La migración `20261217090800_sinot_whatsapp_auditoria.sql` registra creación y
cambios de estado/error/envío en `sinot_eventos`, con actor y fecha. El
historial disponible comienza al aplicar esa migración; no reconstruye cambios
anteriores. La prueba correspondiente es
`supabase/tests/database/sinot_whatsapp.test.sql`.
