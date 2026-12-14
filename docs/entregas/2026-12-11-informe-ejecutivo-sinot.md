# Informe ejecutivo: Sprint 1 de SINOT

**Fecha:** 11 de diciembre de 2026  
**Proyecto:** RP-TECH — módulo SINOT  
**Tema:** Estado de implementación de avisos y memorándums por tardanzas  
**Responsable del informe:** Equipo de desarrollo

---

## 1. Resumen ejecutivo

El módulo SINOT ha avanzado en la implementación del backend y del frontend. Los componentes correspondientes a las tareas **SINOT-S1-T10**, **SINOT-S1-T11** y **SINOT-S1-T12** se encuentran desarrollados y documentados.

El backend ya cuenta con el modelo de datos, el procesamiento de tardanzas, la generación del PDF del memorándum y el mecanismo de impresión. El frontend contiene las pantallas de Asistencia para demostración y operación prevista.

Sin embargo, el módulo aún no puede considerarse terminado en un entorno real de producción. Falta completar la integración persistente entre el frontend y Supabase, iniciar y ejecutar las pruebas locales del backend y realizar la prueba completa desde el huellero hasta la entrega del memorándum.

## 2. Objetivo del módulo

El objetivo de SINOT es permitir que las tardanzas registradas por el huellero lleguen a RP-TECH, sean clasificadas y contabilizadas, y permitan generar avisos, advertencias y memorándums por tardanzas.

El flujo previsto es el siguiente:

1. El huellero registra la marcación en BioTime.
2. El agente de recepción envía las marcaciones a RP-TECH.
3. RP-TECH guarda las marcaciones sin duplicarlas.
4. SINOT calcula la asistencia y clasifica la tardanza.
5. El sistema genera la acción correspondiente.
6. La coordinación revisa y envía los avisos o advertencias.
7. El Gerente Técnico valida el memorándum.
8. El sistema genera el PDF.
9. El agente de recepción descarga y imprime el memorándum.
10. La secretaría registra la entrega, la firma y el resultado.

## 3. Alcance implementado

### 3.1. Backend

El backend implementado incluye:

- Recepción de marcaciones de BioTime.
- Deduplicación mediante `id_biotime`.
- Registro de personas nuevas como pendientes de revisión.
- Cálculo del día de asistencia.
- Clasificación de tardanzas.
- Conteo de tardanzas por periodo.
- Generación de acciones según la vez en el periodo.
- Estados y transiciones de memorándums.
- Auditoría de cambios.
- Generación de PDF.
- Numeración correlativa.
- Control de impresión.
- Confirmación de impresión exitosa o fallida.
- URLs firmadas por diez minutos.
- Restricción de acceso por rol y empresa.

Las tablas principales SINOT son:

| Tabla | Función |
|---|---|
| `sinot_configuracion` | Configura periodo, horario, modo, proveedor y numeración. |
| `sinot_reglas` | Define la acción según la ocurrencia de tardanza. |
| `sinot_tardanzas` | Guarda las tardanzas y su estado. |
| `sinot_mensajes` | Guarda los mensajes de WhatsApp. |
| `sinot_plantillas` | Contiene las plantillas de aviso y memorándum. |
| `sinot_memorandums` | Guarda el estado y los datos del memorándum. |
| `sinot_memorandum_detalle` | Relaciona el memorándum con las tardanzas y mensajes. |
| `sinot_eventos` | Registra los cambios realizados. |

### 3.2. SINOT-S1-T10: Memorándum en PDF

Se implementó la generación del memorándum por tardanzas:

- Generación de PDF A4 con `pdf-lib`.
- Información de la persona, cargo, área y periodo.
- Tabla de tardanzas.
- Tabla de avisos enviados.
- Número correlativo configurable.
- Número acumulado de memorándums vigentes.
- Fecha de validación del Gerente Técnico.
- Guardado del PDF en el bucket privado `sinot-documentos`.
- Cálculo y almacenamiento de la huella SHA-256.
- Cambio del estado a `por_imprimir` después de validar.
- Impedimento de impresión sin la validación previa.
- Continuación en varias páginas cuando exceda la capacidad de una hoja.

La implementación se encuentra en:

- `supabase/functions/sinot-memorandum-pdf/index.ts`
- `supabase/functions/sinot-memorandum-pdf/pdf.ts`
- `supabase/migrations/20261209100000_sinot_memorandum_estados.sql`

### 3.3. SINOT-S1-T11: Impresión

Se implementó el contrato de impresión del servidor:

- Autenticación mediante cabecera `x-sinot-clave`.
- Operación `GET` para listar documentos por imprimir.
- Operación `POST` para confirmar el resultado.
- URL firmada con vigencia de diez minutos.
- Confirmación de impresión como exitosa o con error.
- Conservación del documento en `por_imprimir` si ocurre un error.
- Registro de intentos y detalle del error.
- Registro del evento correspondiente.
- Exclusión de documentos impresos de la siguiente consulta.

La implementación se encuentra en:

- `supabase/functions/sinot-impresion/index.ts`
- `supabase/migrations/20261209110000_sinot_impresion.sql`
- `supabase/tests/database/sinot_impresion.test.sql`

### 3.4. Frontend SINOT

El proyecto de frontend se encuentra en la carpeta independiente `FRONTEND SINOT`.

Incluye las siguientes vistas:

#### Bandeja del día

- Selección de fecha de lunes a sábado.
- Visualización de tardanzas del día.
- Contadores de tardanzas y casos por decidir.
- Decisión `Autorizado` o `No autorizado` para casos fuera de hora.
- Registro de novedades.
- Selección de ingreso en cliente, permiso, licencia o vacaciones.
- Indicadores de tramo y ocurrencia.
- Mensaje de WhatsApp deshabilitado por configuración.
- Diseño compacto para escritorio y tarjetas para móvil.

#### Memorándums

- Filtros por estado:
  - Por validar.
  - Por imprimir.
  - Impresos.
  - Por entregar.
  - Plazo vencido.
  - Entregados.
  - Firme.
  - Sin efecto.
  - Anulado.
- Validación y anulación por Gerencia.
- Registro de impresión.
- Registro de entrega.
- Cargo firmado o negativa a firmar con testigo.
- Registro de explicación mediante texto o archivo.
- Cierre como Firme o Sin efecto.
- Visualización de detalles y eventos asociados.

#### Historial por persona

- Búsqueda y selección de persona.
- Tardanzas del periodo.
- Conteo de tardanzas.
- Memorándums acumulados.
- Estados de memorándums.
- Eventos relacionados.

#### Configuración

- Periodo mensual o semanal.
- Vista previa del formato de numeración.
- Acción para la primera, segunda y tercera ocurrencia.
- Acción para la cuarta ocurrencia en adelante.
- Días de descuento en estado de solo lectura.
- Confirmación antes de guardar cambios que afecten el conteo.

#### Seguridad visual por rol

- Superadmin: acceso completo.
- Gerente Técnico: acceso completo.
- Coordinador: operaciones de asistencia, decisiones, novedades, entrega y explicación.
- Técnico, Consulta, Ventas y Pantalla: acceso restringido.
- La Configuración solo está disponible para Superadmin y Gerente.

## 4. Reglas funcionales consideradas

- Una persona sin permiso de reglamento no genera tardanza.
- La primera tardanza genera un aviso.
- La segunda tardanza genera una advertencia.
- La tercera tardanza genera el memorándum.
- Desde la cuarta tardanza se genera un nuevo memorándum por cada tardanza.
- El conteo se reinicia al comenzar el siguiente periodo.
- Los memorándums acumulados siguen contando para el artículo 28.
- Una novedad que justifica el día puede anular una tardanza.
- La anulación recalcula el conteo.
- Una tardanza fuera de hora no se cuenta hasta que Coordinación decida si fue autorizada.
- Una decisión autorizada se considera tardanza muy grave.
- Una decisión no autorizada queda registrada como inasistencia.
- Un memorándum sin efecto deja de contar para el artículo 28.
- Un memorándum impreso puede pasar a entrega.
- La explicación del trabajador debe registrarse dentro del plazo previsto.
- La entrega sin firma requiere un testigo.
- Ningún documento se imprime sin validación del Gerente Técnico.

## 5. Pruebas realizadas

### Frontend

Se realizaron las siguientes verificaciones en la carpeta `FRONTEND SINOT`:

| Verificación | Resultado |
|---|---|
| Pruebas unitarias e interacción | 9 pruebas aprobadas |
| ESLint | Aprobado |
| Responsive escritorio | Comprobado en 1366 × 768 |
| Responsive móvil | Comprobado en 360 × 800 |
| Navegación de las vistas | Implementada |
| Datos de demostración | 18 personas ficticias |

Las pruebas frontend cubren:

- Acceso por rol.
- Visualización de la Bandeja.
- Decisiones fuera de hora.
- Acciones disponibles según estado del memorándum.
- Validación de permisos.
- Eliminación del mensaje de éxito al cambiar de memorándum.
- Requisito de testigo para una negativa a firmar.
- Confirmación de cambios de configuración.

### Backend

El repositorio contiene pruebas pgTAP para:

- Recepción de marcaciones.
- Procesamiento de tardanzas.
- Generación y estados del memorándum.
- Confirmación de impresión.
- Permisos y aislamiento por empresa.

Las pruebas de base no pudieron ejecutarse todavía porque el stack local de Supabase no está iniciado. PostgreSQL respondió `ECONNREFUSED` en `127.0.0.1:54322`.

## 6. Riesgos y pendientes

### 6.1. Integración frontend-backend

El frontend funciona actualmente con datos ficticios. Varias operaciones que usan Supabase todavía están marcadas como pendientes de contrato backend.

Es necesario completar:

