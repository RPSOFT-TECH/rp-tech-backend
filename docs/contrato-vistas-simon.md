# Contrato de las vistas de SIMON (v1.2)

Copia de la sección **Contrato de las vistas (v1)** del documento *SIMON: Sprint 2, módulo de RP-TECH y cuatro vistas*, con el **ajuste del 4 de diciembre de 2026** (núcleo de asistencia compartido con SINOT). El mismo archivo está en `simon-front` (`docs/contrato-vistas-simon.md`).

- Un cambio a este contrato lo acuerdan los dos frentes el mismo día, se aplica en los dos repositorios y se anota en `docs/decisiones/`.
- Por el ajuste, las funciones de apoyo de asistencia se llaman `asistencia_dia` y `asistencia_importar_marcaciones` (antes `simon_asistencia_dia` y `simon_importar_marcaciones`). Las cuatro funciones de las vistas y `simon_orden` conservan el prefijo `simon_`.
- El tramo de la tardanza (leve, grave, muy grave, fuera de hora) **no viaja** en el contrato de las vistas: es para SINOT. Un ingreso fuera de hora se muestra como tardanza con sus minutos.

Cada vista es una función de la base (RPC) que devuelve un JSON.

La pantalla la llama con `supabase.rpc` cada vez que muestra la vista.

Sin fecha, la función usa la de hoy en Lima.

Las listas llegan ya ordenadas.

Los ejemplos usan nombres ficticios.

## Valores fijos

### Estados de servicio

- `programado`
- `atendiendo`
- `en_espera`
- `sin_tecnico`
- `terminado`

### Atención

- `visita`
- `remoto`
- `local`

### Prioridad

- `normal`
- `urgente`

### Estados de asistencia

- `a_tiempo`
- `tardanza`
- `sin_registro`
- `falta`
- `no_aplica`
- `pendiente`

### Evolución

- `mejoro`
- `empeoro`
- `se_mantuvo`
- `sin_datos`

---

## Vistas

### `simon_vista_programacion(p_pantalla text, p_fecha date)`

```json
{
  "fecha": "2026-12-03",
  "fuente": "ambas",
  "indicadores": {
    "servicios_hoy": 17,
    "urgentes": 0,
    "atendiendo": 0,
    "sin_tecnico": 2,
    "por_llamar": 3
  },
  "servicios": [
    {
      "n": 1,
      "origen": "rptech",
      "numero_orden": "OS-2026-00152",
      "cliente": "Textiles Andinos S.A.C.",
      "atencion": "visita",
      "servicio": "Mantenimiento",
      "maquina": "DTF",
      "tecnico": "Luis",
      "acompanante": null,
      "fecha": "2026-12-03",
      "hora": "08:00",
      "prioridad": "normal",
      "estado": "programado",
      "motivo_espera": null
    },
    {
      "n": 5,
      "origen": "manual",
      "numero_orden": null,
      "cliente": "Estampados Lucero",
      "atencion": "local",
      "servicio": "Perfilación",
      "maquina": "DTF",
      "tecnico": null,
      "acompanante": null,
      "fecha": "2026-12-02",
      "hora": null,
      "prioridad": "normal",
      "estado": "sin_tecnico",
      "motivo_espera": null
    }
  ]
}
```

---

### `simon_vista_puntualidad_dia(p_pantalla text, p_fecha date)`

