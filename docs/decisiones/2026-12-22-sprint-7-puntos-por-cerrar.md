# RP-TECH Sprint 7: incongruencias y cómo funcionaría la app

22 de diciembre de 2026

## Para qué sirve este documento

Explica los 17 puntos del Sprint 7 que faltan cerrar: qué pide el sprint, qué hace la app hoy, por qué no encajan y cómo se vería en el trabajo diario si se acepta la propuesta del equipo. Usa la misma numeración que el informe «puntos por precisar», que es donde el cliente responde.

Las propuestas todavía no están aprobadas. Solo el T01 (puntos 1 y 2) está programado, en una copia local y en una rama de prueba. Nada de esto está en producción.

## Por qué existen estas incongruencias

El sprint salió de una revisión hecha el 18 de diciembre sobre el sistema desplegado. Hay cuatro causas:

- **Vacío:** el sprint no dice qué hacer en una situación que sí ocurre.
- **Choque con la app:** pide algo contrario a lo que el sistema ya hace.
- **Choque interno:** dos partes del sprint no se pueden cumplir a la vez.
- **Límite técnico:** una página web no puede garantizar lo que se pide.

| N.º | Tarea | Tema | Tipo | Quién decide | Se necesita para |
| --- | --- | --- | --- | --- | --- |
| 1 | T01 | Qué casos son «En curso» | Vacío | Coordinación | 23 dic |
| 2 | T01 | La espera borra la visita | Vacío | Coordinación | 23 dic |
| 3 | T02 | Pago sin monto | Choque interno | Cliente | 23 dic |
| 4 | T02 | Pago previo y programación | Vacío y choque con la app | Cliente | 23 dic |
| 5 | T03 | Qué garantía se sugiere | Vacío | Coordinación | 23 dic |
| 6 | T04 | «En camino» sin viaje | Vacío | Coordinación | 23 dic |
| 7 | T05 | Fotos solo de cámara | Límite técnico | Cliente | 30 dic |
| 8 | T05 | Fotos en servicio remoto | Choque con la app | Coordinación | 30 dic |
| 9 | T06 | Rangos de voltaje | Vacío | Técnico jefe | 30 dic |
| 10 | T07 | Repuestos sin stock | Choque con la app | Cliente | 30 dic |
| 11 | T08 | Resultado final | Vacío | Coordinación | 30 dic |
| 12 | T08 | «¿Qué se requiere?» | Vacío | Coordinación | 30 dic |
| 13 | T06, T08 | Medio de los avisos | Vacío | Coordinación | 30 dic |
| 14 | T09, T12 | PDF antes de firmar | Choque interno | Cliente | 5 ene |
| 15 | T10 | Firma en servicio remoto | Vacío | Cliente | 5 ene |
| 16 | T10 | Nadie firma | Vacío | Cliente | 5 ene |
| 17 | T12 | Vencimiento del enlace | Vacío | Cliente | 5 ene |

«Quién decide» es una sugerencia del equipo.

## Entrega 1, 23 de diciembre: registro del caso

### 1. Qué casos son «En curso» (T01)

- **Qué pide el sprint:** cuatro estados. «Abierto en curso» significa «hay una visita en atención en este momento».
- **Qué hace la app hoy:** el estado cambia solo con cada acción: Sin técnico, Programado, Atendiendo, En espera, Terminado y Cerrado.
- **Por qué no encaja:** con esa definición, tres situaciones se quedan sin estado:
  - la visita está programada para otro día;
  - el técnico cerró su reporte como Pendiente y falta otra visita;
  - el caso está atendido y espera la posventa.
- **Cómo funcionaría:**
  1. El martes se crea el caso sin técnico: **Abierto por programar**.
  2. La coordinadora programa la visita para el viernes: **Abierto en curso**. Debajo del técnico se lee «Programado».
  3. El viernes el técnico llega: sigue **Abierto en curso** y se lee «Atendiendo».
  4. El técnico cierra su reporte como Resuelto: sigue **Abierto en curso** y se lee «Terminado».
  5. La coordinadora llama y el cliente está conforme: **Cerrado**.
