# SIMON front: qué cambiar para usar RP-TECH (contrato v1.1)

Para el equipo de `simon-front`. Fecha: 8 de diciembre de 2026.

## En una frase

SIMON ya no tiene base propia. Todo lo que hoy guarda en el proyecto **simon-admin** (o en `localStorage`) vive ahora en la base de **RP-TECH**. El back de SIMON (`simon-back`) queda congelado. El front habla directo con RP-TECH, con sesión iniciada, y no calcula la asistencia: la pide.

## Lo que ya está listo del lado de RP-TECH

Todo esto está aplicado y probado:

- Las cuatro vistas del contrato v1 (`simon_vista_programacion` y `simon_vista_puntualidad_dia`, `_semana` y `_mes`).
- La importación del huellero, las órdenes a la TV, el personal, las marcaciones, las novedades y los servicios manuales.
- **Nuevo en v1.1:**
  - anuncios, cinta (ticker), meta del mes, actividades con bitácora;
  - tema y música de la TV, mes fijado para la vista mensual, notas de "sin registro";
  - cuatro vistas más para la rotación (`proximos_servicios`, `anuncios`, `meta`, `actividades`).

El contrato completo está en `docs/contrato-vistas-simon.md` del repo de RP-TECH. Este documento dice **qué tocar en el front**.

---

## 1. Conexión y sesión

### Variables de entorno

```env
NEXT_PUBLIC_RPTECH_SUPABASE_URL=<URL del proyecto RP-TECH>
NEXT_PUBLIC_RPTECH_SUPABASE_ANON_KEY=<clave publicable de RP-TECH>
```

- RP-TECH les pasa los valores, sin pegarlos en chats ni en el repo. Van en `.env.local` y en Vercel.
- Se quitan `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_ANON_KEY` (simon-admin), `NEXT_PUBLIC_DATA_SOURCE` y `NEXT_PUBLIC_API_BASE_URL`.
- **Nunca** la clave `service_role`.

### Un solo cliente

`frontend/src/infrastructure/supabase/client.ts` crea el cliente con las variables de RP-TECH. Desaparece el cliente de simon-admin.

### Todo pide sesión

En RP-TECH nada es anónimo. Sin sesión, cada llamada responde `42501`.

| Quién | Usuario | Qué puede |
|---|---|---|
| TV (`/pantalla/TV-SALA-01`) | Uno por TV, con rol `pantalla`. El gerente lo crea y le asigna su TV en RP-TECH (*Usuarios y roles*). La contraseña se escribe una vez en la TV. | Leer sus vistas, su estado y lo que muestra (anuncios, cinta, meta, actividades). Dar órdenes a **su** pantalla. Nada más. |
| Admin (`/admin`) | El usuario de RP-TECH de cada persona: gerente o coordinador. | Coordinador: personal, marcaciones, novedades, servicios manuales, notas, importación, anuncios, cinta, meta, actividades, órdenes y tema y música. Gerente: además, horario, configuración, pantallas y vistas. |

- Entrar con `supabase.auth.signInWithPassword({ email, password })`.
- La sesión se guarda sola: la TV no vuelve a pedir la contraseña al reiniciar.
- La empresa sale del usuario. **No se envía `empresa_id`**: las tablas lo ponen solas.
- Si el usuario tiene `debe_cambiar_clave`, RP-TECH le pide cambiarla. Para la TV, RP-TECH crea el usuario ya con la clave definitiva.

---

## 2. Llamadas que hoy están mal

| Hoy en el código | Debe ser |
|---|---|
| `rpc('simon_importar_marcaciones', …)` | `rpc('asistencia_importar_marcaciones', { p_archivo, p_filas })` |
| `rpc('simon_vista_puntualidad_mes', { p_pantalla, p_anio, p_mes })` | `rpc('simon_vista_puntualidad_mes', { p_anio, p_mes })`, **sin** `p_pantalla`. Sin año ni mes, usa el mes fijado por el admin; si no hay ninguno, el automático. |

