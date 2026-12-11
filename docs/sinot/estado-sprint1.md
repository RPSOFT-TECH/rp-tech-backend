# SINOT Sprint 1 — estado del trabajo

**Rama:** `feature/SINOT-S1-T08-procesar-tardanzas`
**Actualizado:** 11 de diciembre de 2026
**Frente:** RP-TECH (`rp-tech-backend` + `rp-tech-frontend`)

Documento de avance. El estado final está en
`docs/entregas/2026-12-11-sinot.md`; este archivo queda como registro del
diagnóstico y de las decisiones tomadas en el camino.

---

## 1. Punto de partida

Al empezar había tres ramas con trabajo de SINOT y ninguna era la buena para
seguir sola:

| Rama | Contenido |
|---|---|
| `feature/SINOT-S1-T08-procesar-tardanzas` | T06 parcial, T07 con contrato equivocado, T08 A/B. Sin T10 ni T11 |
| `feature/SINOT-S1-T10-T11-memorandum-impresion` | T07 alineado, T10 completo, T11 completo, RLS arreglado, `docs/contrato-sinot.md` |
| `feature/SINOT-S1-T10-memorandum-pdf` | Solo T10, con un arreglo de RLS alternativo. Trabajo duplicado |

`T10-T11-memorandum-impresion` es un superconjunto estricto de la rama de T08:
no hay un solo commit en T08 que no esté también allá.

## 2. Diagnóstico verificado

Todo lo siguiente se comprobó contra el código y contra el documento del
Sprint 1, no contra suposiciones.

### 2.1 Regla de negocio incorrecta (P0, corregido)

El código mandaba la tardanza **muy grave** (9:31 a 9:45:59, 46 a 60 minutos) a
`estado = 'por_decidir'` / `accion = 'por_decidir'`, igual que una marcación
fuera de hora.

La spec dice lo contrario, textual:

> `9:31 a 9:45:59 | 46 a 60 | Tardanza muy grave | Cuenta como tardanza`

y en Conteo y acciones:

> Cada tardanza (leve, grave o muy grave) cuenta una vez en el periodo.

Consecuencia real: quien llegaba 9:35 no recibía aviso, ni advertencia, ni
memorándum. El caso estaba además consagrado en un pgTAP que afirmaba el
comportamiento equivocado, así que la suite daba verde sobre un producto roto.

### 2.2 RLS que negaba todo (P0, ya resuelto en la rama de T10-T11)

Los helpers de T06 leían el claim `role_app`, que RP-TECH no emite. El núcleo
usa `public.es_superadmin()`, `public.tiene_rol()` y `public.empresa_actual()`.
Resultado: gerente y coordinador no veían ninguna de las ocho tablas `sinot_*`.

El arreglo ya existía en `20261209100000_sinot_memorandum_estados.sql`
(sección 1), reescribiendo los helpers sobre el núcleo.

### 2.3 Contrato 1 incompatible (P0, ya resuelto en la rama de T10-T11)

La función `sinot-marcaciones` de la rama de T08 exigía `Authorization: Bearer`,
`lote_id` UUID e ítems `{id_externo, codigo_huellero}`. El contrato publicado
pide `x-sinot-clave` e ítems `{id_biotime, codigo, fecha_hora, tipo}`.

### 2.4 Semilla que nunca se cargaba (P0, corregido)

`supabase/seeds/05_sinot.sql` no estaba en `sql_paths` de `config.toml`, así que
`db reset` no la ejecutaba. Y si se hubiera ejecutado, fallaba:

- usaba `empresa_id = '00000000-0000-0000-0000-000000000001'`, que no existe;
- referenciaba personas inexistentes (violación de FK);
- insertaba tardanzas a mano con números que no cuadraban con la regla
  (`08:42 / 42 min / muy_grave`: 08:42 es a tiempo).

### 2.5 Reglas de decisión sin implementar (en curso)

`autorizada` y `no_autorizada` están en el CHECK de la tabla pero ninguna
función los escribe. Además, el conteo de `vez` solo mira `estado = 'vigente'`,
así que una tardanza autorizada —que la spec cuenta como muy grave— nunca suma.

