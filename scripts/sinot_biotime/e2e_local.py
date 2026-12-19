#!/usr/bin/env python3
"""Prueba E2E reproducible del agente BioTime contra Supabase exclusivamente LOCAL.

Uso (sin claves ni datos personales en el repositorio):
  1. Levantar Supabase local (127.0.0.1:54321) y servir la función con un
     archivo .env temporal fuera del repo:
       npx supabase functions serve sinot-marcaciones --no-verify-jwt --env-file <temp.env>
  2. Exportar variables temporales en la sesión de shell:
       SINOT_E2E_EMPRESA_ID=<uuid_empresa_local>
       SINOT_E2E_CLAVE=<clave_temporal_local>
       (opcionales: SINOT_E2E_URL, SINOT_E2E_ALLOWED_PORT, SINOT_E2E_FECHA_1,
        SINOT_E2E_FECHA_2, SINOT_E2E_ID_BASE)
  3. Ejecutar:
       python scripts/sinot_biotime/e2e_local.py

Seguridad incorporada:
  - Solo acepta URLs HTTP locales verificadas por esquema, hostname (127.0.0.1 o
    localhost) y puerto explícito (por defecto 54321), sin credenciales embebidas.
  - Deshabilita redirecciones HTTP (3xx) para impedir saltos a destinos externos.
  - Usa SQLite temporal, archivo de estado aislado y códigos ficticios; no borra
    datos existentes ni imprime credenciales ni nombres personales.
"""
from __future__ import annotations

import io
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

BIOTIME_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(BIOTIME_DIR))

import enviar_sinot  # noqa: E402
from mapper import construir_payload  # noqa: E402
from sender import enviar_lote  # noqa: E402

HOSTNAMES_LOCALES = frozenset({"127.0.0.1", "localhost"})
EMPRESA_INCORRECTA = "11111111-1111-4111-8111-111111111199"
DB_CONTAINER = os.getenv("SINOT_E2E_DB_CONTAINER", "supabase_db_rp-tech-backend")


