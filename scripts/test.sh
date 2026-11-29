#!/usr/bin/env bash
# Testes rápidos, sem Xcode: compila cada suíte com swiftc junto do código que ela verifica.
# Uso: ./scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/peep-tests"; mkdir -p "$OUT"
status=0

suite() {   # nome, arquivos…
  local name="$1"; shift
  local log
  # Apaga o binário anterior: se a compilação falhar, nunca roda uma versão velha que "passa".
  rm -f "$OUT/$name"
  if ! log="$(swiftc -O -parse-as-library -module-name "$name" Tests/Check.swift "$@" -o "$OUT/$name" 2>&1)"; then
    printf '%s\n' "$log" | grep -v "search path" >&2 || true
    echo "✘ $name: não compilou" >&2
    status=1
    return
  fi
  # Avisos do compilador (sem o ruído das Command Line Tools sobre search path)
  printf '%s\n' "$log" | grep -v "search path" | grep . >&2 || true
  "$OUT/$name" || status=1
}

suite SocketTests      Tests/SocketTests.swift Sources/PeepCore/Socket.swift Sources/PeepCore/Protocol.swift
suite DangerRulesTests Tests/DangerRulesTests.swift Sources/PeepTerminal/Agents/DangerRules.swift
exit $status
