import io
import json
import os
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from unittest.mock import patch

from sender import ResultadoEnvio, enviar_lote, resumir_respuesta_error, sanitizar_payload_para_log
import enviar_sinot
import e2e_local


def _limpiar_env():
    for k in list(os.environ):
        if k.startswith("SINOT_") or k.startswith("BIOTIME_") or k == "MODO_PRUEBA":
            os.environ.pop(k, None)


class TestSender(unittest.TestCase):
    def test_dry_run_no_post(self):
        payload = {"agente": "pc", "enviado_en": "2026-12-14T10:30:00-05:00", "marcaciones": [{"id_biotime": 1}]}
        buf = io.StringIO()
        with redirect_stdout(buf):
            res = enviar_lote(url="https://x.test/f", clave="SECRETA", empresa_id="emp-1", payload=payload, dry_run=True)
        out = buf.getvalue()
        self.assertTrue(res.ok)
        self.assertTrue(res.dry_run)
        self.assertIn("DRY-RUN", out)
        self.assertIn("***OCULTA***", out)
        self.assertNotIn("SECRETA", out)
        self.assertIn('"id_biotime": 1', out)

    def test_envio_http_200(self):
        payload = {"agente": "pc", "enviado_en": "2026-12-14T10:30:00-05:00", "marcaciones": []}
        fake_resp = io.BytesIO(b'{"ok":true,"insertadas":1,"repetidas":0,"recibidas":1,"personas_nuevas":0,"errores":[],"lote_id":"l1"}')
        fake_resp.status = 200
        fake_resp.__enter__ = lambda s: s
        fake_resp.__exit__ = lambda *a: False
        with patch("urllib.request.urlopen", return_value=fake_resp) as m:
            res = enviar_lote(url="https://x.test/f", clave="K", empresa_id="E", payload=payload, dry_run=False)
        self.assertTrue(res.ok)
        self.assertEqual(res.status, 200)
        self.assertTrue(res.respuesta["ok"])
        req = m.call_args.args[0]
        self.assertEqual(req.headers["X-sinot-clave"], "K")
        self.assertEqual(req.headers["X-empresa-id"], "E")

    def test_envio_http_401(self):
        import urllib.error
        err = urllib.error.HTTPError("https://x.test/f", 401, "Unauthorized", {}, io.BytesIO(b'{"ok":false,"error":"no_autorizado"}'))
        with patch("urllib.request.urlopen", side_effect=err):
            res = enviar_lote(url="https://x.test/f", clave="mala", empresa_id="E", payload={"a": 1}, dry_run=False)
        self.assertFalse(res.ok)
        self.assertEqual(res.status, 401)
        self.assertEqual(res.respuesta["error"], "no_autorizado")

    def test_error_red(self):
        with patch("urllib.request.urlopen", side_effect=OSError("conexion rechazada")):
            res = enviar_lote(url="https://x.test/f", clave="K", empresa_id="E", payload={"a": 1}, dry_run=False)
        self.assertFalse(res.ok)
        self.assertIsNone(res.status)
        self.assertIn("conexion", (res.error or "").lower())

    def test_dry_run_anonimiza_pii_sin_mutar_payload(self):
        payload = {
            "agente": "pc-recepcion",
            "enviado_en": "2026-12-14T10:30:00-05:00",
            "marcaciones": [
                {
                    "id_biotime": 42,
                    "codigo": "EMP-9988",
                    "nombre": "Apellido/Nombre Sensible",
                    "fecha_hora": "2026-12-14 08:52:00",
                    "tipo": "0",
                    "terminal": "K14",
                }
            ],
        }
        buf = io.StringIO()
        with redirect_stdout(buf):
            res = enviar_lote(url="https://x.test/f", clave="SECRETA", empresa_id="emp-1", payload=payload, dry_run=True)
        out = buf.getvalue()
        self.assertTrue(res.ok)
        self.assertIn('"id_biotime": 42', out)
        self.assertIn('"fecha_hora": "2026-12-14 08:52:00"', out)
        self.assertIn("***ANONIMIZADO***", out)
        self.assertNotIn("Apellido/Nombre Sensible", out)
        self.assertNotIn("EMP-9988", out)
        self.assertNotIn("SECRETA", out)
        # El payload original no debe ser mutado
        self.assertEqual(payload["marcaciones"][0]["nombre"], "Apellido/Nombre Sensible")
        self.assertEqual(payload["marcaciones"][0]["codigo"], "EMP-9988")

    def test_resumir_respuesta_error_filtra_datos_sensibles(self):
        cruda = {
            "ok": False,
            "error": "error_procesamiento",
            "recibidas": 2,
            "insertadas": 1,
            "repetidas": 0,
            "raw": "token=SECRETO_XYZ nombre=Persona Real",
            "detalle": "dato sensible no permitido",
            "errores": [
                {"indice": 1, "motivo": "fecha_hora inválida", "nombre": "Persona Real", "codigo": "12345"}
            ],
        }
        resumen = resumir_respuesta_error(cruda)
        texto = json.dumps(resumen, ensure_ascii=False)
        self.assertEqual(resumen["error"], "error_procesamiento")
        self.assertEqual(resumen["errores_total"], 1)
        self.assertEqual(resumen["errores"], [{"indice": 1, "motivo": "fecha_hora inválida"}])
        self.assertNotIn("SECRETO_XYZ", texto)
        self.assertNotIn("Persona Real", texto)
        self.assertNotIn("12345", texto)
        self.assertNotIn("dato sensible", texto)