### 2.6 Anulación y corrección sin implementar (en curso)

`sinot_procesar` solo hace upsert de las filas que calcula. Si después del aviso
aparece una novedad que justifica el día, la tardanza queda `vigente` para
siempre: no se anula, no se recalcula el conteo y no se emite el mensaje de
corrección que exige la spec.

### 2.7 Desviación de la regla de "una sola regla"

`sinot_procesar` reimplementa el cálculo de asistencia (marcas, tolerancia,
tramos) en lugar de consumir `public.asistencia_dia`. Mientras eso siga así, la
promesa del sprint —"el mismo estado en el televisor y en la bandeja"— no está
garantizada por construcción.

No se tocó: es un refactor con riesgo y no estaba entre lo roto.

## 3. Decisiones tomadas

1. **Una sola rama y un solo PR.** Se sigue en
   `feature/SINOT-S1-T08-procesar-tardanzas` y se descarta abrir PRs por tarea.
2. **Fast-forward en lugar de reimplementar.** La rama de T08 se adelantó a
   `origin/feature/SINOT-S1-T10-T11-memorandum-impresion`. Cero conflictos y
   cero trabajo perdido.
3. **No se borra nada.** No se eliminaron ramas, archivos ni commits. El trabajo
   de `T10-memorandum-pdf` sigue intacto en su rama remota.
4. **Las tardanzas no se siembran a mano.** La semilla carga personas,
   marcaciones y novedades, y llama a `sinot_procesar` para derivar las
   tardanzas. Así la semilla no puede contradecir la regla.
5. **Nada de triggers sobre el núcleo.** La spec prohíbe modificar tablas de
   `asistencia_*`. El reproceso por novedad se hace con funciones `sinot_` que
   envuelven el alta y la baja.

## 4. Trabajo realizado

| Commit | Contenido |
|---|---|
| `5f69e32` | Fast-forward: T07 alineado al contrato, T10, T11, RLS y `docs/contrato-sinot.md` |
| `8bab96c` | `SINOT-S1-T08 A` — muy grave cuenta como tardanza en el periodo |
| `1a4f6b3` | `SINOT-S1-T08 B` — pruebas de procesar ajustadas al conteo correcto |
| `8b5ad3d` | `SINOT-S1-T06 A` — semilla con 12 personas, 3 semanas de marcaciones y novedades |
| `d8a894f` | `SINOT-S1-T08 A` — decisión de fuera de hora, novedades, anulación y corrección |
| `71cadda` | `SINOT-S1-T08 B` — pruebas de decisiones y novedades |
| `b9edf4a` | `SINOT-S1-T09 A` — cola de mensajes de WhatsApp y edge function |
| `d1516bd` | `SINOT-S1-T09 B` — pruebas de la cola de mensajes |

### 4.1 Corrección de muy grave

- Se eliminó la rama `elsif v_rec.tramo = 'muy_grave'` de `sinot_procesar`.
- Los tres filtros de conteo pasaron a `tramo in ('leve','grave','muy_grave')`:
  en `sinot_procesar`, en el detalle del memorándum y en
  `sinot_recalcular_conteo`.
- `fuera_de_hora` quedó intacto: sigue en `por_decidir` / `inasistencia`.
- El pgTAP ahora espera `vez 1 / aviso / vigente` para el caso muy grave.

### 4.2 Semilla

- `05_sinot.sql` agregado a `sql_paths`.
- 12 personas ficticias con códigos `301` a `312`; la 312 con
  `aplica_reglamento = false` y sin teléfono.
- Tres semanas de marcaciones (del 16 de noviembre al 5 de diciembre, lunes a
  sábado) cubriendo la tabla de casos límite del sprint.
- Dos novedades: ingreso en cliente y permiso.
- Las tardanzas, mensajes y memorándums se derivan ejecutando
  `sinot_procesar` sobre las 18 fechas sembradas.

## 5. Cobertura por tarea

