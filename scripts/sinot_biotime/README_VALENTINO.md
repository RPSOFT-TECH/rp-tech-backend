# SINOT - Paquete de envío BioTime (para Valentino)

Este paquete lee marcaciones de **BioTime** y las envía a **SINOT** (Supabase) por internet.
Es **independiente**: no toca ni modifica el envío que ya funciona a **Google Sheets**.

## Qué hace (resumen)
- Lee marcaciones nuevas de BioTime (solo las que aún no se enviaron).
- Las convierte al formato real que espera SINOT.
- Las envía en lotes de hasta **500**.
- Guarda un archivo `estado_sinot.json` con el último ID enviado para no repetir.
- Tiene modo **PRUEBA** (`--dry-run`): muestra lo que enviaría y **NO envía nada** ni avanza el estado.

## Archivos
- `enviar_sinot.py` — programa principal (lo que se ejecuta).
- `.env.example` — plantilla de configuración (se copia a `.env`).
- `estado_sinot.json` — se crea solo; guarda el último `id_biotime` enviado.
- `requirements.txt` — solo necesario si usas conexión ODBC (SQL Server). Para SQLite no hace falta instalar nada.
- `tests/` — pruebas automáticas (para desarrolladores).

## Antes de empezar (lo que te debe entregar el coordinador)
Pide estos 3 datos (son privados, no los compartas por chat público):
1. `SINOT_URL` (la dirección de envío)
2. `SINOT_EMPRESA_ID`
3. `SINOT_CLAVE` (clave privada)

También necesitas saber dónde están las marcaciones de BioTime en la PC de recepción:
- lo más común: un archivo SQLite (`.db` / `.sqlite`) y el nombre de la tabla, **o**
- una conexión ODBC a SQL Server.

## Paso 1 — Copiar la carpeta
1. Copia la carpeta completa `sinot_biotime` a la PC de recepción (por ejemplo al Escritorio o junto al agente actual).
2. No borres ni muevas el script que ya envía a Google Sheets. Este va **aparte**.

## Paso 2 — Configurar el `.env`
1. Dentro de la carpeta, haz una copia de `.env.example` y renómbrala a `.env`.
2. Abre `.env` con Bloc de notas y completa:

```env
SINOT_URL=https://.../functions/v1/sinot-marcaciones
SINOT_EMPRESA_ID=...
SINOT_CLAVE=...
SINOT_AGENTE=pc-recepcion-valentino

# Opción A (SQLite, la más simple):
BIOTIME_DB_PATH=C:\Ruta\BioTime.db
BIOTIME_TABLA=biotime_marcaciones
```

Notas:
- `SINOT_CLAVE` es secreta. No la subas a internet ni la pegues en capturas.
- Si tu BioTime no está en SQLite, usa la opción ODBC del `.env.example` (requiere instalar `requirements.txt`).
- `SINOT_TAMANO_LOTE=500` (no lo cambies salvo indicación).

## Paso 3 — Probar SIN enviar (OBLIGATORIO la primera vez)
Abre PowerShell en la carpeta y ejecuta:

```powershell
cd C:\Ruta\a\sinot_biotime
python enviar_sinot.py --dry-run
```

Qué debes ver:
- `Marcaciones nuevas: N | Lotes: ... | dry_run=True`
- Los headers (la clave aparece como `***OCULTA***`)
- El JSON que se enviaría (con `id_biotime`, `codigo`, `nombre`, `fecha_hora`, `tipo`, `terminal`)
- El mensaje final: `DRY-RUN terminado. No se envió nada...`

Qué confirma esto:
- Lee bien BioTime.
- El mapeo es correcto.
- **No** se hizo ningún envío real.
- **No** se creó/modificó `estado_sinot.json`.

Si sale “No hay marcaciones nuevas”, revisa `BIOTIME_DB_PATH/BIOTIME_TABLA` o el filtro de fecha.

## Paso 4 — Envío real (cuando el coordinador lo indique)
Primero confirma con el coordinador que la URL/clave/empresa son las de **pruebas**.

```powershell
python enviar_sinot.py
```

Qué debes ver por lote:
- `OK lote 1: recibidas=... insertadas=... repetidas=... personas_nuevas=... errores=0 | ultimo_id_biotime=...`
- Al final: `Envío terminado. Estado guardado en estado_sinot.json ...`

Si un lote falla, el programa se detiene y **no avanza** el estado de ese lote (puedes volver a ejecutar y no se duplicará).

## Paso 5 — Dejarlo corriendo junto a Google Sheets
Este paquete NO reemplaza el envío a Google Sheets. Deben convivir:
- Mantén el proceso actual de Google Sheets como está.
- Ejecuta este envío por separado (tarea programada / bucle del agente), por ejemplo cada pocos minutos.

Ejemplo (ejecución manual repetida): volver a correr `python enviar_sinot.py` cada ciclo. Solo enviará lo nuevo.

## Carga inicial (desde el 1 de noviembre)
Si el coordinador pide cargar histórico desde el 1 de noviembre, usa:
```powershell
python enviar_sinot.py --solo-desde "2026-11-01 00:00:00" --dry-run
```
(quita `--dry-run` cuando confirmes que el JSON se ve bien).

## Problemas comunes
- **“Falta SINOT_URL...”**: el `.env` no está completo o no se llama `.env`.
- **HTTP 401 no_autorizado**: clave incorrecta. Revisa `SINOT_CLAVE`.
- **HTTP 403 empresa_no_autorizada**: `SINOT_EMPRESA_ID` no coincide.
- **HTTP 404**: la función SINOT no está desplegada en ese proyecto (avisa al coordinador).
- **“pyodbc no esta instalado”**: solo pasa con ODBC; instala `pip install -r requirements.txt`.
- **Quiero reenviar/reprocesar**: borra o ajusta `estado_sinot.json` SOLO si el coordinador lo indica (SINOT deduplica por `id_biotime`, pero es mejor no forzarlo).

## Seguridad
- No compartas `.env` ni `SINOT_CLAVE`.
- El modo `--dry-run` oculta la clave en pantalla.
- Este paquete no lee ni modifica nada de Google Sheets.