Archivo: `frontend/src/infrastructure/repositories/SupabaseModuleRepository.ts`.

---

## 3. La TV

### Datos de las vistas

Cada vista se pide a RP-TECH **siempre**. Ya no hay respaldo con la tabla `services` ni con `attendanceEngine.ts`.

| Diapositiva (`tipo`) | Código de vista en RP-TECH | Datos |
|---|---|---|
| `servicios` | `programacion` | `rpc('simon_vista_programacion', { p_pantalla })` |
| `proximos_servicios` | `proximos_servicios` | La misma `simon_vista_programacion`: filtren en el front lo que sigue. |
| `puntualidad` | `puntualidad_dia` | `rpc('simon_vista_puntualidad_dia', { p_pantalla })` |
| `puntualidad_semana` | `puntualidad_semana` | `rpc('simon_vista_puntualidad_semana', { p_pantalla })` |
| `puntualidad_mes` | `puntualidad_mes` | `rpc('simon_vista_puntualidad_mes')` |
| `anuncio` | `anuncios` | `from('simon_anuncios').select().eq('activo', true).order('orden')` y filtrar por `desde`/`hasta` |
| `meta` | `meta` | `from('simon_metas').select().eq('anio', A).eq('mes', M).maybeSingle()`. Los hitos 25/50/75/100 los sigue calculando `goalStorage.computeMonthlyGoal`. |
| `actividades` | `actividades` | `simon_actividades` + `simon_actividades_bitacora`. "Disponible para tomar" está en `simon_configuracion.disponible_titulo` y `disponible_requisito`. |
| `ranking` | **No existe** | RP-TECH no tiene de dónde sacar los puntos. Sáquenla de la rotación hasta que se defina la regla. |

- Los nombres de los códigos son los de RP-TECH (`programacion`, `puntualidad_dia`, `anuncios`). Si el front usa otros internamente, mapéenlos en un solo lugar.
- Las cifras, los porcentajes, el orden y el redondeo ya vienen calculados. **No los recalculen** en el front.
- `attendanceEngine.ts`, `fixtures.ts` y `punctuality.mock.ts` quedan **solo para pruebas** y el modo sin conexión de desarrollo, nunca como respaldo en producción.

### Qué vistas rotan y cuánto dura cada una

- Tabla `simon_pantalla_vistas` de la pantalla (`vista`, `orden`, `segundos`, `activa`). Reemplaza `screen_control.views_config`.
- La TV la lee; el gerente la cambia desde el admin.

### Estado en vivo (pausa, vista actual, tema y música)

La TV se suscribe por Realtime a su fila de `simon_pantalla_estado`. Reemplaza `screen_control` y `music_control`.

```ts
// Al cargar la pantalla: la TV solo ve su propia fila de estado.
const { data: estado } = await supabase.from('simon_pantalla_estado').select('*').single();
aplicarEstado(estado);

supabase
  .channel('estado-tv')
  .on('postgres_changes',
      { event: 'UPDATE', schema: 'public', table: 'simon_pantalla_estado',
        filter: `pantalla_id=eq.${estado.pantalla_id}` },
      (cambio) => aplicarEstado(cambio.new))
  .subscribe();
```

Ojo: la TV **no** puede leer `simon_pantallas`. Lean `simon_pantalla_estado`: solo ve su propia fila y trae `pantalla_id`.

| Columna | Qué hacer |
|---|---|
| `vista_actual` | Mostrar esa vista y reiniciar el conteo de segundos. |
| `en_pausa`, `pausa_hasta` | En pausa mientras `pausa_hasta` sea futura; vencida, rotar normal (nadie la levanta). |
| `tema` | `'claro'` u `'oscuro'` (en el front: `light` / `dark`). |
| `musica_lista`, `musica_sonando` | La lista y si suena. |
| `musica_saltar_en` | Cuando cambia, pasar a la siguiente canción. |

Además, `simon_anuncios` y `simon_cinta` también envían cambios por Realtime: la TV puede suscribirse y no tiene que releer cada pocos segundos.

