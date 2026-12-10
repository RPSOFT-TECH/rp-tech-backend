# Prioridad y ubicación del caso (RPT-S5-T06 y T07)

**Fecha:** 10 de diciembre de 2026

## Decisiones

- **Prioridad:** `casos.prioridad`, `normal` (por defecto) o `urgente`, como pide T06.
  - Se elige al crear el caso; crear casos sigue siendo del coordinador (y el superadmin).
  - En el detalle la cambian el coordinador, el **gerente** y el superadmin con `cambiar_prioridad`. El documento no dice quién la cambia; el gerente ya puede anular casos, así que también puede cambiar su prioridad.
  - Cada cambio queda en `historial_prioridad`, solo inserción, lo haga quien lo haga. El detalle lo muestra junto al historial de estados. No se mezcla con `historial_estados`, que es de estados.
  - No se calcula sola: la decide quien registra el caso. Una sugerencia automática queda para después.
- **Ciudad:** catálogo `ciudades` por empresa, con Lima por defecto, que el gerente amplía.
  - `pide_distrito` marca las ciudades donde el distrito es obligatorio: Lima.
  - `sedes.ciudad_id` es obligatorio. Las direcciones existentes quedan en Lima.
  - `sedes.distrito` deja de ser obligatorio fuera de Lima. Es el único cambio a una restricción existente de RP-TECH, y no borra ni cambia ningún dato.
- **Ubicación:** `ubicacion_sede(sede)` devuelve el distrito si la ciudad lo pide, si no la ciudad: "La Victoria", "Ica". Es el formato que SIMON ya muestra entre paréntesis junto al cliente.
- **Cotizar:** no es un estado nuevo del caso. Un caso **En espera** con el motivo "Aprobación de cotización" (`simon_configuracion.motivo_cotizacion_id`) se muestra como `cotizar` en SIMON, con su indicador `por_cotizar`. El flujo del caso en RP-TECH no cambia.
