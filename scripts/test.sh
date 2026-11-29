#!/usr/bin/env bash
# Testes rápidos, sem Xcode: compila cada suíte com swiftc junto do código que ela verifica.
# Uso: ./scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}/peep-tests"; mkdir -p "$OUT"
status=0

suite() {   # nome, arquivos…
  local name="$1"; shift
  swiftc -O -parse-as-library -module-name "$name" Tests/Check.swift "$@" -o "$OUT/$name" 2>&1 | grep -v "search path" || true
  "$OUT/$name" || status=1
}

suite SocketTests      Tests/SocketTests.swift Sources/PeepCore/Socket.swift Sources/PeepCore/Protocol.swift
suite DangerRulesTests Tests/DangerRulesTests.swift Sources/PeepTerminal/Agents/DangerRules.swift
exit $status
