#!/usr/bin/env bash
# init.sh — arranque de sesión: lo justo para orientarse sin gastar tokens.
# Uso: bash scripts/init.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

rule() { printf '%s\n' "────────────────────────────────────────"; }

echo "SmartPeak — arranque de sesión"
rule

if [ -f ".progreso/estado.md" ]; then
  LINEAS="$(wc -l < .progreso/estado.md)"
  # estado.md es una foto corta; si ha engordado, se avisa en vez de volcarlo entero.
  head -n 80 .progreso/estado.md
  [ "$LINEAS" -gt 80 ] && echo "⚠️  estado.md tiene $LINEAS líneas (tope ~60): resúmelo antes de cerrar la sesión."
  rule
fi

if [ -f ".progreso/plan.md" ]; then
  PEND="$(grep -cE '^\s*- \[ \]' .progreso/plan.md || true)"
  echo "Tareas sin marcar en plan.md: ${PEND:-0}  (las primeras 8; el resto con grep)"
  grep -E '^\s*- \[ \]' .progreso/plan.md | head -n 8 | cut -c1-140 || true
  rule
fi

if [ -f ".progreso/bugs.md" ]; then
  ABIERTOS="$(grep -cE '^\s*- \[ \]' .progreso/bugs.md || true)"
  [ "${ABIERTOS:-0}" != "0" ] && { echo "Bugs abiertos: $ABIERTOS  (ver .progreso/bugs.md)"; rule; }
fi

if [ -d ".git" ]; then
  RAMA="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '?')"
  SUCIO="$(git status --porcelain 2>/dev/null | wc -l)"
  echo "Rama: $RAMA$( [ "$RAMA" != "staging" ] && echo '   ⚠️  se desarrolla SIEMPRE en staging' )"
  # Puede haber otra sesión trabajando en esta misma carpeta: avisar antes de tocar nada.
  [ "$SUCIO" != "0" ] && echo "⚠️  $SUCIO archivo(s) sin commitear — mira 'git status' antes de tocar nada."
  rule
fi

echo "Modo Directo por defecto · subagentes solo con autorización (CLAUDE.md §8) · modelo según la tarea (CLAUDE.md, «Gasto de tokens»)."
