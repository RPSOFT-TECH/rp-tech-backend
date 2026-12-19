"""Envío HTTP a sinot-marcaciones (contrato real) con modo dry-run."""

from __future__ import annotations

import copy
import json
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any

CAMPOS_PII = frozenset({
    "nombre",
    "nombre_mostrar",
    "nombre_corto",
    "nombre_huellero",
    "persona",
    "codigo",
    "codigo_huellero",
    "emp_code",
    "dni",
    "documento",
    "telefono",
    "telefono_whatsapp",
    "email",
    "correo",
})
CAMPOS_SEGUROS_RESPUESTA = (
    "ok",
    "error",
    "lote_id",
    "recibidas",
    "insertadas",
    "repetidas",
    "personas_nuevas",
)
MAX_ERRORES_LOG = 20


@dataclass
class ResultadoEnvio:
    ok: bool
    status: int | None
    respuesta: dict[str, Any] | None
    error: str | None = None
    dry_run: bool = False


def _headers(*, clave: str, empresa_id: str) -> dict[str, str]:
    return {
        "x-sinot-clave": clave,
        "x-empresa-id": empresa_id,
        "Content-Type": "application/json",
    }


def _headers_para_log(*, empresa_id: str) -> dict[str, str]:
    return {
        "x-sinot-clave": "***OCULTA***",
        "x-empresa-id": empresa_id,
        "Content-Type": "application/json",
    }


def _anonimizar_valor(valor: Any) -> Any:
    if isinstance(valor, dict):
        out: dict[str, Any] = {}
        for k, v in valor.items():
            if k.lower() in CAMPOS_PII and v not in (None, ""):
                out[k] = "***ANONIMIZADO***"
            else:
                out[k] = _anonimizar_valor(v)
        return out
    if isinstance(valor, list):
        return [_anonimizar_valor(item) for item in valor]
    return valor


def sanitizar_payload_para_log(payload: dict[str, Any]) -> dict[str, Any]:
    """Devuelve una copia del payload con identificadores personales anonimizados."""
    return _anonimizar_valor(copy.deepcopy(payload))


def resumir_respuesta_error(respuesta: Any) -> dict[str, Any]:
    """Extrae únicamente conteos, códigos, índices y motivos seguros para logs."""
    if not isinstance(respuesta, dict):
        return {"tipo_respuesta": type(respuesta).__name__}

    resumen: dict[str, Any] = {}
    for campo in CAMPOS_SEGUROS_RESPUESTA:
        if campo in respuesta:
            resumen[campo] = respuesta[campo]

    if "errores" in respuesta:
        errs = respuesta["errores"]
        if isinstance(errs, list):
            resumen["errores_total"] = len(errs)
            resumen["errores"] = [
                {
                    "indice": item.get("indice"),
                    "motivo": item.get("motivo") or item.get("error") or "error_desconocido",
                }
                if isinstance(item, dict)
                else {"motivo": "error_no_estructurado"}
                for item in errs[:MAX_ERRORES_LOG]
            ]
        else:
            resumen["errores_tipo"] = type(errs).__name__
    return resumen


def enviar_lote(
    *,
    url: str,
    clave: str,
    empresa_id: str,
    payload: dict[str, Any],
    timeout: int = 30,
    dry_run: bool = False,
) -> ResultadoEnvio:
    if dry_run:
        payload_log = sanitizar_payload_para_log(payload)
        print("[DRY-RUN] No se hará POST real. No se avanzará el estado.")
        print("[DRY-RUN] URL:", url)
        print("[DRY-RUN] Headers:", json.dumps(_headers_para_log(empresa_id=empresa_id), ensure_ascii=False))
        print("[DRY-RUN] JSON (datos personales anonimizados):")
        print(json.dumps(payload_log, ensure_ascii=False, indent=2))
        return ResultadoEnvio(ok=True, status=None, respuesta=None, dry_run=True)

    body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=body,
        headers=_headers(clave=clave, empresa_id=empresa_id),
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:  # nosec - URL configurada por operador
            raw = resp.read().decode("utf-8", errors="replace")
            data = json.loads(raw) if raw else None
            return ResultadoEnvio(ok=200 <= resp.status < 300, status=resp.status, respuesta=data)
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode("utf-8", errors="replace")
        try:
            data = json.loads(raw) if raw else None
        except Exception:
            data = {"raw": raw}
        return ResultadoEnvio(ok=False, status=exc.code, respuesta=data, error=f"HTTP {exc.code}")
    except Exception as exc:
        return ResultadoEnvio(ok=False, status=None, respuesta=None, error=str(exc))
