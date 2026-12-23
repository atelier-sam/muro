#!/usr/bin/env bash
# embarquer-mediaremote.sh — construit mediaremote-adapter depuis sa source VENDUE et le pose, signé, dans l'application :
#   <App>.app/Contents/Resources/mediaremote-adapter/{mediaremote-adapter.pl, MediaRemoteAdapter.framework,
#                                                     MediaRemoteAdapterTestClient}
# là où `AdaptateurMediaRemote.chercher(ressources: Bundle.main.resourceURL)` le cherche (jamais un chemin en dur).
#
# Usage : Scripts/embarquer-mediaremote.sh <chemin/vers/App.app> [identité de signature]
#   identité : celle de l'app (hash d'un certificat, ou « - » pour adhoc). Défaut : $SIGN_IDENTITY, sinon adhoc.
#
# PROVENANCE (M3, 30/11) : mediaremote-adapter 0.9.1, https://github.com/ungive/mediaremote-adapter, tag v0.9.1 =
# commit ca788dc4375c50433e64c7891a8002eda2018a3d (vérifié par `git ls-remote` et par un clone du tag, identique à
# l'archive). Archive v0.9.1.tar.gz : sha256 f8f5e10fe179740d33fe5f70742e8fd042a2879241877e750be6c74c13a0e385.
# Licence BSD 3-Clause (Jonas van den Berg et contributeurs), copiée dans Vendor/mediaremote-adapter/LICENSE.
# 0.9.1 plutôt que 0.7.7 (celle de la sonde du 28/11) : elle corrige « bundle identifier not being read sometimes »
# (Spotify sans `bundleIdentifier` à la sonde) et donne `supportedCommands` (le mur ne dessine que les gestes pris).
#
# Les EMPREINTES de chaque fichier vendu (Vendor/mediaremote-adapter/EMPREINTES.sha256) sont vérifiées avant toute
# compilation : une source retouchée ne se construit pas. Mettre à jour l'adaptateur = remplacer le dossier par la
# nouvelle archive vérifiée, régénérer EMPREINTES.sha256, et relire les clés de `get` dans son README.
#
# Pourquoi `Resources/` et une signature AVANT celle de l'app : le framework n'est pas lié à l'app (le README le dit :
# « bundled, but not linked against »), c'est `/usr/bin/perl` qui le charge. Il porte donc sa propre signature, celle de
# l'app (stable : macOS ne voit pas un nouveau binaire à chaque construction), posée ici ; le `codesign` de l'app le
# scelle ensuite comme une ressource.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:?usage : $0 <App.app> [identité]}"
IDENTITE="${2:-${SIGN_IDENTITY:--}}"
SRC="$ROOT/Vendor/mediaremote-adapter"
CONSTRUCTION="$ROOT/build/mediaremote-adapter"
DEST="$APP/Contents/Resources/mediaremote-adapter"

[ -d "$APP/Contents" ] || { echo "✗ pas une application : $APP"; exit 1; }
command -v cmake >/dev/null || { echo "✗ cmake introuvable : l'adaptateur ne se construit pas (SANS_MEDIAREMOTE=1 pour passer outre)"; exit 1; }

echo "▸ mediaremote-adapter : empreintes de la source vendue"
(cd "$SRC" && shasum -a 256 -c --quiet EMPREINTES.sha256) || { echo "✗ la source vendue ne correspond plus à ses empreintes"; exit 1; }
# Aucun fichier en plus de ceux qui ont une empreinte (un .m glissé à côté serait compilé par un glob futur).
nb_fichiers=$(cd "$SRC" && find . -type f ! -name EMPREINTES.sha256 | wc -l | tr -d ' ')
nb_empreintes=$(wc -l < "$SRC/EMPREINTES.sha256" | tr -d ' ')
[ "$nb_fichiers" = "$nb_empreintes" ] || { echo "✗ $nb_fichiers fichiers pour $nb_empreintes empreintes dans $SRC"; exit 1; }

echo "▸ mediaremote-adapter : cmake (universel x86_64 + arm64)"
mkdir -p "$CONSTRUCTION"
# Le journal complet reste à côté (un avertissement du client de test, sans conséquence, sort à chaque construction).
if ! { cmake -S "$SRC" -B "$CONSTRUCTION" -DCMAKE_BUILD_TYPE=Release && cmake --build "$CONSTRUCTION"; } \
     > "$CONSTRUCTION/construction.log" 2>&1; then
  tail -20 "$CONSTRUCTION/construction.log"
  echo "✗ mediaremote-adapter ne se construit pas (journal : $CONSTRUCTION/construction.log)"
  exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST"
install -m 0644 "$SRC/bin/mediaremote-adapter.pl" "$DEST/mediaremote-adapter.pl"
ditto "$CONSTRUCTION/MediaRemoteAdapter.framework" "$DEST/MediaRemoteAdapter.framework"
install -m 0755 "$CONSTRUCTION/MediaRemoteAdapterTestClient" "$DEST/MediaRemoteAdapterTestClient"

signer() {
  if ! codesign --force --sign "$IDENTITE" "$1" 2>/tmp/atelier-mediaremote-codesign.err; then
    echo "⚠ signature '$IDENTITE' de $(basename "$1") a échoué ($(cat /tmp/atelier-mediaremote-codesign.err)) → adhoc"
    codesign --force --sign - "$1"
  fi
  codesign --verify --strict "$1"
}
signer "$DEST/MediaRemoteAdapter.framework"
signer "$DEST/MediaRemoteAdapterTestClient"
echo "▸ mediaremote-adapter 0.9.1 embarqué : $DEST"
