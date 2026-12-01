#!/usr/bin/env bash
# RPT-S3-T19: genera la "Parte 1: lo que dice la máquina" del informe de entrega.
# Uso (desde la raíz del backend, con Supabase local en marcha):
#   FRONTEND=../rp-tech-frontend bash scripts/entrega.sh > parte1.md
# Si el proyecto está vinculado (supabase link), agrega las migraciones aplicadas.
set -uo pipefail
BACK="$(cd "$(dirname "$0")/.." && pwd)"
FRONT="${FRONTEND:-$BACK/../rp-tech-frontend}"
DESDE="${DESDE:-}"   # commit de la entrega anterior (opcional)

bloque() { printf '\n```\n%s\n```\n' "$1"; }

echo "## Parte 1: lo que dice la máquina"
echo; echo "Generado el $(date '+%Y-%m-%d %H:%M') con scripts/entrega.sh"

echo; echo "### Último commit"
bloque "backend  $(git -C "$BACK" rev-parse HEAD) ($(git -C "$BACK" branch --show-current))
frontend $( [ -d "$FRONT/.git" ] && git -C "$FRONT" rev-parse HEAD) ($( [ -d "$FRONT/.git" ] && git -C "$FRONT" branch --show-current))"

echo; echo "### Pruebas de la base de datos"
bloque "$(cd "$BACK" && npx --yes supabase@2 test db 2>&1 | grep -E '^Files=|^Result|Failed' )"

if [ -d "$FRONT" ]; then
  echo; echo "### Frontend: tsc, lint y build"
  bloque "$(cd "$FRONT" && { npx tsc --noEmit >/dev/null 2>&1 && echo 'tsc: sin errores' || echo 'tsc: CON ERRORES'; l=$(npm run lint 2>&1 | grep -E 'problem|error' | tail -1); echo "lint: ${l:-sin problemas}"; npm run build >/dev/null 2>&1 && echo 'build: correcto' || echo 'build: FALLÓ'; })"
  echo; echo "### npm audit --audit-level=high (frontend)"
  bloque "$(cd "$FRONT" && npm audit --audit-level=high 2>&1 | tail -3)"
  echo; echo "### Tamaño del código que descarga la app"
  bloque "$(du -sh "$FRONT/.next/static" 2>/dev/null || echo 'sin build')"
fi

echo; echo "### Migraciones aplicadas (proyecto vinculado)"
bloque "$(cd "$BACK" && npx --yes supabase@2 migration list --linked 2>&1 | tail -25 || echo 'proyecto no vinculado')"

echo; echo "### Commits desde la entrega anterior"
if [ -n "$DESDE" ]; then
  bloque "$(git -C "$BACK" log --oneline "$DESDE"..HEAD)"
else
  bloque "$(git -C "$BACK" log --oneline -30)"
fi