| Tarea | Estado | Nota |
|---|---|---|
| T06 | Completa salvo commits B/C | Modelo, RLS, contrato y semilla presentes |
| T07 | Completa | Contrato 1 alineado en la rama de T10-T11 |
| T08 | Completa salvo C | `sinot_procesar`, decisiones, novedades y anulación |
| T09 | Completa | Cola de mensajes y función `sinot-whatsapp` |
| T10 | Completa | Memorándum PDF y estados |
| T11 | Completa | Impresión y contrato 2 |
| T12 | Fuera de este repo | Vive en `rp-tech-frontend` |
| T13 | Informe de entrega hecho | `docs/entregas/2026-12-11-sinot.md` |

## 6. Máquina de estados (hecha)

1. `sinot_decidir_fuera_de_hora(tardanza, autorizado, motivo)` — Autorizado
   pasa a `autorizada` con tramo `muy_grave` y suma vez; No autorizado pasa a
   `no_autorizada` sin contar. Emite el aviso, la advertencia o el memorándum.
2. `sinot_novedad_registrar` / `sinot_novedad_borrar` — registran la novedad y
   reprocesan las fechas afectadas.
3. Pasada de anulación en `sinot_procesar`: tardanza anulada, conteo
   recalculado y mensaje de corrección con `{{motivo}}` y `{{conteo}}`
   resueltos.
4. `sinot_decisiones.test.sql` con 25 aserciones.

## 7. Pendiente

1. **Ejecutar la suite.** `supabase db reset` y `supabase test db` siguen sin
   correrse: no hay Docker ni CLI en esta máquina.
2. **T12** en `rp-tech-frontend`.
3. **Bundles y capturas** de la entrega, que se generan desde `main` una vez
   integrada la rama.
4. **Commits C** de T06 y T08.
5. **Decidir cómo corre el job de las 10:30**: no hay `pg_cron` ni `pg_net` en
   ninguna rama.

## 8. Verificación

**Nada de esto se ejecutó.** En esta máquina no hay Supabase CLI en el PATH ni
Docker corriendo, así que `supabase db reset` y `supabase test db` no se pueden
correr.

- La corrección de muy grave se verificó leyendo el dataset completo del pgTAP y
  recomputando cada expectativa a mano.
- La semilla se verificó contra el schema real: columnas, CHECKs, FKs y orden de
  inserción.
- La máquina de estados se está verificando de la misma forma estática.

Antes de mergear hace falta, en una máquina con Docker:

```
supabase db reset
supabase test db
```

Si algo falla, el primer sospechoso es el pgTAP de la semilla: los totales
absolutos de las tablas `sinot_*` dependen también de las personas 101-208 que
siembra `04_simon.sql`.

## 9. Desviaciones respecto del sprint

| Regla del sprint | Qué se hizo | Por qué |
|---|---|---|
| Un pull request por tarea | Un solo PR para todo el módulo | Pedido explícito del responsable |
| Commits A, B y C por tarea | Se mantiene el formato con ID; algunos aún sin C | El trabajo va por unidades, no por tarea |
| Una sola regla compartida con SIMON | `sinot_procesar` sigue calculando por su cuenta | No se tocó para no arriesgar; queda como deuda técnica |

## 10. Archivos del módulo

```
docs/contrato-sinot.md
supabase/config.toml
supabase/seeds/05_sinot.sql
supabase/migrations/20261208000001_sinot_modelo_datos.sql
supabase/migrations/20261208000002_sinot_procesar.sql
supabase/migrations/20261208000003_sinot_ingestar_marcaciones.sql
supabase/migrations/20261209100000_sinot_memorandum_estados.sql
supabase/migrations/20261209110000_sinot_impresion.sql
supabase/functions/sinot-marcaciones/index.ts
supabase/functions/sinot-memorandum-pdf/index.ts
supabase/functions/sinot-memorandum-pdf/pdf.ts
supabase/functions/sinot-impresion/index.ts
supabase/tests/database/sinot_procesar.test.sql
supabase/tests/database/sinot_memorandum.test.sql
supabase/tests/database/sinot_impresion.test.sql
```