### Control remoto de la TV

`rpc('simon_orden', { p_pantalla: 'TV-SALA-01', p_accion, p_vista })`, con `p_accion` en `anterior`, `siguiente`, `pausa`, `play` o `ir_a` (este último con `p_vista`).

### Cinta (ticker)

- Los mensajes **manuales** están en `simon_cinta` (`tipo`, `texto`, `desde`, `hasta`, `activo`, `orden`).
- Los **automáticos** los sigue armando el front con los datos de las vistas. No se guardan.

---

## 4. El admin

Las tablas de simon-admin se reemplazan así. Los `id` son `uuid` que pone la base: no los generen en el front.

| simon-admin | RP-TECH | Diferencias |
|---|---|---|
| `simon_configuracion.data` (JSON) | `asistencia_configuracion` (horario) + `simon_configuracion` (pantalla) | Columnas normales, no JSON. Ver abajo. Solo el gerente las cambia. |
| `simon_personas` | `asistencia_personas` | `tolerancia_hasta` (hora) pasa a `tolerancia_minutos` (número). `hora_entrada` es `time`. `desde` puede ir vacío. Se agregan `cargo` y `aplica_reglamento`. El teléfono va en `asistencia_personas_contacto`. `perfil_id` es el usuario de RP-TECH (uuid). |
| `simon_marcaciones` | `asistencia_marcaciones` | Desde el admin solo se crean con `origen = 'manual'`. Las del huellero o de SINOT **no se editan ni se borran**: se corrigen con una manual o una novedad. |
| `simon_novedades` | `asistencia_novedades` | Igual, más `detalle` (hasta 200 caracteres). Sin persona solo se permite el feriado. |
| `simon_importaciones` | `asistencia_importaciones` | Solo lectura: se escribe con `asistencia_importar_marcaciones`. |
| `simon_motivos_sin_registro` | `asistencia_notas_dia` | `persona_id`, `fecha`, `motivo` (hasta 120 caracteres). Las vistas ya muestran la nota en los días sin registro o pendientes. |
| `simon_servicios_manuales` | `simon_servicios_manuales` | Ver abajo. |
| `announcements` | `simon_anuncios` | `time_tag` → `etiqueta`, `title` → `titulo`, `description` → `descripcion`, `responsible_guides` → `responsables`, `starts_at`/`ends_at` → `desde`/`hasta`, `active` → `activo`, `position` → `orden`. `remaining_seconds` se calcula en el front. |
| `localStorage` de la cinta | `simon_cinta` | Solo mensajes manuales. |
| `localStorage` de la meta | `simon_metas` | Una fila por mes: `anio`, `mes`, `porcentaje` (0 a 100). |
| `localStorage` de actividades | `simon_actividades`, `simon_actividades_bitacora` | Ver abajo. |
| `music_control` (música y tema) | `rpc('simon_ajustar_pantalla', …)` | Ver abajo. |
| `screen_control` | `simon_pantalla_vistas` + `simon_orden` | Vistas y segundos en la tabla (gerente); pausa y vista actual con órdenes. |
| `services`, `service_board` | Ya no se usan | Los servicios salen de RP-TECH y de los manuales, por `simon_vista_programacion`. `pending_followup_count` es `indicadores.por_llamar`. |

### Configuración

- **`asistencia_configuracion`** (horario): `hora_entrada`, `tolerancia_minutos`, `ingreso_hasta`, `dias_laborables` (1 = lunes … 7 = domingo), `limite_en_cliente`, `leve_hasta`, `grave_hasta`, `muy_grave_hasta`.
- **`simon_configuracion`** (pantalla): `fuente_servicios` (`rptech`, `manual` o `ambas`), `nombres_servicio`, `meta_texto`, `minutos_pausa`, `mes_tv_anio` y `mes_tv_mes`, `disponible_titulo` y `disponible_requisito`.
- Para el mes fijado, los dos campos van juntos o los dos vacíos (vacíos = automático).

