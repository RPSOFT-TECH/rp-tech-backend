"""Envío HTTP a sinot-marcaciones (contrato real) con modo dry-run."""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from dataclasses import dataclass
from typing import Any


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
        print("[DRY-RUN] No se hará POST real. No se avanzará el estado.")
        print("[DRY-RUN] URL:", url)
        print("[DRY-RUN] Headers:", json.dumps(_headers_para_log(empresa_id=empresa_id), ensure_ascii=False))
        print("[DRY-RUN] JSON:")
        print(json.dumps(payload, ensure_ascii=False, indent=2))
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