- **Por cerrar:** ¿«En curso» es todo caso ya en marcha, o solo cuando el técnico está atendiendo? Si es lo segundo, ¿qué estado llevan las otras tres situaciones?

### 2. Poner en espera borra la visita (T01)

- **Qué pide el sprint:** la coordinadora puede pasar el caso a espera, con un motivo, desde la lista o el detalle.
- **Qué hace la app hoy:** si hay una visita programada que no empezó, la elimina junto con su fecha y su técnico. Comprobado en local: el caso pasó de 1 visita a 0.
- **Por qué no encaja:** el sprint no menciona esa consecuencia, y ahora el cambio estará a un clic en la tabla. Es fácil perder una visita sin querer.
- **Cómo funcionaría:**
  1. El caso tiene visita el viernes. La coordinadora elige «Abierto en espera».
  2. La ventana avisa que esa visita se quitará y pide el motivo.
  3. Si confirma, la visita se quita y el caso queda en espera. Si cancela, no cambia nada.
  4. Cuando llega el repuesto, programa la visita de nuevo.
- **Por cerrar:** ¿se mantiene así, con el aviso, o la visita debe conservarse?

### 3. Pago sin monto (T02)

- **Qué pide el sprint:** el monto estimado es opcional y el estado del pago (Pendiente, Parcial o Pagado) se calcula con los pagos registrados.
- **Qué hace la app hoy:** no registra pagos. Es una función nueva.
- **Por qué no encaja:** para saber si un pago es parcial o total hay que compararlo con un monto. Si el monto falta, el cálculo no es posible.
- **Cómo funcionaría:**
  1. Se crea un caso Facturado sin monto. El pago figura como **Pendiente**.
  2. El cliente paga S/ 300. El pago se registra, pero sigue **Pendiente** porque no se conoce el total.
  3. La coordinadora escribe el monto final, S/ 500. Pasa a **Parcial**.
  4. El cliente paga S/ 200 más. Pasa a **Pagado**.
- **Por cerrar:** ¿se acepta que quede Pendiente mientras no haya monto, o el monto debe ser obligatorio al registrar el primer pago?

### 4. Pago previo y programación (T02)

- **Qué pide el sprint:** si el pago es previo y está pendiente, el caso queda «Abierto en espera» con el motivo «Pago pendiente».
- **Qué hace la app hoy:** un caso en espera no puede tener una visita programada. Al ponerlo en espera se quita la visita, y al programar una visita sale de la espera.
- **Por qué no encaja:** el sprint no dice si se puede reservar la fecha antes del pago. Si se permite, choca con la app: el caso tendría que estar en espera y programado a la vez.
- **Cómo funcionaría:**
  1. Se crea un caso Facturado con pago previo: **Abierto en espera · Pago pendiente**.
  2. Si la coordinadora quiere reservar el viernes, la app avisa que el pago está pendiente y la deja continuar.
  3. Al programar, el caso pasa a **Abierto en curso**. El pago sigue apareciendo en «Pagos pendientes».
  4. Si no reservó y el cliente paga, la app le avisa y ella cambia el estado.
- **Por cerrar:** ¿se puede programar antes de cobrar? Si se programa, ¿el caso debe seguir mostrando «en espera por pago»? ¿Al pagar sale solo de la espera o lo cambia la coordinadora?

### 5. Qué garantía se sugiere (T03)

- **Qué pide el sprint:** si el cliente tiene marcada la casilla «Compra sus insumos con nosotros», el caso sugiere garantía por insumos. La fecha de instalación pasa a ser opcional.
- **Qué hace la app hoy:** revisa primero la fecha de instalación. Si la máquina está en plazo, sugiere garantía del equipo; si no, mira la casilla del cliente; si tampoco, sugiere Facturado.
- **Por qué no encaja:** una máquina puede cumplir las dos garantías y el sprint no dice cuál va primero. Además, sin fecha la app no puede saber si sigue en garantía. Comprobado en local: la misma máquina recibe otra sugerencia si le falta la fecha.
- **Cómo funcionaría:**
  1. Máquina instalada hace 30 días y cliente que compra insumos: sugiere **Garantía del equipo**.
  2. Máquina antigua y cliente que compra insumos: sugiere **Garantía por insumos**.
  3. Máquina sin fecha: sugiere según el cliente y avisa «Falta la fecha de instalación, revisa si está en garantía».
  4. La coordinadora siempre decide.
