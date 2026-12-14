import json
import os
import tempfile
import unittest
from datetime import datetime, timezone, timedelta
from pathlib import Path

from biotime_reader import MarcacionBioTime, cargar_estado, guardar_estado, leer_sqlite, parse_punch_time
from mapper import ErrorMapeo, construir_payload, formatear_fecha_hora_lima, mapear_marcacion, partir_en_lotes


class TestParsePunchTime(unittest.TestCase):
    def test_formato_estandar(self):
        dt = parse_punch_time("2026-12-14 08:17:22")
        self.assertEqual(dt, datetime(2026, 12, 14, 8, 17, 22))

    def test_iso_con_zona_toma_hora_local(self):
        dt = parse_punch_time("2026-12-14T08:17:22-05:00")
        self.assertEqual(dt.hour, 8)
        self.assertEqual(dt.minute, 17)

    def test_invalido(self):
        with self.assertRaises(ValueError):
            parse_punch_time("14-12-2026 08:17")


class TestMapper(unittest.TestCase):
    def _m(self, **overrides):
        base = dict(
            id_biotime=101,
            emp_code="045",
            nombre="Juan Perez",
            punch_time="2026-12-14 08:17:22",
            punch_state="0",
            terminal="PC-RECEPCION",
        )
        base.update(overrides)
        return MarcacionBioTime(**base)

    def test_mapea_contrato_real(self):
        out = mapear_marcacion(self._m())
        self.assertEqual(out["id_biotime"], 101)
        self.assertEqual(out["codigo"], "045")
        self.assertEqual(out["nombre"], "Juan Perez")
        self.assertEqual(out["fecha_hora"], "2026-12-14 08:17:22")
        self.assertEqual(out["tipo"], "0")
        self.assertEqual(out["terminal"], "PC-RECEPCION")

    def test_codigo_vacio_falla(self):
        with self.assertRaises(ErrorMapeo):
            mapear_marcacion(self._m(emp_code="  "))

    def test_codigo_mayor_20_falla(self):
        with self.assertRaises(ErrorMapeo):
            mapear_marcacion(self._m(emp_code="123456789012345678901"))

    def test_codigo_20_ok(self):
        out = mapear_marcacion(self._m(emp_code="12345678901234567890"))
        self.assertEqual(out["codigo"], "12345678901234567890")

    def test_fecha_hora_formato_valido(self):
        out = mapear_marcacion(self._m(punch_time="2026-12-01 07:05:09"))
        self.assertRegex(out["fecha_hora"], r"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$")

    def test_fecha_hora_desde_datetime_con_tz(self):
        dt = datetime(2026, 12, 14, 13, 17, 22, tzinfo=timezone.utc)  # 08:17 Lima
        self.assertEqual(formatear_fecha_hora_lima(dt), "2026-12-14 08:17:22")

    def test_payload_obligatorios(self):
        payload = construir_payload(agente="pc-1", marcaciones=[mapear_marcacion(self._m())], enviado_en="2026-12-14T10:30:00-05:00")
        self.assertEqual(payload["agente"], "pc-1")
        self.assertEqual(payload["enviado_en"], "2026-12-14T10:30:00-05:00")
        self.assertEqual(len(payload["marcaciones"]), 1)

    def test_payload_agente_obligatorio(self):
        with self.assertRaises(ErrorMapeo):
            construir_payload(agente="", marcaciones=[{"id_biotime": 1}])

    def test_payload_no_vacio(self):
        with self.assertRaises(ErrorMapeo):
            construir_payload(agente="x", marcaciones=[])


class TestLotes(unittest.TestCase):
    def test_particion_500(self):
        items = [{"id_biotime": i, "codigo": "1", "nombre": "n", "fecha_hora": "2026-12-14 08:00:00", "tipo": "0", "terminal": "t"} for i in range(1, 1202)]
        lotes = partir_en_lotes(items, 500)
        self.assertEqual([len(x) for x in lotes], [500, 500, 201])
        self.assertEqual(lotes[0][0]["id_biotime"], 1)
        self.assertEqual(lotes[-1][-1]["id_biotime"], 1201)

    def test_tamano_invalido(self):
        with self.assertRaises(ValueError):
            partir_en_lotes([{"id_biotime": 1}], 0)
        with self.assertRaises(ValueError):
            partir_en_lotes([{"id_biotime": 1}], 501)


class TestEstado(unittest.TestCase):
    def test_cargar_estado_inexistente(self):
        with tempfile.TemporaryDirectory() as td:
            estado = cargar_estado(Path(td) / "noexiste.json")
            self.assertEqual(estado["ultimo_id_biotime"], 0)

    def test_guardar_y_cargar(self):
        with tempfile.TemporaryDirectory() as td:
            ruta = Path(td) / "estado.json"
            guardar_estado(ruta, {"ultimo_id_biotime": 99, "ultimo_lote_id": "abc"})
            estado = cargar_estado(ruta)
            self.assertEqual(estado["ultimo_id_biotime"], 99)
            self.assertEqual(estado["ultimo_lote_id"], "abc")


class TestSqlite(unittest.TestCase):
    def test_lee_solo_pendientes(self):
        with tempfile.TemporaryDirectory() as td:
            db = Path(td) / "bio.db"
            import sqlite3
            con = sqlite3.connect(db)
            con.execute("CREATE TABLE biotime_marcaciones (id INTEGER PRIMARY KEY, emp_code TEXT, nombre TEXT, punch_time TEXT, punch_state TEXT, terminal TEXT)")
            con.executemany(
                "INSERT INTO biotime_marcaciones VALUES (?,?,?,?,?,?)",
                [
                    (1, "001", "A", "2026-12-14 08:00:00", "0", "T1"),
                    (2, "002", "B", "2026-12-14 08:05:00", "1", "T1"),
                    (3, "003", "C", "2026-12-14 08:10:00", "0", "T1"),
                ],
            )
            con.commit(); con.close()
            rows = leer_sqlite(str(db), ultimo_id=1)
            self.assertEqual([r.id_biotime for r in rows], [2, 3])
            self.assertEqual(rows[0].emp_code, "002")


if __name__ == "__main__":
    unittest.main()
