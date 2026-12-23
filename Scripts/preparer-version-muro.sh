#!/usr/bin/env bash
# preparer-version-muro.sh : les fichiers d'une version de Muro, à joindre à sa page de version : l'archive et le flux signé.
#
#   <la clé privée sur l'entrée standard> | OUTILS_SPARKLE=<dossier bin de Sparkle> \
#     Scripts/preparer-version-muro.sh <Muro.app notarisé> <notes.md> <dossier de sortie, neuf>
#
# La clé privée n'est jamais un argument ni un fichier. L'adresse des archives se déduit de celle du flux
# (`Sources/MuroApp/flux-sparkle.txt`). Le flux ne porte que cette version. Codes : 0 prêt ; 1 refusé ; 64 mal appelé.
set -euo pipefail
APP="${1:-}"; APP="${APP%/}"; NOTES="${2:-}"; SORTIE="${3:-}"
[ -d "$APP/Contents/MacOS" ] && [ -s "$NOTES" ] && [ -n "$SORTIE" ] && [ -x "${OUTILS_SPARKLE:-}/generate_appcast" ] \
  || { echo "usage : OUTILS_SPARKLE=… $0 <Muro.app> <notes.md> <sortie> < clé" >&2; exit 64; }
[ ! -e "$SORTIE" ] || { echo "✗ la sortie existe déjà : $SORTIE"; exit 1; }
RACINE="$(cd "$(dirname "$0")/.." && pwd)"
IFS= read -r CLE || [ -n "$CLE" ] || { echo "✗ pas de clé sur l'entrée standard"; exit 64; }

lire() { plutil -extract "$1" raw -o - "$APP/Contents/Info.plist"; }
VERSION="$(lire CFBundleShortVersionString)"; FLUX="$(lire SUFeedURL)"
[ "$FLUX" = "$(tr -d '[:space:]' < "$RACINE/Sources/MuroApp/flux-sparkle.txt")" ] || { echo "✗ l'app lit un autre flux : $FLUX"; exit 1; }
[ "$(lire SUPublicEDKey)" = "$(tr -d '[:space:]' < "$RACINE/Sources/MuroApp/cle-publique-sparkle.txt")" ] || { echo "✗ l'app porte une autre clé"; exit 1; }
[ "${SANS_NOTARISATION:-0}" = 1 ] || xcrun stapler validate -q "$APP" || { echo "✗ l'app n'est pas agrafée (signer-muro.sh)"; exit 1; }

mkdir -p "$SORTIE"
ARCHIVE="$SORTIE/Muro-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARCHIVE"
cp "$NOTES" "$SORTIE/Muro-$VERSION.md"
BASE="${FLUX%/latest/download/*}/download/v$VERSION/"
printf '%s' "$CLE" | "$OUTILS_SPARKLE/generate_appcast" --ed-key-file - --download-url-prefix "$BASE" --embed-release-notes \
  --maximum-deltas 0 -o "$SORTIE/appcast.xml" "$SORTIE"
grep -q "sparkle:edSignature" "$SORTIE/appcast.xml" || { echo "✗ l'archive n'est pas signée dans le flux"; exit 1; }
printf '%s' "$CLE" | "$OUTILS_SPARKLE/sign_update" --verify --ed-key-file - "$SORTIE/appcast.xml" || { echo "✗ la signature du flux ne se vérifie pas"; exit 1; }
rm "$SORTIE/Muro-$VERSION.md"
(cd "$SORTIE" && shasum -a 256 "Muro-$VERSION.zip" appcast.xml)
echo "▸ prêt : $SORTIE"