class TestMainDryRun(unittest.TestCase):
    def setUp(self):
        _limpiar_env()

    def tearDown(self):
        _limpiar_env()

    def _env_base(self, td, *, db, estado):
        env = Path(td) / ".env"
        env.write_text(
            "\n".join([
                "SINOT_URL=https://example.supabase.co/functions/v1/sinot-marcaciones",
                "SINOT_EMPRESA_ID=00000000-0000-0000-0000-000000000001",
                "SINOT_CLAVE=SECRETA",
                "SINOT_AGENTE=pc-test",
                f"BIOTIME_DB_PATH={db}",
                f"SINOT_ESTADO_PATH={estado}",
            ]),
            encoding="utf-8",
        )
        return env

    def _mk_db(self, td):
        db = Path(td) / "bio.db"
        import sqlite3
        con = sqlite3.connect(db)
        con.execute("CREATE TABLE biotime_marcaciones (id INTEGER PRIMARY KEY, emp_code TEXT, nombre TEXT, punch_time TEXT, punch_state TEXT, terminal TEXT)")
        con.executemany("INSERT INTO biotime_marcaciones VALUES (?,?,?,?,?,?)", [
            (10, "001", "A", "2026-12-14 08:00:00", "0", "T1"),
            (11, "002", "B", "2026-12-14 08:05:00", "1", "T1"),
        ])
        con.commit(); con.close()
        return db

    def test_dry_run_no_avanza_estado(self):
        with tempfile.TemporaryDirectory() as td:
            db = self._mk_db(td)
            estado = Path(td) / "estado.json"
            env = self._env_base(td, db=db, estado=estado)
            buf = io.StringIO()
            with redirect_stdout(buf):
                code = enviar_sinot.main(["--env", str(env), "--dry-run"])
            out = buf.getvalue()
            self.assertEqual(code, 0)
            self.assertIn("DRY-RUN", out)
            self.assertNotIn("SECRETA", out)
            self.assertFalse(estado.exists(), "dry-run no debe crear/avanzar estado")

    def test_envio_real_avanza_estado(self):
        with tempfile.TemporaryDirectory() as td:
            db = self._mk_db(td)
            estado = Path(td) / "estado.json"
            env = self._env_base(td, db=db, estado=estado)
            ok = ResultadoEnvio(ok=True, status=200, respuesta={"ok": True, "insertadas": 2, "repetidas": 0, "recibidas": 2, "personas_nuevas": 0, "errores": [], "lote_id": "L1"})
            with patch("enviar_sinot.enviar_lote", return_value=ok) as m:
                buf = io.StringIO()
                with redirect_stdout(buf):
                    code = enviar_sinot.main(["--env", str(env)])
            self.assertEqual(code, 0)
            self.assertTrue(m.called)
            data = json.loads(estado.read_text(encoding="utf-8"))
            self.assertEqual(data["ultimo_id_biotime"], 11)
            self.assertEqual(data["ultimo_lote_id"], "L1")

    def test_error_http_no_avanza_estado(self):
        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "bio.db"
            import sqlite3
            con = sqlite3.connect(db)
            con.execute("CREATE TABLE biotime_marcaciones (id INTEGER PRIMARY KEY, emp_code TEXT, nombre TEXT, punch_time TEXT, punch_state TEXT, terminal TEXT)")
            con.execute("INSERT INTO biotime_marcaciones VALUES (1,'001','A','2026-12-14 08:00:00','0','T1')")
            con.commit(); con.close()
            estado = Path(td) / "estado.json"
            env = self._env_base(td, db=db, estado=estado)
            fail = ResultadoEnvio(ok=False, status=401, respuesta={"ok": False, "error": "no_autorizado"}, error="HTTP 401")
            with patch("enviar_sinot.enviar_lote", return_value=fail):
                buf = io.StringIO()
                with redirect_stdout(buf):
                    code = enviar_sinot.main(["--env", str(env)])
            self.assertEqual(code, 1)
            self.assertFalse(estado.exists())

    def test_lote_parcial_con_errores_no_avanza_estado(self):
        with tempfile.TemporaryDirectory() as td:
            db = self._mk_db(td)
            estado = Path(td) / "estado.json"
            estado.write_text(json.dumps({"ultimo_id_biotime": 5}), encoding="utf-8")
            env = self._env_base(td, db=db, estado=estado)
            parcial = ResultadoEnvio(
                ok=True,
                status=200,
                respuesta={
                    "ok": True,
                    "recibidas": 2,
                    "insertadas": 1,
                    "repetidas": 0,
                    "personas_nuevas": 0,
                    "errores": [{"id_biotime": 11, "error": "hora_invalida"}],
                    "lote_id": "L-PARCIAL",
                },
            )
            with patch("enviar_sinot.enviar_lote", return_value=parcial):
                out_buf, err_buf = io.StringIO(), io.StringIO()
                with redirect_stdout(out_buf), redirect_stderr(err_buf):
                    code = enviar_sinot.main(["--env", str(env)])
            self.assertEqual(code, 1)
            self.assertIn("error(es) individuales", err_buf.getvalue())
            data = json.loads(estado.read_text(encoding="utf-8"))
            self.assertEqual(data["ultimo_id_biotime"], 5)

    def test_respuesta_sin_lista_errores_valida_no_avanza_estado(self):
        for respuesta_invalida in (
            {"ok": True, "recibidas": 2, "insertadas": 2, "lote_id": "L-SIN-ERR"},
            {"ok": True, "recibidas": 2, "insertadas": 2, "errores": None, "lote_id": "L-NULL-ERR"},
            {"ok": True, "recibidas": 2, "insertadas": 2, "errores": "ninguno", "lote_id": "L-STR-ERR"},
        ):
            with self.subTest(respuesta=respuesta_invalida):
                _limpiar_env()
                with tempfile.TemporaryDirectory() as td:
                    db = self._mk_db(td)
                    estado = Path(td) / "estado.json"
                    estado.write_text(json.dumps({"ultimo_id_biotime": 5}), encoding="utf-8")
                    env = self._env_base(td, db=db, estado=estado)
                    res = ResultadoEnvio(ok=True, status=200, respuesta=respuesta_invalida)
                    with patch("enviar_sinot.enviar_lote", return_value=res):
                        out_buf, err_buf = io.StringIO(), io.StringIO()
                        with redirect_stdout(out_buf), redirect_stderr(err_buf):
                            code = enviar_sinot.main(["--env", str(env)])
                    self.assertEqual(code, 1)
                    self.assertIn("lista válida de errores", err_buf.getvalue())
                    data = json.loads(estado.read_text(encoding="utf-8"))
                    self.assertEqual(data["ultimo_id_biotime"], 5)

    def test_e2e_local_valida_url_estricta(self):
        self.assertEqual(
            e2e_local.validar_url_local("http://127.0.0.1:54321/functions/v1/sinot-marcaciones"),
            "http://127.0.0.1:54321/functions/v1/sinot-marcaciones",
        )
        self.assertEqual(
            e2e_local.validar_url_local("http://localhost:54321/functions/v1/sinot-marcaciones"),
            "http://localhost:54321/functions/v1/sinot-marcaciones",
        )
        for mala in (
            "https://example.supabase.co/functions/v1/sinot-marcaciones",
            "https://127.0.0.1:54321/functions/v1/sinot-marcaciones",
            "http://127.0.0.1.evil.test:54321/functions/v1/sinot-marcaciones",
            "http://127.0.0.1/functions/v1/sinot-marcaciones",
            "http://127.0.0.1:9999/functions/v1/sinot-marcaciones",
            "http://user:pass@127.0.0.1:54321/functions/v1/sinot-marcaciones",
        ):
            with self.subTest(url=mala):
                with self.assertRaises(ValueError):
                    e2e_local.validar_url_local(mala)


if __name__ == "__main__":
    unittest.main()
