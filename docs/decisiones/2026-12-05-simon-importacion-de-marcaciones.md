# Importación de marcaciones: lo que el documento no dice

**Fecha:** 5 de diciembre de 2026
**Tarea:** SIMON-S2-T06

`asistencia_importar_marcaciones` sigue la tarea T06, la sección **Marcaciones** del ajuste del 4 de diciembre y el **contrato v1**. Estos son los puntos que el documento no fijaba y cómo quedaron.

| Tema | Decisión |
|---|---|
| Quién lee el archivo | El administrador (T15) lee el CSV o XLSX y envía las filas ya separadas. La base no recibe el archivo. |
| Formato de cada fila | `fecha` AAAA-MM-DD y `hora` HH:MM o HH:MM:SS. El administrador convierte otros formatos antes de enviar. |
| Filas con error | No detienen el lote. Se informan con su número (desde 1) y el motivo: falta el código, fecha u hora inválida, fecha posterior a hoy, o la fila no tiene el formato esperado. |
| Repetidas | Las filas válidas que no se guardaron porque ya existían, sea de antes (manual, agente o importación anterior) o repetidas dentro del mismo archivo. |
| Persona nueva | Se crea "por revisar" con `nombre_huellero` tal cual y un nombre sugerido: "APELLIDOS/NOMBRES" pasa a "Nombres Apellidos", con mayúscula inicial y sin "/". Si no hay nombre, "Código 12". El nombre corto es la primera palabra. |
| Código de una persona inactiva | La marcación se guarda para esa persona; no se crea otra. |
| Importar dos veces | Cada llamada registra su lote en `asistencia_importaciones`, aunque no agregue marcaciones. |
| Tamaño | Hasta 10 000 filas por llamada (unos 3 s en local), lejos del límite de 8 s de las llamadas de usuario en Supabase. Un archivo más grande se envía en partes. |
| Quién importa | Superadmin, gerente y coordinador. |
