# Guía de Reversión — Migraciones Incrementales SINOT (`20261217100005`–`20261217100008`)

> **Alcance:** Reversión controlada de las 4 migraciones incrementales de `integration/RPT-S6-SINOT` hacia el estado base de `origin/main` (`20261217100000`–`20261217100004`).
> **Garantía no destructiva:** Ningún script elimina tablas, filas, marcaciones, memorándums, eventos de auditoría ni columnas preexistentes.

---

## 1. Prerrequisitos y respaldo obligatorio

Antes de ejecutar cualquier script de reversión en staging o producción:

1. **Respaldo lógico completo** de esquema y datos de `public` y `storage`:
   ```bash
   pg_dump --format=custom --no-owner --no-privileges \
     --schema=public --schema=storage \
     "$DATABASE_URL" > "backup_pre_reversa_sinot_$(date +%Y%m%d_%H%M%S).dump"
   ```
2. **Detener temporalmente** el agente BioTime de recepción (`enviar_sinot.py`) y el agente de impresión local para evitar escrituras concurrentes durante la ventana de reversión.
3. **Verificar** que ningún archivo en `supabase/migrations/20261217100000..04` haya sido modificado.

---

## 2. Orden estricto de ejecución en cadena (de más reciente a más antigua)

> **Ejecución en cadena obligatoria:** los 4 scripts están diseñados para ejecutarse
> **completos y en secuencia (`01 → 02 → 03 → 04`)**. No ejecutes `01` de forma
> aislada sin completar hasta `03`, ya que `sinot_recalcular_conteo` y
> `sinot_memorandum_datos` quedan restauradas al estado de `origin/main` en el
> paso `03`. El paso `04` reasigna explícitamente `OWNER TO postgres` sobre
> `public.sinot_ingestar_marcaciones` (`SECURITY DEFINER`) para conservar el
> propietario original.

Ejecutar los 4 scripts en este orden exacto:

| Orden | Script | Migración revertida | Qué restaura / elimina |
| :---: | --- | --- | --- |
| 1 | `01_revertir_20261217100008_sinot_correcciones.sql` | `20261217100008_sinot_correcciones.sql` | Elimina los 3 índices y los 15 constraints FK nuevos de `08`; elimina las 9 funciones nuevas (`sinot_preparar_empresa`, `sinot_texto`, `sinot_tramo_texto`, `sinot_periodo`, `sinot_conteo`, `sinot_acciones_tardanza`, `sinot_anular_tardanza`, `sinot_decidir`, `sinot_reprocesar`); restaura `sinot_procesar(uuid, date)` de `origin/main`. |
| 2 | `02_revertir_20261217100007_sinot_mejoras_impresion.sql` | `20261217100007_sinot_mejoras_impresion.sql` | Restaura `sinot_impresion_listar` y `sinot_impresion_confirmar` (y sus grants) de `20261217100004`. Conserva las columnas `copias`, `intentos_impresion` y `ultimo_error_impresion` (ya existían en `04`). |
| 3 | `03_revertir_20261217100006_sinot_mejoras_memorandum.sql` | `20261217100006_sinot_mejoras_memorandum.sql` | Elimina `sinot_memorandum_explicacion`; restaura los 4 helpers RLS, las 2 políticas de `storage.objects` (`sinot-documentos`), las políticas de escritura de `sinot_memorandums` y `sinot_memorandum_detalle`, y las 6 RPCs de memorándum de `origin/main` (`00` y `03`). Conserva `explicacion_ruta` y el bucket `sinot-documentos` (ya existían en `03`). |
| 4 | `04_revertir_20261217100005_sinot_recepcion_marcaciones.sql` | `20261217100005_sinot_recepcion_marcaciones.sql` | Elimina la firma de 5 parámetros `sinot_ingestar_marcaciones(uuid, uuid, jsonb, boolean, text)` y restaura la firma original de 4 parámetros de `20261217100002`. |

```bash
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/reversa/01_revertir_20261217100008_sinot_correcciones.sql
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/reversa/02_revertir_20261217100007_sinot_mejoras_impresion.sql
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/reversa/03_revertir_20261217100006_sinot_mejoras_memorandum.sql
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/reversa/04_revertir_20261217100005_sinot_recepcion_marcaciones.sql
```

---

## 3. Reversión coordinada de Edge Functions e historial de migraciones

### A. Sincronización del historial de migraciones (`supabase_migrations.schema_migrations`)
Tras aplicar los 4 scripts SQL, marcar las 4 versiones como revertidas para que `supabase db push` no quede desincronizado:

```bash
npx supabase migration repair --status reverted \
  20261217100008 \
  20261217100007 \
  20261217100006 \
  20261217100005
```

### B. Reversión coordinada de Edge Functions (OBLIGATORIO en la misma ventana)
La firma de `sinot_ingestar_marcaciones` cambia de 5 parámetros a 4 parámetros al revertir `05`, y `sinot-memorandum-pdf` / `sinot-impresion` dependen de las RPCs restauradas. Por ello **deben redesplegarse desde `origin/main`** inmediatamente después del SQL:

1. `sinot-marcaciones` (versión `origin/main`, con `--no-verify-jwt`)
2. `sinot-memorandum-pdf` (versión `origin/main`)
3. `sinot-impresion` (versión `origin/main`, con `--no-verify-jwt`)

