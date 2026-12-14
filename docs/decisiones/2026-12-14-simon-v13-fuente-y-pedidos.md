# SIMON v1.3: fuente por despliegue y pedidos del equipo de SIMON

**Fecha:** 14 de diciembre de 2026

## Contexto

La empresa ya usa SIMON con servicios cargados a mano. Mientras RP-TECH se completa, se pidió que SIMON siga así y que otro despliegue de la misma app muestre solo lo que se registra en RP-TECH, para probarlo. Hoy los dos leerían la misma `simon_configuracion.fuente_servicios` (`ambas`) y verían lo mismo. Además, el equipo de SIMON pidió cambios a sus tablas para dejar de recortar funciones en el front.

## Decisiones

- **Fuente por despliegue:** `simon_vista_programacion` recibe `p_fuente` opcional, que manda sobre la de la empresa. Cada despliegue la fija con una variable de entorno. Se eligió un parámetro y no una columna por pantalla porque los dos despliegues usan la misma pantalla (`TV-SALA-01`).
- **Próximos:** la vista devuelve también las visitas programadas de otros días (RP-TECH) y los manuales con fecha futura o sin fecha, al final de la lista. Sin esto, la vista "Próximos servicios" del despliegue de prueba quedaría vacía. No cambian los indicadores ni el orden de los de hoy.
- **Pedidos de SIMON** (`tablas-rptech-para-simon.md` del repositorio de SIMON):
  - `simon_servicios_manuales.fecha` deja de ser obligatoria (por agendar) y se agrega `ciudad_id`. Se eligió la ciudad del catálogo y no un texto libre, porque lo que existe en una lista se elige.
  - `simon_metas` deja de ser una por mes y suma título, estado, visible, fecha límite e imagen. `titulo` y `estado` tienen valor por defecto para que el front actual siga guardando sin cambios.
  - `simon_configuracion` suma las semanas fijadas de la TV (por su lunes) y el enlace de vista previa.
  - `simon_actividades` acepta `iniciado` y `cancelado`.
  - El ranking queda fuera: falta acordar cómo se calculan los puntos.
- Estos son los únicos cambios a restricciones existentes: se aflojan (`fecha` opcional, sin único por mes y más estados) y no borran ni cambian datos. En producción no había metas, actividades ni servicios sin fecha el 14 de diciembre.

## Orden de despliegue

1. Esta migración (el front actual sigue funcionando: `p_fuente` es opcional y los campos nuevos tienen valor por defecto).
2. El front de SIMON con la variable de fuente y el manejo de varias metas por mes. **Hasta que el front deje de leer una sola meta por mes, no cargar una segunda meta en el mismo mes**: la lectura actual (`maybeSingle`) fallaría.
