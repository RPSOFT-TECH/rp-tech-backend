#!/usr/bin/env python3
"""
Importador de clientes y equipos desde CSV a Supabase.

Uso:
  python scripts/importar_clientes_equipos.py <ruta_csv> [--empresa <nombre_o_ruc>] [--db-url <postgresql://...>]

Ejemplos:
  python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo"
  python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa 20100000001
  python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo" --db-url "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
"""

import sys
import csv
import argparse
import os
from datetime import datetime
from typing import List, Dict, Tuple, Optional
import psycopg2
from psycopg2.extras import RealDictCursor

# =========================================================
# Encabezados esperados (orden exacto)
# =========================================================
EXPECTED_HEADERS = [
    "razon_social", "ruc", "telefono", "email", "soporte_vigente",
    "contacto_nombre", "contacto_cargo", "contacto_telefono", "contacto_email",
    "sede_nombre", "direccion", "distrito", "referencia",
    "linea", "modelo", "numero_serie", "cabezal_modelo", "cabezal_cantidad", "fecha_instalacion"
]

# RPT-S7-T03: de 1 a 8 cabezales.
VALID_CABEZAL_CANTIDADES = set(range(1, 9))

# =========================================================
# Utilidades de normalizacion
# =========================================================
def normalize_text(s: str) -> str:
    """Minusculas, sin tildes, sin espacios extra."""
    import unicodedata
    if s is None:
        return ""
    s = s.strip()
    s = unicodedata.normalize('NFD', s)
    s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    return s.lower()

def parse_bool(s: str) -> Optional[bool]:
    if s is None:
        return None
    s = s.strip().lower()
    if s in ('true', 't', '1', 'yes', 'y', 'si', 'sí'):
        return True
    if s in ('false', 'f', '0', 'no', 'n'):
        return False
    return None

def parse_int(s: str) -> Optional[int]:
    try:
        return int(s.strip())
    except (ValueError, AttributeError):
        return None

def parse_date(s: str) -> Optional[datetime]:
    """Acepta YYYY-MM-DD, DD/MM/YYYY, DD-MM-YYYY."""
    if not s:
        return None
    s = s.strip()
    for fmt in ('%Y-%m-%d', '%d/%m/%Y', '%d-%m-%Y'):
        try:
            return datetime.strptime(s, fmt).date()
        except ValueError:
            pass
    return None

def validate_ruc(ruc: str) -> bool:
    """RUC peruano: 11 digitos."""
    if not ruc:
        return False
    ruc = ruc.strip()
    return ruc.isdigit() and len(ruc) == 11