> Si se revierte el SQL de `05` sin revertir `sinot-marcaciones/index.ts`, las llamadas con `p_agente` fallarán con error de firma inexistente.

---

## 4. Cambios de datos irreversibles (limitaciones documentadas)

Al ser una reversión no destructiva, los siguientes datos generados durante la operación con `05`–`08` **permanecen en la base de datos**:

- **`asistencia_personas`:** personas creadas automáticamente en estado `'por_revisar'` por `05` (`sinot_ingestar_marcaciones`).
- **`asistencia_importaciones` y `asistencia_marcaciones`:** lotes y marcaciones ingresadas con `origen = 'huellero'` (protegidas además por el trigger `asistencia_marcaciones_proteger`).
- **`sinot_configuracion`, `sinot_reglas`, `sinot_plantillas`:** filas sembradas automáticamente por `sinot_preparar_empresa` (migración `08`).
- **`sinot_tardanzas`, `sinot_mensajes`, `sinot_memorandums`:** tardanzas recalculadas/anuladas, mensajes de corrección, estados de entrega/explicación (`explicacion_ruta`) y registros en `sinot_eventos` (tabla *insert-only* de auditoría).
- **Storage (`sinot-documentos`):** archivos PDF y fotos de cargo/explicación ya subidos al bucket privado.

Si se requiere volver también a un estado exacto de datos previo al despliegue, se debe restaurar el `pg_dump` del paso 1.

---

## 5. Qué falta para revertir las 5 migraciones originales (`20261217100000`–`20261217100004`)

> **Importante:** las 5 migraciones originales (`20261217100000`–`20261217100004`)
> **no cuentan con scripts de reversión automática**. Esta carpeta cubre
> exclusivamente las 4 migraciones incrementales (`20261217100005`–`20261217100008`).

Para desinstalar completamente el módulo SINOT (migraciones `00`–`04`) faltarían:

1. Script de respaldo/exportación previa de las 8 tablas `sinot_*` y de los objetos almacenados en el bucket `sinot-documentos`.
2. Script destructivo explícito (con aprobación de Gerencia) para:
   - Eliminar funciones de `00`–`04` (`sinot_impresion_*`, `sinot_memorandum_*`, `sinot_recalcular_conteo`, `sinot_ingestar_marcaciones`, `sinot_procesar`, helpers `sinot_*`).
   - Eliminar políticas RLS de `storage.objects` (`sinot_documentos_*`) y vaciar/eliminar el bucket `sinot-documentos` (PostgreSQL impide borrar un bucket con objetos activos).
   - Ejecutar `DROP TABLE` en orden de dependencias sobre `sinot_eventos`, `sinot_memorandum_detalle`, `sinot_mensajes`, `sinot_memorandums`, `sinot_tardanzas`, `sinot_plantillas`, `sinot_reglas`, `sinot_configuracion`.
3. Eliminación de las Edge Functions desplegadas (`sinot-marcaciones`, `sinot-memorandum-pdf`, `sinot-impresion`) y sus secretos, más `supabase migration repair --status reverted` para `20261217100000`–`20261217100004`.

---

## 6. Resultados de validación en base de datos local desechable

Validado en una base de datos local temporal y aislada (`sinot_reversa_test`, eliminada con `DROP DATABASE` al finalizar, sin reiniciar ni alterar el entorno local):

- **Reversión en cadena (`01 → 02 → 03 → 04`):** 4/4 `COMMIT` sin errores; 14 funciones RPC restauradas (`SECURITY DEFINER`, `SET search_path = ''`, incluyendo `sinot_ingestar_marcaciones` de 4 parámetros con `owner=postgres`), políticas RLS originales restauradas, 3 índices y 15 FKs de `08` eliminados, datos centinela y columnas preexistentes conservados.
- **Pruebas pgTAP del estado previo sobre la BD revertida:**
  - `ff0a766:sinot_impresion.test.sql`: **22/22 PASS**
  - `ff0a766:sinot_procesar.test.sql`: **18/18 PASS**
  - `0de9675:sinot_memorandum.test.sql` (test corregido): **29/29 PASS**
- **Reaplicación (`05 → 06 → 07 → 08`) y nuevas pruebas pgTAP SINOT:** 4/4 migraciones reaplicadas sin errores y **112/112** aserciones SINOT aprobadas (`sinot_impresion` 22, `sinot_marcaciones` 20, `sinot_memorandum` 36, `sinot_procesar` 34) conservando los datos centinela.

---

## Reversión del webhook de WhatsApp (`20261217100010`)

`06_revertir_20261217100010_sinot_whatsapp_webhook_eventos.sql` elimina el trigger `trg_sinot_mensajes_reconciliar_webhook`, las funciones `sinot_whatsapp_webhook_registrar`, `sinot_whatsapp_reconciliar_pendientes`, `sinot_whatsapp_puede_transicionar_estado_meta` y `sinot_mensajes_reconciliar_webhook_tg`, y la tabla `sinot_whatsapp_webhook_eventos`.

Ejecútala **antes** que `05` (que revierte `20261217100009`), porque depende de `sinot_mensajes`. Antes, quita la función `sinot-whatsapp-webhook` o deja de enviarle eventos desde Meta.

```bash
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/reversa/06_revertir_20261217100010_sinot_whatsapp_webhook_eventos.sql
npx supabase migration repair --status reverted 20261217100010
```
