"""Lectura de marcaciones desde BioTime y manejo de estado local.

Soporta:
- SQLite (archivo .db/.sqlite, típico agente local) - stdlib sqlite3.
- ODBC/SQL Server/PostgreSQL via pyodbc si está instalado (opcional).

El módulo NO envía nada a Google Sheets ni modifica el flujo existente.
"""

from __future__ import annotations

import json
import os
import sqlite3
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Iterator

CAMPOS_REQUERIDOS = ("id", "emp_code", "nombre", "punch_time", "punch_state", "terminal")


@dataclass
class MarcacionBioTime:
    id_biotime: int
    emp_code: str
    nombre: str
    punch_time: str
    punch_state: str
    terminal: str


def cargar_estado(ruta: str | os.PathLike[str]) -> dict[str, Any]:
    path = Path(ruta)
    if not path.exists():
        return {"ultimo_id_biotime": 0}
    with path.open("r", encoding="utf-8") as fh:
        data = json.load(fh)
    if not isinstance(data, dict):
        return {"ultimo_id_biotime": 0}
    data.setdefault("ultimo_id_biotime", 0)
    return data


def guardar_estado(ruta: str | os.PathLike[str], estado: dict[str, Any]) -> None:
    path = Path(ruta)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    with tmp.open("w", encoding="utf-8") as fh:
        json.dump(estado, fh, ensure_ascii=False, indent=2)
    tmp.replace(path)


def _fila_a_marcacion(row: dict[str, Any]) -> MarcacionBioTime:
    faltantes = [k for k in CAMPOS_REQUERIDOS if k not in row]
    if faltantes:
        raise ValueError(f"faltan campos BioTime: {', '.join(faltantes)}")
    return MarcacionBioTime(
        id_biotime=int(row["id"]),
        emp_code="" if row["emp_code"] is None else str(row["emp_code"]),
        nombre="" if row["nombre"] is None else str(row["nombre"]),
        punch_time="" if row["punch_time"] is None else str(row["punch_time"]),
        punch_state="" if row["punch_state"] is None else str(row["punch_state"]),
        terminal="" if row["terminal"] is None else str(row["terminal"]),
    )


def _normalizar_rows(cursor: Any) -> Iterator[dict[str, Any]]:
    columnas = [c[0] for c in cursor.description]
    for row in cursor.fetchall():
        yield {columnas[i]: row[i] for i in range(len(columnas))}


def leer_sqlite(
    db_path: str,
    *,
    tabla: str = "biotime_marcaciones",
    ultimo_id: int = 0,
    limite: int | None = None,
    solo_desde: str | None = None,
) -> list[MarcacionBioTime]:
    """Lee marcaciones pendientes desde un SQLite.

    `tabla` debe exponer columnas: id, emp_code, nombre, punch_time, punch_state, terminal.
    Por seguridad solo se permiten nombres de tabla simples [A-Za-z0-9_].
    """
    if not tabla.replace("_", "").isalnum():
        raise ValueError("nombre de tabla invalido")
    con = sqlite3.connect(db_path)
    try:
        sql = (
            f"SELECT id, emp_code, nombre, punch_time, punch_state, terminal "  # nosec - tabla validada
            f"FROM {tabla} WHERE id > ? "
        )
        params: list[Any] = [int(ultimo_id)]
        if solo_desde:
            sql += "AND punch_time >= ? "
            params.append(solo_desde)
        sql += "ORDER BY id ASC "
        if limite:
            sql += "LIMIT ?"
            params.append(int(limite))
        cur = con.execute(sql, params)
        return [_fila_a_marcacion(r) for r in _normalizar_rows(cur)]
    finally:
        con.close()


def leer_odbc(
    connection_string: str,
    *,
    consulta: str,
    ultimo_id: int = 0,
    limite: int | None = None,
) -> list[MarcacionBioTime]:
    """Lee marcaciones via ODBC (pyodbc). `consulta` debe aceptar parámetro :ultimo_id/ ?.

    Ejemplo SQL Server:
      SELECT TOP (500) id, emp_code, nombre, punch_time, punch_state, terminal
      FROM marcaciones WHERE id > ? ORDER BY id ASC
    """
    try:
        import pyodbc  # type: ignore
    except Exception as exc:  # pragma: no cover - depende del entorno
        raise RuntimeError(
            "pyodbc no esta instalado. Instala requirements.txt o usa BIOTIME_DB_PATH (SQLite)."
        ) from exc
    con = pyodbc.connect(connection_string)
    try:
        cur = con.execute(consulta, [int(ultimo_id)] if "?" in consulta else [])
        rows = [_fila_a_marcacion(r) for r in _normalizar_rows(cur)]
        if limite:
            rows = rows[: int(limite)]
        return rows
    finally:
        con.close()


def leer_desde_csv(ruta: str | os.PathLike[str], *, ultimo_id: int = 0) -> list[MarcacionBioTime]:
    """Soporte útil para pruebas/manual: CSV con cabeceras BioTime."""
    import csv

    out: list[MarcacionBioTime] = []
    with Path(ruta).open("r", encoding="utf-8-sig", newline="") as fh:
        for row in csv.DictReader(fh):
            m = _fila_a_marcacion(row)
            if m.id_biotime > int(ultimo_id):
                out.append(m)
    out.sort(key=lambda x: x.id_biotime)
    return out


def parse_punch_time(valor: str) -> datetime:
    """Acepta formatos comunes de BioTime y devuelve datetime naive/local."""
    texto = str(valor).strip()
    for fmt in ("%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%d/%m/%Y %H:%M:%S", "%Y-%m-%d %H:%M"):
        try:
            return datetime.strptime(texto, fmt)
        except ValueError:
            continue
    # ISO con zona (ej. 2026-12-14T08:17:22-05:00): tomamos la hora local declarada.
    try:
        dt = datetime.fromisoformat(texto)
        return dt.replace(tzinfo=None)
    except ValueError as exc:
        raise ValueError(f"fecha_hora BioTime invalida: {valor!r}") from exc