```json
{
  "fecha": "2026-12-03",
  "hora_entrada": "08:45",
  "tolerancia_hasta": "08:50",
  "limite_pasado": true,
  "resumen": {
    "a_tiempo": 9,
    "tardanzas": 4,
    "sin_registro": 1,
    "faltas": 0,
    "no_aplica": 1,
    "pendientes": 0,
    "personal": 15
  },
  "personas": [
    {
      "orden": 1,
      "persona_id": "uuid",
      "nombre": "Luis Ramos",
      "equipo_tecnico": true,
      "estado": "a_tiempo",
      "hora": "08:34",
      "minutos": null,
      "en_cliente": false,
      "motivo": null
    },
    {
      "orden": 10,
      "persona_id": "uuid",
      "nombre": "Ana Torres",
      "equipo_tecnico": false,
      "estado": "tardanza",
      "hora": "08:51",
      "minutos": 6,
      "en_cliente": false,
      "motivo": null
    },
    {
      "orden": 15,
      "persona_id": "uuid",
      "nombre": "Rosa Quispe",
      "equipo_tecnico": false,
      "estado": "no_aplica",
      "hora": null,
      "minutos": null,
      "en_cliente": false,
      "motivo": "Vacaciones"
    }
  ],
  "semana": {
    "desde": "2026-11-30",
    "hasta": "2026-12-05",
    "promedio": 88,
    "dias": [
      {
        "fecha": "2026-11-30",
        "a_tiempo": 9,
        "ingresos": 12,
        "porcentaje": 75
      },
      {
        "fecha": "2026-12-04",
        "a_tiempo": 0,
        "ingresos": 0,
        "porcentaje": null
      }
    ]
  },
  "equipos": [
    {
      "equipo": "tecnico",
      "a_tiempo": 16,
      "ingresos": 20,
      "porcentaje": 80
    },
    {
      "equipo": "resto",
      "a_tiempo": 36,
      "ingresos": 39,
      "porcentaje": 92
    }
  ],
  "meta": "Meta de mañana: 0 tardanzas"
}
```

---

### `simon_vista_puntualidad_semana(p_pantalla text, p_lunes date)`

Sin `p_lunes`, devuelve la última semana completa.

```json
{
  "desde": "2026-11-23",
  "hasta": "2026-11-28",
  "dias": [
    {
      "fecha": "2026-11-23",
      "feriado": false
    }
  ],
  "personas": [
    {
      "persona_id": "uuid",
      "nombre": "Luis Ramos",
      "equipo_tecnico": true,
      "celdas": [
        {
          "fecha": "2026-11-23",
          "estado": "a_tiempo"
        },
        {
          "fecha": "2026-11-24",
          "estado": "tardanza",
          "minutos": 12
        },
        {
          "fecha": "2026-11-25",
          "estado": "sin_registro"
        },
        {
          "fecha": "2026-11-26",
          "estado": "falta"
        },
        {
          "fecha": "2026-11-27",
          "estado": "no_aplica",
          "motivo": "Permiso"
        },
        {
          "fecha": "2026-11-28",
          "estado": "a_tiempo"
        }
      ],
      "a_tiempo": 2,
      "ingresos": 3
    }
  ]
}
```

---

### `simon_vista_puntualidad_mes(p_anio int, p_mes int)`

Sin año ni mes, aplica la regla de la sección **Reglas de las vistas** (mes en curso con dos semanas completas o, si no, el anterior).

```json
{
  "anio": 2026,
  "mes": 11,
  "periodo": "cerrado",
  "al": null,
  "semanas": [
    {
      "desde": "2026-11-02",
      "hasta": "2026-11-07",
      "completa": true
    },
    {
      "desde": "2026-11-09",
      "hasta": "2026-11-14",
      "completa": true
    },
    {
      "desde": "2026-11-16",
      "hasta": "2026-11-21",
      "completa": true
    },
    {
      "desde": "2026-11-23",
      "hasta": "2026-11-28",
      "completa": true
    }
  ],
  "personas": [
    {
      "persona_id": "uuid",
      "nombre": "Luis Ramos",
      "equipo_tecnico": true,
      "porcentajes": [
        50,
        67,
        null,
        100
      ],
      "evolucion": {
        "tipo": "mejoro",
        "pp": 50
      }
    }
  ]
}
```

---

## Funciones de apoyo

### `asistencia_dia(p_desde date, p_hasta date)`

Filas con:

- `persona_id`;
- `fecha`;
- `estado`;
- `hora_ingreso`;
- `minutos`;
- `en_cliente`;
- `motivo`.

La usan las tres vistas de puntualidad y el formulario de marcaciones.

### `asistencia_importar_marcaciones(p_archivo text, p_filas jsonb)`

Cada fila:

```json
{
  "codigo": "12",
  "nombre": "RAMOS/LUIS",
  "fecha": "2026-11-03",
  "hora": "08:34:12"
}
```