### Usuario de la TV

La TV solo ve sus datos si cumple **dos condiciones**:
- su usuario tiene el rol `pantalla`;
- está vinculado a la pantalla.

Si falta cualquiera de las dos, todo le responde `42501`.

**En RP-TECH ya se hace todo desde una pantalla.** En *Administración → Usuarios y roles*, el gerente:
- crea el usuario con el rol **Pantalla (TV de SIMON)** y escribe su **TV** (por ejemplo `TV-SALA-02`). Si la TV no existe, se crea con sus vistas;
- desde el detalle del usuario, puede cambiarlo de TV o desvincularlo.

**Si el admin de SIMON quiere hacerlo también**, que use la misma función. No hagan `update` directo a `simon_pantallas`.

```ts
const { data, error } = await supabase.rpc('simon_vincular_pantalla', {
  p_codigo: 'TV-SALA-02',
  p_usuario: perfilId,   // null para desvincular
});
// data = { codigo, usuario_id, creada, antes_en }
```

- Solo el **gerente** (o superadmin). Para cualquier otro da `42501`.
- Un usuario va en **una** sola TV: vincularlo a otra lo mueve (`antes_en` dice de cuál salió).
- Desvincular (`null`) corta el acceso de esa TV al instante, por ejemplo si se pierde o se cambia la TV.
- Otros errores: `22023` (código inválido o usuario sin el rol Pantalla) y `23514` (usuario de otra empresa).

Para listar las TV y su usuario: `from('simon_pantallas').select('codigo, nombre, usuario_id, perfiles(nombre_completo)')`.

### Servicios manuales

Usan los catálogos de RP-TECH en vez de texto libre:

| Hoy (texto) | RP-TECH | De dónde sale la lista |
|---|---|---|
| `cliente_id`, `cliente_texto` | `cliente_id` (uuid) **o** `cliente_texto` | `rpc('buscar_clientes', { p_texto })` |
| `atencion` | `modalidad_id` | `from('modalidades')`. La atención (visita, remoto, local) la deduce la vista. |
| `tipo_servicio` | `tipo_servicio_id` | `from('tipos_servicio')` |
| `maquina` | `linea_id` | `from('lineas_maquina')` |
| `motivo_espera` | `motivo_espera_id` | `from('motivos_espera')`. Solo con `estado = 'en_espera'`. |
| `tecnico_id`, `acompanante_id` | igual, con uuid de `asistencia_personas` | Técnico y acompañante no pueden ser la misma persona. |
| `numero_orden`, `origen`, `cerrado`, `anulado` | No existen | Terminado: `estado = 'terminado'`. Anulado: se borra la fila. |
| `fecha` 9999-12-31 ("sin fecha") | `fecha` es obligatoria | Usen la fecha de carga. "Sin técnico" se deduce de `tecnico_id` vacío. |

Además: `prioridad` (`normal` o `urgente`), `estado` (`programado`, `atendiendo`, `en_espera` o `terminado`) y `posventa_pendiente`.

### Actividades

- **`simon_actividades`**: `persona_id` (de `asistencia_personas`), `titulo`, `estado` (`asignada`, `en_curso`, `pausada_por_servicio`, `bloqueada`, `lista_para_revision` o `validada`) y `siguiente_paso`.
- **`simon_actividades_bitacora`**: `actividad_id`, `autor_nombre`, `accion` (`inicio`, `avance`, `pausa`, `retoma`, `bloqueo`, `entrega` o `validacion`), `que_hizo`, `pendiente`, `motivo` y `siguiente_paso`.
  - **Solo se agregan entradas**: la bitácora no se edita ni se borra.
  - La fecha la pone la base (`creado_en`).
- Los contadores (en curso, pausadas, para revisión) los sigue calculando `recalculateActivities` en el front.

### Tema y música

```ts
await supabase.rpc('simon_ajustar_pantalla', {
  p_pantalla: 'TV-SALA-01',
  p_ajustes: { tema: 'oscuro' },            // o { musica_lista: '…', musica_sonando: true } o { saltar: true }
});
```