- Mapeo de usuario autenticado a perfil, rol y empresa.
- Lectura real de configuración y reglas.
- Lectura real de la Bandeja del día.
- Registro real de decisiones fuera de hora.
- Registro real de novedades.
- Lectura real del historial por persona.
- Validación real de memorándums.
- Generación y descarga real de PDFs.
- Registro real de entrega y explicación.
- Registro real de firma, testigo o negativa.
- Cierre real como Firme o Sin efecto.
- Confirmación del disparador de `sinot_procesar` ante una novedad.

### 6.2. Compilación del frontend

La compilación del frontend presentó un problema de configuración que debe corregirse antes de generar el despliegue:

- No encuentra el módulo de tipos de `node:path`.
- No encuentra la variable `__dirname`.
- Se requiere revisar las dependencias y configuración de TypeScript/Vite.

Las pruebas y ESLint sí se ejecutaron correctamente.

### 6.3. Infraestructura y configuración

Antes de pasar a producción se debe configurar:

- `SINOT_INGESTA_CLAVE`.
- `SINOT_INGESTA_TOKEN`, si se mantiene compatibilidad con la integración existente.
- `SINOT_EMPRESA_ID`.
- `SINOT_IMPRESION_CLAVE`.
- `SINOT_IMPRESION_EMPRESA_ID`.
- Variables del PDF:
  - `SUPABASE_URL`.
  - `SUPABASE_ANON_KEY`.
  - `SUPABASE_SERVICE_ROLE_KEY`.
- Bucket privado `sinot-documentos`.
- Políticas RLS de las tablas SINOT.

Las claves reales no deben incluirse en el repositorio ni compartirse en documentos.

### 6.4. WhatsApp

El frontend no debe enviar WhatsApp hasta que:

- Meta aprueba las plantillas.
- Se configure la cuenta de WhatsApp.
- Se defina el proveedor.
- Se implemente el control de envío y deduplicación.
- Coordinación aprueba los mensajes desde la interfaz.

Actualmente el frontend mantiene esta sección deshabilitada.

## 7. Estado por tarea

| Tarea | Alcance | Estado |
|---|---|---|
| SINOT-S1-T10 | Memorándum en PDF, numeración, estados y almacenamiento | Implementada |
| SINOT-S1-T11 | Contrato de impresión y confirmación | Implementada |
| SINOT-S1-T12 | Pantallas de Asistencia en RP-TECH | Implementada en modo demostración |
| SINOT-S1-T13 | Prueba punta a punta, producción y documentación operativa | Pendiente |

## 8. Trabajos pendientes antes de producción

1. Iniciar Docker y Supabase local.
2. Ejecutar la migración completa.
3. Ejecutar todas las pruebas pgTAP.
4. Corregir la configuración de compilación del frontend.
5. Completar la integración real entre el frontend y las RPC.
6. Aplicar y verificar las políticas RLS.
7. Validar el mapa de autenticación, rol y empresa.
8. Desplegar las Edge Functions.
9. Configurar los secretos de producción.
10. Verificar el bucket privado y las URLs firmadas.
11. Ejecutar una prueba con marcaciones reales desde el 1 de noviembre.
12. Generar y validar un memorándum real.
13. Descargar e imprimir el documento en recepción.
14. Registrar una entrega, firma o negativa con testigo.
15. Registrar explicación y resultado final.
16. Aprobar el funcionamiento con Gerencia y Coordinación.
17. Realizar revisión visual en 1366 × 768 y 360 × 800.
18. Preparar el manual corto para Coordinación y Gerencia.
19. Obtener la aprobación formal para pasar a producción.

## 9. Criterios de aceptación pendientes

Según el alcance del Sprint 1, el sistema estará listo para producción cuando:

- `npx supabase test db` pase completamente.
- Ninguna migración SINOT modifique tablas de RP-TECH o del núcleo `asistencia_*`.
- Las tablas SINOT puedan reconstruirse desde las migraciones.
- Las funciones SINOT respeten permisos y empresas.
- Ningún memorándum se imprima sin validación.
- Ningún mensaje se envíe dos veces.
- La persona sin teléfono quede visible con la indicación correspondiente.
- El PDF tenga la información oficial completa.
- La impresión genere el estado correcto.
- Un error de impresión conserve el documento por imprimir.
- La entrega quede registrada con firma o testigo.
- La explicación y el resultado final queden auditados.
- La prueba complete el flujo desde el huellero hasta la entrega.

## 10. Conclusión

El desarrollo de SINOT tiene una base sólida en backend y frontend.

El avance más importante confirmado es:

- La recepción y procesamiento de marcaciones está implementada.
- El modelo de tardanzas y memorándums está creado.
- El PDF y su numeración están implementados.
- El contrato de impresión está implementado.
- Las vistas principales del frontend existen y funcionan en modo demostración.
- Las pruebas frontend principales están aprobadas.

El riesgo principal es que el módulo todavía no está integrado ni probado de punta a punta. Antes de usarlo con datos reales se deben completar la autenticación y RLS, los contratos reales de Supabase, el despliegue de las funciones, la ejecución de las pruebas pgTAP y la prueba operacional completa.
