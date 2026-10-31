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
| Acceso | empresas, roles, perfiles, usuario_roles | Adrián |
| Catálogos | tipos_servicio, modos_servicio, modalidades, canales, lineas_maquina, modelos_cabezal, motivos_espera | Edwin |
| Clientes | clientes, contactos, sedes, equipos | Edwin |
| Casos | casos, correlativos_caso | Adrián |
| Reportes | reportes, visitas, fotos, firmas, notas | Pendiente (especificación v1) |

### Multiempresa

- Todas las tablas llevan `empresa_id`, salvo `roles`. Un usuario solo accede a los datos de su empresa; el superadmin accede a todas.
- En las tablas de empresa, `empresa_id` tiene como valor por defecto `empresa_actual()`, así la app no tiene que enviarlo.
- RUC, número de serie y número de caso son únicos **por empresa**.

### Roles

Los roles se asignan en `usuario_roles` con fecha de inicio (`desde`) y de fin opcional (`hasta`). Solo dan acceso las asignaciones **vigentes hoy**. Un usuario puede tener varios roles. Cuando rota el Coordinador, se pone fecha de fin a la asignación anterior y se crea una nueva.

| Rol | Puede |
|---|---|
| superadmin | Todo, en todas las empresas |
| gerente | Gestionar usuarios, roles y catálogos de su empresa |
| coordinador | Registrar y programar casos, gestionar clientes y equipos |
| tecnico | Ver sus servicios y llenar su reporte |
| consulta | Solo lectura |
| ventas | Nada por ahora (rol inactivo) |

### Funciones de acceso (para las políticas RLS)

| Función | Devuelve |
|---|---|
| `empresa_actual()` | La empresa del usuario actual |
| `tiene_rol('codigo')` | Si el usuario tiene ese rol vigente hoy |
| `tiene_algun_rol()` | Si tiene al menos un rol vigente |
| `es_superadmin()` | Si es superadmin |
| `puede_ver_empresa(empresa_id)` | Si puede ver los datos de esa empresa |
| `aplicar_rls_catalogo('tabla')` | Aplica los permisos estándar a un catálogo |

---

## Usuarios de prueba

Se crean solos con `npx supabase db reset`. Todos usan la contraseña indicada en `supabase/seeds/`.

| Correo | Empresa | Rol |
|---|---|---|
| superadmin@rptech.test | RP Tech Demo | superadmin |
| gerente@rptech.test | RP Tech Demo | gerente |
| coordinador@rptech.test | RP Tech Demo | coordinador (vigente) |
| coordinador.anterior@rptech.test | RP Tech Demo | coordinador (vencido: sin acceso) |
| tecnico1@rptech.test | RP Tech Demo | tecnico |
| tecnico2@rptech.test | RP Tech Demo | tecnico |
| consulta@rptech.test | RP Tech Demo | consulta |
| ventas@rptech.test | RP Tech Demo | ventas (inactivo) |
| coordinador@otra.test | Otra Empresa Demo | coordinador |

> Solo para desarrollo y el proyecto temporal. Nunca se usan en las cuentas oficiales.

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