class _SinRedirecciones(urllib.request.HTTPRedirectHandler):
    """Bloquea cualquier redirección HTTP 3xx para impedir tráfico externo."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise urllib.error.HTTPError(
            req.full_url,
            code,
            f"Redirección bloqueada en E2E local ({code})",
            headers,
            fp,
        )


def validar_url_local(url: str, *, puerto_permitido: int = 54321) -> str:
    """Valida estrictamente que la URL sea HTTP local en hostname y puerto permitidos."""
    parsed = urllib.parse.urlparse(url.strip())
    if parsed.scheme != "http":
        raise ValueError("Solo se permite esquema http para pruebas E2E locales.")
    if parsed.username or parsed.password:
        raise ValueError("La URL local no debe incluir credenciales embebidas.")
    if parsed.hostname not in HOSTNAMES_LOCALES:
        raise ValueError(f"Hostname no permitido para E2E local: {parsed.hostname!r}")
    try:
        puerto = parsed.port
    except ValueError as exc:
        raise ValueError("Puerto inválido en URL local.") from exc
    if puerto != puerto_permitido:
        raise ValueError(f"Puerto no permitido ({puerto}); esperado {puerto_permitido}.")
    if not parsed.path.startswith("/functions/v1/"):
        raise ValueError("La ruta debe apuntar a /functions/v1/...")
    return url.strip()


def _limpiar_env_agente() -> None:
    for k in list(os.environ):
        if (
            (k.startswith("SINOT_") and not k.startswith("SINOT_E2E_"))
            or k.startswith("BIOTIME_")
            or k == "MODO_PRUEBA"
        ):
            os.environ.pop(k, None)


def _psql(sql: str) -> str:
    res = subprocess.run(
        ["docker", "exec", DB_CONTAINER, "psql", "-U", "postgres", "-d", "postgres", "-t", "-A", "-c", sql],
        capture_output=True,
        text=True,
        check=True,
    )
    return res.stdout.strip()


def _extraer_metricas(salida: str) -> dict[str, str]:
    metricas: dict[str, str] = {}
    for linea in salida.splitlines():
        if linea.startswith("OK lote "):
            for tok in linea.split():
                if "=" in tok:
                    k, v = tok.split("=", 1)
                    metricas[k] = v
    return metricas


def main() -> int:
    puerto_permitido = int(os.getenv("SINOT_E2E_ALLOWED_PORT", "54321"))
    url_raw = os.getenv("SINOT_E2E_URL", f"http://127.0.0.1:{puerto_permitido}/functions/v1/sinot-marcaciones")
    try:
        url = validar_url_local(url_raw, puerto_permitido=puerto_permitido)
    except ValueError as exc:
        print(f"ERROR URL E2E: {exc}", file=sys.stderr)
        return 2

    empresa_id = os.getenv("SINOT_E2E_EMPRESA_ID", "").strip()
    clave_ok = os.getenv("SINOT_E2E_CLAVE", "").strip()
    fecha_1 = os.getenv("SINOT_E2E_FECHA_1", "2026-12-10").strip()
    fecha_2 = os.getenv("SINOT_E2E_FECHA_2", "2026-12-11").strip()
    id_base = int(os.getenv("SINOT_E2E_ID_BASE", str((int(time.time()) % 80000 + 10000) * 10)))

    if not empresa_id or not clave_ok:
        print("ERROR: Configura SINOT_E2E_EMPRESA_ID y SINOT_E2E_CLAVE en el entorno.", file=sys.stderr)
        return 2

    opener_local = urllib.request.build_opener(_SinRedirecciones())
    resultados: dict[str, object] = {"id_base": id_base}

    with patch("urllib.request.urlopen", side_effect=opener_local.open), tempfile.TemporaryDirectory() as td:
        db = Path(td) / "biotime_e2e.db"
        estado = Path(td) / "estado_e2e.json"
        env = Path(td) / ".env"
        env.write_text(
            "\n".join([
                f"SINOT_URL={url}",
                f"SINOT_EMPRESA_ID={empresa_id}",
                f"SINOT_CLAVE={clave_ok}",
                "SINOT_AGENTE=e2e-pc-local",
                f"BIOTIME_DB_PATH={db}",
                f"SINOT_ESTADO_PATH={estado}",
                "SINOT_TAMANO_LOTE=500",
            ]),
            encoding="utf-8",
        )

        # Usar códigos ficticios aislados por corrida para permitir re-ejecución sin borrar datos
        cod_1 = f"E2EA{id_base % 10000}"
        cod_2 = f"E2EB{id_base % 10000}"
        id1, id2, id3, id4, id5 = id_base + 1, id_base + 2, id_base + 3, id_base + 4, id_base + 5

        con = sqlite3.connect(db)
        con.execute(
            "CREATE TABLE biotime_marcaciones (id INTEGER PRIMARY KEY, emp_code TEXT, nombre TEXT, punch_time TEXT, punch_state TEXT, terminal TEXT)"
        )
        con.executemany(
            "INSERT INTO biotime_marcaciones VALUES (?,?,?,?,?,?)",
            [
                (id1, cod_1, "Ficticio Uno", f"{fecha_1} 08:47:00", "0", "T-E2E"),
                (id2, cod_2, "Ficticio Dos", f"{fecha_1} 08:55:00", "0", "T-E2E"),
                (id3, cod_1, "Ficticio Uno", f"{fecha_1} 08:52:00", "0", "T-E2E"),
            ],
        )
        con.commit()
        con.close()

        # 1. Dry-run sin POST ni avance de estado
        _limpiar_env_agente()
        out1, err1 = io.StringIO(), io.StringIO()
        with redirect_stdout(out1), redirect_stderr(err1):
            c1 = enviar_sinot.main(["--env", str(env), "--dry-run"])
        resultados["1_dry_run"] = {
            "exit_code": c1,
            "estado_creado": estado.exists(),
            "clave_oculta": clave_ok not in out1.getvalue(),
            "pii_anonimizada": "Ficticio Uno" not in out1.getvalue() and cod_1 not in out1.getvalue(),
        }

        # 2. Envío real local
        _limpiar_env_agente()
        out2, err2 = io.StringIO(), io.StringIO()
        with redirect_stdout(out2), redirect_stderr(err2):
            c2 = enviar_sinot.main(["--env", str(env)])
        est2 = json.loads(estado.read_text(encoding="utf-8")) if estado.exists() else {}
        resultados["2_envio_real"] = {
            "exit_code": c2,
            "metricas": _extraer_metricas(out2.getvalue()),
            "ultimo_id_biotime": est2.get("ultimo_id_biotime"),
        }

        # 3. Persistencia de las marcaciones de esta corrida
        cnt_3 = int(_psql(
            f"select count(*) from public.asistencia_marcaciones "
            f"where empresa_id = '{empresa_id}' and id_externo in ('{id1}','{id2}','{id3}');"
        ))
        resultados["3_persistencia"] = {"marcaciones_en_bd": cnt_3}

        # 4. Reenvío sin duplicados
        estado.write_text(json.dumps({"ultimo_id_biotime": 0}), encoding="utf-8")
        _limpiar_env_agente()
        out4, err4 = io.StringIO(), io.StringIO()
        with redirect_stdout(out4), redirect_stderr(err4):
            c4 = enviar_sinot.main(["--env", str(env)])
        cnt_4 = int(_psql(
            f"select count(*) from public.asistencia_marcaciones "
            f"where empresa_id = '{empresa_id}' and id_externo in ('{id1}','{id2}','{id3}');"
        ))
        resultados["4_reenvio_sin_duplicados"] = {
            "exit_code": c4,
            "metricas": _extraer_metricas(out4.getvalue()),
            "marcaciones_en_bd": cnt_4,
        }

        # 5. Rechazo clave y empresa incorrecta
        payload_min = construir_payload(
            agente="e2e-pc-local",
            marcaciones=[{"id_biotime": id_base + 99, "codigo": cod_1, "nombre": "F1", "fecha_hora": f"{fecha_1} 08:47:00", "tipo": "0", "terminal": "T-E2E"}],
        )
        r_clave = enviar_lote(url=url, clave="clave_invalida_e2e", empresa_id=empresa_id, payload=payload_min, dry_run=False)
        r_emp = enviar_lote(url=url, clave=clave_ok, empresa_id=EMPRESA_INCORRECTA, payload=payload_min, dry_run=False)
        resultados["5_rechazo_auth_empresa"] = {
            "clave_incorrecta_status": r_clave.status,
            "empresa_incorrecta_status": r_emp.status,
        }

        # 6. Rechazo > 500 registros
        marc_501 = [
            {"id_biotime": id_base + 5000 + i, "codigo": cod_1, "nombre": "F1", "fecha_hora": f"{fecha_1} 08:47:00", "tipo": "0", "terminal": "T-E2E"}
            for i in range(501)
        ]
        mapper_rechazo = False
        try:
            construir_payload(agente="e2e-pc-local", marcaciones=marc_501)
        except Exception:
            mapper_rechazo = True
        r_501 = enviar_lote(
            url=url,
            clave=clave_ok,
            empresa_id=empresa_id,
            payload={"agente": "e2e-pc-local", "enviado_en": f"{fecha_2}T10:00:00-05:00", "marcaciones": marc_501},
            dry_run=False,
        )
        resultados["6_rechazo_mas_500"] = {
            "rechazado_en_mapper": mapper_rechazo,
            "status_servidor": r_501.status,
        }

        # 7. Lote parcialmente rechazado + corrección y reintento
        con = sqlite3.connect(db)
        con.executemany(
            "INSERT INTO biotime_marcaciones VALUES (?,?,?,?,?,?)",
            [
                (id4, cod_2, "Ficticio Dos", f"{fecha_2} 08:56:00", "0", "T-E2E"),
                (id5, cod_1, "Ficticio Uno", "2099-01-15 09:05:00", "0", "T-E2E"),
            ],
        )
        con.commit()
        con.close()

        _limpiar_env_agente()
        out7a, err7a = io.StringIO(), io.StringIO()
        with redirect_stdout(out7a), redirect_stderr(err7a):
            c7a = enviar_sinot.main(["--env", str(env)])
        est7a = json.loads(estado.read_text(encoding="utf-8"))

        con = sqlite3.connect(db)
        con.execute("UPDATE biotime_marcaciones SET punch_time = ? WHERE id = ?", (f"{fecha_2} 09:05:00", id5))
        con.commit()
        con.close()

        _limpiar_env_agente()
        out7b, err7b = io.StringIO(), io.StringIO()
        with redirect_stdout(out7b), redirect_stderr(err7b):
            c7b = enviar_sinot.main(["--env", str(env)])
        est7b = json.loads(estado.read_text(encoding="utf-8"))

        resultados["7_lote_parcial_y_reintento"] = {
            "intento1_exit_code": c7a,
            "intento1_ultimo_id_biotime": est7a.get("ultimo_id_biotime"),
            "reintento_exit_code": c7b,
            "reintento_metricas": _extraer_metricas(out7b.getvalue()),
            "reintento_ultimo_id_biotime": est7b.get("ultimo_id_biotime"),
        }

        # 8. Procesamiento de tardanzas (solo conteo agregado, sin datos personales)
        tard_cnt = int(_psql(
            f"select count(*) from public.sinot_tardanzas "
            f"where empresa_id = '{empresa_id}' and fecha in ('{fecha_1}','{fecha_2}');"
        ))
        resultados["8_procesamiento_tardanzas"] = {"tardanzas_en_fechas": tard_cnt}

    print(json.dumps(resultados, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
