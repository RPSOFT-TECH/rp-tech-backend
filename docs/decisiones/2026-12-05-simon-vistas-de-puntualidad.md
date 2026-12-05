# Vistas de puntualidad: lo que el documento no dice

**Fecha:** 5 de diciembre de 2026
**Tarea:** SIMON-S2-T05

Las tres vistas siguen las secciones **2. Puntualidad de hoy**, **3. Puntualidad de la semana**, **4. Puntualidad del mes**, **Reglas de asistencia** y el **contrato v1**. Estos son los puntos que el documento no fijaba y cómo quedaron.

| Tema | Decisión |
|---|---|
| Permiso de la vista mensual | El contrato no le pasa la pantalla (`p_anio`, `p_mes`). La ve cualquier pantalla activa de la empresa y quien lee el módulo. Las otras tres vistas reciben el código de la pantalla y la validan. |
| "Pendiente" en el orden de hoy | Va después de quienes tienen ingreso y antes de sin registro, por nombre. |
| Semana en curso de la vista de hoy | Se calcula de lunes al día mostrado; los días siguientes salen con `ingresos` 0 y `porcentaje` null. |
| Días de la semana | Los días laborables de la empresa (lunes a sábado por defecto). |
| Equipos | `tecnico` y `resto`, siempre en ese orden, aunque uno no tenga ingresos (`porcentaje` null). |
| Última semana completa | La que ya terminó: su sábado es anterior a hoy. El sábado en curso todavía no cuenta. |
| Mes parcial | `periodo` es `parcial` si alguna semana del mes no terminó; `al` es la fecha de hoy. |
| Evolución | Compara la primera y la última **semana completa** con datos. Con menos de dos, `sin_datos` con `pp` null. `mejoro` desde +1 pp, `empeoro` desde −1 pp, con el valor ya redondeado. |
| Personas del mes y de la semana | Las activas con al menos un día laborable en el periodo, aunque no tengan ingresos (salen con `—`). |
| Celdas de la semana | `minutos` solo en tardanza y `motivo` solo en no aplica. El motivo va completo ("Vacaciones"); la pantalla lo abrevia ("Vac."). |