- Las claves son opcionales; lo que no se manda no cambia.
- Lo pueden hacer superadmin, gerente y coordinador.
- La TV recibe el cambio por Realtime.

### Guardar

- Hoy `simonApi.ts` guarda todo el dataset de una vez y borra lo que ya no está. Con RP-TECH, **cada formulario guarda su fila**: `insert`, `update` o `delete` por `id`.
- Dos personas pueden usar el admin a la vez sin pisarse.
- Lean de vuelta lo que devuelve la base (`.select()` después de `insert`), porque los `id` y las fechas los pone RP-TECH.

---

## 4b. Cambios de la v1.2 (10 de diciembre)

`simon_vista_programacion` ahora trae:
- **`prioridad`** real de cada caso (`normal` o `urgente`).
- **`ubicacion`**: "La Victoria" en Lima, "Ica" fuera de Lima. **Usen este campo** en vez de sacar la ciudad del texto del cliente entre paréntesis (`splitClientCity`).
- **Estado `cotizar`**, para el caso en espera por cotización, y su indicador **`indicadores.por_cotizar`**. No guarden "cotizar" en su base: lo decide RP-TECH con el motivo de espera.

## 5. Errores que devuelve RP-TECH

| Código | Significa | Qué mostrar |
|---|---|---|
| `42501` | Sin sesión o sin permiso | "No tienes permiso para esto" o volver al login |
| `P0002` | No existe (por ejemplo, la pantalla) | "No se encontró la pantalla TV-SALA-01" |
| `22023` | Dato inválido (acción, fecha, ajuste…) | El mensaje que viene en `error.message` |
| `23514` | No cumple una regla (largo, valores, otra empresa) | "Revisa los datos" |
| `23505` | Repetido (marcación, meta del mes, código de huellero) | "Ya existe" |

Los mensajes de RP-TECH ya vienen en español y se pueden mostrar tal cual.

---

## 6. Lo que se borra del front

- El cliente y las tablas de simon-admin: `announcements`, `services`, `service_board`, `screen_control`, `music_control`, `simon_*` propias.
- `docs/supabase/esquema.sql` y `docs/supabase/migraciones/`: el esquema ahora es el de RP-TECH. Pidan los cambios a RP-TECH.
- `localStorage` para cinta, meta, actividades y tema. Puede quedar para preferencias del navegador que no se comparten.
- Los respaldos que muestran datos de ejemplo cuando falla RP-TECH. Si RP-TECH no responde, la TV muestra lo último que tenía y un aviso de "sin conexión", **nunca datos inventados**.

---

## 7. Cómo saber que terminó

- [ ] La TV entra con su usuario y muestra las vistas con datos de RP-TECH (sin datos de ejemplo).
- [ ] Pausa, siguiente y anterior desde el admin se ven en la TV en menos de 2 segundos (Realtime).
- [ ] Tema y música desde el admin cambian en la TV.
- [ ] Anuncios, cinta, meta y actividades guardados desde el admin aparecen en la TV.
- [ ] El admin pide login; un técnico no puede entrar al módulo.
- [ ] Importar un archivo del huellero devuelve el resumen con errores por fila.
- [ ] Una marcación del huellero no se puede editar desde el admin.
- [ ] No queda ninguna referencia a simon-admin, `service_role` ni `NEXT_PUBLIC_DATA_SOURCE`.
- [ ] `npm run typecheck`, `npm run lint` y `npm test` pasan.

---

## 8. Qué pedirle a RP-TECH

- Los usuarios del admin, si las personas aún no tienen usuario en RP-TECH. El de la TV lo crea el gerente (ver sección 4).
- La URL y la clave publicable de RP-TECH.
- Cualquier tabla, columna o regla nueva: se pide, RP-TECH la agrega con su migración y sus pruebas, y se anota en el contrato. **El front no crea tablas.**
- El ranking: falta definir de dónde salen los puntos antes de construirlo.
