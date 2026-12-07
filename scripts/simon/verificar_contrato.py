"""SIMON-S2-T01: comprueba que el contrato de las vistas y sus ejemplos coinciden.

- Cada bloque ```json de docs/contrato-vistas-simon.md es JSON válido.
- Cada ejemplo está también en docs/contrato-vistas-simon/<función>.json con el
  mismo contenido (los usa simon-front como datos de ejemplo).

Uso: python3 scripts/simon/verificar_contrato.py
"""
import json
import pathlib
import re
import sys

RAIZ = pathlib.Path(__file__).resolve().parents[2]
CONTRATO = RAIZ / "docs" / "contrato-vistas-simon.md"
EJEMPLOS = RAIZ / "docs" / "contrato-vistas-simon"


def ejemplos_del_contrato():
    texto = CONTRATO.read_text(encoding="utf-8")
    partes = re.split(r"^### `([a-z_]+)\(", texto, flags=re.M)
    for i in range(1, len(partes), 2):
        nombre, cuerpo = partes[i], partes[i + 1]
        bloques = re.findall(r"```json\n(.*?)```", cuerpo, flags=re.S)
        for j, bloque in enumerate(bloques):
            sufijo = "" if len(bloques) == 1 else ("_fila" if j == 0 else "_respuesta")
            yield f"{nombre}{sufijo}.json", bloque


def main():
    fallos = 0
    vistos = set()
    for archivo, bloque in ejemplos_del_contrato():
        vistos.add(archivo)
        try:
            datos = json.loads(bloque)
        except json.JSONDecodeError as e:
            print(f"FALLA {archivo}: el ejemplo del contrato no es JSON válido ({e})")
            fallos += 1
            continue
        ruta = EJEMPLOS / archivo
        if not ruta.exists():
            print(f"FALLA {archivo}: falta el archivo de ejemplo")
            fallos += 1
        elif json.loads(ruta.read_text(encoding="utf-8")) != datos:
            print(f"FALLA {archivo}: no coincide con el contrato")
            fallos += 1
        else:
            print(f"OK    {archivo}")
    for sobrante in sorted(p.name for p in EJEMPLOS.glob("*.json")):
        if sobrante not in vistos:
            print(f"FALLA {sobrante}: no está en el contrato")
            fallos += 1
    sys.exit(1 if fallos else 0)


if __name__ == "__main__":
    main()
