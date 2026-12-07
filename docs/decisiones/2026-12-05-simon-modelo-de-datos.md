# SIMON-S2-T02: ajustes al modelo de datos del documento

**Fecha:** 5 de diciembre de 2026.
**Origen:** sección *Modelo de datos del módulo* del Sprint 2 de SIMON y su ajuste del 4 de diciembre.

- **Teléfono de WhatsApp en tabla aparte** (`asistencia_personas_contacto`). El documento lo pone en `asistencia_personas` y pide que solo lo lean superadmin, gerente y coordinador. El RLS de Postgres limita filas, no columnas: en una tabla aparte ese permiso se cumple sin tocar nada más.
- **`simon_pantallas.usuario_id`.** Es el perfil de la TV (rol `pantalla`). El documento pide que la pantalla solo vea y ordene a la suya, y el modelo no decía qué usuario es cada pantalla.
- **Tolerancia en minutos** (`tolerancia_minutos = 5`), según el ajuste, con los tramos leve, grave y muy grave (15, 45 y 60).
- **`asistencia_novedades.detalle`.** Motivo o comentario de la novedad, por ejemplo el de una licencia.
- **Empresas nuevas.** No se agrega un disparador a `empresas`, porque sería cambiar una tabla existente. La configuración inicial se crea con `simon_preparar_empresa(empresa)`, que la migración ejecuta para las empresas existentes y `seeds/04_simon.sql` para las de prueba.
- **Usuario de prueba de la TV:** `tv-sala@simon.local`. No termina en `.test` para no cambiar la prueba existente que cuenta los perfiles de prueba.
- **Lo que la pantalla sí puede leer de RP-TECH.** Por las reglas existentes, cualquier usuario con un rol vigente lee los catálogos y los datos de su empresa (`puede_ver_empresa`). Con el rol `pantalla` eso incluye:
  - los catálogos;
  - la fila de su empresa;
  - las conformidades a distancia, que guardan solo el código cifrado y no el enlace.

  No lee casos, reportes, clientes ni personas. Cerrarlo del todo exigiría cambiar una función existente, que el documento prohíbe. Queda para decidir con Coordinación.