Devuelve:

```json
{
  "importacion_id": "...",
  "filas": 0,
  "insertadas": 0,
  "repetidas": 0,
  "personas_nuevas": 0,
  "errores": [
    {
      "fila": 0,
      "motivo": "..."
    }
  ]
}
```

### `simon_orden(p_pantalla text, p_accion text, p_vista text)`

Acciones:

- `anterior`;
- `siguiente`;
- `pausa`;
- `play`;
- `ir_a`.

Devuelve el estado:

```json
{
  "vista_actual": "...",
  "en_pausa": false,
  "pausa_hasta": null
}
```

La rotación la lleva la TV con los segundos de cada vista; una orden fija la vista y reinicia el conteo.

## Cambios de la v1.1 (8 de diciembre de 2026)

Agrega lo que el front de SIMON ya usaba y guardaba en su propia base o en el navegador. Las funciones y los JSON de la v1 **no cambian**, salvo dos agregados que no rompen nada:

- `motivo` de un día `sin_registro` o `pendiente` trae la nota de la coordinación (`asistencia_notas_dia`), si existe. Antes venía siempre vacío. En la vista semanal, la celda trae `motivo` también en esos dos estados.
- `simon_vista_puntualidad_mes()` sin año ni mes usa el mes fijado en `simon_configuracion` (`mes_tv_anio`, `mes_tv_mes`). Si no hay ninguno, sigue la regla automática de la v1.

**Vistas de la rotación.** Además de `programacion`, `puntualidad_dia`, `puntualidad_semana` y `puntualidad_mes`: `proximos_servicios` (usa `simon_vista_programacion`), `anuncios`, `meta` y `actividades`. Valen en `simon_pantalla_vistas`, `simon_orden(…, 'ir_a', vista)` y `vista_actual`.

**Tablas nuevas.** Las lee la TV de la empresa y quien lee el módulo; las escriben superadmin, gerente y coordinador.

| Tabla | Para qué |
|---|---|
| `simon_anuncios` | Anuncios de la TV: `etiqueta`, `titulo`, `descripcion`, `responsables`, `desde`, `hasta`, `activo`, `orden`. Con Realtime. |
| `simon_cinta` | Mensajes manuales de la cinta: `tipo` (`urgente`, `alerta`, `anuncio`, `por_mejorar`, `logro`), `texto`, `desde`, `hasta`, `activo`, `orden`. Con Realtime. |
| `simon_metas` | Avance de la meta del mes: `anio`, `mes`, `porcentaje` (0 a 100), una fila por mes. |
| `simon_actividades` | Actividades internas: `persona_id`, `titulo`, `estado` (`asignada`, `en_curso`, `pausada_por_servicio`, `bloqueada`, `lista_para_revision`, `validada`), `siguiente_paso`. |
| `simon_actividades_bitacora` | Historial de cada actividad. Solo se agregan entradas. |
| `asistencia_notas_dia` | Nota de un día sin marcación (`persona_id`, `fecha`, `motivo`). No la lee la TV directo: le llega por las vistas. |

**Columnas nuevas.**

- `simon_pantalla_estado`: `tema` (`claro` u `oscuro`), `musica_lista`, `musica_sonando`, `musica_saltar_en`. Llegan a la TV por Realtime.
- `simon_configuracion`: `mes_tv_anio` y `mes_tv_mes` (juntos o vacíos), `disponible_titulo` y `disponible_requisito` (la actividad "disponible para tomar").

**Lectura de la TV.** La pantalla ahora también lee sus filas de `simon_pantalla_vistas` y la `simon_configuracion` de su empresa.

### `simon_ajustar_pantalla(p_pantalla text, p_ajustes jsonb)`

Cambia tema y música. Claves opcionales de `p_ajustes`:

- `tema`: `claro` u `oscuro`;
- `musica_lista`: texto, o `null` para quitarla;
- `musica_sonando`: `true` o `false`;
- `saltar`: `true` pide la siguiente canción (marca `musica_saltar_en`).

Lo que no se manda no cambia. Devuelve:

