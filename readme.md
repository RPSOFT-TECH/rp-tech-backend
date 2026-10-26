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