- **Por cerrar:** ¿la garantía del equipo va primero? ¿Se acepta el aviso cuando falta la fecha?

### 6. «En camino» sin viaje (T04)

- **Qué pide el sprint:** un botón «En camino» en Mis servicios, junto a «Llegué». La pantalla de TV muestra esa situación.
- **Qué hace la app hoy:** no tiene ese botón. Distingue tres modalidades: en el local del cliente, en nuestro local y remoto.
- **Por qué no encaja:** en un servicio remoto o en el local de la empresa el técnico no viaja. El sprint no los exceptúa.
- **Cómo funcionaría:**
  1. Visita al local del cliente: el técnico pulsa «En camino», luego «Llegué». La TV muestra En camino y después Atendiendo.
  2. Servicio remoto o en nuestro local: el botón no aparece y pasa directo de Programado a Atendiendo.
- **Por cerrar:** ¿el botón aparece solo en visitas al local del cliente?

## Entrega 2, 30 de diciembre: reporte del técnico

### 7. Fotos solo de cámara (T05)

- **Qué pide el sprint:** en un celular real no se puede adjuntar una foto de la galería.
- **Qué hace la app hoy:** tiene dos botones, uno para la cámara y otro para la galería, y acepta fotos de cualquier fecha.
- **Por qué no encaja:** quitar el botón de galería es fácil, pero no alcanza. RP-TECH es una página web: puede pedir la cámara, pero es el celular quien decide si ofrece también la galería. No se puede garantizar en todos los modelos.
- **Cómo funcionaría:**
  1. El botón de galería ya no está. El técnico pulsa «Tomar foto» y se abre la cámara.
  2. Si su celular le deja elegir una foto antigua, la app revisa la fecha y la rechaza si tiene más de 10 minutos.
  3. Una foto de galería tomada hace menos de 10 minutos sí podría pasar.
- **Por cerrar:** ¿basta con cámara más revisión de la fecha? El bloqueo total necesitaría una aplicación instalada.

### 8. Fotos en servicio remoto (T05)

- **Qué pide el sprint:** las fotos de Ingreso y Salida son obligatorias.
- **Qué hace la app hoy:** las exige en los servicios presenciales, pero no en los remotos.
- **Por qué no encaja:** aplicado sin excepción, un servicio resuelto por teléfono no se podría cerrar, porque nadie fue al local.
- **Cómo funcionaría:**
  1. Servicio presencial: sin foto de Ingreso y de Salida no se cierra.
  2. Servicio remoto: las fotos son opcionales y el reporte se cierra sin ellas.
- **Por cerrar:** ¿se mantiene la excepción para los remotos?

### 9. Rangos de voltaje (T06)

- **Qué pide el sprint:** un mensaje según la medición. Precaución de 198 a 208 V, normal de 209 a 231 V y precaución de 232 a 242 V.
- **Qué hace la app hoy:** guarda los tres voltajes, sin alertas.
- **Por qué no encaja:** 208.5 V y 231.5 V no caen en ningún rango. Tampoco se define qué es «cerca de 0 V» ni cuánto puede alejarse una fase de los 127 V.
- **Cómo funcionaría:** con límites sin huecos, por ejemplo «normal desde 209 V; precaución desde 198 V hasta menos de 209 V»:
  1. El técnico escribe 208.5 V y ve «Recomendar estabilizador».
  2. Escribe 190 V y ve en rojo «No operar sin estabilizador; riesgo de daño».
  3. La alerta queda en el reporte, sale en el PDF y avisa a la coordinadora.
- **Por cerrar:** el técnico jefe confirma los límites exactos, qué es «cerca de 0 V» y la tolerancia de los 127 V. El ejemplo de arriba es solo una forma de cerrar el hueco.

