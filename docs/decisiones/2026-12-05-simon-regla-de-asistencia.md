# Regla de asistencia: lo que el documento no dice

**Fecha:** 5 de diciembre de 2026
**Tarea:** SIMON-S2-T03

`asistencia_dia` sigue la sección **Reglas de asistencia** del Sprint 2 y el ajuste del 4 de diciembre. Estos son los puntos que el documento no fijaba y cómo quedaron.

| Tema | Decisión |
|---|---|
| Ingreso en cliente y marcación el mismo día | Manda el ingreso en cliente: la persona estaba en el cliente y la marcación es de su regreso. |
| Hora límite de ingreso en cliente | A tiempo hasta el último segundo del minuto límite (09:30:59), igual que la tolerancia de 08:50:59. 09:40 es +10, leve. |
| `ingreso_hasta` | La marcación de las 12:00:59 todavía cuenta como ingreso; la de las 12:01:00 ya no. |
| Después de la fecha de cese | `no_aplica` con motivo "Después de su cese". Antes de la fecha de ingreso, "Antes de su ingreso". |
| Días que aún no llegan | `pendiente`, igual que hoy antes de la hora límite. |
| Hoy pasada la hora límite sin marcar | `sin_registro`. Si la persona marca después, pasa a tardanza. |
| Varias ausencias el mismo día | Se muestra una, en este orden: feriado, licencia, vacaciones, permiso. |
| `aplica_reglamento` | No cambia el cálculo: la persona aparece en la pantalla como cualquiera. Lo usa SINOT para decidir avisos y memorándums. |
| Minutos de una persona a tiempo | `null`. Los minutos solo se informan en tardanza. |
| Quién llama a `asistencia_dia` | Superadmin, gerente y coordinador. La pantalla no, porque devuelve el tramo; sus vistas usan el cálculo interno. |
| Rango | Máximo un año por llamada, para no dejar consultas sin límite. |

Un cambio a cualquiera de estos puntos se acuerda con Coordinación, porque SINOT usa la misma regla.
