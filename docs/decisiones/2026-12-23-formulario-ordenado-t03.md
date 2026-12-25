# RPT-S7-T03: formulario ordenado (registro del caso)

23 de diciembre de 2026

## Qué pedía el sprint

RPT-S7-T03, en «RP-TECH: Sprint 7, ajustes de la revisión del 18 de diciembre» (línea 23):

> Técnico, fecha y hora opcionales (hoy el sistema desplegado todavía exige el técnico); serie y fecha de instalación opcionales; cantidad de cabezales de 1 a 8; el bloque de pago solo con Facturado y la programación como sección opcional. La casilla "Soporte vigente" del cliente pasa a llamarse "Compra sus insumos con nosotros (garantía por insumos)" y, si está marcada, el caso sugiere ese modo.

Criterios de aceptación (línea 24):

1. Un caso se crea sin técnico, fecha ni hora y queda Abierto por programar.
2. Con Facturado y pago previo pendiente queda Abierto en espera, motivo Pago pendiente.
3. Una máquina con 8 cabezales se registra.
4. El formulario se revisa en 1366 × 768 sin crecer respecto del actual.

Y el Punto 5 (línea 65), que responde el coordinador:

> Garantía sugerida (T03): primero se sugiere la garantía del equipo. Si falta la fecha de instalación, el sistema avisa y decide la coordinadora.

## Qué se hizo

### Base de datos (`20261223100000_rpt_s7_t03_formulario_ordenado.sql`)

| Cambio | Detalle |
|---|---|
| Cabezales de 1 a 8 | Se reemplaza el check `in (1,2,3,4,6,8)` por `between 1 and 8` en `equipos` y en `modelos_equipo`. |
| Serie opcional | `equipos.numero_serie` deja de ser `not null` y la unicidad por empresa pasa a un índice parcial (`where numero_serie is not null`). |
| El modo dice si lleva pago | `modos_servicio.requiere_pago boolean`. El trigger `a_modos_servicio_requiere_pago` lo enciende para el modo que se llama "Facturado". |
| Pago del caso | `casos.pago_condicion` (`antes`, `al_terminar`, `despues`) y `casos.pago_monto_estimado numeric(12,2)`. El trigger `c_casos_validar_pago` los borra si el modo no lleva control de pago. |
| Aviso de fecha faltante | Nueva función `sugerir_modo_servicio_detalle(equipo)`, que devuelve el modo, si falta la fecha de instalación, si está en garantía y la antigüedad. `sugerir_modo_servicio(equipo)` sigue existiendo y devuelve lo mismo de antes, para no romper el trigger del caso ni las pruebas. |
| Buscadores con serie vacía | `_sugerir_vinculo` y `sugerir_vinculo` se reescriben para que la serie nula no deje un "S/N" colgado ni rompa el puntaje de similitud. |

La reversa está en `docs/reversa/20261223100000_rpt_s7_t03_formulario_ordenado.sql`.

### Web (`rp-tech-frontend`)

| Cambio | Dónde |
|---|---|
| Programación como sección opcional | `BloqueProgramar.tsx`: interruptor "Programar la visita ahora". Apagado, el caso se crea sin técnico, fecha ni hora y queda Abierto por programar. |
| Bloque de pago solo con Facturado | `BloquePago.tsx` (nuevo). Condición del pago y monto estimado. Solo se renderiza si el modo elegido tiene `requiere_pago`. |
| Serie y fecha de instalación opcionales | `lib/datos/clientes.ts`, `datos-simulados/acciones/altas.ts`, `datos-simulados/acciones/admin-clientes.ts`, `ModalEquipo.tsx`, `EditorEquipos.tsx`. |
| Cabezales de 1 a 8 | `ModalEquipo.tsx`, `EditorEquipos.tsx`, `catalogos-s4.ts`, `lib/datos/clientes.ts`, `datos-simulados/acciones/altas.ts`, `datos-simulados/acciones/admin-clientes.ts` y el tipo `CabezalCantidad`. |
| Renombre de la casilla | `ModalCliente.tsx`, `BloqueCliente.tsx` (2 textos), `ListaClientes.tsx`, `FichaCliente.tsx` (2 textos). |
| Aviso de la fecha faltante | `BloqueServicio.tsx` muestra el aviso junto al modo sugerido. La sugerencia llega de `sugerir_modo_servicio_detalle`. |
| Detalle del caso | `FichaDetalle.tsx` muestra el bloque de pago cuando el caso lo tiene. La serie vacía sale como "Sin serie" en la lista y en el selector de equipo. |

### Capa simulada (`src/lib/datos-simulados`)

- El modo se llama "Garantía por insumos" (antes "Garantía de soporte técnico"), igual que en la base desde el Sprint 4.
- La semilla marca `requiere_pago` en "Facturado".
- `sugerir_modo_servicio` devuelve `falta_fecha_instalacion` y avisa igual que la real.

## Decisiones que hubo que tomar

### 1. La serie sin serie: índice parcial, no valor centinela

