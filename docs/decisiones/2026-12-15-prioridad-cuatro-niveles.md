# Prioridad del caso en cuatro niveles (RPT-S6-T04)

**Fecha:** 15 de diciembre de 2026

## Decisiones

- `casos.prioridad` pasa de normal/urgente a cuatro niveles, como dicen las decisiones del Sprint 6:
  - **crítica:** máquina parada con entrega comprometida; se atiende el mismo día.
  - **alta:** máquina parada; 24 horas.
  - **media:** imprime con falla; de 48 a 72 horas. Es el valor por defecto.
  - **programada:** mantenimiento, instalación, capacitación o perfilación; según la agenda.
- Los casos urgentes pasan a alta y los normales a media. La traducción de los datos no pasa por el historial, porque no es una decisión de nadie.
- Mientras quede alguna pantalla que envíe normal o urgente (por ejemplo, el frontend en producción antes de publicar el nuevo), la base traduce urgente a alta y normal a media. Así la base y el frontend pueden pasar a producción en momentos distintos.
- `cambiar_prioridad` acepta los cuatro niveles; normal y urgente también, y los traduce.
- El historial de prioridad guarda los valores tal como se registraron. Las pantallas muestran normal como Media y urgente como Alta.
- Lista de casos: primero los abiertos, por nivel y, dentro de cada nivel, el más antiguo arriba, con los días que lleva abierto. Los cerrados y anulados no se borran: aparecen al final o en sus bandejas.
- SIMON recibe `prioridad_nivel` desde la v1.4. Su campo `prioridad` sigue en urgente (crítica y alta) o normal (media y programada).
