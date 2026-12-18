# Informe de situación del frontend SINOT

**Fecha:** 17 de diciembre de 2026
**Rama:** `SINOT-SEBASTIAN`
**Commit base del informe:** `eddb508`
**Alcance:** frontend React en `FRONTEND SINOT/`

## Resumen

El frontend tiene las pantallas principales del módulo de Asistencia, inicio de
sesión, control visual de roles y un modo de demostración con datos simulados.
También se conectaron varias operaciones de la Bandeja a Supabase usando la
sesión autenticada.

**No toda la aplicación está lista para operar con datos reales.** La Bandeja
tiene una primera integración con Supabase, pero Memorándums, Historial y
Configuración todavía conservan acciones o consultas simuladas y pendientes.
No se ha hecho una prueba de extremo a extremo contra un proyecto Supabase.

## Trabajo realizado

- Se implementó inicio de sesión con Supabase y validación de usuario, perfil,
  empresa activa y rol vigente. Sin sesión se muestra el formulario de ingreso.
- Se agregaron rutas protegidas para Bandeja del día, Memorándums, Historial por
  persona y Configuración. La configuración se restringe visualmente a gerencia.
- Se mantiene un modo de demostración controlado por `VITE_USAR_MOCKS`, usado
  por las pruebas de interfaz.
- Se conectó la Bandeja para consultar tardanzas, novedades y configuración de
  asistencia de la empresa asociada a la sesión.
- Se alineó la consulta de personas con las columnas reales, incluyendo
  `nombre_mostrar`, `cargo`, `area` y `aplica_reglamento`.
- Se conectó la lectura de motivos desde `sinot_motivos`; los tipos de novedad
  permanecen como una lista fija del contrato.
- Se conectaron el registro de novedades y el recálculo del día. La decisión
  sobre una tardanza se envía mediante la función `sinot_decidir`.
- El cliente web utiliza la sesión autenticada y no necesita la clave privada
  `x-sinot-clave`, que corresponde al agente de recepción.
- Se agregó la cola de WhatsApp con filtros, estados e historial; el modo
  revisión permite aprobar, abrir WhatsApp y registrar el resultado manual.
  Los mensajes sin teléfono válido quedan resaltados y no se pueden aprobar.
- Se agregó el editor de plantillas de aviso, advertencia, memorándum y
  corrección, sujeto a los permisos de Supabase y al flag de WhatsApp.
- El modo automático es solo de seguimiento: todavía no hay un proceso backend
  que envíe los mensajes automáticamente. La auditoría empieza al aplicar su
  migración; no crea historial retrospectivo.

## Estado por pantalla

| Área | Estado actual |
|---|---|
| Inicio de sesión | Implementado con Supabase; requiere una cuenta con perfil, rol y empresa activos. |
| Bandeja del día | Lectura real y algunas acciones conectadas; todavía debe comprobarse contra el proyecto de pruebas. |
| Motivos y novedades | Catálogos de motivos y registro de novedades conectados; depende de las migraciones y permisos de Supabase. |
| Memorándums | Pantallas y listado; la consulta del detalle, PDF y varias acciones aún no están implementados en el modo real. |
| Historial por persona | Pantalla construida; consulta de historial real pendiente. |
| Configuración | Formulario construido; lectura y guardado reales en Supabase pendientes. |
| WhatsApp | Cola, historial, revisión manual y editor listos en frontend. El modo automático solo muestra estados y aún falta su proceso backend de envío. |

En particular, en modo real siguen pendientes el detalle y las URL firmadas de
memorándums, validación/anulación, marcar impresión, registrar entrega y
explicación, cerrar el resultado, consultar el historial y guardar la
configuración. Esas rutas todavía contienen marcadores `TODO(backend)` en
`FRONTEND SINOT/src/services/sinotService.ts`.

## Validación realizada

- `npm run build`: aprobado.
- `npm run format:check`: aprobado.
- `npm run lint`: aprobado.
- `npm test`: 16 pruebas aprobadas.

Las pruebas existentes verifican principalmente la interfaz y los flujos con
datos simulados; **no prueban el acceso en vivo a Supabase**. No se verificaron
las políticas RLS ni las relaciones contra un proyecto remoto.

## Pendiente para continuar

1. Abrir/revisar el PR y aplicar las migraciones aprobadas en el proyecto de
   pruebas, incluyendo `sinot_motivos` y la auditoría de WhatsApp.
2. Configurar el frontend para modo real con `VITE_USAR_MOCKS=false` y las
   variables de URL y anon key del proyecto correspondiente; no colocar claves
   privadas en el frontend.
3. Completar las operaciones reales de Memorándums, Historial y Configuración.
4. Probar inicio de sesión, permisos, Bandeja y novedades con una cuenta real y
   datos de prueba, confirmando el aislamiento por empresa y las políticas RLS.
5. Habilitar el flujo de producción solo después de la revisión y aprobación del
   equipo.

La aplicación de migraciones, configuración de secretos privados y despliegue
en Supabase no son cambios realizados por este frontend ni se han ejecutado en
producción.
