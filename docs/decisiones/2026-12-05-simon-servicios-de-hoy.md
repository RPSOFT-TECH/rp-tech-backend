# Servicios de hoy: lo que el documento no dice

**Fecha:** 5 de diciembre de 2026
**Tarea:** SIMON-S2-T04

`simon_vista_programacion` sigue las secciones **1. Servicios de hoy** y **Contrato de las vistas (v1)**. Estos son los puntos que el documento no fijaba y cómo quedaron.

| Tema | Decisión |
|---|---|
| Atención (`visita`, `remoto`, `local`) | Sale de la modalidad del caso: `remoto` si es remota, `local` si es "En nuestro local" y `visita` en cualquier otro caso. |
| Fecha de un caso sin visita | La fecha de creación del caso, en Lima. |
| Hora de los casos en espera | Va vacía, como la de los sin técnico, porque el documento los ordena "sin hora, por fecha". |
| Servicio manual sin técnico | Se muestra como `sin_tecnico` si está programado, de cualquier fecha, igual que un caso por programar. |
| Desempate del orden | Después de hora y fecha, por cliente y número de orden, para que la lista no cambie entre llamadas. |
| Cliente | Se entrega la razón social completa, como en el ejemplo del contrato. Quitar "S.A.C.", "S.R.L." y similares lo hace la pantalla al mostrarla. |
| Nombre corto del técnico | El de su ficha en `asistencia_personas`. Si no tiene ficha, el primer nombre de su perfil. |
| Acompañante | `acompanante_id` de la visita y, si no hay, el técnico adjunto. No se muestra en esta versión, pero viaja en los datos. |
| Por llamar | Cuenta los casos atendidos de RP-TECH y los manuales con posventa pendiente, de cualquier fecha, según la fuente configurada. |
| Prioridad de RP-TECH | Siempre `normal`, hasta que se decida ese campo. |
| Quién la llama | La pantalla dueña del código y quien lee el módulo (vista previa del administrador). Una pantalla que no existe da el error `P0002`. |
