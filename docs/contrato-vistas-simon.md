# Contrato de las vistas de SIMON (v1)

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
