#!/usr/bin/env python3
"""Envía marcaciones de BioTime a SINOT (contrato real sinot-marcaciones).

Uso:
  python enviar_sinot.py --dry-run            # muestra JSON, NO envía, NO avanza estado
  python enviar_sinot.py                      # envía lotes reales y avanza estado

No modifica ni interfiere con el envío a Google Sheets.
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from biotime_reader import cargar_estado, guardar_estado, leer_desde_csv, leer_odbc, leer_sqlite
from mapper import construir_payload, mapear_lote, partir_en_lotes
from sender import enviar_lote, resumir_respuesta_error


def _env_bool(nombre: str, default: bool = False) -> bool:
    valor = os.getenv(nombre)
    if valor is None:
        return default
    return valor.strip().lower() in {"1", "true", "si", "sí", "yes", "y"}


def cargar_dotenv(ruta: str | os.PathLike[str]) -> None:
    path = Path(ruta)
    if not path.exists():
        return
    for linea in path.read_text(encoding="utf-8").splitlines():
        linea = linea.strip()
        if not linea or linea.startswith("#") or "=" not in linea:
            continue
        k, v = linea.split("=", 1)
        k = k.strip()
        v = v.strip().strip('"').strip("'")
        os.environ.setdefault(k, v)


def parse_args(argv: list[str]) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Enviar marcaciones BioTime a SINOT")
    p.add_argument("--env", default=".env", help="Ruta al archivo .env (default: .env)")
    p.add_argument("--dry-run", action="store_true", help="No hace POST ni avanza estado")
    p.add_argument("--limite", type=int, default=0, help="Máximo de marcaciones a leer (0 = sin límite)")
    p.add_argument("--solo-desde", default="", help="Filtro fecha mínima punch_time (YYYY-MM-DD HH:MM:SS)")
    return p.parse_args(argv)


def _leer_marcaciones(args: argparse.Namespace, ultimo_id: int):
    limite = args.limite or None
    csv_path = os.getenv("BIOTIME_CSV_PATH", "").strip()
    db_path = os.getenv("BIOTIME_DB_PATH", "").strip()
    tabla = os.getenv("BIOTIME_TABLA", "biotime_marcaciones").strip() or "biotime_marcaciones"
    odbc = os.getenv("BIOTIME_ODBC", "").strip()
    consulta = os.getenv("BIOTIME_SQL", "").strip()
    solo_desde = args.solo_desde.strip() or os.getenv("BIOTIME_DESDE", "").strip() or None

    if csv_path:
        rows = leer_desde_csv(csv_path, ultimo_id=ultimo_id)
        return rows[:limite] if limite else rows
    if db_path:
        return leer_sqlite(db_path, tabla=tabla, ultimo_id=ultimo_id, limite=limite, solo_desde=solo_desde)
    if odbc and consulta:
        return leer_odbc(odbc, consulta=consulta, ultimo_id=ultimo_id, limite=limite)
    raise SystemExit(
        "Configura BIOTIME_DB_PATH (SQLite) o BIOTIME_CSV_PATH o BIOTIME_ODBC+BIOTIME_SQL en el .env"
    )


def _resolver_env(ruta_arg: str) -> Path:
    ruta = Path(ruta_arg)
    if ruta.exists() or ruta_arg != ".env":
        return ruta
    junto_al_script = Path(__file__).resolve().parent / ".env"
    return junto_al_script if junto_al_script.exists() else ruta


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv or sys.argv[1:])
    cargar_dotenv(_resolver_env(args.env))

    dry_run = args.dry_run or _env_bool("MODO_PRUEBA", False)
    url = os.getenv("SINOT_URL", "").strip()
    clave = os.getenv("SINOT_CLAVE", "").strip()
    empresa_id = os.getenv("SINOT_EMPRESA_ID", "").strip()
    agente = os.getenv("SINOT_AGENTE", "agente-biotime").strip() or "agente-biotime"
    estado_path = os.getenv("SINOT_ESTADO_PATH", "estado_sinot.json").strip() or "estado_sinot.json"
    tamano_lote = int(os.getenv("SINOT_TAMANO_LOTE", "500"))
    timeout = int(os.getenv("SINOT_TIMEOUT", "30"))

    if not url or not empresa_id:
        print("Falta SINOT_URL o SINOT_EMPRESA_ID en el .env", file=sys.stderr)
        return 2
    if not clave and not dry_run:
        print("Falta SINOT_CLAVE en el .env (en --dry-run no se usa).", file=sys.stderr)
        return 2

    estado = cargar_estado(estado_path)
    ultimo_id = int(estado.get("ultimo_id_biotime", 0) or 0)
    marcaciones = _leer_marcaciones(args, ultimo_id)
    if not marcaciones:
        print(f"No hay marcaciones nuevas (ultimo_id_biotime={ultimo_id}).")
        return 0

    payload_items = mapear_lote(marcaciones)
    lotes = partir_en_lotes(payload_items, tamano_lote)
    print(f"Marcaciones nuevas: {len(payload_items)} | Lotes: {len(lotes)} | dry_run={dry_run}")

    max_id_enviado = ultimo_id
    for i, lote in enumerate(lotes, start=1):
        payload = construir_payload(agente=agente, marcaciones=lote)
        print(f"--- Lote {i}/{len(lotes)} ({len(lote)} marcaciones) ---")
        res = enviar_lote(url=url, clave=clave, empresa_id=empresa_id, payload=payload, timeout=timeout, dry_run=dry_run)

        if dry_run:
            # mostrar el rango pero NO avanzar estado
            max_id_lote = max(int(x["id_biotime"]) for x in lote)
            print(f"[DRY-RUN] Lote {i} OK (simulado). Rango id_biotime hasta {max_id_lote}. Estado NO avanzado.")
            continue

        if not res.ok:
            resumen = resumir_respuesta_error(res.respuesta)
            print(f"ERROR lote {i}: {res.error} status={res.status} resumen={resumen}", file=sys.stderr)
            print("Se detiene el envío para no perder trazabilidad. El estado NO avanzó para este lote.", file=sys.stderr)
            return 1

        # Contrato real: respuesta ok
        respuesta = res.respuesta if isinstance(res.respuesta, dict) else {}
        if respuesta.get("ok") is not True:
            resumen = resumir_respuesta_error(respuesta)
            print(f"ERROR lote {i}: respuesta sin ok=true: {resumen}", file=sys.stderr)
            print("Se detiene el envío para no perder trazabilidad. El estado NO avanzó para este lote.", file=sys.stderr)
            return 1

        errores = respuesta.get("errores")
        if not isinstance(errores, list):
            resumen = resumir_respuesta_error(respuesta)
            print(f"ERROR lote {i}: respuesta sin lista válida de errores: {resumen}", file=sys.stderr)
            print("Se detiene el envío para no perder trazabilidad. El estado NO avanzó para este lote.", file=sys.stderr)
            return 1

        if len(errores) > 0:
            resumen = resumir_respuesta_error(respuesta)
            print(f"ERROR lote {i}: lote con {len(errores)} error(es) individuales: {resumen}", file=sys.stderr)
            print("Se detiene el envío para no perder trazabilidad. El estado NO avanzó para este lote.", file=sys.stderr)
            return 1

        max_id_lote = max(int(x["id_biotime"]) for x in lote)
        max_id_enviado = max(max_id_enviado, max_id_lote)
        estado["ultimo_id_biotime"] = max_id_enviado
        estado["ultimo_envio_en"] = payload["enviado_en"]
        estado["ultimo_lote_id"] = respuesta.get("lote_id")
        guardar_estado(estado_path, estado)
        print(
            f"OK lote {i}: recibidas={respuesta.get('recibidas')} insertadas={respuesta.get('insertadas')} "
            f"repetidas={respuesta.get('repetidas')} personas_nuevas={respuesta.get('personas_nuevas')} "
            f"errores={len(errores)} | ultimo_id_biotime={max_id_enviado}"
        )

    if dry_run:
        print("DRY-RUN terminado. No se envió nada y no se modificó estado_sinot.json.")
    else:
        print(f"Envío terminado. Estado guardado en {estado_path} (ultimo_id_biotime={max_id_enviado}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
