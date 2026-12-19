# Inventario de repuestos (19/12/2026)

Decidido con el líder del proyecto.

## Qué se agrega
- Cada repuesto del catálogo tiene **stock** y **precio de venta** (opcional).
- El stock solo cambia con **movimientos** (`repuesto_movimientos`):
  - **Ingreso:** suma unidades (por ejemplo, una compra).
  - **Ajuste:** deja el stock en lo contado físicamente; se guarda la diferencia.
  - **Salida por reporte:** se registra sola al cerrar un reporte.
- Nadie cambia el stock directo, ni el Gerente desde el catálogo. Un repuesto nuevo empieza en 0, y su stock inicial se carga con un ingreso.

## Reglas
| Tema | Decisión |
|---|---|
| Cuándo se descuenta | Al **cerrar** el reporte (también con la conformidad remota). Si no se cierra, no se descuenta. |
| Qué descuenta | **Venta** y **Garantía**. **Descarte** es la pieza vieja que se retira: no descuenta. |
| Si no alcanza | Se descuenta igual y el stock **puede quedar negativo**: no se frena un servicio en el campo. El técnico ve un aviso y la oficina corrige con un ajuste. |
| Quién carga stock y precio | Gerente, Coordinador y superadmin (`repuesto_movimiento`, `repuesto_precio`). |
| Quién ve | Todos los de la empresa ven el stock; los movimientos solo la oficina. |

## Cómo se reconoce el repuesto del reporte
1. Por `repuesto_id`, cuando el técnico lo eligió del catálogo.
2. Si no tiene `repuesto_id`, por el **código** exacto (sin distinguir mayúsculas) en el catálogo de la empresa.
3. Lo escrito a mano sin código del catálogo (`MANUAL`) no descuenta.

Si un reporte tiene el mismo repuesto como Venta y como Garantía, se registra un solo movimiento con la suma.

## Fuera de alcance por ahora
- El precio no se usa todavía en el reporte ni en el PDF.
- No hay alertas de stock mínimo.
