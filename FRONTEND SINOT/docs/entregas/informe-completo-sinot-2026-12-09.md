# Informe completo — SINOT Asistencia

**Actualizado:** 11 de diciembre de 2026
**Rama:** `SEBASTIAN-VISTAS`
**Repositorio:** `RPSOFT-TECH/rp-tech-frontend`
**Commit base antes de correcciones:** `4a6a9eee1fb001bbb0429e6e29fcce2f7e722c8c`
**Estado general:** frontend funcional en modo demostración con mocks; integración real pendiente de contratos y permisos del backend.

## 1. Resumen ejecutivo

Se preparó el módulo web de Asistencia como un proyecto independiente dentro de `FRONTEND SINOT`. Incluye las cuatro vistas solicitadas, control de acceso por rol, datos ficticios, flujos de memorándum, documentación y pruebas. El proyecto arranca desde su propia carpeta con `npm run dev`; no se cambió la aplicación Next.js que ya existe en la raíz.

El módulo se puede recorrer y probar localmente. **Todavía no debe considerarse conectado a producción:** varias consultas y acciones de Supabase muestran errores `TODO(backend)` porque faltan definiciones de RPC, RLS, autenticación, estructura final de tablas y almacenamiento.

## 2. Cómo ejecutarlo

Desde PowerShell, en la raíz del repositorio:

```powershell
Set-Location 'FRONTEND SINOT'
npm run dev
```

Para validar cambios desde esa misma carpeta:

```powershell
npm run build
npm run lint
npm test
npm run format:check
```

El frontend debe ejecutarse con `VITE_USAR_MOCKS=true` para la demostración. La plantilla `.env.example` no contiene credenciales reales; `.env.local` está excluido de Git. El servidor de desarrollo se detuvo después de comprobarlo; el comando anterior lo vuelve a iniciar.

## 3. Tecnología y estructura

- **React, Vite y TypeScript** para la aplicación independiente.
- **Tailwind CSS** para estilos; **React Router** para rutas y navegación; **TanStack Query** configurado en el punto de entrada.
- **Supabase JS** disponible detrás de `services/`.
- `src/pages/`: Bandeja del día, Memorándums, Historial por persona, Configuración y pruebas de interacción.
- `src/services/`: funciones de acceso a datos y selección entre mocks/Supabase.
- `src/mocks/`, `src/types/`, `src/utils/`: datos de demostración, tipos y formato horario Lima.
- `src/components/layout/`, `src/components/ui/`: layout, menú, guard de roles, badges, estados de vista y diálogo de confirmación.
- `README.md`: instrucciones rápidas y guía de coordinación/gerencia.

La sesión, el rol y la empresa se obtienen mediante `sinotService.ts` y se comparten con `SesionContext`. El mapeo real de Supabase Auth a perfil, rol vigente y empresa todavía está marcado como pendiente.

## 4. Funcionalidades implementadas

### Bandeja del día

- Fecha seleccionable de lunes a sábado, usando `America/Lima`; por defecto toma hoy en Lima.
- Tabla compacta en escritorio y tarjetas en móvil, con trabajador, hora, minutos, tramo, estado, ocurrencia y acción.
- Etiquetas con texto e icono: el estado no depende solo del color.
- Indicadores de tardanzas y casos Por decidir.
- Casos Por decidir con Autorizado/No autorizado, motivo de catálogo y confirmación; se evita el doble envío durante el procesamiento.
- Modal de novedad con persona, tipo, fecha, motivo y hora límite cuando corresponde a ingreso en cliente.
- La capa `services/` dispara o simula el recálculo del día. El mecanismo definitivo debe confirmarse con backend.

### Memorándums

- Filtros para Por validar, Por imprimir, Impresos, Por entregar, plazo vencido, Entregados, Firme, Sin efecto y Anulado.
- Impresos se filtra por estado `impreso`; Por entregar exige además `entregado_en` vacío. El servicio Supabase deja `TODO(backend)` para confirmar que ese campo sea el criterio canónico.
- Detalle de persona, periodo, número acumulado, tardanzas asociadas, novedades y eventos.
- Enlace a PDF cuando hay ruta disponible; en mocks la URL es demostrativa.
- Validar y anular con permisos de gerencia. Anular requiere motivo y solo se ofrece antes de imprimir.
- Registrar impresión únicamente para un memorándum validado.
- Registrar entrega con fecha/hora, foto del cargo firmado o negativa a firmar con testigo obligatorio.
- Registrar explicación en texto o archivo; el cierre Firme/Sin efecto requiere explicación registrada o plazo vencido.
- Sin efecto muestra que deja de contar para el art. 28.

### Historial por persona

- Selección desde catálogo con campo de búsqueda; no se escribe una persona libremente.
- Muestra el conteo del periodo, tardanzas, estados, memorándums y eventos asociados.

### Configuración

- Selección de periodo mensual o semanal.
- Edición de acción para las cuatro ocurrencias y formato de numeración con vista previa.
- Días de descuento visibles como cero y no editables.
- Límites de tramo mostrados desde la configuración recibida, en modo lectura.
- Confirmación antes de guardar cambios que afectan periodo o reglas.

### Roles y flags

