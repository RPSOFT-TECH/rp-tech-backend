# SIMON pasa a ser un módulo de RP-TECH

**Fecha:** 5 de diciembre de 2026.
**Origen:** documento *SIMON: Sprint 2, módulo de RP-TECH y cuatro vistas* y su ajuste del 4 de diciembre (núcleo de asistencia compartido con SINOT).

## Decisión

- Las tablas y funciones de SIMON viven en el proyecto de Supabase de RP-TECH, con migraciones en este repositorio.
  - Prefijo `simon_` para lo propio de la pantalla.
  - Prefijo `asistencia_` para el núcleo de asistencia, que también usa SINOT.
- Las migraciones del módulo **solo agregan**. La única excepción es el alta del rol `pantalla` en `roles`.
- SIMON lee los servicios directo de `casos` y `reportes`, sin copia. La función `simon-servicios` y el conector de `simon-back` quedan sin uso.
- Cada vista se calcula en la base con una función que devuelve el JSON del contrato (`docs/contrato-vistas-simon.md`). La pantalla solo dibuja.

## Contrato

- `docs/contrato-vistas-simon.md` es la copia del contrato v1, con los nombres del ajuste: `asistencia_dia` y `asistencia_importar_marcaciones`.
- Los ejemplos están en `docs/contrato-vistas-simon/*.json`.
- `python3 scripts/simon/verificar_contrato.py` comprueba que el contrato y los ejemplos coinciden.
- Un cambio se acuerda con el frente del frontend el mismo día, se aplica en los dos repositorios y se anota en esta carpeta.

## Pruebas antes de producción

No hay proyecto de pruebas de RP-TECH en la nube. Mientras no exista, el módulo se prueba en Supabase local (Docker) con datos ficticios y pasa a producción con aprobación, con respaldo y script para revertir, como el resto de despliegues.
