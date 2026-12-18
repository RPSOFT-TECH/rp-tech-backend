# SINOT: correcciones al Sprint 1 (12 de diciembre de 2026)

Revisión de las ramas `feature/SINOT-S1-T08-procesar-tardanzas`, `feature/SINOT-S1-T10-memorandum-pdf` y `feature/SINOT-S1-T10-T11-memorandum-impresion` contra el documento "SINOT: Sprint 1, avisos y memorándum por tardanzas".

## Decisión

Se toma `feature/SINOT-S1-T10-T11-memorandum-impresion` como base (incluye T06 a T08, T07 alineado al contrato 1, T10, T11 y su documentación) y se descarta `feature/SINOT-S1-T10-memorandum-pdf`, que hacía T10 de otra forma y chocaba con la anterior.

## Correcciones (migración `20261217090600_sinot_correcciones.sql`)

| Documento | Antes | Ahora |
|---|---|---|
| Muy grave (9:31 a 9:45:59) cuenta como tardanza; solo fuera de hora queda por decidir | La muy grave quedaba por decidir y no se contaba | Cuenta; solo fuera de hora queda por decidir |
| `sinot_procesar` lee `asistencia_dia`, misma regla que SIMON | Cálculo propio | Usa `asistencia_calcular` (la regla de `asistencia_dia`) |
| Permiso después del aviso: anulada, conteo recalculado, mensaje de corrección | No se anulaba | Se anula, se recalcula y, si el aviso ya salió, se prepara la corrección. Si se borra el permiso, vuelve |
| Fuera de hora: Autorizado cuenta como muy grave; No autorizado es inasistencia | Sin función | `sinot_decidir` |
| Se ejecuta al registrar o borrar una novedad | Sin función | `sinot_reprocesar(fecha)`, que llama la app |
| El mensaje del memorándum sale después de la validación | Se creaba al generar el memorándum | Lo prepara `sinot_memorandum_por_imprimir` |
| Número de memorándum acumulado durante la vigencia del reglamento | Se guardaba la vez del periodo, y el PDF contaba también los memorándums creados en el mismo momento (el primero salía como "3") | Cuenta los memorándums de la persona hasta ese, sin anulados ni sin efecto |
| Plantillas con variables entre llaves y textos del documento | Textos de ejemplo con `{{ }}` y periodo "2026-12" | Plantillas del documento, `{variable}` (acepta `{{variable}}`) y periodo "del mes" o "de la semana" |
| Configuración por empresa | Solo existía si se insertaba a mano: en producción `sinot_procesar` fallaba | `sinot_preparar_empresa` la crea con reglas y plantillas |
| Datos de prueba: 12 personas y 3 semanas | El seed apuntaba a una empresa inexistente y no se cargaba | Procesa 3 semanas de las personas ficticias de `04_simon.sql` |
| Referencias entre tablas | Ids sueltos | Llaves foráneas a empresas, personas y usuarios |
| Solo se guardan tardanzas | Se guardaban también los "a tiempo" | Solo tardanzas |

Las migraciones de SINOT se renombraron con fecha posterior a la última versión
de producción comunicada (`20261214120000`), conservando sus operaciones SQL.
La rama `main` también contiene seis migraciones RPT-S6 fechadas
`20261215100000`–`20261215150000`; el administrador debe contrastar el historial
real de cada proyecto y revisar/aplicar las que falten antes de SINOT. No se debe
asumir que la producción está al día ni ejecutar `supabase db push` sin revisar
el lote pendiente.

## Pendiente

- T09 (mensajes de WhatsApp): el frontend ya tiene la cola, historial auditado, aprobación y enlace `wa.me` en modo revisión/manual, vista de solo lectura para modo automático y editor de las cuatro plantillas. La migración de auditoría y su prueba SQL están preparadas, pendientes de ejecución en el workflow de base. No se incluye el proceso backend que envía automáticamente los mensajes.
- T12 (pantallas): hechas en rp-tech-frontend, rama `feature/SINOT-S1-correcciones` (menú Asistencia: bandeja, memorándums, historial y configuración). Reemplazan la app aparte de `SEBASTIAN-VISTAS`.
- El PDF del memorándum (Edge Function `sinot-memorandum-pdf`) no se pudo probar en local: el entorno local no levanta Edge Functions. Probarlo en el proyecto de pruebas.
- T13 (producción).