- `superadmin` y `gerente`: módulo completo y Configuración.
- `coordinador`: Bandeja, decisiones, novedades, entrega y explicación; sin Configuración ni acciones reservadas a Gerencia.
- `tecnico`, `consulta`, `ventas` y `pantalla`: menú oculto y acceso a rutas restringido con mensaje claro.
- Selector local **Rol demo** para los usuarios ficticios; no es autenticación real.
- `VITE_SINOT_WHATSAPP=false` mantiene WhatsApp fuera del alcance. Si se activa, solo aparecen placeholders vacíos para Mensajes y configuración relacionada.

## 5. Datos ficticios y seguridad

- Mocks con 18 personas ficticias y usuarios demo para los siete roles indicados; la Bandeja muestra 15 personas con tardanza o caso Por decidir en el día de revisión.
- Incluyen casos de tramo, ocurrencias, ingreso en cliente, permiso, memorándums en distintos estados, plazo vencido y negativa con testigo.
- Los cambios de mock viven en memoria y se pierden al recargar la página.
- `.env.local`, PDFs, logs y capturas están ignorados. La única plantilla de entorno incluida es `.env.example`.
- No se incluyeron nombres, teléfonos ni marcaciones de personas reales.
- Los archivos aceptan los tipos permitidos por el servicio y tienen límite de 5 MB.

## 6. Verificaciones realizadas

| Comprobación | Resultado |
| --- | --- |
| `npm run build` | Correcto |
| `npm run lint` | Correcto, sin errores ni warnings de ESLint |
| `npm test` | 9 pruebas pasan sin advertencias `act()` |
| `npm run format:check` | Correcto |
| `npm run dev` | Inicia Vite desde `FRONTEND SINOT` |
| Navegador | Las cuatro rutas cargaron |
| Responsive | Las cuatro vistas comprobadas a 1366 × 768 y 360 × 800; sin desbordamiento horizontal |

Las nueve pruebas cubren guard de roles, datos y decisión de la Bandeja, validación, acciones por estado y rol, desaparición del mensaje al cambiar de memorándum, requisito de testigo, confirmación de Configuración y periodo semanal.

En escritorio, las 15 filas de tardanzas/casos Por decidir de la Bandeja caben completas a 1366 × 768, con la última fila dentro del viewport. En móvil se muestran tarjetas para las tablas de detalle de Memorándums, Historial y Configuración; el selector de rol y los botones de Validar/Anular no desbordan el viewport.

No se guardaron capturas. Recuerda tomarlas con datos ficticios en ambas resoluciones, fuera del repositorio.

## 7. Qué depende del backend

Antes de conectar datos reales se deben definir y validar:

1. **Auth y empresa:** tabla/perfil para asociar usuario autenticado, rol activo y `empresa_id`; políticas RLS por rol y empresa.
2. **Lecturas:** contratos de `sinot_configuracion`, `sinot_reglas`, `sinot_tardanzas`, `sinot_memorandums`, `sinot_memorandum_detalle`, `sinot_eventos`, `asistencia_personas`, `asistencia_novedades` y `asistencia_dia`.
3. **Acciones de negocio:** RPC o endpoints para validar, anular, imprimir, entregar y cerrar memorándums; decisiones fuera de hora; auditoría en `sinot_eventos`.
4. **Recálculo:** confirmar si el registro/actualización de novedades y decisiones invoca `sinot_procesar(fecha, empresa_id)` desde un trigger o desde el frontend.
5. **Documentos:** subida privada al bucket `sinot-documentos`, reglas de tipo/tamaño y URLs firmadas para PDF, cargo y explicación.
6. **Catálogos y tramos:** fuente oficial de motivos y tipos; límites de tramo deben llegar desde la configuración del núcleo, no definirse en la UI.

Hasta cerrar estos puntos, el modo Supabase muestra errores explícitos en vez de presentar operaciones incompletas como exitosas.

## 8. Observaciones y pendientes conocidos

- El filtro Supabase Por entregar usa `estado = impreso AND entregado_en IS NULL`; backend debe confirmar el nombre y la semántica definitiva del campo de entrega.
- En modo Supabase todavía faltan los contratos de autenticación, RLS, RPCs/transiciones, catálogo y almacenamiento descritos en la sección siguiente.
- Revisar con backend el alcance de recálculo al decidir o anular y cómo se actualizan conteo/acciones para fechas históricas.
- El hash citado arriba corresponde a la base de esta ronda; el informe no puede incluir el hash del commit que lo contiene sin cambiarlo.

## 9. Publicación y estado de Git

Los tres commits de implementación y documentación previamente publicados en `SEBASTIAN-VISTAS`:

1. `5c1621b` — `SINOT-S1-T12 A: implementación módulo Asistencia`
2. `214c625` — `SINOT-S1-T12 B: verificación build lint pruebas`
3. `4a6a9ee` — `SINOT-S1-T12 C: documentación de Asistencia`

La rama base fue subida a `https://github.com/RPSOFT-TECH/rp-tech-frontend/tree/SEBASTIAN-VISTAS`; el HEAD de esos tres commits era el hash indicado arriba. Las correcciones de esta ronda están en un commit local con el identificador `SINOT-S1-T12`; no se hizo push.

La raíz del repositorio conserva modificaciones y archivos no rastreados ajenos a `FRONTEND SINOT`; permanecen fuera del commit de esta tarea.
