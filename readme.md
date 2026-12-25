# rp-tech-backend

Base de datos de **RP-TECH**, el sistema de órdenes de servicio técnico para maquinaria de impresión textil.

Este repositorio contiene **solo la base de datos en Supabase**: tablas, reglas de negocio, permisos (RLS), datos de prueba e importación. No hay API propia: el frontend (`rp-tech-frontend`) se conecta directo a Supabase y la base decide qué se permite.

---

## Requisitos

Instala esto antes de empezar:

- [Git](https://git-scm.com/)
- [Node.js](https://nodejs.org/) 20 o superior
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (en Windows, con WSL 2)
- Supabase CLI: se usa con `npx supabase`, no hace falta instalarlo aparte

> **Docker Desktop debe estar abierto** cada vez que trabajes. La base local corre ahí.

---

## Empezar

```bash
git clone <url-del-repo>
cd rp-tech-backend
npx supabase start
```

La primera vez tarda varios minutos porque descarga las imágenes. Al terminar muestra las direcciones locales:

| Qué | Dónde |
|---|---|
| Studio (panel visual de la base) | http://127.0.0.1:54323 |
| API local | http://127.0.0.1:54321 |
| Base de datos | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` |

Esas claves son **locales** y solo sirven en tu PC. No las compartas ni las uses en el frontend.

### Comandos del día a día

| Comando | Para qué |
|---|---|
| `npx supabase start` | Levantar la base local |
| `npx supabase stop` | Apagarla |
| `npx supabase db reset` | Borrar todo y reconstruir desde cero con migraciones y datos de prueba |
| `npx supabase migration new nombre` | Crear una migración nueva |
| `npx supabase test db` | Correr las pruebas (hazlo justo después de `db reset`: algunas cuentan los datos de prueba) |
| `npx supabase status` | Ver direcciones y claves locales |

---

## Cómo trabajamos

### Ramas y pull requests

1. **Nadie sube directo a `main`.**
2. Antes de empezar una tarea, actualiza `main` y crea tu rama:
   ```bash
   git switch main
   git pull
   git switch -c feature/nombre-de-la-tarea
   ```
3. Haz tus cambios y súbelos:
   ```bash
   git add .
   git commit -m "feat: descripción corta"
   git push -u origin feature/nombre-de-la-tarea
   ```
4. Abre un **pull request** en GitHub. Adrián (Backend 1) lo revisa y lo integra.

**Prefijos de commit:** `feat:` (algo nuevo), `fix:` (corrección), `chore:` (configuración), `docs:` (documentación).

### Casos frecuentes con ramas

`main` solo tiene lo que ya se integró con un pull request. Según lo que necesites:

**Tu tarea anterior aún no está en `main` y la nueva depende de ella**

- Lo ideal: pide el merge de la anterior y luego crea la rama nueva desde `main`. Por eso conviene hacer PR chicos y que se integren rápido.
- Si no puedes esperar, crea la rama nueva **desde tu rama anterior**:
  ```bash
  git switch feature/tarea-anterior
  git switch -c feature/tarea-nueva
  ```
  Cuando la anterior ya esté en `main`, actualiza la nueva:
  ```bash
  git switch main
  git pull
  git switch feature/tarea-nueva
  git merge main
  ```

**Encontraste un error en algo que ya está en `main`**

La corrección es una tarea más, con su propia rama y su PR:
```bash
git switch main
git pull
git switch -c fix/descripcion-del-error
```
Usa el prefijo `fix:` en el commit.

**Alguien integró algo a `main` mientras trabajabas en tu rama**

Trae lo nuevo de `main` a tu rama, sin perder tu trabajo:
```bash
git switch main
git pull
git switch feature/tu-tarea
git merge main
```
Hazlo cada vez que te avisen que algo que necesitas ya está en `main`, y siempre antes de abrir tu PR.

### Migraciones

- **Todo cambio de base de datos va en una migración.** Nunca se modifica nada a mano en el panel de Supabase: las cuentas de esta etapa son temporales y todo debe poder reconstruirse desde el repositorio.
- Una migración por tema (por ejemplo, `catalogos` o `clientes_equipos`).
- **No edites una migración que ya está en `main`.** Si hay que corregir algo, crea una migración nueva.
- Antes de abrir el PR, comprueba que todo se reconstruye sin errores:
  ```bash
  npx supabase db reset
  ```

### Nombres

- Tablas, columnas y funciones **en español y en snake_case** (`razon_social`, `numero_serie`).
- Todas las tablas llevan `id` (uuid), `creado_en` y `actualizado_en`.

### Si algo depende de lo que falta definir

Si una tarea depende de la especificación v1, deja un comentario `-- TODO(especificación v1): ...` y sigue con lo siguiente.

---

## Estructura

```
rp-tech-backend/
├── supabase/
│   ├── config.toml       configuración (Auth, datos de prueba)
│   ├── migrations/       cambios de la base, en orden
│   ├── seeds/            datos de prueba
│   └── tests/            pruebas de permisos
├── importacion/          plantilla CSV de clientes y equipos
├── scripts/              script de importación
└── prueba/               página de prueba del backend
```

### Módulos de la base

| Módulo | Tablas | Responsable |
|---|---|---|
| Acceso | empresas, roles, perfiles, usuario_roles | Adrián |
| Catálogos | tipos_servicio, modos_servicio, modalidades, canales, lineas_maquina, modelos_cabezal, motivos_espera, tintas, repuestos | Edwin |
| Clientes | clientes, sedes, contactos, equipos | Edwin |
| Casos | casos, historial_estados, correlativos | Adrián |
| Reportes | reportes, reporte_repuestos, adjuntos, notas, posventas, envios_reporte | Adrián |

### Búsqueda de repuestos (RPT-S4-T03)

`buscar_repuestos(texto)` busca en el catálogo por código o por nombre, con parte del texto y sin distinguir tildes ni mayúsculas ("damp" encuentra "DÁMPER"). Devuelve hasta 20 repuestos activos, primero los que empiezan por el código buscado. Respeta los permisos del catálogo: cada usuario solo ve los de su empresa. Para dar de alta un repuesto basta con código y descripción (`consumible` es `false` por defecto).

### Modelos de equipo (RPT-S4-T02)

`modelos_equipo` es el catálogo de máquinas: línea, marca, modelo, cabezal y N° de cabezales por defecto. Cada empresa nace con los 9 modelos que vende (Subli 1804, Subli 2008, DTF FK-0604, DTF All in One, DTF UV RTR, UV cama plana 6090, Ecosolvente 3204, Calandra 1842 y Láser Textil 1925); la marca, el cabezal y el N° de cabezales los completa el Gerente con los datos del coordinador. Los modelos de otras marcas se agregan desde la pantalla de catálogos.

Al registrar un equipo con `modelo_equipo_id`, el trigger `b_equipos_tomar_modelo` copia el nombre y la línea del modelo, y el cabezal y la cantidad si no se indicaron. Los equipos antiguos con el modelo escrito a mano se vincularon solos cuando el texto coincidía exactamente; el resto aparece en la vista `equipos_modelo_por_revisar` (texto y cantidad de equipos) para revisarlos.

### Valores de los catálogos (Sprint 4)

Desde RPT-S4-T01 (`20261130100000_catalogos_s4.sql`):

| Catálogo | Valores |
|---|---|
| `tipos_servicio` | Inspección y diagnóstico, Instalación, Mantenimiento general, Entrenamiento técnico, Perfilación de color |
| `modos_servicio` | Facturado, Garantía del equipo, Garantía por insumos |
| `modalidades` (en pantalla: "Atención") | En el local del cliente, En nuestro local, Remoto |
| `tintas` | Original, De terceros, No se sabe |
| `modelos_cabezal` | Epson i3200, i1600, 4720, DX5, DX7, XP600, TX800 y Konica 512i |

Los valores viejos se **renombraron en el mismo registro** (Mantenimiento, Capacitación, Garantía de soporte técnico, Presencial y En taller), así los casos ya registrados muestran el nombre nuevo sin cambiar cada caso. El cabezal "Otro" se desactivó, no se borró, para que los equipos que lo usan sigan siendo válidos. El canal de los casos (`casos.canal_id`) pasó a ser opcional porque se quitó del formulario.

Ojo: `sugerir_modo_servicio` busca el modo por su nombre. Si se renombra un modo de servicio, hay que actualizar esa función.

### Formulario ordenado (RPT-S7-T03)

Desde `20261223100000_rpt_s7_t03_formulario_ordenado.sql`:

- **Cabezales de 1 a 8.** Antes solo se admitían 1, 2, 3, 4, 6 y 8. El check pasó a `between 1 and 8` en `equipos` y en `modelos_equipo`.
- **La serie es opcional.** `equipos.numero_serie` ya no es obligatoria y la unicidad por empresa es un índice parcial (`where numero_serie is not null`): un cliente puede tener varias máquinas sin serie.
- **El modo de servicio dice si lleva control de pago.** `modos_servicio.requiere_pago` lo enciende el trigger `a_modos_servico_requiere_pago` para el modo que se llama "Facturado". El formulario muestra el bloque de pago solo con ese modo.
- **El caso guarda la condición y el monto estimado.** `casos.pago_condicion` (`antes`, `al_terminar`, `despues`) y `casos.pago_monto_estimado`. El trigger `c_casos_validar_pago` los borra si el modo no lleva control de pago. Los pagos registrados y el estado (Pendiente, Parcial o Pagado) son del T02.
- **La sugerencia avisa si falta la fecha de instalación.** `sugerir_modo_servicio_detalle(equipo)` devuelve el modo, `falta_fecha_instalacion`, `en_garantia` y la antigüedad en meses. `sugerir_modo_servicio(equipo)` sigue devolviendo solo el modo y la usa el trigger del caso. Primero se sugiere la garantía del equipo; sin fecha de instalación el sistema avisa y decide la coordinadora (Punto 5 del Sprint 7).

La reversa está en `docs/reversa/20261223100000_rpt_s7_t03_formulario_ordenado.sql`. La comparación de lo que pedía el sprint y lo que se hizo está en `docs/decisiones/2026-12-23-formulario-ordenado-t03.md`.

### N° de reporte (RPT-S4-T05)

El N° de reporte (`formato_reporte`, por defecto `RT-AAAA-NNNNN`) se asigna al **programar** la visita, para mostrarlo desde ese momento. `registrar_llegada` conserva ese número; solo asigna uno a los reportes programados antes de este cambio. La migración numeró los reportes abiertos que aún no tenían. `historial_unificado` muestra las visitas del sistema que tienen llegada registrada (antes usaba "tiene número" para lo mismo).

### Acompañante de la visita (RPT-S4-T05)

`reportes.acompanante_id`: persona en capacitación que va con el técnico. Es opcional y se elige de los técnicos vigentes de la empresa. El Coordinador la asigna o la quita con `asignar_acompanante(reporte, perfil_o_null)` después de `programar_visita`. No puede ser el técnico ni el adjunto, y no cambia con el reporte cerrado.

### Conformidad a distancia (RPT-S4-T11)

Para servicios **remotos**, cuando el técnico no está con el cliente para que firme:

1. El técnico llena el reporte y llama a `crear_conformidad_remota(reporte, resultado, requerimiento)`. La base comprueba, con la misma función `cerrar_reporte` (probada y deshecha), que al reporte no le falte nada; si falta algo, no se crea el enlace. Devuelve un token que solo se muestra esa vez (la base guarda su huella SHA-256), vence a las 48 h y anula los enlaces anteriores del reporte. Se guarda la hora de salida de ese momento, no la de la firma.
2. La app arma el enlace `<app>/conformidad/<token>`. El técnico lo copia para WhatsApp o lo envía por correo con la función `conformidad` (`accion: "enviar"`, con sesión; solo el técnico de la visita o el Coordinador).
3. El cliente abre el enlace sin cuenta. La página pública usa la función `conformidad` (`verify_jwt = false`): `accion: "ver"` muestra el reporte y `accion: "firmar"` sube la firma (PNG de hasta 300 KB) y llama a `firmar_conformidad_remota`, que solo puede usar el rol de servicio. El reporte se cierra con `cerrar_reporte` en nombre del técnico, con el resultado que él eligió.
4. Después se genera el PDF y se envía al cliente con `reporte-pdf`, que acepta esta llamada interna con la clave de servicio y registra el envío a nombre del técnico.

### Glosario del dictado (RPT-S4-T13 y T14)

- `glosario`: término correcto, variantes (cómo se oye o se escribe mal) y categoría (repuesto, parte, cabezal, software, falla o acción). Cada empresa nace con los términos del Sprint 4 (cap, damper, wiper, encoder, capping station, carriage board, i3200, PrintExp, Flexiprint, test de inyectores, alcohol isopropílico) y sus variantes frecuentes. Lo editan el Gerente y el Superadministrador.
- `vocabulario_dictado`: glosario más cabezales, repuestos y modelos de equipo activos. Es lo que se envía al proveedor de transcripción.
- `registrar_dictado(palabras, correcciones, proveedor)`: el técnico registra cada dictado insertado y las palabras que corrigió a mano (`[{dictado, corregido}]`).
- `correcciones_frecuentes`: correcciones pendientes agrupadas. El Gerente las aprueba con `aprobar_correccion(dictado, corregido, categoria)`, y la palabra pasa a ser variante del término (o se crea el término), o las descarta con `rechazar_correccion`.
- `metrica_dictado_semanal`: palabras corregidas por cada 100 dictadas, por semana y proveedor.

### Datos de prueba del rubro (RPT-S4-T04)

`supabase/seeds/03_datos_rubro.sql` agrega 10 empresas (RUC `20777…`), 15 equipos del catálogo de modelos (series `EJ-…`) y 20 casos: 8 atendidos con su reporte cerrado, 4 en atención, 4 programados y 4 por programar. El contenido técnico (fallas, procedimientos, conclusiones y recomendaciones) está adaptado de reportes reales digitalizados por SIREP. Empresas, contactos, teléfonos, direcciones y series son inventados. Los casos se crean con las funciones del flujo. Se suma a `02_clientes_equipos.sql` en lugar de reemplazarlo porque varias pruebas usan esos datos.

### Nombre del PDF en el histórico

Quien escanea nombra cada PDF con el cliente y un correlativo (`CREARTE_03.pdf` es el 3.er reporte escaneado de CREARTE). SIREP lo envía en `datos_originales.nombre_archivo`; al importar, RP-TECH lo guarda en `reportes_historicos.nombre_archivo` y calcula `cliente_archivo` (`CREARTE`) con `cliente_desde_archivo()`. La pantalla Histórico lo usa para sugerir el cliente. Los reportes importados antes se completan una sola vez con `completar_nombres_archivo('[{"sirep_id": "...", "nombre_archivo": "..."}]')` (Gerente o Superadministrador; solo llena los vacíos). El resto del histórico sigue cerrado.

### Multiempresa

- Todas las tablas llevan `empresa_id`, salvo `roles`. Cada usuario solo accede a los datos de su empresa; el superadmin, a todas.
- `empresa_id` tiene como valor por defecto `empresa_actual()`. Contactos, sedes, equipos, casos y lo del reporte toman siempre la empresa de su cliente o de su reporte.
- RUC (si se escribe), número de serie, número de caso y número de reporte son únicos **por empresa**.

### Roles

Se asignan en `usuario_roles` con fecha de inicio (`desde`) y de fin opcional (`hasta`). Solo dan acceso las asignaciones **vigentes hoy**, y los permisos se suman. Cada asignación guarda quién la hizo (`asignado_por`) y quién la cambió (`modificado_por`).

| Rol | Puede |
|---|---|
| superadmin | Todo, en todas las empresas |
| gerente | Consultar todo, asignar y quitar roles, configurar catálogos y parámetros, anular casos |
| coordinador | Registrar, programar, poner en espera, posventa, cerrar y anular casos; gestionar clientes y equipos; agregar notas |
| tecnico | Ver sus servicios, llenar y cerrar su reporte, agregar notas |
| consulta | Solo lectura (TODO: el superadmin definirá qué ve) |
| ventas | Nada por ahora (rol inactivo) |

### Prioridad y ubicación

- **Prioridad** (`casos.prioridad`): `normal` o `urgente`. Se elige al crear el caso. `cambiar_prioridad(caso, prioridad)` la cambia (coordinador, gerente o superadmin), y cada cambio queda en `historial_prioridad`.
- **Ciudad** (`ciudades`): catálogo por empresa, con Lima por defecto. El gerente lo amplía. Cada dirección (`sedes.ciudad_id`) tiene ciudad; en las que piden distrito (`pide_distrito`, Lima) el distrito es obligatorio.
- **Ubicación** (`ubicacion_sede(sede)`): el distrito en Lima, si no la ciudad. Es lo que muestra SIMON.

### Flujo del caso

El estado **solo cambia con estas funciones** (RPC). Cada cambio queda en `historial_estados` con usuario, fecha y motivo.

| Función | Quién | Qué hace |
|---|---|---|
| `programar_visita(caso, tecnico, fecha, hora, tecnico_adjunto)` | Coordinador | Crea la visita (y su reporte). Por programar o En espera → **Programado** |
| `reprogramar_visita(reporte, tecnico, fecha, hora, tecnico_adjunto)` | Coordinador | Cambia una visita que aún no empieza |
| `registrar_llegada(reporte, hora)` | Técnico | Genera el N° de reporte. → **En atención** |
| `cerrar_reporte(reporte, resultado, requerimiento, hora_salida)` | Técnico | "Guardar y cerrar". Resuelto → **Atendido**; Pendiente → **Por programar** |
| `poner_en_espera(caso, motivo, comentario)` | Coordinador | Por programar o Programado → **En espera** (quita la visita que no empezó) |
| `registrar_posventa(caso, resultado, comentario)` | Coordinador | Conforme → **Cerrado**; No conforme → **Por programar** |
| `anular_caso(caso, motivo)` | Coordinador o Gerente | → **Anulado** |
| `reabrir_caso(caso, motivo)` | Coordinador | Misma falla dentro del plazo: Cerrado → **Por programar** |

Si es otra falla o venció el plazo, se registra un caso nuevo con `caso_origen_id`.

### Reglas en la base

- Un reporte cerrado no se modifica, para ningún rol. Solo se le agregan notas.
- Para cerrar el reporte (`cerrar_reporte` dice en un solo mensaje todo lo que falta):
  - siempre: llegada, estado del equipo, estado de los cabezales, tinta, procedimiento (mínimo 20 caracteres) y conclusión;
  - en el local del cliente y en nuestro local, además: limpieza, sistema de protección (y cuál, si es "otro"), voltajes L+N, L+T y N+T, una foto de ingreso, una de salida y las dos firmas con nombre;
  - remoto: sin fotos, firmas, voltajes, limpieza ni protección. Qué modalidad es remota lo dice `modalidades.remota`.
  - Opcionales: último mantenimiento, operador, recomendaciones y repuestos.
- Notas, historial de estados y posventas solo admiten inserción.
- Nadie cierra un caso en el que fue técnico o técnico adjunto de alguna visita.
- Los roles vencidos no dan permisos.

### Parámetros por empresa

En `empresas.parametros` (JSON). El Gerente los cambia con `actualizar_parametros(empresa, cambios)` y se leen con `parametro(empresa, clave)`.

| Clave | Por defecto |
|---|---|
| `formato_caso` | `OS-{AAAA}-{NNNNN}` |
| `formato_reporte` | `RT-{AAAA}-{NNNNN}` |
| `garantia_meses` | 12 |
| `plazo_misma_falla_horas` | 24 |
| `tarifa_no_cubierta`, `texto_conformidad`, `texto_legal` | Textos de la especificación |
| `pdf` | Logo, dirección, teléfonos, correos y redes (vacíos) |

### Vistas

| Vista | Para qué |
|---|---|
| `casos_lista` | Lista de casos con la última visita: búsqueda (también por N° de reporte), filtros, bandejas, entrega de turno y exportación |
| `mis_servicios` | Visitas abiertas del técnico (como técnico o adjunto) |
| `reportes_lista` | Reportes con su caso, cliente y equipo: historial por cliente y por equipo |
| `tecnicos` | Técnicos con rol vigente |

### Archivos

Bucket privado `reportes` en Storage. Cada archivo va en `<reporte_id>/<nombre>`: fotos, videos, documentos y firmas.

### PDF y envío del reporte

La Edge Function `reporte-pdf` (en `supabase/functions/reporte-pdf`) genera el PDF de un reporte **cerrado**, lo guarda en Storage (`<reporte_id>/reporte-<numero>.pdf`) y lo envía al cliente. La app la llama justo después de `cerrar_reporte`; el Coordinador y el Gerente pueden reenviarlo.

```js
supabase.functions.invoke('reporte-pdf', { body: { reporte_id, enviar: true, para: 'opcional@correo.com' } })
```

- **Correo:** al contacto del caso o, si no tiene, al correo del cliente. Por SMTP: en local llega a Mailpit (http://127.0.0.1:54324); en la nube, al proveedor que configures.
- **Servidor de correo desde la app:** el Gerente lo configura en Administración → Parámetros → Correo de envío (servidor, puerto, usuario, contraseña, remitente y copia) y lo prueba con "Enviar correo de prueba" (Edge Function `correo-prueba`). Se guarda en la tabla `config_correo`; la contraseña va cifrada en Supabase Vault y la app nunca la vuelve a leer. Si la empresa no configuró nada, se usan los secretos `SMTP_*` de abajo.
- **WhatsApp:** preparado con la API de WhatsApp Cloud de Meta. Se activa con el parámetro `envio_whatsapp` y los secretos `WHATSAPP_TOKEN` y `WHATSAPP_PHONE_ID`. Meta cobra por conversación.
- Cada envío queda en `envios_reporte` (solo inserción), con su estado: enviado, error o no configurado.

**En local:** copia `supabase/functions/.env.example` como `supabase/functions/.env` y, en otra ventana (sirve las dos funciones, `reporte-pdf` y `usuarios`):

```bash
npx supabase functions serve
```

**En la nube:** `npx supabase db push` (crea `config_correo`), `npx supabase functions deploy reporte-pdf`, `npx supabase functions deploy correo-prueba` y `npx supabase functions deploy usuarios`, y los secretos con `npx supabase secrets set SMTP_HOST=... SMTP_PORT=465 SMTP_USER=... SMTP_PASS=... CORREO_REMITENTE="Nombre <correo>"`.

### Crear usuarios

La Edge Function `usuarios` crea usuarios desde la app, porque hace falta la clave de servicio, que nunca va al navegador. El superadmin crea en cualquier empresa; el Gerente, solo en la suya y sin el rol superadmin.

```js
supabase.functions.invoke('usuarios', { body: { email, nombre_completo, telefono, password, roles: [{ codigo: 'coordinador', desde: '2026-11-01', hasta: '2026-11-30' }] } })
```

Si no se envía contraseña, devuelve una temporal para entregarla al usuario.

**Cambio de contraseña en el primer ingreso (RPT-S3-T09).** Todo usuario nuevo nace con `perfiles.debe_cambiar_clave = true`. El frontend lo lee al iniciar sesión y lo manda a Cambiar contraseña; después de `supabase.auth.updateUser({ password })` llama a `marcar_clave_cambiada()`, que solo apaga el indicador del propio usuario. Para obligar a alguien a cambiarla otra vez, el Gerente pone el indicador en `true`. Los usuarios que ya existían al aplicar la migración quedaron en `false`, y las cuentas de prueba `@rptech.test` también, para entrar en local.

Límite conocido: la base no puede comprobar que la clave realmente cambió (Auth no deja ese dato a las funciones), así que la obligación la aplica el frontend. Un usuario que llamara `marcar_clave_cambiada()` sin cambiarla solo se saltaría su propio cambio, no el de otra persona.

### Logo y datos de la empresa para el PDF

El Gerente sube el logo al bucket privado `empresas` (`<empresa_id>/logo.png`) y guarda su ruta en el parámetro `pdf.logo`, junto con dirección, teléfonos, correos y redes.

El PDF sigue el formato del reporte físico de la empresa (tamaño carta):

- **Página 1:** el formulario con encabezado (logo al centro y logos de marcas a los lados), datos del cliente, revisión inicial con casillas, procedimiento, conclusión, recomendaciones, repuestos, información de la labor y las dos firmas. El pie lleva teléfonos, correos, dirección y redes.
- **Anexo:** fotos de ingreso y de salida, y el texto que no entró en los recuadros (procedimiento largo, más de 4 repuestos).

Parámetros opcionales dentro de `pdf`:

| Clave | Qué es |
| --- | --- |
| `marcas` | Ruta (o lista de dos rutas: izquierda y derecha) de la imagen con los logos de marcas, en el bucket `empresas` |
| `color` | Color de acento en hexadecimal (por defecto `#8a3d8f`, morado) |
| `color_oscuro` | Color de las franjas superior e inferior (por defecto `#3a3a47`) |

El PDF se genera una vez por reporte y se reutiliza; los reportes cerrados antes del cambio conservan el formato anterior.

### Rol ventas

Inactivo. Cuando el superadmin lo active, consulta casos, clientes y equipos (la garantía) en solo lectura.

### Permisos del rol consulta

El superadmin define qué ve el rol consulta en cada empresa con `definir_permisos_consulta(empresa, {"casos": true, "reportes": true, "clientes": true})`. Por defecto ve todo, siempre en solo lectura.

### Historial por cliente y por equipo

`casos_lista` y `reportes_lista` filtradas por `cliente_id` o `equipo_id`. Para ver juntos los reportes del sistema y los de papel: `historial_unificado` (columna `origen`: `sistema` o `historico`).

### Histórico de reportes en papel (SIREP)

Los reportes físicos que digitaliza SIREP entran en `reportes_historicos` (con sus repuestos en `repuestos_historicos`), no en `reportes`: un reporte en papel no tiene caso, técnico con usuario ni fecha programada, y así no se toca el flujo que ya está en producción. El acuerdo de datos con SIREP está en [docs/contrato-historico.md](docs/contrato-historico.md).

- **Entrada:** SIREP llama a la Edge Function `importar-historico` con la cabecera `x-sirep-clave`. La función comprueba la clave, el tipo y el SHA-256 del escaneo, lo guarda en el bucket privado `historicos` (`<empresa>/<sha256>.<extensión>`) y llama a `importar_historico`, que solo puede ejecutar el servidor. Un reenvío del mismo `sirep_id` responde `ya_existia` sin volver a subir el escaneo.
- **Escaneo por páginas (contrato v2):** el escaneo puede llegar como una imagen WebP o JPEG por página (`escaneo.imagenes`). Cada página se guarda aparte; `reportes_historicos.escaneo_paginas_rutas` y `escaneo_paginas_sha256` guardan su ruta y huella en orden (la primera es `escaneo_ruta`), y la función de base es `importar_historico_paginas`. La validación del escaneo está en `supabase/functions/importar-historico/escaneo.ts`, con sus pruebas en `escaneo_test.ts` (`deno test`). Los reportes con PDF (v1) siguen igual.
- **Convertir los PDF ya guardados:** `scripts/historico/comprimir-escaneos` (ver su `LEEME.md`) cambia el escaneo PDF de cada reporte por sus páginas WebP con `historico_escaneo_a_paginas` (solo el servidor, una vez por reporte) y borra el PDF. Ensayo por defecto, respaldo local de cada PDF y CSV con el resultado. La huella del PDF original queda en `escaneo_original_sha256`.
- **Sin duplicados:** el mismo `sirep_id` devuelve el reporte ya guardado; un `numero_talonario` repetido con otro `sirep_id` se rechaza. El talonario puede faltar (se identifica por `sirep_id`).
- **Cerrado:** nadie lo modifica, ni desde la app ni desde el servidor. Solo cambia su vínculo.
- **Quién lo ve:** Gerente, Coordinador y superadmin; Consulta si tiene permiso de `reportes`. El técnico no lo ve.
- **Vínculo:** `sugerir_vinculo('cliente' | 'equipo' | 'tecnico' | 'sede', texto)` sugiere por similitud (sin tildes, tolera errores de escritura); `vincular_historico(reporte, cliente, equipo, tecnico, sede)` lo confirma el Gerente o el Coordinador, solo con registros de su empresa. No se crean clientes a partir de nombres escritos a mano.

**Configurar en un proyecto en la nube:**

```
npx supabase db push --remote
npx supabase functions deploy importar-historico
npx supabase secrets set SIREP_CLAVE=<clave larga y aleatoria> SIREP_EMPRESA_ID=<id de la empresa>
```

La clave se le pasa a SIREP por privado y es distinta en pruebas y en producción.

**Probar en local:** `npx supabase functions serve importar-historico --env-file supabase/functions/.env` (con `SIREP_CLAVE` y `SIREP_EMPRESA_ID` en ese archivo) y enviar el ejemplo del contrato a `http://127.0.0.1:54321/functions/v1/importar-historico` con la cabecera `x-sirep-clave`.

---

## Usuarios de prueba

Se crean solos con `npx supabase db reset`. Todos usan la contraseña indicada en `supabase/seeds/01_empresas_usuarios.sql`.

| Correo | Empresa | Rol |
|---|---|---|
| superadmin@rptech.test | RP Tech Demo | superadmin |
| gerente@rptech.test | RP Tech Demo | gerente |
| coordinador@rptech.test | RP Tech Demo | coordinador (vigente) |
| coordinador.anterior@rptech.test | RP Tech Demo | coordinador (vencido: sin acceso) |
| tecnico1@rptech.test | RP Tech Demo | tecnico |
| tecnico2@rptech.test | RP Tech Demo | tecnico |
| consulta@rptech.test | RP Tech Demo | consulta |
| ventas@rptech.test | RP Tech Demo | ventas (inactivo) |
| coordinador@otra.test | Otra Empresa Demo | coordinador |
| tv-sala@simon.local | RP Tech Demo | pantalla (TV de SIMON, `supabase/seeds/04_simon.sql`) |

> Solo para desarrollo y el proyecto temporal. Nunca se usan en las cuentas oficiales.

## Página de prueba

`prueba/index.html` es una página de prueba del backend (no es el frontend). Usa solo la clave anon, así que todo lo que muestra lo decide la base con sus permisos.

```bash
npx serve prueba
```

Ábrela, pega la anon key que muestra `npx supabase status` y entra con un usuario de prueba.

---

## Importar clientes y equipos

`scripts/importar_clientes_equipos.py` carga clientes y equipos desde un CSV a la base, dentro de una sola empresa.

### Qué hace

1. Lee el CSV y lo vuelca en la tabla de staging `importacion.carga_clientes_equipos` (la borra antes).
2. Valida cada fila: si algo no cuadra, la marca como inválida y sigue; las filas válidas se importan igual.
3. En una sola transacción:
   - **clientes**: crea o actualiza por `empresa_id` + `ruc`. Si la fila no trae RUC (es opcional), busca por razón social entre los clientes sin RUC.
   - **contactos** y **sedes**: crea o actualiza por `empresa_id` + `cliente_id` + `nombre`. Si el cliente no tiene sede principal, marca la primera como principal.
   - **equipos**: crea o actualiza por `empresa_id` + `numero_serie`, y lo asigna a la sede de la fila.
4. Imprime un resumen final con cuántos registros se crearon y cuántos se actualizaron.

### Formato del CSV

UTF-8, con los **19 encabezados en este orden exacto**:

```text
razon_social,ruc,telefono,email,soporte_vigente,contacto_nombre,contacto_cargo,contacto_telefono,contacto_email,sede_nombre,direccion,distrito,referencia,linea,modelo,numero_serie,cabezal_modelo,cabezal_cantidad,fecha_instalacion
```

Si el orden o los nombres no coinciden, el script avisa y no importa nada.

Ejemplo de filas:

```csv
"Textiles Andinos S.A.C.",20123456789,999111001,andinos@rptech.test,true,"María Quispe","Jefa de Planta",999111101,mquispe@rptech.test,"Planta Principal","Av. Los Frutales 120",Ate,"Frente a la plaza",Sublimación,DTG 1000,SN-1001,Epson i3200,4,2026-02-15
```

Una plantilla lista para usar está en `importacion/plantilla.csv`.

### Qué se valida

| Campo | Regla |
|---|---|
| `razon_social` | No vacía |
| `ruc` | Opcional. Si viene, 11 dígitos |
| `numero_serie` | Opcional (RPT-S7-T03). Sin serie, el equipo se importa sin ella |
| `linea` | Existe en el catálogo de la empresa (ignora mayúsculas y tildes) |
| `cabezal_modelo` | Opcional. Si viene, existe en el catálogo de la empresa |
| `cabezal_cantidad` | Opcional. Si viene, un número de 1 a 8 (RPT-S7-T03) |
| `fecha_instalacion` | Opcional (sin ella no se sugiere Garantía del equipo). Si viene, `YYYY-MM-DD`, `DD/MM/YYYY` o `DD-MM-YYYY` |
| `soporte_vigente` | `true` o `false` |

### Cómo ejecutarlo

Necesitas Python 3 con `psycopg2` y la base local levantada (`npx supabase start`).

```bash
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo"
```

La **empresa** se indica con `--empresa`, por nombre o por RUC:

```bash
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo"
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa 20100000001
```

El **DB URL** es opcional; por defecto usa la base local de Supabase (`postgresql://postgres:postgres@127.0.0.1:54322/postgres`). Para apuntar a otra base:

```bash
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo" --db-url "postgresql://usuario:clave@host:5432/base"
```

### Filas inválidas

No detienen la importación. Cada fila inválida aparece en el resumen con su número de fila y el motivo:

```text
--- ERRORES DETALLADOS ---
  Fila 1:
    - RUC invalido: '1234567890' (debe ser 11 digitos)
```

Las filas válidas del mismo archivo sí se importan.

### Idempotencia y transacciones

- **Idempotente**: importar dos veces el mismo CSV no crea duplicados; la segunda vez los registros salen como actualizados. Los equipos se reconocen por su serie, así que **sin serie cada importación vuelve a crear el equipo**.
- **Transaccional**: los pasos de clientes, contactos, sedes y equipos van en una sola transacción. Si algo falla, no queda ningún cambio a medias.

### Revisar el resumen

Al terminar, el script imprime un resumen con los totales y los conteos de creations y updates:

```text
=== RESUMEN DE IMPORTACION ===
Total filas leidas:     2
Filas validas:          2
Filas invalidas:        0

--- RESULTADOS ---
Clientes:       0 creados, 2 actualizados
Contactos:      0 creados, 2 actualizados
Sedes:          0 creadas, 2 actualizadas
Equipos:        0 creados, 2 actualizados

[OK] Importacion completada sin errores de datos.
```

Si hubo filas inválidas, en lugar de `[OK]` aparece `[WARN]` con cuántas fueron.

---

## Módulo SIMON

SIMON, la pantalla de Soporte Técnico, es un módulo de esta base. Las decisiones están en `docs/decisiones/` y el contrato de las vistas en `docs/contrato-vistas-simon.md`.

**Tablas.** Las migraciones del módulo solo agregan; la única excepción es el rol `pantalla` en `roles`.

| Grupo | Tablas | Para qué |
|---|---|---|
| Núcleo de asistencia (compartido con SINOT) | `asistencia_configuracion`, `asistencia_personas`, `asistencia_personas_contacto`, `asistencia_marcaciones`, `asistencia_importaciones`, `asistencia_novedades` | Horario, personal, marcaciones del huellero o manuales, lotes importados y novedades (falta, permiso, vacaciones, licencia, feriado, ingreso en cliente). Solo datos de origen, nunca resultados calculados. |
| Pantalla | `simon_configuracion`, `simon_servicios_manuales`, `simon_pantallas`, `simon_pantalla_vistas`, `simon_pantalla_estado`, `simon_ordenes` | Configuración, servicios cargados a mano, la TV con sus vistas, su estado (con Realtime) y las órdenes del control remoto. |
| Contenido de la TV (v1.1) | `simon_anuncios`, `simon_cinta`, `simon_metas`, `simon_actividades`, `simon_actividades_bitacora` | Anuncios, cinta de texto, meta del mes y actividades internas con su bitácora (solo se agrega). |
| Notas de asistencia (v1.1) | `asistencia_notas_dia` | Motivo de un día sin marcación; las vistas lo muestran. |

**Permisos.**

| Rol | Lee | Escribe |
|---|---|---|
| superadmin, gerente | Todo el módulo de su empresa | Configuración, pantallas y lo que escribe el coordinador |
| coordinador | Todo el módulo de su empresa | Personas, marcaciones manuales, importaciones, novedades y servicios manuales |
| pantalla | Solo el estado de su pantalla; las vistas, con sus funciones | Nada directo (las órdenes, con `simon_orden`) |
| técnico, consulta, ventas | Nada | Nada |

Además:

- El teléfono de WhatsApp está en `asistencia_personas_contacto`, aparte, porque el RLS limita filas y no columnas.
- Una marcación del huellero o de SINOT no se edita: se corrige con una marcación manual o una novedad.

**Regla de asistencia.** `asistencia_dia(desde, hasta)` devuelve una fila por persona activa y día laborable: `estado` (`a_tiempo`, `tardanza`, `sin_registro`, `falta`, `no_aplica`, `pendiente`), `hora_ingreso`, `minutos` de tardanza, `en_cliente`, `motivo` y `tramo` (`leve`, `grave`, `muy_grave`, `fuera_de_hora`, solo para SINOT). La llaman superadmin, gerente y coordinador; sin fechas, usa hoy en Lima, y el rango máximo es un año. Las vistas de la pantalla usan el cálculo interno `asistencia_calcular` y no exponen el tramo.

**Vistas de la pantalla.** Cada vista es una función que devuelve el JSON del contrato. Las llama la pantalla dueña del código (`TV-SALA-01`) y, para la vista previa, superadmin, gerente y coordinador.

| Función | Vista |
|---|---|
| `simon_vista_programacion(p_pantalla, p_fecha, p_fuente)` | Servicios de hoy: visitas del día, casos sin técnico y en espera, de RP-TECH y manuales según `p_fuente` o, sin ella, `simon_configuracion.fuente_servicios`. Al final, los próximos (visitas de otros días y manuales por agendar). Cerrados y anulados nunca aparecen. |
| `simon_vista_puntualidad_dia(p_pantalla, p_fecha)` | Puntualidad de hoy: lista del personal, resumen, semana en curso por día y equipo técnico frente al resto. |
| `simon_vista_puntualidad_semana(p_pantalla, p_lunes)` | Puntualidad de la semana (sin fecha, la última completa): una celda por día y a tiempo sobre días con ingreso. |
| `simon_vista_puntualidad_mes(p_anio, p_mes)` | Puntualidad mensual: porcentaje por semana y evolución entre la primera y la última semana con datos. |

Los porcentajes son días a tiempo entre días con ingreso (sumas, nunca promedio de porcentajes) y se redondean al entero. Las semanas van de lunes a sábado y pertenecen al mes de su jueves.

**Importar el huellero.** `asistencia_importar_marcaciones(p_archivo, p_filas)` recibe las filas ya leídas del archivo (`codigo`, `nombre`, `fecha` AAAA-MM-DD, `hora` HH:MM[:SS]), hasta 10 000 por llamada. Guarda sin duplicar, crea como "por revisar" los códigos nuevos (con nombre sugerido: "RAMOS/LUIS" → "Luis Ramos") y devuelve insertadas, repetidas, personas nuevas y errores por fila. Una persona por revisar no aparece en las vistas hasta que se confirma (`estado = 'activa'`).

**Órdenes a la pantalla.** `simon_orden(p_pantalla, p_accion, p_vista)` con `anterior`, `siguiente`, `ir_a` (con `p_vista`), `pausa` y `play`. Cambia `simon_pantalla_estado`, que la TV escucha por Realtime, y deja la orden en `simon_ordenes`. La pausa dura `simon_configuracion.minutos_pausa` (10); vencida, cuenta como levantada sin tareas programadas. La pantalla solo ordena a la suya; superadmin, gerente y coordinador, a las de su empresa.

**Tema y música (v1.1).** `simon_ajustar_pantalla(p_pantalla, p_ajustes)` cambia `tema`, `musica_lista`, `musica_sonando` o pide `saltar`. Lo recibe la TV por Realtime en `simon_pantalla_estado`. La guía para el front de SIMON está en `docs/simon/guia-front-v11.md`.

**TV y su usuario.** `simon_vincular_pantalla(p_codigo, p_usuario)` deja al usuario con rol `pantalla` como el de esa TV. Si la TV no existe (TV-SALA-02…), la crea con sus vistas. Un usuario va en una sola TV: vincularlo a otra lo mueve. Lo usa el Gerente desde *Usuarios y roles*.

**Empresa nueva.** La migración prepara las empresas existentes. Para una nueva: `select public.simon_preparar_empresa('<empresa_id>');`. Crea el horario, la configuración y la pantalla `TV-SALA-01` con sus cuatro vistas.

**Cómo probar.**

```bash
npx supabase db reset
```

```bash
npx supabase test db
```

- `db reset` carga los datos ficticios de `seeds/04_simon.sql`.
- Las pruebas del módulo son `simon_*.test.sql`.
- `python3 scripts/simon/verificar_contrato.py` comprueba los ejemplos del contrato.

---

## Módulo SINOT

SINOT agrega el flujo de asistencia de Soporte Técnico: avisos, memorándum por tardanzas, impresión en recepción y entrega con firma. El contrato vigente está en `docs/contrato-sinot.md`; las decisiones están en `docs/decisiones/`.

**Tablas.** Las migraciones del módulo solo agregan objetos con prefijo `sinot_` (tablas, funciones, bucket `sinot-documentos`).

| Grupo | Tablas | Para qué |
|---|---|---|
| Configuración y reglas | `sinot_configuracion`, `sinot_reglas` | Periodo de conteo, acción por `vez`, formato de número. |
| Cálculo y mensajes | `sinot_tardanzas`, `sinot_mensajes`, `sinot_plantillas`, `sinot_memorandum_detalle` | Tardanza, mensaje de WhatsApp, plantillas, memorándum → tardanza → mensaje. |
| Memorándum y eventos | `sinot_memorandums`, `sinot_eventos` | Memorándum en PDF, estados y registro de cambios. |

**Funciones.**

| Función | Qué hace |
|---|---|
| `sinot_procesar(p_empresa_id, p_fecha)` | Calcula el día en `asistencia_dia`, asigna `vez` y acción, crea memorándums y mensajes. |
| `sinot_memorandum_datos(p_memorandum_id)` | Datos completos para la plantilla del PDF (tardanzas, avisos enviados, memorándum acumulado). |
| `sinot_memorandum_por_imprimir(p_memorandum_id, p_pdf_ruta, p_pdf_sha256)` | Valida el PDF y pasa el memorándum a `por_imprimir` (art. 29.6: nada se imprime sin validación). |
| `sinot_memorandum_anular`, `sinot_memorandum_entregar`, `sinot_memorandum_resultado` | Transiciones del memorándum: anular, entregar y resultado (firme / sin efecto). |
| `sinot_impresion_listar(p_empresa_id)` / `sinot_impresion_confirmar(...)` | Lista de documentos por imprimir y confirmación (`impreso` / `error`). |
| `sinot_ingestar_marcaciones(...)` | Guarda lotes, deduplica por `id_biotime` y crea personas nuevas como `por_revisar`. |

**Edge Functions.**

| Función | Config | Para qué |
|---|---|---|
| `sinot-marcaciones` | `verify_jwt = false`; clave `SINOT_INGESTA_CLAVE`, empresa `SINOT_EMPRESA_ID` | Contrato 1: recibe marcaciones de BioTime, deduplica y procesa. |
| `sinot-memorandum-pdf` | `verify_jwt = true` | El Gerente valida el memorándum, sube el PDF a `sinot-documentos`, calcula SHA-256 y pasa a `por_imprimir`. |
| `sinot-impresion` | `verify_jwt = false`; clave `SINOT_IMPRESION_CLAVE`, empresa `SINOT_IMPRESION_EMPRESA_ID` | Contrato 2: lista y confirma la impresión con URL firmada de 10 minutos. |

**Flujo.** BioTime → agente → `sinot-marcaciones` → `sinot_procesar` → bandeja → validación (`sinot-memorandum-pdf`) → agente descarga y confirma (`sinot-impresion`) → entrega y resultado.

**Pruebas.** `supabase/tests/database/sinot_*.test.sql` (pgTAP).

---

## Definición de terminado

Una tarea está terminada cuando:

- cumple sus criterios de aceptación;
- está integrada en `main` mediante un pull request aprobado;
- `npx supabase db reset` reconstruye la base desde cero sin errores.

---

## Equipo

| Rol | Integrante |
|---|---|
| Scrum Master y Backend 1 | Adrián |
| Backend 2 | Edwin Salvatierra |
| Frontend 1 | Diego Saravia |
| Frontend 2 | Luis Bazan |