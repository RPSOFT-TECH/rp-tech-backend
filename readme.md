# rp-tech-backend

Base de datos de **RP-TECH**, el sistema de órdenes de servicio técnico para maquinaria de impresión textil.

Este repositorio contiene **solo la base de datos en Supabase**: tablas, reglas de negocio, permisos (RLS), datos de prueba e importación. No hay API propia: el frontend (`rp-tech-frontend`) se conecta directo a Supabase y la base decide qué se permite.

---

## Requisitos

Instala esto antes de empezar:

- [Git](https://git-scm.com/)
- [Node.js](https://nodejs.org/) 20 o superior
- [Docker Desktop](https://www.docker.com/products/docker-desktop/) (en Windows, con WSL 2)
- Supabase CLI: se usa con `npx supabase`, no hace falta instalarlo aparte

> **Docker Desktop debe estar abierto** cada vez que trabajes. La base local corre ahí.

---

## Empezar

```bash
git clone <url-del-repo>
cd rp-tech-backend
npx supabase start
```

La primera vez tarda varios minutos porque descarga las imágenes. Al terminar muestra las direcciones locales:

| Qué | Dónde |
|---|---|
| Studio (panel visual de la base) | http://127.0.0.1:54323 |
| API local | http://127.0.0.1:54321 |
| Base de datos | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` |

Esas claves son **locales** y solo sirven en tu PC. No las compartas ni las uses en el frontend.

### Comandos del día a día

| Comando | Para qué |
|---|---|
| `npx supabase start` | Levantar la base local |
| `npx supabase stop` | Apagarla |
| `npx supabase db reset` | Borrar todo y reconstruir desde cero con migraciones y datos de prueba |
| `npx supabase migration new nombre` | Crear una migración nueva |
| `npx supabase test db` | Correr las pruebas de permisos |
| `npx supabase status` | Ver direcciones y claves locales |

---

## Cómo trabajamos

### Ramas y pull requests

1. **Nadie sube directo a `main`.**
2. Antes de empezar una tarea, actualiza `main` y crea tu rama:
   ```bash
   git switch main
   git pull
   git switch -c feature/nombre-de-la-tarea
   ```
3. Haz tus cambios y súbelos:
   ```bash
   git add .
   git commit -m "feat: descripción corta"
   git push -u origin feature/nombre-de-la-tarea
   ```
4. Abre un **pull request** en GitHub. Adrián (Backend 1) lo revisa y lo integra.

**Prefijos de commit:** `feat:` (algo nuevo), `fix:` (corrección), `chore:` (configuración), `docs:` (documentación).

### Casos frecuentes con ramas

`main` solo tiene lo que ya se integró con un pull request. Según lo que necesites:

**Tu tarea anterior aún no está en `main` y la nueva depende de ella**

- Lo ideal: pide el merge de la anterior y luego crea la rama nueva desde `main`. Por eso conviene hacer PR chicos y que se integren rápido.
- Si no puedes esperar, crea la rama nueva **desde tu rama anterior**:
  ```bash
  git switch feature/tarea-anterior
  git switch -c feature/tarea-nueva
  ```
  Cuando la anterior ya esté en `main`, actualiza la nueva:
  ```bash
  git switch main
  git pull
  git switch feature/tarea-nueva
  git merge main
  ```

**Encontraste un error en algo que ya está en `main`**

La corrección es una tarea más, con su propia rama y su PR:
```bash
git switch main
git pull
git switch -c fix/descripcion-del-error
```
Usa el prefijo `fix:` en el commit.

**Alguien integró algo a `main` mientras trabajabas en tu rama**

Trae lo nuevo de `main` a tu rama, sin perder tu trabajo:
```bash
git switch main
git pull
git switch feature/tu-tarea
git merge main
```
Hazlo cada vez que te avisen que algo que necesitas ya está en `main`, y siempre antes de abrir tu PR.

### Migraciones

- **Todo cambio de base de datos va en una migración.** Nunca se modifica nada a mano en el panel de Supabase: las cuentas de esta etapa son temporales y todo debe poder reconstruirse desde el repositorio.
- Una migración por tema (por ejemplo, `catalogos` o `clientes_equipos`).
- **No edites una migración que ya está en `main`.** Si hay que corregir algo, crea una migración nueva.
- Antes de abrir el PR, comprueba que todo se reconstruye sin errores:
  ```bash
  npx supabase db reset
  ```

### Nombres

- Tablas, columnas y funciones **en español y en snake_case** (`razon_social`, `numero_serie`).
- Todas las tablas llevan `id` (uuid), `creado_en` y `actualizado_en`.

### Si algo depende de lo que falta definir

Si una tarea depende de la especificación v1, deja un comentario `-- TODO(especificación v1): ...` y sigue con lo siguiente.

---

## Estructura

```
rp-tech-backend/
├── supabase/
│   ├── config.toml       configuración (Auth, datos de prueba)
│   ├── migrations/       cambios de la base, en orden
│   ├── seeds/            datos de prueba
│   └── tests/            pruebas de permisos
├── importacion/          plantilla CSV de clientes y equipos
└── scripts/              script de importación
```

### Módulos de la base

| Módulo | Tablas | Responsable |
|---|---|---|
| Acceso | roles, perfiles | Adrián |
| Catálogos | tipos_servicio, modos_servicio, lineas_maquina, modelos_cabezal, modalidades, prioridades, motivos_espera | Edwin |
| Clientes | clientes, contactos, direcciones, equipos | Edwin |
| Casos | casos | Adrián |
| Reportes | reportes, visitas, adjuntos, historial | Pendiente (especificación v1) |

### Roles

| Rol | Puede |
|---|---|
| administrador | Todo |
| coordinadora | Registrar y programar casos, gestionar clientes y equipos |
| jefe_tecnico | Ver todos los casos |
| tecnico | Ver sus servicios y llenar su reporte |
| ventas | Nada por ahora (rol inactivo) |

---

## Usuarios de prueba

Se crean solos con `npx supabase db reset`. Todos usan la contraseña indicada en `supabase/seeds/`.

| Correo | Rol |
|---|---|
| admin@rptech.test | administrador |
| coordinadora@rptech.test | coordinadora |
| jefe@rptech.test | jefe_tecnico |
| tecnico1@rptech.test | tecnico |
| tecnico2@rptech.test | tecnico |
| ventas@rptech.test | ventas (inactivo) |

> Solo para desarrollo y el proyecto temporal. Nunca se usan en las cuentas oficiales.

---

## Importar clientes y equipos

`scripts/importar_clientes_equipos.py` carga clientes y equipos desde un CSV a la base, dentro de una sola empresa.

### Qué hace

1. Lee el CSV y lo vuelca en la tabla de staging `importacion.carga_clientes_equipos` (la borra antes).
2. Valida cada fila: si algo no cuadra, la marca como inválida y sigue; las filas válidas se importan igual.
3. En una sola transacción:
   - **clientes**: crea o actualiza por `empresa_id` + `ruc`.
   - **contactos** y **sedes**: crea o actualiza por `empresa_id` + `cliente_id` + `nombre`. Si el cliente no tiene sede principal, marca la primera como principal.
   - **equipos**: crea o actualiza por `empresa_id` + `numero_serie`, y lo asigna a la sede de la fila.
4. Imprime un resumen final con cuántos registros se crearon y cuántos se actualizaron.

### Formato del CSV

UTF-8, con los **19 encabezados en este orden exacto**:

```text
razon_social,ruc,telefono,email,soporte_vigente,contacto_nombre,contacto_cargo,contacto_telefono,contacto_email,sede_nombre,direccion,distrito,referencia,linea,modelo,numero_serie,cabezal_modelo,cabezal_cantidad,fecha_instalacion
```

Si el orden o los nombres no coinciden, el script avisa y no importa nada.

Ejemplo de filas:

```csv
"Textiles Andinos S.A.C.",20123456789,999111001,andinos@rptech.test,true,"María Quispe","Jefa de Planta",999111101,mquispe@rptech.test,"Planta Principal","Av. Los Frutales 120",Ate,"Frente a la plaza",Sublimación,DTG 1000,SN-1001,Epson i3200,4,2026-02-15
```

Una plantilla lista para usar está en `importacion/plantilla.csv`.

### Qué se valida

| Campo | Regla |
|---|---|
| `ruc` | 11 dígitos |
| `numero_serie` | No vacío |
| `linea` | Existe en el catálogo de la empresa (ignora mayúsculas y tildes) |
| `cabezal_modelo` | Existe en el catálogo de la empresa (ignora mayúsculas y tildes) |
| `cabezal_cantidad` | Uno de 1, 2, 3, 4, 6 u 8 |
| `fecha_instalacion` | `YYYY-MM-DD`, `DD/MM/YYYY` o `DD-MM-YYYY` |
| `soporte_vigente` | `true` o `false` |

### Cómo ejecutarlo

Necesitas Python 3 con `psycopg2` y la base local levantada (`npx supabase start`).

```bash
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo"
```

La **empresa** se indica con `--empresa`, por nombre o por RUC:

```bash
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo"
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa 20100000001
```

El **DB URL** es opcional; por defecto usa la base local de Supabase (`postgresql://postgres:postgres@127.0.0.1:54322/postgres`). Para apuntar a otra base:

```bash
python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo" --db-url "postgresql://usuario:clave@host:5432/base"
```

### Filas inválidas

No detienen la importación. Cada fila inválida aparece en el resumen con su número de fila y el motivo:

```text
--- ERRORES DETALLADOS ---
  Fila 1:
    - RUC invalido: '1234567890' (debe ser 11 digitos)
```

Las filas válidas del mismo archivo sí se importan.

### Idempotencia y transacciones

- **Idempotente**: importar dos veces el mismo CSV no crea duplicados; la segunda vez los registros salen como actualizados.
- **Transaccional**: los pasos de clientes, contactos, sedes y equipos van en una sola transacción. Si algo falla, no queda ningún cambio a medias.

### Revisar el resumen

Al terminar, el script imprime un resumen con los totales y los conteos de creations y updates:

```text
=== RESUMEN DE IMPORTACION ===
Total filas leidas:     2
Filas validas:          2
Filas invalidas:        0

--- RESULTADOS ---
Clientes:       0 creados, 2 actualizados
Contactos:      0 creados, 2 actualizados
Sedes:          0 creadas, 2 actualizadas
Equipos:        0 creados, 2 actualizados

[OK] Importacion completada sin errores de datos.
```

Si hubo filas inválidas, en lugar de `[OK]` aparece `[WARN]` con cuántas fueron.

---

## Definición de terminado

Una tarea está terminada cuando:

- cumple sus criterios de aceptación;
- está integrada en `main` mediante un pull request aprobado;
- `npx supabase db reset` reconstruye la base desde cero sin errores.

---

## Equipo

| Rol | Integrante |
|---|---|
| Scrum Master y Backend 1 | Adrián |
| Backend 2 | Edwin Salvatierra |
| Frontend 1 | Diego Saravia |
| Frontend 2 | Luis Bazan |