#!/usr/bin/env bash
# signer-muro.sh : signe Muro.app pour la distribution, le fait notariser par Apple et l'agrafe.
#
#   PRODUIT=public VERSION=0.1.0 CONSTRUCTION=1 Scripts/dev-build.sh
#   SIGN_IDENTITY="Developer ID Application: …" PROFIL_NOTARISATION=<profil> Scripts/signer-muro.sh build/Muro.app
#
# De l'intérieur vers l'extérieur, jamais `--deep` : chaque exécutable a l'exécution durcie et l'horodatage d'Apple, et seule
# l'application reçoit ses droits (`muro.entitlements`). SANS_NOTARISATION=1 s'arrête après la signature.
# Codes : 0 prêt ; 1 signature ou jugement refusé ; 64 mal appelé ; 70 refusé par Apple.
set -euo pipefail
APP="${1:-}"; APP="${APP%/}"
[ -d "$APP/Contents/MacOS" ] && [ -n "${SIGN_IDENTITY:-}" ] || { echo "usage : SIGN_IDENTITY=… PROFIL_NOTARISATION=… $0 <Muro.app>" >&2; exit 64; }
ICI="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

signer() { codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$@"; }

# Un attribut étendu ferait refuser la signature (« detritus not allowed »).
xattr -cr "$APP"
S="$APP/Contents/Frameworks/Sparkle.framework"
[ ! -e "$S/Versions/B/XPCServices" ] || { echo "✗ les services XPC de Sparkle auraient dû être retirés"; exit 1; }
signer "$S/Versions/B/Autoupdate"
signer "$S/Versions/B/Updater.app"
signer "$S"
M="$APP/Contents/Resources/mediaremote-adapter"
signer "$M/MediaRemoteAdapter.framework"
signer "$M/MediaRemoteAdapterTestClient"
signer "$APP/Contents/Helpers/dashboard-plugin-hote"
signer "$APP/Contents/Helpers/muro-plugin"
signer --entitlements "$ICI/muro.entitlements" "$APP"

codesign --verify --deep --strict "$APP"
# Tout exécutable du paquet, y compris celui qu'on aurait oublié ci-dessus : exécution durcie et horodatage, sinon Apple refuse.
manque=0
while IFS= read -r -d '' f; do
  file -b "$f" | grep -q "Mach-O" || continue
  info="$(codesign -dvv "$f" 2>&1)" || info=""
  { grep -q "^CodeDirectory.*runtime" <<<"$info" && grep -q "^Timestamp=" <<<"$info"; } || { echo "✗ mal signé : ${f#"$APP"/}"; manque=1; }
done < <(find "$APP" -type f -print0)
[ "$manque" = 0 ] || exit 1
echo "▸ signé : $(codesign -dvv "$APP" 2>&1 | grep -m1 '^Authority=')"
[ "${SANS_NOTARISATION:-0}" != 1 ] || { echo "▸ notarisation sautée"; exit 0; }

: "${PROFIL_NOTARISATION:?le profil du trousseau : xcrun notarytool store-credentials}"
ditto -c -k --keepParent --norsrc --noextattr --noqtn "$APP" "$TMP/muro.zip"
xcrun notarytool submit "$TMP/muro.zip" --keychain-profile "$PROFIL_NOTARISATION" --wait --timeout 30m --output-format json > "$TMP/r.json" || true
STATUT="$(plutil -extract status raw -o - "$TMP/r.json" 2>/dev/null || echo inconnu)"
if [ "$STATUT" != "Accepted" ]; then
  echo "✗ Apple répond : $STATUT"; cat "$TMP/r.json"
  ID="$(plutil -extract id raw -o - "$TMP/r.json" 2>/dev/null || true)"
  [ -z "$ID" ] || xcrun notarytool log "$ID" --keychain-profile "$PROFIL_NOTARISATION" || true
  exit 70
fi
xcrun stapler staple -q "$APP"; xcrun stapler validate -q "$APP"
codesign --verify --deep --strict "$APP"
spctl --assess --type execute -vv "$APP" 2>&1 | tee "$TMP/g.txt"; grep -q "Notarized Developer ID" "$TMP/g.txt"
echo "▸ notarisé et agrafé : $APP"