# =========================================================
# Clase principal
# =========================================================
class Importador:
    def __init__(self, db_url: str, empresa_nombre_o_ruc: str):
        self.db_url = db_url
        self.empresa_nombre_o_ruc = empresa_nombre_o_ruc
        self.conn = None
        self.empresa_id = None
        self.stats = {
            'total_filas': 0,
            'validas': 0,
            'invalidas': 0,
            'errores': [],           # list of (row_num, motivo)
            'clientes_creados': 0,
            'clientes_actualizados': 0,
            'contactos_creados': 0,
            'contactos_actualizados': 0,
            'sedes_creadas': 0,
            'sedes_actualizadas': 0,
            'equipos_creados': 0,
            'equipos_actualizados': 0,
        }

    def conectar(self):
        self.conn = psycopg2.connect(self.db_url)
        self.conn.autocommit = False

    def cerrar(self):
        if self.conn:
            self.conn.close()

    def resolver_empresa(self) -> bool:
        """Busca la empresa por nombre o RUC. Devuelve True si existe."""
        with self.conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                select id from public.empresas
                where nombre = %s or ruc = %s
                limit 1
            """, (self.empresa_nombre_o_ruc, self.empresa_nombre_o_ruc))
            row = cur.fetchone()
            if row:
                self.empresa_id = row['id']
                return True
        return False

    def obtener_lineas_cabezales(self) -> Tuple[Dict[str, str], Dict[str, str]]:
        """Devuelve dicts normalizado -> id original para lineas y cabezales de la empresa."""
        with self.conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("""
                select id, nombre from public.lineas_maquina
                where empresa_id = %s and activo
            """, (self.empresa_id,))
            lineas = {normalize_text(r['nombre']): r['id'] for r in cur.fetchall()}

            cur.execute("""
                select id, nombre from public.modelos_cabezal
                where empresa_id = %s and activo
            """, (self.empresa_id,))
            cabezales = {normalize_text(r['nombre']): r['id'] for r in cur.fetchall()}

        return lineas, cabezales

    # ---------- Paso 1: Carga del staging ----------
    def cargar_staging(self, csv_path: str) -> bool:
        """Lee CSV, valida encabezados, limpia staging y carga filas."""
        if not os.path.exists(csv_path):
            print(f"ERROR: Archivo no encontrado: {csv_path}")
            return False

        # Leer y validar CSV
        try:
            with open(csv_path, 'r', encoding='utf-8') as f:
                reader = csv.DictReader(f)
                actual_headers = reader.fieldnames
                if not actual_headers:
                    print("ERROR: CSV vacio o sin encabezados")
                    return False

                # Validar encabezados exactos y en orden
                if actual_headers != EXPECTED_HEADERS:
                    print("ERROR: Encabezados del CSV no coinciden con los esperados.")
                    print(f"  Esperados ({len(EXPECTED_HEADERS)}): {EXPECTED_HEADERS}")
                    print(f"  Encontrados ({len(actual_headers)}): {actual_headers}")
                    return False

                filas = list(reader)
        except UnicodeDecodeError:
            print("ERROR: El CSV no es UTF-8 valido")
            return False
        except csv.Error as e:
            print(f"ERROR: CSV mal formado: {e}")
            return False

        self.stats['total_filas'] = len(filas)
        print(f"Filas leidas: {self.stats['total_filas']}")

        # Limpiar staging
        with self.conn.cursor() as cur:
            cur.execute("truncate table importacion.carga_clientes_equipos")
        self.conn.commit()

        # Insertar en staging (todo como text)
        insert_sql = """
            insert into importacion.carga_clientes_equipos (
                razon_social, ruc, telefono, email, soporte_vigente,
                contacto_nombre, contacto_cargo, contacto_telefono, contacto_email,
                sede_nombre, direccion, distrito, referencia,
                linea, modelo, numero_serie, cabezal_modelo, cabezal_cantidad, fecha_instalacion
            ) values (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
        """
        with self.conn.cursor() as cur:
            for fila in filas:
                valores = [fila.get(h, '') for h in EXPECTED_HEADERS]
                cur.execute(insert_sql, valores)
        self.conn.commit()
        print(f"Filas cargadas en staging: {self.stats['total_filas']}")
        return True

    # ---------- Paso 2: Validación ----------
    def validar_filas(self) -> Tuple[List[Dict], List[Dict]]:
        """
        Analiza todas las filas del staging.
        Devuelve (filas_validas, filas_invalidas_con_errores).
        """
        lineas_dict, cabezales_dict = self.obtener_lineas_cabezales()

        with self.conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("select * from importacion.carga_clientes_equipos")
            filas = cur.fetchall()

        validas = []
        invalidas = []

        for i, fila in enumerate(filas, start=1):
            errores = []

            # Razón social (obligatoria)
            if not fila['razon_social'] or not fila['razon_social'].strip():
                errores.append("Razon social vacia")

            # RUC: opcional (especificación v1). Si viene, 11 dígitos.
            ruc = (fila['ruc'] or '').strip()
            if ruc and not validate_ruc(ruc):
                errores.append(f"RUC invalido: '{ruc}' (debe ser 11 digitos o quedar vacio)")

            # Numero de serie: opcional desde RPT-S7-T03. Sin serie, el equipo
            # se guarda igual (la unicidad solo aplica cuando hay serie).
            # La linea y el modelo siguen siendo obligatorios.

            # Linea
            linea_norm = normalize_text(fila['linea'])
            linea_id = lineas_dict.get(linea_norm)
            if not linea_id:
                errores.append(f"Linea inexistente en catalogo de la empresa: '{fila['linea']}'")

            # Cabezal: opcional. Si viene, debe existir en el catálogo.
            cabezal_id = None
            if (fila['cabezal_modelo'] or '').strip():
                cabezal_id = cabezales_dict.get(normalize_text(fila['cabezal_modelo']))
                if not cabezal_id:
                    errores.append(f"Modelo de cabezal inexistente en catalogo de la empresa: '{fila['cabezal_modelo']}'")

            # Cantidad de cabezales: opcional. Si viene, 1, 2, 3, 4, 6 u 8.
            cant = None
            if (fila['cabezal_cantidad'] or '').strip():
                cant = parse_int(fila['cabezal_cantidad'])
                if cant is None or cant not in VALID_CABEZAL_CANTIDADES:
                    errores.append(f"Cantidad de cabezales invalida: '{fila['cabezal_cantidad']}' (valores permitidos: {sorted(VALID_CABEZAL_CANTIDADES)})")

            # Fecha de instalación: opcional (sin ella no se sugiere Garantía del equipo).
            fecha = None
            if (fila['fecha_instalacion'] or '').strip():
                fecha = parse_date(fila['fecha_instalacion'])
                if fecha is None:
                    errores.append(f"Fecha de instalacion invalida: '{fila['fecha_instalacion']}' (formatos: YYYY-MM-DD, DD/MM/YYYY, DD-MM-YYYY)")

            # Soporte vigente (solo aviso, no bloquea)
            soporte = parse_bool(fila['soporte_vigente'])
            if soporte is None:
                errores.append(f"soporte_vigente no reconocido: '{fila['soporte_vigente']}' (se usara false)")

            if errores:
                self.stats['invalidas'] += 1
                invalidas.append({
                    'fila_num': i,
                    'datos': fila,
                    'errores': errores
                })
            else:
                self.stats['validas'] += 1
                fila['_linea_id'] = linea_id
                fila['_cabezal_id'] = cabezal_id
                fila['_soporte'] = soporte if soporte is not None else False
                fila['_fecha'] = fecha
                fila['_cabezal_cant'] = cant
                validas.append(fila)

        return validas, invalidas

    # ---------- Paso 3-5: Importacion transaccional ----------
    def importar_validos(self, filas_validas: List[Dict]):
        """
        Ejecuta pasos 3-5 en una sola transaccion.
        Si hay error, hace rollback completo.
        """
        try:
            with self.conn.cursor(cursor_factory=RealDictCursor) as cur:
                for fila in filas_validas:
                    # ---- Paso 3: Cliente ----
                    # Con RUC: upsert por empresa_id + ruc.
                    # Sin RUC (es opcional): se busca por razón social entre los
                    # clientes sin RUC de la empresa; si no existe, se crea.
                    ruc = (fila['ruc'] or '').strip() or None
                    if ruc:
                        cur.execute("""
                            insert into public.clientes (empresa_id, razon_social, ruc, telefono, email, soporte_vigente)
                            values (%s, %s, %s, %s, %s, %s)
                            on conflict (empresa_id, ruc) do update set
                                razon_social = excluded.razon_social,
                                telefono = excluded.telefono,
                                email = excluded.email,
                                soporte_vigente = excluded.soporte_vigente,
                                actualizado_en = now()
                            returning id, (xmax = 0) as creado
                        """, (self.empresa_id, fila['razon_social'], ruc, fila['telefono'],
                              fila['email'], fila['_soporte']))
                        cli = cur.fetchone()
                    else:
                        cur.execute("""
                            select id, false as creado from public.clientes
                            where empresa_id = %s and ruc is null
                              and public.normalizar_texto(razon_social) = public.normalizar_texto(%s)
                            limit 1
                        """, (self.empresa_id, fila['razon_social']))
                        cli = cur.fetchone()
                        if cli:
                            cur.execute("""
                                update public.clientes set telefono = %s, email = %s, soporte_vigente = %s
                                where id = %s
                            """, (fila['telefono'], fila['email'], fila['_soporte'], cli['id']))
                        else:
                            cur.execute("""
                                insert into public.clientes (empresa_id, razon_social, telefono, email, soporte_vigente)
                                values (%s, %s, %s, %s, %s)
                                returning id, true as creado
                            """, (self.empresa_id, fila['razon_social'], fila['telefono'],
                                  fila['email'], fila['_soporte']))
                            cli = cur.fetchone()
                    cliente_id = cli['id']
                    if cli['creado']:
                        self.stats['clientes_creados'] += 1
                    else:
                        self.stats['clientes_actualizados'] += 1

                    # ---- Paso 4: Contacto (upsert por cliente_id + nombre) ----
                    if fila['contacto_nombre']:
                        cur.execute("""
                            insert into public.contactos (empresa_id, cliente_id, nombre, cargo, telefono, email)
                            values (%s, %s, %s, %s, %s, %s)
                            on conflict (empresa_id, cliente_id, nombre) do update set
                                cargo = excluded.cargo,
                                telefono = excluded.telefono,
                                email = excluded.email,
                                actualizado_en = now()
                            returning id, (xmax = 0) as creado
                        """, (self.empresa_id, cliente_id, fila['contacto_nombre'],
                              fila['contacto_cargo'], fila['contacto_telefono'], fila['contacto_email']))
                        ct = cur.fetchone()
                        if ct['creado']:
                            self.stats['contactos_creados'] += 1
                        else:
                            self.stats['contactos_actualizados'] += 1

                    # ---- Paso 4: Sede (upsert por cliente_id + nombre) ----
                    sede_id = None
                    if fila['sede_nombre']:
                        cur.execute("""
                            insert into public.sedes (empresa_id, cliente_id, nombre, direccion, distrito, referencia, principal)
                            values (%s, %s, %s, %s, %s, %s, %s)
                            on conflict (empresa_id, cliente_id, nombre) do update set
                                direccion = excluded.direccion,
                                distrito = excluded.distrito,
                                referencia = excluded.referencia,
                                actualizado_en = now()
                            returning id, (xmax = 0) as creado
                        """, (self.empresa_id, cliente_id, fila['sede_nombre'],
                              fila['direccion'], fila['distrito'], fila['referencia'], False))
                        sd = cur.fetchone()
                        sede_id = sd['id']
                        if sd['creado']:
                            self.stats['sedes_creadas'] += 1
                        else:
                            self.stats['sedes_actualizadas'] += 1

                        # Si el cliente no tiene sede principal, marcar esta como principal
                        cur.execute("""
                            select count(*) from public.sedes
                            where cliente_id = %s and principal
                        """, (cliente_id,))
                        if cur.fetchone()['count'] == 0:
                            cur.execute("""
                                update public.sedes set principal = true, actualizado_en = now()
                                where id = %s
                            """, (sede_id,))

                    # ---- Paso 5: Equipo (upsert por empresa_id + numero_serie) ----
                    # RPT-S7-T03: la serie es opcional. Con serie, el upsert usa
                    # el índice parcial; sin serie, el equipo se inserta nuevo.
                    serie = (fila['numero_serie'] or '').strip() or None
                    cur.execute("""
                        insert into public.equipos (
                            empresa_id, cliente_id, sede_id, linea_id, modelo,
                            numero_serie, cabezal_modelo_id, cabezal_cantidad, fecha_instalacion
                        ) values (%s, %s, %s, %s, %s, %s, %s, %s, %s)
                        on conflict (empresa_id, numero_serie) where numero_serie is not null do update set
                            cliente_id = excluded.cliente_id,
                            sede_id = excluded.sede_id,
                            linea_id = excluded.linea_id,
                            modelo = excluded.modelo,
                            cabezal_modelo_id = excluded.cabezal_modelo_id,
                            cabezal_cantidad = excluded.cabezal_cantidad,
                            fecha_instalacion = excluded.fecha_instalacion,
                            actualizado_en = now()
                        returning id, (xmax = 0) as creado
                    """, (self.empresa_id, cliente_id, sede_id, fila['_linea_id'],
                          fila['modelo'], serie, fila['_cabezal_id'],
                          fila['_cabezal_cant'], fila['_fecha']))
                    eq = cur.fetchone()
                    if eq['creado']:
                        self.stats['equipos_creados'] += 1
                    else:
                        self.stats['equipos_actualizados'] += 1

            self.conn.commit()
            print("Transaccion commit: importación completada.")
        except Exception as e:
            self.conn.rollback()
            print(f"ERROR en transaccion de importación: {e}")
            raise

    # ---------- Reporte ----------
    def reportar(self, filas_invalidas: List[Dict]):
        print("\n=== RESUMEN DE IMPORTACION ===")
        print(f"Total filas leidas:     {self.stats['total_filas']}")
        print(f"Filas validas:          {self.stats['validas']}")
        print(f"Filas invalidas:        {self.stats['invalidas']}")

        if filas_invalidas:
            print("\n--- ERRORES DETALLADOS ---")
            for inv in filas_invalidas:
                print(f"  Fila {inv['fila_num']}:")
                for err in inv['errores']:
                    print(f"    - {err}")

        print("\n--- RESULTADOS ---")
        print(f"Clientes:       {self.stats['clientes_creados']} creados, {self.stats['clientes_actualizados']} actualizados")
        print(f"Contactos:      {self.stats['contactos_creados']} creados, {self.stats['contactos_actualizados']} actualizados")
        print(f"Sedes:          {self.stats['sedes_creadas']} creadas, {self.stats['sedes_actualizadas']} actualizadas")
        print(f"Equipos:        {self.stats['equipos_creados']} creados, {self.stats['equipos_actualizados']} actualizados")

        if self.stats['invalidas'] == 0:
            print("\n[OK] Importacion completada sin errores de datos.")
        else:
            print(f"\n[WARN] Importacion completada con {self.stats['invalidas']} fila(s) inválida(s) reportada(s).")

# =========================================================
# Main
# =========================================================
def main():
    parser = argparse.ArgumentParser(
        description="Importar clientes y equipos desde CSV a Supabase",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Ejemplos:
  python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo"
  python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa 20100000001
  python scripts/importar_clientes_equipos.py importacion/plantilla.csv --empresa "RP Tech Demo" --db-url "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
"""
    )
    parser.add_argument('csv_path', help='Ruta al archivo CSV (UTF-8)')
    parser.add_argument('--empresa', required=True, help='Empresa objetivo (nombre o RUC)')
    parser.add_argument('--db-url', default='postgresql://postgres:postgres@127.0.0.1:54322/postgres',
                        help='URL de conexion a PostgreSQL (default: local Supabase)')

    args = parser.parse_args()

    imp = Importador(args.db_url, args.empresa)

    try:
        imp.conectar()
        print(f"Conectado a: {args.db_url}")

        if not imp.resolver_empresa():
            print(f"ERROR: Empresa no encontrada: '{args.empresa}'")
            sys.exit(1)
        print(f"Empresa objetivo: {args.empresa} (id={imp.empresa_id})")

        if not imp.cargar_staging(args.csv_path):
            sys.exit(1)

        validas, invalidas = imp.validar_filas()

        if validas:
            imp.importar_validos(validas)
        imp.reportar(invalidas)  # reporte final único con conteos

    except KeyboardInterrupt:
        print("\nInterrumpido por usuario")
        sys.exit(130)
    except Exception as e:
        print(f"ERROR: {e}")
        sys.exit(1)
    finally:
        imp.cerrar()

if __name__ == '__main__':
    main()