```json
{
  "tema": "oscuro",
  "musica_lista": "lista-1",
  "musica_sonando": true,
  "musica_saltar_en": "2026-12-08T14:05:00Z"
}
```

La llaman superadmin, gerente y coordinador; la pantalla no. Errores: `42501` sin permiso, `P0002` pantalla inexistente, `22023` ajuste desconocido o con valor inválido.

La guía para el front está en `docs/simon/guia-front-v11.md`.

### `simon_vincular_pantalla(p_codigo text, p_usuario uuid)`

Deja a `p_usuario` (rol `pantalla`) como el usuario de la TV `p_codigo`:

- Si la TV no existe, la crea con las cuatro vistas de siempre y su estado.
- Si el usuario estaba en otra TV, lo mueve: un usuario, una TV.
- Con `p_usuario` en `null`, la TV queda sin usuario.

Devuelve:

```json
{ "codigo": "TV-SALA-02", "usuario_id": "…", "creada": true, "antes_en": null }
```

Solo la llaman el Gerente y el superadmin. Errores:

- `42501`: sin permiso.
- `22023`: código inválido o usuario sin el rol Pantalla.
- `23514`: usuario de otra empresa.
- `P0002`: desvincular una TV que no existe.

RP-TECH la usa en *Usuarios y roles*. El admin de SIMON puede usarla igual.

## Cambios de la v1.2 (10 de diciembre de 2026)

Solo en `simon_vista_programacion`. Lo demás no cambia.

- **`prioridad`** ya es la real del caso de RP-TECH (`normal` o `urgente`). Antes los casos de RP-TECH venían siempre como `normal`. Los urgentes siguen yendo primero.
- **`ubicacion`**, nuevo en cada servicio: el distrito si la dirección es de Lima, si no la ciudad ("La Victoria", "Ica"). En los servicios manuales es la de la dirección principal del cliente, o `null` si no hay cliente de RP-TECH.
- **Estado `cotizar`**: un caso o servicio manual en espera con el motivo "Aprobación de cotización" (configurable en `simon_configuracion.motivo_cotizacion_id`). Va sin hora, como `en_espera`, y no cuenta en `servicios_hoy`.
- **`indicadores.por_cotizar`**, nuevo: cuántos están en `cotizar`.

```json
{
  "n": 1, "origen": "rptech", "numero_orden": "OS-2026-00011", "cliente": "Estampados Lucero",
  "ubicacion": "La Victoria", "prioridad": "urgente", "estado": "atendiendo", "...": "..."
}
```


## Cambios de la v1.3 (14 de diciembre de 2026)

### `simon_vista_programacion(p_pantalla, p_fecha, p_fuente)`

- **`p_fuente`**, opcional: `rptech`, `manual` o `ambas`. Manda sobre `simon_configuracion.fuente_servicios`. Sirve para tener dos despliegues de SIMON sobre la misma base: el de la empresa con `manual` y otro de prueba con `rptech`. Sin `p_fuente` todo sigue igual que en v1.2. Otro valor da `22023`. El campo `fuente` de la respuesta dice la que se usó.

  ```js
  supabase.rpc('simon_vista_programacion', { p_pantalla: 'TV-SALA-01', p_fuente: 'rptech' })
  ```

- **Próximos.** La lista trae también, **al final** y después de los terminados:
  - casos de RP-TECH en estado `programado` con visita de un día posterior;
  - servicios manuales `programado` con fecha posterior o **sin fecha** (por agendar, `"fecha": null`, al final de todo).

  Van ordenados por fecha. No cambian los indicadores ni el `n` de los servicios de hoy. "Servicios de hoy" debe seguir filtrando por `fecha <= hoy`; "Próximos servicios" toma los de fecha posterior y los sin fecha.
- Un servicio manual **sin técnico** sigue apareciendo siempre en la lista de hoy como `sin_tecnico`, tenga la fecha que tenga (regla de v1.2).
- **`ubicacion`** de un servicio manual: la ciudad elegida (`ciudad_id`) o, si no tiene, la de la dirección principal del cliente.

### Tablas

