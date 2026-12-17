"""Mapeo BioTime -> contrato real de sinot-marcaciones y utilidades de lote."""

from __future__ import annotations

from dataclasses import asdict
from datetime import datetime, timedelta, timezone
from typing import Any, Iterable

from biotime_reader import MarcacionBioTime, parse_punch_time

LIMA_TZ = timezone(timedelta(hours=-5))
MAX_LOTE = 500
MAX_CODIGO = 20


class ErrorMapeo(ValueError):
    pass


def _texto(valor: Any) -> str:
    if valor is None:
        return ""
    return str(valor).strip()


def formatear_fecha_hora_lima(valor: str | datetime) -> str:
    """Devuelve YYYY-MM-DD HH:MM:SS en hora local de Lima."""
    if isinstance(valor, datetime):
        dt = valor
    else:
        dt = parse_punch_time(valor)

    if dt.tzinfo is not None:
        dt = dt.astimezone(LIMA_TZ).replace(tzinfo=None)
    # dt naive: se asume ya es hora local Lima (caso BioTime en PC recepción).
    return dt.strftime("%Y-%m-%d %H:%M:%S")


def mapear_marcacion(m: MarcacionBioTime) -> dict[str, Any]:
    codigo = _texto(m.emp_code)
    if not codigo:
        raise ErrorMapeo(f"id_biotime={m.id_biotime}: emp_code/codigo vacio")
    if len(codigo) > MAX_CODIGO:
        raise ErrorMapeo(
            f"id_biotime={m.id_biotime}: codigo '{codigo}' supera {MAX_CODIGO} caracteres"
        )

    fecha_hora = formatear_fecha_hora_lima(m.punch_time)
    # validar formato final estricto
    datetime.strptime(fecha_hora, "%Y-%m-%d %H:%M:%S")

    return {
        "id_biotime": int(m.id_biotime),
        "codigo": codigo,
        "nombre": _texto(m.nombre),
        "fecha_hora": fecha_hora,
        "tipo": _texto(m.punch_state),
        "terminal": _texto(m.terminal),
    }


def mapear_lote(marcaciones: Iterable[MarcacionBioTime]) -> list[dict[str, Any]]:
    return [mapear_marcacion(m) for m in marcaciones]


def partir_en_lotes(items: list[dict[str, Any]], tamano: int = MAX_LOTE) -> list[list[dict[str, Any]]]:
    if tamano < 1 or tamano > MAX_LOTE:
        raise ValueError(f"tamano de lote debe estar entre 1 y {MAX_LOTE}")
    return [items[i : i + tamano] for i in range(0, len(items), tamano)]


def ahora_lima_iso() -> str:
    # ISO-8601 con offset -05:00 (Lima, sin DST)
    return datetime.now(LIMA_TZ).isoformat(timespec="seconds")


def construir_payload(*, agente: str, marcaciones: list[dict[str, Any]], enviado_en: str | None = None) -> dict[str, Any]:
    agente_txt = _texto(agente)
    if not agente_txt:
        raise ErrorMapeo("agente es obligatorio")
    if not marcaciones:
        raise ErrorMapeo("el lote no tiene marcaciones")
    if len(marcaciones) > MAX_LOTE:
        raise ErrorMapeo(f"el lote supera {MAX_LOTE} marcaciones")
    return {
        "agente": agente_txt,
        "enviado_en": enviado_en or ahora_lima_iso(),
        "marcaciones": marcaciones,
    }
