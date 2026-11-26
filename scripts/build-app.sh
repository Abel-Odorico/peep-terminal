#!/usr/bin/env bash
# Compila o Peep Terminal e monta build/Peep Terminal.app
# Requisitos: macOS 14+, Xcode (ou Command Line Tools com Swift 5.9+).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP="build/Peep Terminal.app"

# Por padrão compila só para a arquitetura deste Mac (rápido e funciona com as Command Line Tools).
# Para um binário universal (exige Xcode completo): ARCHS="arm64 x86_64" ./scripts/build-app.sh
ARCH_FLAGS=""
for a in ${ARCHS:-}; do ARCH_FLAGS="$ARCH_FLAGS --arch $a"; done

# Build fora de ~/Documents: com "Mesa e Documentos no iCloud" o macOS tira arquivos do disco
# (dataless) e o `git status` do SwiftPM trava esperando o download.
SCRATCH="${SCRATCH:-$HOME/Library/Caches/peep-terminal-build}"
SWIFT_FLAGS="-c $CONFIG $ARCH_FLAGS --scratch-path $SCRATCH"

echo "▶ Compilando ($CONFIG)…"
swift build $SWIFT_FLAGS

BIN="$(swift build $SWIFT_FLAGS --show-bin-path)"

# Monta e assina fora de ~/Documents (o iCloud grava atributos que o codesign recusa) e só então copia.
FINAL="$APP"
APP="$SCRATCH/stage/Peep Terminal.app"

echo "▶ Montando o .app…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/PeepTerminal" "$APP/Contents/MacOS/PeepTerminal"
cp "$BIN/peep" "$APP/Contents/MacOS/peep"
# Utilitários de linha de comando (ficam no PATH de todo terminal do Peep)
mkdir -p "$APP/Contents/Resources/bin"
cp scripts/peep-tailscale "$APP/Contents/Resources/bin/peep-tailscale"
chmod +x "$APP/Contents/Resources/bin/peep-tailscale"
cp scripts/Info.plist "$APP/Contents/Info.plist"
# Pacote de recursos do SwiftPM (manual, skill) — Bundle.module procura aqui
for b in "$BIN"/*.bundle; do [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done

echo "▶ Gerando o ícone…"
# Ícone da marca (brand kit, já recortado com fundo transparente). Sem ele, desenha o monograma por código.
if [ -d scripts/AppIcon.iconset ]; then
  iconutil -c icns scripts/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
else
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  swift scripts/make-icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

echo "▶ Assinando (ad-hoc, uso local)…"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
# Nunca troca o pacote de um app aberto: isso derruba os terminais de quem está usando.
if pgrep -f "$FINAL/Contents/MacOS/PeepTerminal" >/dev/null; then
  FINAL="build/next/Peep Terminal.app"
  echo "⚠ O Peep Terminal de build/ está aberto: o build novo vai para build/next/ (feche o app e rode de novo para trocar)."
fi
rm -rf "$FINAL"; mkdir -p "$(dirname "$FINAL")"
ditto "$APP" "$FINAL"
STAGED="$APP"
APP="$FINAL"

# Pacote de atualização: zip do app (feito da cópia limpa, fora do iCloud) + manifesto update.json
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' scripts/Info.plist)"
ZIP="build/PeepTerminal-$VERSION.zip"
echo "▶ Gerando o pacote de atualização ($VERSION)…"
rm -f build/PeepTerminal-*.zip
ditto -c -k --keepParent "$STAGED" "$ZIP"
SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
/usr/bin/python3 -I - "$VERSION" "$(cd build && pwd)/$(basename "$ZIP")" "$SHA" \
  Sources/PeepTerminal/Resources/changelog.json build/update.json <<'PY'
import json, sys, os, pathlib, datetime
version, zip_path, sha, changelog, out = sys.argv[1:6]
log = json.load(open(changelog, encoding="utf-8"))
rel = next((v for v in log.get("versions", []) if v.get("version") == version), None)
notes = [i for g in (rel or {}).get("groups", []) for i in g.get("items", [])]
manifest = {
    "version": version,
    "date": (rel or {}).get("date") or datetime.date.today().isoformat(),
    "notes": notes,
    "url": os.environ.get("PEEP_PACKAGE_URL") or pathlib.Path(zip_path).as_uri(),
    "sha256": sha,
    "minimumSystem": "14.0",
}
json.dump(manifest, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
PY

echo "✔ Pronto: $APP"
echo "  Atualização: $ZIP"
echo "  Feed local:  file://$(cd build && pwd)/update.json"
echo "  Abra com:  open \"$APP\""
echo "  Para instalar: arraste para /Applications"
