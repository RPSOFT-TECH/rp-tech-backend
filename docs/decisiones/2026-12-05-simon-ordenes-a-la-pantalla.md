# Órdenes a la pantalla: lo que el documento no dice

**Fecha:** 5 de diciembre de 2026
**Tarea:** SIMON-S2-T07

`simon_orden` sigue la tarea T07, la sección **Permisos** y el **contrato v1**. Estos son los puntos que el documento no fijaba y cómo quedaron.

| Tema | Decisión |
|---|---|
| Anterior y siguiente | Recorren en círculo las vistas **activas** de esa pantalla, en su orden. Después de la última vuelve a la primera. |
| `ir_a` | La vista tiene que estar activa en esa pantalla; si no, error `22023`. |
| Pausa y navegación | Cambiar de vista con una pausa vigente mantiene la pausa. Solo `play` o el vencimiento la levantan. |
| Pausa vencida | La respuesta trae `en_pausa: false` y `pausa_hasta: null`, y la siguiente orden lo deja guardado. La TV también la considera levantada al leer un `pausa_hasta` pasado. |
| `vista` en `simon_ordenes` | Se guarda la vista resultante de cada orden, no solo la de `ir_a`. Sirve de historial. |
| Quién ordena | La pantalla, solo a la suya (origen `tv`). Superadmin, gerente y coordinador, a cualquiera de su empresa (origen `admin`), como dice la tabla de permisos. |
| Pantalla sin estado | Si falta su fila en `simon_pantalla_estado`, se crea con la primera vista. |