### 10. Repuestos sin stock (T07)

- **Qué pide el sprint:** repuestos en texto libre, «sin stock por ahora».
- **Qué hace la app hoy:** desde el 19 de diciembre tiene inventario. Al cerrar un reporte descuenta los repuestos de venta y garantía, y el stock puede quedar negativo. Comprobado en local: pasó de 0 a -2.
- **Por qué no encaja:** son dos decisiones opuestas con un día de diferencia. Además, un repuesto escrito como texto libre no se puede relacionar con seguridad con un producto del inventario.
- **Cómo funcionaría:**
  1. El técnico escribe «main» y la app sugiere nombres ya usados por otros técnicos.
  2. Elige uno o escribe uno nuevo, con su cantidad.
  3. Al cerrar, el stock no cambia. El inventario y sus movimientos se conservan, pero solo se modifican a mano.
- **Por cerrar:** ¿se deja de descontar el stock al cerrar el reporte? ¿Quién usa hoy el inventario?

### 11. Resultado final (T08)

- **Qué pide el sprint:** Resuelto, Parcial o Pendiente queda como anotación del técnico. El resultado final lo registra la coordinadora en la posventa.
- **Qué hace la app hoy:** en la posventa solo se elige Conforme o No conforme. Conforme cierra el caso; No conforme lo devuelve para programar otra visita.
- **Por qué no encaja:** no se dice qué opciones tiene el resultado final. «¿Se arregló?» y «¿el cliente está conforme?» son preguntas distintas.
- **Cómo funcionaría:**
  1. El técnico marca Parcial.
  2. La coordinadora llama y registra dos datos: resultado final **Resuelto** y cliente **Conforme**.
  3. El caso se cierra. En el historial quedan la anotación del técnico y el resultado final.
- **Por cerrar:** ¿se registran los dos datos? ¿Un caso Parcial con cliente Conforme se puede cerrar?

### 12. «¿Qué se requiere?» (T08)

- **Qué pide el sprint:** quitar el campo «¿Qué limitación queda?».
- **Qué hace la app hoy:** tiene dos preguntas parecidas. Si el resultado es Parcial pide la limitación; si es Pendiente pide qué se requiere. Las dos son obligatorias.
- **Por qué no encaja:** el sprint solo menciona la primera. Si se quitan las dos, nadie anota qué falta para terminar.
- **Cómo funcionaría:**
  1. Resultado Parcial: no pide nada más.
  2. Resultado Pendiente: pide «¿Qué se requiere?» y el técnico escribe «Cabezal nuevo».
  3. La coordinadora lo ve en el caso y consigue la pieza antes de programar.
- **Por cerrar:** ¿se mantiene «¿Qué se requiere?» cuando el resultado es Pendiente?

### 13. Medio de los avisos (T06 y T08)

- **Qué pide el sprint:** avisar a la coordinadora si hay una alerta de voltaje o una causa que puede anular la garantía.
- **Qué hace la app hoy:** no envía estos avisos.
- **Por qué no encaja:** no se dice por dónde llegan. Dentro del sistema, por correo y por WhatsApp son trabajos distintos.
- **Cómo funcionaría:**
  1. El técnico mide 190 V.
  2. A la coordinadora le aparece un aviso dentro de RP-TECH, con el número del caso.
  3. El caso queda marcado con la alerta, aunque ella no haya visto el aviso en el momento.
- **Por cerrar:** ¿basta con el aviso dentro del sistema?

## Entrega 3, 5 de enero: cierre, firma y envío

### 14. PDF antes de firmar (T09 y T12)

- **Qué pide el sprint:** el cliente recibe en su WhatsApp el PDF preliminar, para leerlo antes de firmar, y también el final.
- **Qué hace la app hoy:** genera el PDF al cerrar el reporte y puede enviarlo por correo. No existe el PDF preliminar.
- **Por qué no encaja:** el botón «Enviar por WhatsApp» aparece después de cerrar, para cerrar hace falta la firma y el preliminar es para antes de firmar. Con un solo botón al final, el preliminar no se puede enviar.
- **Cómo funcionaría:**
  1. El técnico termina el reporte y genera el PDF, marcado como «Preliminar».
  2. Lo muestra en su celular o lo envía por WhatsApp.
  3. El cliente lo lee y firma.
  4. El técnico cierra el reporte y envía el PDF final por WhatsApp.
