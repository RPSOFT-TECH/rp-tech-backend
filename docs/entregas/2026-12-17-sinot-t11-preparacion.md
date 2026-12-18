# Preparación de SINOT T11

## Alcance preparado en la rama

- `SINOT-SEBASTIAN` incorpora el `main` actualizado y las nueve migraciones
  SINOT consecutivas `20261217090000`–`20261217090800`.
- El contrato de `sinot_motivos` y sus pruebas pgTAP están en el repositorio.
- El paquete Python de BioTime está en `scripts/sinot_biotime/`; admite
  simulación sin envío y lotes de hasta 500 registros.
- La Bandeja obtiene las tardanzas, novedades y configuración desde Supabase
  con la sesión autenticada; el código no usa la clave de ingesta.

Esto no equivale a integrar SINOT en `main` ni a desplegarlo. No se ha conectado
ni aplicado ningún cambio a un proyecto Supabase remoto.

## Revisión y pruebas antes de producción

1. Abrir un PR de `SINOT-SEBASTIAN` a `main` y obtener revisión del equipo.
2. Exigir que pase `Pruebas de la base`: el workflow instala desde cero las
   migraciones y seeds con `supabase db reset` y ejecuta `supabase test db`.
3. En el proyecto de pruebas, comparar su historial de migraciones con los
   archivos del PR y verificar el flujo de ingesta y la Bandeja con datos del
   mismo día.
4. Antes de programar producción, el administrador debe inspeccionar el
   historial real del proyecto. Además de SINOT, la rama incluye estas seis
   migraciones RPT-S6 que pueden estar pendientes:
   `20261215100000`, `20261215110000`, `20261215120000`, `20261215130000`,
   `20261215140000` y `20261215150000`.
5. Si la producción solo tiene aplicada hasta `20261214120000`, coordinar el
   lote RPT-S6 pendiente y luego SINOT en orden. No usar `supabase db push`
   hasta revisar versiones, proyecto destino y efecto de cada migración.

## Pasos que requieren al administrador de Supabase

- Confirmar proyecto y versión real de la base; no compartir claves ni cadenas
  de conexión en el repositorio o el chat.
- Tomar y verificar un respaldo recuperable de producción antes de cambios.
- Aprobar el orden del lote pendiente de `main` y SINOT. Hacer primero la prueba
  en el proyecto de pruebas y validar los criterios de aceptación.
- Ejecutar la aplicación de producción con el procedimiento aprobado por
  RP-TECH, en una única transacción; guardar evidencia del estado previo,
  resultado posterior y versiones aplicadas.
- Probar en el proyecto de pruebas un procedimiento de reversa compatible con
  el estado real de la base. No ejecutar una reversa no probada en producción.
- Configurar los secretos de las Edge Functions en Supabase (incluida
  `SINOT_INGESTA_CLAVE` y el identificador de empresa) fuera del frontend y del
  repositorio.
- Después del despliegue, confirmar la ingesta idempotente y que la Bandeja
  muestra las tardanzas reales. La instalación y comparación diaria del agente
  en recepción corresponden a T13 y no se resuelven solo con el merge.

## Estado de validación local

- Agente BioTime: 24 pruebas unitarias aprobadas.
- Frontend: build/type-check, formato, lint y 16 pruebas aprobados. Las pruebas
  de interfaz existentes usan los datos simulados; la consulta real necesita
  validación contra el proyecto de pruebas.
- Migraciones y reversa: no probadas en una base local en este entorno. El
  workflow de GitHub ejecutará las pruebas SQL al abrir el PR; producción no se
  debe usar como entorno de prueba.
