# Estado del caso (RPT-S7-T01)

**Fecha:** 22 de diciembre de 2026

**Estado:** propuesta, por revisar. No está en `main` ni en producción.

La parte de la web está en la rama `feature/RPT-S7-T01-estado-caso` de `rp-tech-frontend`.

## En breve

- **Antes:** el sistema calculaba el estado del caso según lo que pasaba con la visita. La coordinadora no podía elegirlo.
- **Ahora:** la coordinadora lo elige, desde la lista o desde el detalle, entre cuatro: Abierto por programar, Abierto en curso, Abierto en espera (con motivo) y Cerrado. Cada cambio queda en el historial.
- Lo que hace el técnico se sigue viendo aparte, debajo de su nombre, como situación de la visita.

## Qué cambia

| Momento del caso | Antes | Sprint 7 | Esta propuesta (situación de la visita) |
| --- | --- | --- | --- |
| Creado, sin técnico ni fecha | Sin técnico | Abierto por programar | Abierto por programar |
| Visita programada para otro día | Programado | No lo dice | Abierto en curso (Programado) |
| Técnico atendiendo | Atendiendo | Abierto en curso | Abierto en curso (Atendiendo) |
| Falta repuesto, cotización, respuesta o pago | En espera | Abierto en espera, con motivo | Abierto en espera, con motivo |
| Reporte Pendiente, falta otra visita | Sin técnico | No lo dice | Abierto en curso (Falta programar otra visita) |
| Atendido, falta la posventa | Terminado | No lo dice | Abierto en curso (Terminado) |
| Posventa conforme | Cerrado | Cerrado | Cerrado |

## Qué no precisaba el sprint y qué se decidió

Son decisiones del equipo para poder avanzar. Coordinación todavía no las aprueba.

| Lo que faltaba precisar | Lo que se decidió |
| --- | --- |
| Qué pasa con el estado automático anterior | Se conserva como situación de la visita |
| Qué estado lleva un caso con visita para otro día, con otra visita por programar o a la espera de la posventa | Abierto en curso, con la situación al lado |
| Si el técnico cambia el estado del caso | No, solo la situación de la visita |
| Si se puede cerrar directamente | No, primero se registra la posventa |
| Si Anulado es un quinto estado | No, va aparte |
| Qué pasa con la visita al poner el caso en espera | Si no empezó, se quita, y la pantalla lo avisa antes |
| Dónde se filtra por estado | En la columna Estado. Las casillas de arriba siguen mostrando la situación de la visita, salvo En espera, que usa el estado del caso |

El detalle de cada punto está en `docs/decisiones/2026-12-22-sprint-7-puntos-por-cerrar.md`.

## Decisiones

- El caso tiene un estado que elige la coordinadora, en `casos.estado_caso`: Abierto por programar, Abierto en curso, Abierto en espera (con motivo obligatorio) o Cerrado.
- `casos.estado` no cambia: es la situación automática de la visita (Sin técnico, Programado, Atendiendo, Terminado…). SIMON la sigue leyendo igual. En la web se ve debajo del nombre del técnico.
- Las acciones del técnico (llegada y cierre del reporte) no cambian el estado del caso. Las de la coordinadora sí: programar lo pasa a en curso; la posventa conforme lo cierra; la no conforme y la reapertura lo dejan por programar.
- Para cerrar se registra la posventa. Quien fue técnico del caso no la registra, como hasta ahora.
- Anulado va aparte de los cuatro estados y se sigue leyendo de `casos.estado`.
- Nuevo motivo de espera en todas las empresas: Pago pendiente. El motivo del caso sigue en `casos.motivo_espera_id`; no se agrega otra llave a `motivos_espera` porque la consulta del frontend publicado sería ambigua y la lista de casos no cargaría.
- Poner en espera un caso con una visita que no empezó quita esa visita, como hasta ahora. La pantalla lo avisa antes.
- Cada cambio queda en `historial_estado_caso` con quién, cuándo y motivo. Nadie lo escribe ni lo borra directamente.
- Los casos existentes toman el estado de su situación, sin pasar por el historial porque no es una decisión de nadie.

## Por confirmar con Coordinación

El Sprint 7 define En curso como "hay una visita en atención en este momento". Con esa definición, tres situaciones quedan sin estado. Por ahora las tres van en Abierto en curso:

1. La visita está programada para otro día.
2. El técnico cerró su reporte como Pendiente y hace falta otra visita. Los casos que ya estaban así antes de la migración quedan en Abierto por programar, porque su situación es Sin técnico; hay que unificar los dos según lo que se decida.
3. El caso está atendido y espera la posventa.

Si se elige otra regla, cambian `casos_seguir_estado_caso()` y la carga inicial de esta migración. Hay que decidirlo antes de integrarla, porque una migración integrada ya no se edita.

## Cómo revisarlo en local

1. Cambiar a la rama `feature/RPT-S7-T01-estado-caso` en los dos repositorios.
2. En `rp-tech-backend`: `npx supabase start` y `npx supabase db reset`. Esto borra los datos de la base local y carga los de prueba.
3. Pruebas: `npx supabase test db`.
4. En `rp-tech-frontend`, con `.env.local` apuntando a la base local: `npm run dev`.
5. Si ya había una sesión abierta en el navegador, salir y volver a entrar: el reset crea de nuevo los usuarios.
6. Entrar como coordinadora de prueba y cambiar el estado de un caso desde la tabla. Después, entrar como gerente: solo debe ver el estado.

La web de esta rama necesita la migración. Contra una base sin ella, el estado sale vacío y no se puede cambiar. Por eso, a producción pasa primero la base.

## Qué se probó

- Base: 1128 pruebas pgTAP aprobadas, 47 de ellas nuevas (`estado_caso.test.sql`). La reversa se ensayó en local.
- Web: `tsc` sin errores, `eslint` sin errores nuevos y `next build` correcto.
- En el navegador, con datos ficticios, a 1366×768 y 360×800: cambio de estado, espera con motivo, filtro, cierre con posventa e historial.
- Desde el detalle del caso, a 1366×768:
  - pasar de por programar a en curso;
  - poner en espera un caso con visita: avisa que la visita se quita, exige el motivo y, al cancelar, no cambia nada;
  - cerrar antes de tiempo: no deja y explica por qué;
  - cerrar un caso atendido con posventa conforme: queda Cerrado y ya no se puede cambiar.
- El aviso de otra visita, en un caso atendido, aparece. Se probó cancelar, no confirmar.

## Qué falta

- La respuesta de Coordinación sobre En curso.
- Probar a mano la descarga del Excel, un caso creado desde el formulario sin técnico ni fecha, y confirmar el aviso de otra visita.
- Detalle visual: al cancelar una ventana, se encoge un instante antes de cerrarse. No afecta los datos.
- El pull request de cada repositorio, su revisión y el informe en `docs/entregas/`.