- **Por cerrar:** ¿el preliminar también se envía por WhatsApp, o basta con mostrarlo en el celular del técnico?

### 15. Firma en servicio remoto (T10)

- **Qué pide el sprint:** al menos una firma es obligatoria: del operador, del cliente o de ambos.
- **Qué hace la app hoy:** en presencial exige las dos firmas. En remoto el cliente puede firmar desde un enlace que dura 48 horas, y al firmar se cierra el reporte.
- **Por qué no encaja:** el sprint describe la firma en la pantalla del técnico y no menciona el enlace. Sin él, un cliente en otra ciudad no podría firmar.
- **Cómo funcionaría:**
  1. Presencial: el técnico elige quién firma y esa persona firma en su celular.
  2. Remoto: el técnico envía el enlace, el cliente firma desde donde esté y el reporte se cierra.
  3. Si el enlace vence, el técnico genera otro.
- **Por cerrar:** ¿se mantiene la firma por enlace en los servicios remotos?

### 16. Nadie firma (T10)

- **Qué pide el sprint:** sin ninguna firma, el botón dice qué falta y el reporte no se cierra.
- **Qué hace la app hoy:** tampoco cierra un reporte presencial sin firmas.
- **Por qué no encaja:** no hay salida si el encargado se fue o el operador no quiere firmar. El reporte queda abierto y el caso no llega a la posventa.
- **Cómo funcionaría:**
  1. El técnico intenta cerrar y la app dice «Falta la firma».
  2. El reporte queda abierto hasta conseguir una.
  3. Si el cliente aprueba una excepción, podría cerrarse anotando el motivo por el que no se firmó.
- **Por cerrar:** ¿existe alguna excepción? Si existe, ¿quién la autoriza?

### 17. Vencimiento del enlace (T12)

- **Qué pide el sprint:** enviar por WhatsApp un enlace al PDF, «con vencimiento», al número del contacto del caso.
- **Qué hace la app hoy:** no envía el reporte por WhatsApp.
- **Por qué no encaja:** no se dice cuánto dura el enlace ni qué hacer si ese número no tiene WhatsApp. Si dura poco, el cliente no llega a abrirlo; si dura mucho, el documento queda expuesto más tiempo.
- **Cómo funcionaría:**
  1. El técnico pulsa «Enviar por WhatsApp» y se abre el chat del contacto con el enlace.
  2. Si ese número no tiene WhatsApp, escribe otro.
  3. El enlace funciona 7 días. Después, la coordinadora puede enviar uno nuevo.
- **Por cerrar:** ¿7 días está bien? ¿Quién puede enviar un enlace nuevo?

## Puntos que dependen entre sí

Conviene decidirlos juntos, porque la respuesta de uno cambia el otro:

- **1, 2 y 4:** si un caso puede estar en espera por pago y con visita programada a la vez, hay que cambiar lo ya programado en el T01.
- **3 y 4:** sin monto, el pago nunca llega a Pagado y un caso con pago previo podría quedarse en espera.
- **11 y 12:** los dos definen qué anota el técnico y qué registra la coordinadora.
- **14, 15 y 16:** los tres definen el orden entre leer, firmar y cerrar.

## Qué pasa si no se responde a tiempo

El equipo puede avanzar con las propuestas, en local y con datos ficticios. Lo que no conviene es pasarlas a producción sin respuesta, sobre todo los puntos 1, 3 y 10: afectan los casos existentes, los cobros y el inventario.

## Fuentes

- «RP-TECH: Sprint 7, ajustes de la revisión del 18 de diciembre».
- Código de `rp-tech-backend` y `rp-tech-frontend`, revisado el 22 de diciembre de 2026.
- «Comprobado en local» quiere decir que se reprodujo en una copia del sistema con datos ficticios. Lo demás sale de leer el sprint y el código.