| Tabla | Cambio |
| --- | --- |
| `simon_servicios_manuales` | `fecha` es opcional (sin fecha = por agendar). Nueva `ciudad_id` (catálogo `ciudades` de la empresa). |
| `simon_metas` | Ya no es una por mes: puede haber varias en el mismo mes. Nuevas: `titulo` (por defecto "Meta del mes"), `estado` (`iniciado`, `en_progreso`, `finalizado`, `pausado`, `cancelado`; por defecto `iniciado`), `visible` (por defecto `true`), `fecha_limite` e `imagen_url` (solo `https://`). |
| `simon_configuracion` | Nuevas: `semana_tv_primera` y `semana_tv_segunda` (el **lunes** de la semana Principal y Secundaria de "Puntualidad semanal") y `url_vista_previa` (solo `https://`). |
| `simon_actividades` | `estado` acepta también `iniciado` y `cancelado`. |

La vista de ranking no está en esta versión: falta acordar cómo se calculan los puntos.

## Cambios de la v1.4 (14 de diciembre de 2026, Sprint 6)

Todo es agregado: los campos que ya existían siguen igual, así que la pantalla actual no cambia.

### Campos nuevos en cada servicio de `simon_vista_programacion`

| Campo | Valores | Para qué |
| --- | --- | --- |
| `prioridad_nivel` | `critica`, `alta`, `media`, `programada` | T04. Mientras los casos usen normal y urgente, urgente es `alta` y normal es `media`. `prioridad` sigue en `normal` o `urgente`: crítica y alta llegan como `urgente`. |
| `estado_codigo` | `sin_tecnico`, `programado`, `atendiendo`, `espera_repuesto`, `cotizado`, `espera_respuesta`, `terminado`, `en_espera` | T07. `en_espera` queda para otros motivos (por ejemplo "Reprogramación del cliente"). `estado` sigue igual, con `cotizar`. |
| `estado_texto` | "Sin técnico", "Programado", "Atendiendo", "Espera de repuesto", "Cotizado", "Espera de respuesta", "Terminado", "En espera" | Texto listo para mostrar. |
| `servicio_alias` | "Diag.", "Mant.", "Capac.", "Perfil.", "Repar.", "Inst.", "Activ." | T07: lo que muestra la TV. |
| `servicio_nombre` | Nombre completo del catálogo | Lo que muestra la PC. |

Orden de la lista: crítica, alta, media y programada (antes: urgentes primero).

### Indicadores nuevos

`criticas`, `espera_repuesto` y `espera_respuesta`. `urgentes` cuenta crítica y alta.

### Catálogos

- Motivo de espera nuevo: **Respuesta del cliente**, en cada empresa.
- `tipos_servicio.alias`: alias de cada servicio, editable por el gerente. Los servicios nuevos lo toman solo si su nombre es uno de los conocidos.
- `simon_servicios_manuales.prioridad` acepta también `critica`, `alta`, `media` y `programada`.

### `simon_comparar_fuentes(p_pantalla, p_fecha)` (T10)

Compara lo que muestra la pantalla manual con lo que muestra la de RP-TECH, el mismo día. Un servicio manual coincide con un caso de RP-TECH cuando el cliente es el mismo; no importan las mayúsculas, las tildes ni los "S.A.C.", "E.I.R.L." o "S.R.L.". Solo la usan superadmin, gerente y coordinador.

```json
{
  "fecha": "2026-12-15",
  "resumen": { "manuales": 4, "rptech": 3, "coinciden": 3, "faltan_en_rptech": 1, "solo_en_rptech": 0, "con_diferencias": 1 },
  "iguales": false,
  "faltan_en_rptech": [ { "cliente": "…", "fecha": "2026-12-15", "servicio": "…", "estado_texto": "Sin técnico" } ],
  "solo_en_rptech":   [],
  "coinciden": [ { "cliente": "…", "numero_orden": "OS-2026-00025",
                   "manual": { "fecha": "…", "estado_texto": "Programado" },
                   "rptech": { "fecha": "…", "estado_texto": "Atendiendo" },
                   "diferencias": ["estado"] } ]
}
```

`iguales` es `true` cuando no falta nada, no sobra nada y no hay diferencias de fecha, estado o técnico.
