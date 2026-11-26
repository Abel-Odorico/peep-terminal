#!/bin/bash
# Publica uma nova versão no GitHub Releases; os apps instalados se atualizam sozinhos.
# Uso: scripts/release.sh [dono/repositorio]     (ou crie scripts/release-repo.txt com "dono/repositorio")
# Antes: suba a versão em scripts/Info.plist (CFBundleShortVersionString/CFBundleVersion) e escreva as
# novidades em Sources/PeepTerminal/Resources/changelog.json. Requer a CLI `gh` autenticada (gh auth login).
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="${1:-$(cat scripts/release-repo.txt 2>/dev/null || true)}"
[ -n "$REPO" ] || { echo "Informe o repositório: scripts/release.sh dono/repositorio"; exit 1; }
command -v gh >/dev/null || { echo "Instale a CLI do GitHub: brew install gh && gh auth login"; exit 1; }
case "$REPO" in
  SEU_USUARIO/*|*" "*|"") echo "Troque SEU_USUARIO pelo seu usuário do GitHub (ex.: scripts/release.sh abelodorico/peep-terminal)"; exit 1;;
  */*) ;;
  *) echo "Use o formato dono/repositorio"; exit 1;;
esac
gh auth status >/dev/null 2>&1 || { echo "Faça login primeiro: gh auth login"; exit 1; }
echo "${REPO}" > scripts/release-repo.txt
# Repositório vazio não aceita release: cria o primeiro commit (README) se for o caso
if ! gh api "repos/${REPO}/commits?per_page=1" >/dev/null 2>&1; then
  gh api -X PUT "repos/${REPO}/contents/README.md" -f message="init" \
    -f content="$(printf '# Peep Terminal\n\nReleases do app.\n' | base64)" >/dev/null
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' scripts/Info.plist)"
TAG="v$VERSION"
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  echo "A versão $TAG já está publicada em $REPO."
  echo "Para lançar uma nova, suba CFBundleShortVersionString/CFBundleVersion em scripts/Info.plist e escreva as novidades em changelog.json."
  exit 1
fi
FEED="https://github.com/$REPO/releases/latest/download/update.json"
PKG="https://github.com/$REPO/releases/download/$TAG/PeepTerminal-$VERSION.zip"

# Grava o endereço do feed no app e gera o manifesto apontando para o pacote público
/usr/libexec/PlistBuddy -c "Set :PeepUpdateFeed $FEED" scripts/Info.plist
PEEP_PACKAGE_URL="$PKG" ./scripts/build-app.sh

echo "▶ Publicando ${TAG} em ${REPO}..."
gh release create "$TAG" "build/PeepTerminal-$VERSION.zip" build/update.json \
  --repo "$REPO" --title "Peep Terminal $VERSION" --notes-file <(python3 -c "
import json;m=json.load(open('build/update.json'));print('\n'.join('- '+n for n in m['notes']))")
echo "✔ Publicado. Feed: ${FEED}"
