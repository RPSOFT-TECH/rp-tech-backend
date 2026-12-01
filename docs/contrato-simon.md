# Contrato RP-TECH → SIMON (servicios del día)

SIMON es la pantalla informativa de Soporte Técnico. Copia los servicios de
RP-TECH para su vista **Servicios de hoy**. RP-TECH **solo entrega datos**:
SIMON nunca escribe aquí.

Responde al contrato de SIMON `docs/contratos/rp-tech.md` (simon-back):
este documento cierra lo que allí quedaba **pendiente de acuerdo**
(mecanismo, credencial, literales y frecuencia).

## Acceso

| Aspecto | Valor |
| --- | --- |
| Mecanismo | Función del servidor `simon-servicios` (Supabase Edge Function) |
| Método y ruta | `GET https://<proyecto>.supabase.co/functions/v1/simon-servicios` |
| Credencial | Cabecera `x-simon-clave: <SIMON_CLAVE>`. La clave la generan y guardan las dos partes como secreto; nunca se versiona. |
| Empresa | La fija el secreto `SIMON_EMPRESA_ID` de RP-TECH, no la petición. |

Secretos que hay que crear en RP-TECH (Edge Functions → Secrets):

- `SIMON_CLAVE`: texto aleatorio de 32 caracteres o más. Generarlo, por
  ejemplo, con `openssl rand -hex 32`. Se guarda igual en SIMON
  (`RP_TECH_CLAVE`). Para rotarla: cambiarla en los dos lados a la vez; los
  intentos con una clave incorrecta quedan en los registros de la función.
- `SIMON_EMPRESA_ID`: id de la empresa de RP-TECH que muestra la pantalla.

## Consulta por cambios (para gastar poca transferencia)

| Parámetro | Uso |
| --- | --- |
| *(sin parámetros)* | Carga inicial: servicios abiertos y los cerrados o anulados del último día. |
| `cambios_desde=<ISO 8601 con zona>` | Solo los servicios que cambiaron desde ese instante (el caso o su última visita). Ej.: `2026-12-02T15:04:05.123456+00:00`. |
| `despues_de=<numero_orden>` | Solo para seguir una página (ver abajo). Requiere `cambios_desde`. |

Cada respuesta trae como mucho 500 servicios, ordenados por
`actualizado_en` y `numero_orden`:

- `hay_mas = true`: quedan más. Pedir de nuevo con los dos valores de
  `siguiente` (`cambios_desde` y `despues_de`) **tal cual**, sin convertirlos
  (llevan microsegundos). Repetir hasta que `hay_mas` sea `false`.
- `hay_mas = false`: la copia está al día. La próxima consulta usa
  `generado_en` como `cambios_desde`, restándole unos segundos (por ejemplo
  5) para cubrir la diferencia de relojes. Volver a recibir un servicio no
  duplica nada, porque SIMON lo actualiza por `numero_orden`.

Con este esquema SIMON puede consultar cada 20–30 segundos (su requisito es
que un servicio aparezca en menos de un minuto) y la mayoría de respuestas
vienen vacías (unos 60 bytes).

## Respuesta

```json
{
  "generado_en": "2026-12-02T15:04:05.000Z",
  "hay_mas": false,
  "siguiente": null,
  "servicios": [
    {
      "numero_orden": "OS-2026-00152",
      "fecha": "2026-12-02",
      "hora": "10:00:00",
      "tecnico_id": "<uuid del perfil del técnico en RP-TECH>",
      "tecnico": "York Pérez",
      "cliente": "Jazmín S.A.C.",
      "modalidad": "En el local del cliente",
      "modalidad_remota": false,
      "tipo_servicio": "Mantenimiento general",
      "linea_maquina": "DTF",
      "estado": "en_atencion",
      "motivo_espera": null,
      "posventa_pendiente": false,
      "actualizado_en": "2026-12-02T15:03:58.120Z"
    }
  ]
}
```

| Campo | Notas |
| --- | --- |
| `numero_orden` | N° del caso. Clave natural en SIMON. |
| `fecha`, `hora` | De la última visita programada; si no hay visita, `fecha` es el día de creación y `hora` es `null`. |
| `tecnico_id` | Id del técnico en RP-TECH: es el valor de `personas.rptech_id` en SIMON. `null` si no hay técnico. |
| `modalidad` | Nombre del catálogo de RP-TECH. `modalidad_remota` dice si es remota. Lo que no es remoto ni "En nuestro local" es una visita. |
| `estado` | Valor de RP-TECH: `por_programar`, `programado`, `en_atencion`, `en_espera`, `atendido`, `cerrado`, `anulado`. El mapeo a los estados de SIMON lo hace su conector. |
| `motivo_espera` | Solo en `en_espera`. |
| `posventa_pendiente` | `true` si el caso está `atendido` (falta la llamada de posventa). |
| Prioridad | RP-TECH no tiene prioridad: SIMON guarda `Programado`. |

No se entregan teléfonos, contactos, correos ni direcciones.

## Errores

| Código | Cuándo |
| --- | --- |
| 401 `clave_invalida` | Falta la cabecera o la clave no coincide. |
| 422 `cursor_invalido` | `cambios_desde` no es una fecha ISO 8601 con zona, o llega `despues_de` sin `cambios_desde`. |
| 500 `error_interno` | Falta `SIMON_EMPRESA_ID` o falló la base. SIMON conserva su última copia. |
