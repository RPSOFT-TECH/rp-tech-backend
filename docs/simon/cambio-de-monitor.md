# SIMON: copia de la pantalla y cambio del monitor (RPT-S6-T09 y T10)

Pasos para pasar el monitor de la empresa de la pantalla manual a la que lee de RP-TECH, sin interrupciones y con vuelta atrás en menos de 5 minutos.

## Las dos pantallas

| | Pantalla manual (hoy en el monitor) | Copia conectada a RP-TECH |
| --- | --- | --- |
| Despliegue | El actual (`simon-front-eight`). **No se toca ni se vuelve a desplegar** | Proyecto nuevo de Vercel, desde el mismo repositorio |
| Variable | Ninguna (o `NEXT_PUBLIC_SIMON_FUENTE=manual`, solo si algún día se vuelve a desplegar) | `NEXT_PUBLIC_SIMON_FUENTE=rptech` |
| Qué muestra | La configuración de la empresa (`simon_configuracion.fuente_servicios`) | Solo los casos de RP-TECH |
| Cuenta y pantalla | `TV-SALA-01` con su cuenta de pantalla | La misma |

Mientras la pantalla manual siga en "ambas", un caso de RP-TECH programado para hoy también aparece en ella. Antes de registrar en RP-TECH los servicios que hoy se escriben a mano (paso 2), el gerente pasa `fuente_servicios` a `manual` para que el monitor no los muestre dos veces. Este cambio no requiere desplegar. Efecto: el indicador "por llamar" deja de contar los casos atendidos de RP-TECH.

```sql
update public.simon_configuracion set fuente_servicios = 'manual'
where empresa_id = '<id de la empresa>';
```

## Pasos

1. **Publicar la copia (T09).** El equipo de SIMON despliega la copia con `NEXT_PUBLIC_SIMON_FUENTE=rptech` y entrega el enlace. El monitor sigue con la pantalla manual.
2. **Registrar en RP-TECH los servicios manuales (T10).** La coordinación crea en RP-TECH, con Nuevo caso, cada servicio que hoy escribe a mano en SIMON. La lista de lo que falta la da `simon_comparar_fuentes` (ver abajo).
3. **Comparar un día completo.** Las dos pantallas se ponen lado a lado. Al empezar, a mediodía y al cerrar el día, la coordinación corre la comparación. El día pasa si `iguales` es `true` las tres veces, o si cada diferencia tiene explicación anotada.
4. **Cambio del monitor.** Solo con la aprobación del coordinador. En el monitor se abre el enlace de la copia, con la misma cuenta de pantalla.
5. **Respaldo.** La pantalla manual queda publicada una semana más, sin cambios.

## Comparar

Con la sesión del coordinador o del gerente (en el admin de SIMON, o en el editor SQL con esa sesión):

```js
supabase.rpc('simon_comparar_fuentes', { p_pantalla: 'TV-SALA-01' })
```

- `faltan_en_rptech`: servicios escritos a mano que todavía no tienen caso en RP-TECH.
- `solo_en_rptech`: casos de RP-TECH que no están en la pantalla manual.
- `coinciden[].diferencias`: el mismo cliente con distinta fecha, estado o técnico.

## Volver a la pantalla manual (menos de 5 minutos)

1. En el monitor, abrir de nuevo el enlace de la pantalla manual (`simon-front-eight`) con la misma cuenta. No hay que desplegar nada.
2. Si la configuración se pasó a `manual` en el paso 2, se deja así: la pantalla manual sigue mostrando sus servicios.
3. Avisar a la coordinación para que siga escribiendo los servicios a mano mientras se corrige el problema.

Si el problema es de la base (una migración), la reversa de cada versión está en `docs/reversa/`.
