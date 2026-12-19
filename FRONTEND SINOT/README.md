# SINOT · Asistencia

Frontend independiente de React + Vite + TypeScript. El proyecto vive por completo en esta carpeta; ejecuta los comandos desde aquí, no desde la raíz del repositorio (que conserva la aplicación RP-TECH existente).

## Iniciar en desarrollo

En PowerShell:

```powershell
Set-Location 'FRONTEND SINOT'
npm run dev
```

Vite muestra la dirección local en la terminal. Si aún no están instaladas las dependencias, ejecuta `npm install` una vez desde esta carpeta. Para usar datos ficticios, conserva `VITE_USAR_MOCKS=true` y `VITE_SINOT_WHATSAPP=false` en el entorno local. No incluyas `.env.local` en commits.

Comandos disponibles:

```powershell
npm run build
npm run lint
npm test
```

## Arquitectura

- React, Vite, TypeScript y Tailwind CSS.
- React Router protege las rutas; TanStack Query está disponible en el proveedor de aplicación.
- Sesión, rol y empresa provienen de `services/sinotService.ts`; el proveedor de sesión los comparte con la UI.
- Los componentes consumen la capa `services/`, que conmuta entre mocks y Supabase con `VITE_USAR_MOCKS`.
- `components/layout` contiene el layout y el guard de roles; `components/ui` reúne badges, diálogos y estados de carga/error/vacío.
- `mocks/`, `types/` y `utils/` contienen los datos de demostración, los contratos tipados y el formato horario único de `America/Lima`.

## Usuarios ficticios por rol

Con los mocks activos, usa el selector **Rol demo** del encabezado:

| Rol | Usuario de demostración |
| --- | --- |
| superadmin | Usuario Demo Superadmin |
| gerente | Usuario Demo Gerente Técnico |
| coordinador | Usuario Demo Coordinación |
| tecnico | Usuario Demo Técnico |
| consulta | Usuario Demo Consulta |
| ventas | Usuario Demo Ventas |
| pantalla | Usuario Demo Pantalla |

No se necesitan contraseñas para esta demostración local. Los roles deben conectarse al proveedor de identidad y a las políticas RLS del backend antes de usar datos reales.

## Guía rápida para coordinación y gerencia

1. **Bandeja:** selecciona una fecha de lunes a sábado para revisar las marcaciones y los contadores de tardanzas y casos Por decidir.
2. **Novedades:** pulsa **Registrar novedad**, elige una persona y un tipo del catálogo; el ingreso en cliente también requiere su hora límite. Guardar recalcula/actualiza la bandeja.
3. **Fuera de hora:** selecciona **Autorizado** o **No autorizado**, elige un motivo y confirma. La acción queda bloqueada mientras se procesa.
4. **Validación:** en Memorándums, abre uno Por validar. Gerencia pulsa **Validar** para pasar a Por imprimir o **Anular** con motivo antes de que se imprima.
5. **Impresión y entrega:** registra la impresión de un memorándum validado. Luego coordinación registra fecha/hora de recepción y adjunta el cargo firmado; si la persona se negó a firmar, marca la casilla e indica un testigo.
6. **Cierre:** registra la explicación en texto o foto. Gerencia puede marcar Firme o Sin efecto una vez registrada la explicación o vencido el plazo. Sin efecto deja de contar para el art. 28.
7. **Filtros:** Impresos muestra memorándums en estado Impreso; Por entregar limita esos registros a los que no tienen fecha de entrega.

## Mocks y trabajo pendiente del backend

La demostración permite recorrer Bandeja, decisiones, novedades, todos los estados de memorándum, historial y configuración con personas inventadas. Los cambios permanecen en memoria y se reinician al recargar.

Para datos persistentes faltan contratos y permisos de backend para:

- `sinot_configuracion` y `sinot_reglas`: lectura/actualización por empresa y límites de tramo entregados por el núcleo.
- `sinot_tardanzas`: lectura, decisión de fuera de hora y actualización/re-cálculo por `sinot_procesar(fecha, empresa_id)`.
- `asistencia_personas`, `asistencia_novedades` y `asistencia_dia`: catálogos/personas, registro de novedades y fuente de marcaciones. Confirmar si el trigger o el frontend dispara `sinot_procesar`.
- `sinot_memorandums`, `sinot_memorandum_detalle` y `sinot_eventos`: consultas, detalle, validación con generación de PDF, impresión, entrega, explicación, cierre/anulación y auditoría.
- Bucket privado `sinot-documentos`: subida y URL firmada para PDF, cargo y explicación.
- Supabase Auth/perfiles: mapeo de rol vigente y `empresa_id`; políticas RLS que apliquen esos permisos por operación.

Sin mocks, esos métodos de Supabase que aún dependen de RPC, mapeos o permisos no están habilitados hasta que el backend confirme sus contratos. Los errores se muestran en la vista correspondiente.

## Revisión visual

Antes de aprobar, toma capturas con datos ficticios en **1366 × 768** y **360 × 800** para Bandeja, Memorándums, Historial y Configuración. Guarda las capturas fuera del repositorio.
