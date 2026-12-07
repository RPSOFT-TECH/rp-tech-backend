# SIMON v1.1: el contenido de la pantalla vive en RP-TECH

**Fecha:** 8 de diciembre de 2026

## Contexto

El front de SIMON agregó anuncios, cinta de texto, meta del mes, actividades, tema, música, mes fijado y notas de "sin registro". Los guardaba en su propio Supabase (simon-admin) o en el navegador, con políticas públicas y sin login. `simon-back` quedó congelado y el Sprint 5 pide que los módulos no tengan base propia.

## Decisión

- Todo eso pasa a RP-TECH, con el prefijo del módulo y las mismas reglas de permisos de la v1. Lee la TV de la empresa y quien lee el módulo; escriben superadmin, gerente y coordinador.
- Tema y música van en `simon_pantalla_estado`, que la TV ya escucha por Realtime, y se cambian con `simon_ajustar_pantalla`, como las órdenes con `simon_orden`.
- La nota de "sin registro" es un dato de asistencia (`asistencia_notas_dia`, como las novedades). La TV no lee la tabla: la recibe en el `motivo` de las vistas.
- La cinta guarda solo los mensajes manuales. Los automáticos los arma el front con los datos de las vistas.
- La bitácora de actividades solo admite agregar entradas.
- El ranking queda fuera: no hay una regla ni una fuente para los puntos.

## Consecuencias

- Las funciones de la v1 devuelven lo mismo. Solo agregan el `motivo` de la nota y el mes fijado cuando no se pide uno.
- El front tiene que conectarse a RP-TECH con sesión iniciada y dejar simon-admin (ver `docs/simon/guia-front-v11.md`).