La revisión proponía dos caminos: un valor centinela por equipo (p. ej. `SIN-SERIE-<uuid>`) o un índice único parcial. Se eligió el índice parcial porque:

- no inventa datos que después aparecen en los listados, en el PDF y en el historial;
- la reversa es simple;
- el único costo es que la consulta de equipos sin serie hay que filtrarla a mano, que es lo que ya se hace.

Con esto, un cliente puede tener varias máquinas sin serie: la unicidad solo se exige cuando la serie existe.

### 2. El bloque de pago se decidió con una bandera, no por nombre

Comparar el nombre del modo ("Facturado") desde el formulario es frágil: el Gerente puede renombrar el catálogo. Por eso el modo lleva `requiere_pago`, y un trigger la enciende siempre que el nombre sea "Facturado". Si el Gerente renombra "Facturado" a otra cosa, la bandera se queda como estaba; si el nombre vuelve a ser "Facturado", se vuelve a encender.

### 3. El aviso de la fecha faltante va en la sugerencia, no bloquea nada

El Punto 5 pide que el sistema avise y que decida la coordinadora. La sugerencia no bloquea el guardado: el caso se registra igual y, si la coordinadora cambia el modo, la base ya exige el motivo del cambio (`casos_motivo_cambio_modo`).

## Lo que NO se hizo (y por qué)

- **El registro de pagos y el estado (Pendiente, Parcial, Pagado).** Son del T02. T03 solo deja el sitio: la condición y el monto estimado que escribe la coordinadora al registrar el caso. La lista "Pagos pendientes" es del T02.
- **El motivo "Pago pendiente" y el paso a "Abierto en espera".** Ya existe desde el T01 (la función `cambiar_estado_caso` y el motivo en `motivos_espera`). T03 no lo vuelve a crear.
- **El técnico obligatorio.** El sprint dice que hoy el sistema desplegado lo exige, pero en este código el técnico ya era opcional en el formulario (`NuevoCasoView.tsx` solo pedía fecha y hora si había técnico) y en la base (el técnico vive en `reportes`, y `casos` nunca tuvo columna de técnico). La premisa del sprint no correspondía a este código. Lo que sí hacía falta era la sección opcional, y eso sí se hizo.

### 4. La serie vacía en los buscadores de vínculos

`_sugerir_vinculo` y `sugerir_vinculo` armaban la etiqueta con `'S/N ' || e.numero_serie`, que con la serie nula dejaba un "S/N" colgado; además `normalizar_texto` es `strict`, así que `similarity(null, ...)` devolvía null y el puntaje se caía. La migración reescribe las dos funciones con el mismo cuerpo, pero con la serie envuelta en `coalesce` y el "S/N" solo cuando la serie existe.

## Lo que falta o hay que revisar

1. **Criterio de aceptación 2.** "Con Facturado y pago previo pendiente queda Abierto en espera, motivo Pago pendiente" es del T02: depende del registro de pagos. T03 deja guardada la condición "antes del servicio"; el paso a espera lo hará T02.
2. **El alto del formulario a 1366 × 768.** No se midió con capturas: falta la revisión visual de que el bloque de pago no empuje el formulario. La programación apagada ocupa una fila menos que antes, así que el margen debería alcanzar, pero hay que mirarlo.
3. **La serie vacía en el PDF.** El PDF del reporte ya usa `eq.numero_serie ? ' · ' + serie : ''`, así que no rompe. Falta revisarlo con una máquina sin serie.
4. **El resumen del PDF que se manda por WhatsApp.** Dice `serie ${c.equipos?.numero_serie ?? ""}`, así que con la serie vacía queda "serie " sin nada. No rompe, pero se puede limpiar.
5. **La serie vacía en el histórico.** `historial_unificado` concatena modelo y serie con `concat_ws`, que ya omite los nulos: queda solo el modelo. La web arma `"S/N " + serie` solo si hay serie. No se probó con datos reales.
6. **El importador de CSV.** Con serie vacía cada importación vuelve a crear el equipo, porque el `upsert` se hace por serie. Hay que documentarlo para quien use el importador.
7. **La simulación.** La serie vacía y la fecha de instalación vacía funcionan en la capa simulada, pero no se probaron las dos capas contra la misma base en un caso real.

## Pruebas

- `supabase/tests/database/formulario_t03.test.sql`: 37 aserciones nuevas (cabezales, serie opcional, unicidad, `requiere_pago`, pago del caso, caso sin visita, aviso de la fecha, triggers).
- `supabase/tests/database/clientes_equipos.test.sql`: se actualizó la prueba que rechazaba 5 cabezales; ahora rechaza 9.
- Frontend: `tsc --noEmit`, `eslint` (0 errores; 3 warnings preexistentes) y `next build` en verde.

## Fuentes

- «RP-TECH: Sprint 7, ajustes de la revisión del 18 de diciembre» (T03 en la línea 23, criterios en la línea 24, Punto 5 en la línea 65).
- `docs/decisiones/2026-12-22-sprint-7-puntos-por-cerrar.md` (punto 5).
- Informe de revisión de RPT-S7-T03 (carpeta Informes).
