#!/usr/bin/env bash
# dev-build.sh — build release + bundle .app + open. Pour voir le rendu natif.
#
# Deux produits depuis P4 (décision « unités en modules » du 30/11) :
#  - PRODUIT=prive (défaut) : l'app de l'atelier, construite EXACTEMENT comme avant (même paquet, même Info.plist à l'octet,
#    installée dans /Applications sauf NO_INSTALL=1) ;
#  - PRODUIT=public : l'exécutable public (`Muro`), dans un paquet à part (`build/<nom>.app`), sans l'exception
#    ATS de l'atelier, sans LaunchAgent, signé adhoc (jamais une signature de distribution), JAMAIS installé ni ouvert
#    (NO_OPEN=0 pour l'ouvrir).
# Le nom, l'identifiant et l'icône du paquet sont lus dans le BINAIRE construit (`--identite-produit`, cf
# `Sources/<cible>/IdentiteDuProduit.swift`) : l'Info.plist ne peut pas contredire le code, et ce script ne nomme aucun
# des deux produits.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# Le dépôt public n'a que Muro, à sa racine.
PAR_DEFAUT=prive; [ -d "$ROOT/Muro" ] || PAR_DEFAUT=public
PRODUIT="${PRODUIT:-$PAR_DEFAUT}"
case "$PRODUIT" in
  prive)  PRODUIT_SWIFT="AtelierDashboard"; CIBLE="AtelierDashboardApp" ;;
  public) PRODUIT_SWIFT="Muro";            CIBLE="MuroApp"
          NO_INSTALL=1; NO_OPEN="${NO_OPEN:-1}"; SIGN_IDENTITY="${SIGN_IDENTITY:--}" ;;
  *) echo "✗ PRODUIT=$PRODUIT inconnu : prive (défaut) ou public"; exit 64 ;;
esac

echo "▸ swift build -c release --product $PRODUIT_SWIFT"
# Muro a son propre paquet (`Muro/Package.swift`, le futur dépôt public) ; l'app de l'atelier garde celui de la racine.
PAQUET="$ROOT"; if [ "$PRODUIT" = public ] && [ -d "$ROOT/Muro" ]; then PAQUET="$ROOT/Muro"; fi
# Le produit public est distribué : aucun chemin de la machine qui le construit (dossier personnel, donc nom de session) n'y reste.
CHEMINS=(); if [ "$PRODUIT" = public ]; then
  CHEMINS=(-Xswiftc -file-prefix-map -Xswiftc "$ROOT=." -Xcc "-ffile-prefix-map=$ROOT=.")
  export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo --remap-path-prefix=$ROOT=. --remap-path-prefix=$HOME=~"
fi
swift build -c release --package-path "$PAQUET" --product "$PRODUIT_SWIFT" ${CHEMINS[@]+"${CHEMINS[@]}"}
BIN_DIR="$(swift build -c release --package-path "$PAQUET" --show-bin-path)"
BIN="$BIN_DIR/$PRODUIT_SWIFT"

# L'identité du produit, dite par son binaire (avant toute application : aucune fenêtre, aucun moteur).
IDENTITE="$("$BIN" --identite-produit)" || { echo "✗ $PRODUIT_SWIFT --identite-produit a échoué"; exit 1; }
lire() { printf '%s\n' "$IDENTITE" | sed -n "s/^$1=//p" | head -n 1; }
APP="$(lire NOM_COURT)"
NOM_AFFICHE="$(lire NOM_AFFICHE)"
BUNDLE_ID="${BUNDLE_ID:-$(lire IDENTIFIANT)}"
ICONE="$(lire ICONE)"
[ -n "$APP" ] && [ -n "$NOM_AFFICHE" ] && [ -n "$BUNDLE_ID" ] || { echo "✗ identité incomplète : $IDENTITE"; exit 1; }
OUT="$ROOT/build/$APP.app"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/$APP"

# La boîte des plugins WebAssembly (V2) : l'hôte Rust vit dans Contents/Helpers, où `HoteBoite.executableDuPaquet`
# le cherche. Sans lui, chaque plugin `wasm` dit « l'hôte manque dans l'application » : on ne livre pas ça en
# silence. SANS_BOITE=1 construit quand même (une machine sans cargo), et le dit.
if [ "${SANS_BOITE:-0}" = "1" ]; then
  echo "⚠ SANS_BOITE=1 : l'app est construite SANS l'hôte des plugins WebAssembly"
else
  command -v cargo >/dev/null || { echo "✗ cargo introuvable : l'hôte de la boîte ne se construit pas (SANS_BOITE=1 pour passer outre)"; exit 1; }
  echo "▸ cargo build --release -p dashboard-plugin-hote"
  cargo build --release --locked -p dashboard-plugin-hote --manifest-path "$ROOT/plugin-sdk/Cargo.toml"
  HOTE="${CARGO_TARGET_DIR:-$ROOT/plugin-sdk/target}/release/dashboard-plugin-hote"
  [ -x "$HOTE" ] || { echo "✗ hôte construit introuvable : $HOTE"; exit 1; }
  mkdir -p "$OUT/Contents/Helpers"
  cp "$HOTE" "$OUT/Contents/Helpers/dashboard-plugin-hote"
  # L'outil des auteurs de plugins (`init`, `validate`, `run`, `render`, `install`, `mcp`) voyage dans Muro : écrire un plugin en
  # Python, dans un fichier ou par une adresse ne demande alors ni Rust ni ce dépôt. Le produit privé garde celui de `plugin-sdk`.
  if [ "$PRODUIT" = public ]; then
    echo "▸ cargo build --release -p dashboard-plugin-cli"
    # `init` écrit dans un plugin neuf l'étiquette publique de cette version : c'est d'elle que vient le kit.
    [ -z "${VERSION:-}" ] || export MURO_ETIQUETTE="v$VERSION"
    cargo build --release --locked -p dashboard-plugin-cli --manifest-path "$ROOT/plugin-sdk/Cargo.toml"
    cp "$(dirname "$HOTE")/dashboard-plugin" "$OUT/Contents/Helpers/muro-plugin"
  fi
fi

# Les symboles de débogage portent aussi ces chemins. Retirés AVANT la signature, puis on vérifie : un chemin restant arrête tout.
if [ "$PRODUIT" = public ]; then
  for b in "$OUT/Contents/MacOS/$APP" "$OUT/Contents/Helpers/dashboard-plugin-hote" "$OUT/Contents/Helpers/muro-plugin"; do
    [ -f "$b" ] || continue
    strip -S -x "$b" 2>/dev/null
    RESTE="$(strings -a - "$b" | grep -F "$HOME/" | LC_ALL=C sort -u || true)"
    [ -z "$RESTE" ] || { echo "✗ chemins personnels dans ${b##*/} :"; head -5 <<<"$RESTE"; exit 1; }
  done
fi

# Les mises à jour du produit public : Sparkle.framework dans Contents/Frameworks, où l'exécutable le cherche. Ses services XPC ne
# servent qu'aux apps en bac à sable : ils sont retirés. Le produit privé n'embarque rien de tout ça.
VERSION="${VERSION:-0.1.0}"; CONSTRUCTION="${CONSTRUCTION:-1}"
CLES_MAJ=""; LANGUES=""
if [ "$PRODUIT" = "public" ]; then
  mkdir -p "$OUT/Contents/Frameworks"
  ditto "$BIN_DIR/Sparkle.framework" "$OUT/Contents/Frameworks/Sparkle.framework"
  rm -rf "$OUT/Contents/Frameworks/Sparkle.framework/XPCServices" "$OUT/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$OUT/Contents/MacOS/$APP"
  # Le flux et les archives sont signés (EdDSA) ; la clé publique est dans `Sources/MuroApp/cle-publique-sparkle.txt`.
  # Sans elle, l'app est construite sans mises à jour, et le dit dans Réglages › Avancé.
  CLE_SPARKLE="$ROOT/Sources/MuroApp/cle-publique-sparkle.txt"
  FLUX_SPARKLE="$ROOT/Sources/MuroApp/flux-sparkle.txt"
  if [ -s "$CLE_SPARKLE" ] && [ -s "$FLUX_SPARKLE" ] && [ "${SANS_MISES_A_JOUR:-0}" != "1" ]; then
    CLES_MAJ="  <key>SUFeedURL</key><string>$(tr -d '[:space:]' < "$FLUX_SPARKLE")</string>
  <key>SUPublicEDKey</key><string>$(tr -d '[:space:]' < "$CLE_SPARKLE")</string>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireFeedBundleIdentifier</key><true/>
  <key>SUAllowsPackageUpdates</key><false/>"
  else
    echo "⚠ Muro est construit SANS mises à jour (clé ou adresse absente)"
  fi
  LANGUES="  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>fr</string></array>
  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>$BUNDLE_ID.liens</string><key>CFBundleURLSchemes</key><array><string>muro</string></array></dict></array>"
fi

# bundle de ressources SwiftPM (polices Playfair/Poppins) → Bundle.module
for b in "$BIN_DIR"/*.bundle; do [ -e "$b" ] && cp -R "$b" "$OUT/Contents/Resources/"; done

# Icône de l'app, celle que le produit déclare (le produit privé réutilise celle de son propre moteur) → Dock + Finder. Aucune :
# l'icône générique de macOS, et pas de clé CFBundleIconFile.
LIGNE_ICONE=""
if [ -n "$ICONE" ] && [ -f "$ROOT/$ICONE" ]; then
  cp "$ROOT/$ICONE" "$OUT/Contents/Resources/AppIcon.icns"
  LIGNE_ICONE="  <key>CFBundleIconFile</key><string>AppIcon</string>"
fi

# Signature STABLE par défaut (Developer ID de l'Atelier) → la signature de code ne
# change pas entre builds, donc macOS NE redemande PAS les autorisations (TCC : audio,
# automation Spotify, notifications) à chaque relance. Sans identité stable (adhoc), le
# cdhash change à chaque build → macOS voit une « nouvelle » app → reprompt systématique.
# Override possible : SIGN_IDENTITY="-" ./Scripts/dev-build.sh (revenir en adhoc).
# Identité par HASH (pas le nom : l'apostrophe de « L'ATELIER » casse l'expansion).
# = « Developer ID Application: L'ATELIER DE SAM (YU42B35YS4) ». Si le cert est renouvelé,
# mettre à jour ce hash via : security find-identity -v -p codesigning
# Posée AVANT l'adaptateur ci-dessous, qui se signe avec la même identité. Le produit public est signé adhoc (plus haut).
SIGN_IDENTITY="${SIGN_IDENTITY:-C9AF907736AF68C2F0E116FA8F859BCF4C350253}"

# « Ce qui joue sur le Mac » (M3) : mediaremote-adapter, construit depuis Vendor/ (empreintes vérifiées) et signé, dans
# Contents/Resources/mediaremote-adapter. Sans lui, la source du Mac se dit « non livrée » et Automatique montre Spotify
# seulement : on ne livre pas ça en silence. SANS_MEDIAREMOTE=1 construit quand même (une machine sans cmake), et le dit.
if [ "${SANS_MEDIAREMOTE:-0}" = "1" ]; then
  echo "⚠ SANS_MEDIAREMOTE=1 : l'app est construite SANS l'adaptateur de « ce qui joue sur le Mac »"
else
  "$ROOT/Scripts/embarquer-mediaremote.sh" "$OUT" "$SIGN_IDENTITY"
fi

# L'exception ATS (le domaine d'un serveur du produit privé) est PRIVÉE au produit (P3) : elle vit à côté de la liste de ses
# modules, dans l'exécutable de l'atelier (`Sources/AtelierDashboardApp/ExceptionsATS.plist-fragment`, exclu de la cible).
# Un produit sans ce fichier (le produit public) n'embarque aucune exception ATS.
FRAGMENT_ATS="$ROOT/Sources/$CIBLE/ExceptionsATS.plist-fragment"
EXCEPTIONS_ATS=""
[ -f "$FRAGMENT_ATS" ] && EXCEPTIONS_ATS="$(cat "$FRAGMENT_ATS")"

# Les raisons montrées par macOS : celles de l'atelier nomment iTerm2 et les sessions Claude Code, que le produit public
# n'a pas.
if [ "$PRODUIT" = "public" ]; then
  RAISON_APPLE_EVENTS="Contrôler Spotify (lecture)."
else
  RAISON_APPLE_EVENTS="Contrôler Spotify (lecture) et iTerm2 (ouvrir une session Claude Code dans un projet)."
fi

# Localisation (« Utiliser ma position », Réglages › Météo › Lieu, 1/12) : `NSLocationUsageDescription` est la clé de macOS ;
# `NSLocationWhenInUseUsageDescription` accompagne `requestWhenInUseAuthorization` (macOS 11+). Sans la phrase, macOS refuse la
# demande en silence (aucune fenêtre) : les deux portent la même.
# Les DEUX produits les portent : la météo du public est la même unité, et « Utiliser ma position » vit au cœur
# (`Data/PositionCoreLocation.swift`) ; sans elles, le bouton du public échouerait sans un mot. La phrase ne nomme rien de
# l'atelier.
#
# Calendrier (rendez-vous par l'app Calendrier du Mac, #72 A5) : `NSCalendarsFullAccessUsageDescription` accompagne
# `requestFullAccessToEvents` (macOS 14+). Sans elle, la demande échoue en silence. Les DEUX produits la portent : la source
# vit au cœur (`Data/SourceCalendrierMac.swift`), dans l'unité rendez-vous publique. Lecture seule, rien de l'atelier.

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$APP</string>
  <key>CFBundleDisplayName</key><string>$NOM_AFFICHE</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$APP</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$CONSTRUCTION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
$LIGNE_ICONE
  <key>NSAppleEventsUsageDescription</key><string>$RAISON_APPLE_EVENTS</string>
  <key>NSAudioCaptureUsageDescription</key><string>Analyser le son de Spotify pour faire pulser le fond du mode Ambient au rythme de la musique.</string>
  <key>NSLocationUsageDescription</key><string>Montrer la météo du lieu où se trouve le mur (une seule lecture, quand tu touches « Utiliser ma position »).</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>Montrer la météo du lieu où se trouve le mur (une seule lecture, quand tu touches « Utiliser ma position »).</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Afficher tes prochains rendez-vous sur le mur. Lecture seule.</string>
$EXCEPTIONS_ATS
$LANGUES
$CLES_MAJ
</dict></plist>
PLIST

# Les raisons montrées par macOS, en anglais pour le produit public (le français est dans l'Info.plist et recopié en `fr`).
if [ "$PRODUIT" = "public" ]; then
  mkdir -p "$OUT/Contents/Resources/en.lproj" "$OUT/Contents/Resources/fr.lproj"
  cat > "$OUT/Contents/Resources/en.lproj/InfoPlist.strings" <<'EN'
"NSAppleEventsUsageDescription" = "Control Spotify and read what's playing.";
"NSAudioCaptureUsageDescription" = "Analyze Spotify's sound to make the Ambient background move with the music.";
"NSLocationUsageDescription" = "Show the weather where the wall is. Read once, when you choose “Use my location”.";
"NSLocationWhenInUseUsageDescription" = "Show the weather where the wall is. Read once, when you choose “Use my location”.";
"NSCalendarsFullAccessUsageDescription" = "Show your next events on the wall. Read only.";
EN
  for cle in NSAppleEventsUsageDescription NSAudioCaptureUsageDescription NSLocationUsageDescription \
             NSLocationWhenInUseUsageDescription NSCalendarsFullAccessUsageDescription; do
    printf '"%s" = "%s";\n' "$cle" "$(plutil -extract "$cle" raw -o - "$OUT/Contents/Info.plist")"
  done > "$OUT/Contents/Resources/fr.lproj/InfoPlist.strings"
  plutil -lint -s "$OUT/Contents/Resources/en.lproj/InfoPlist.strings" "$OUT/Contents/Resources/fr.lproj/InfoPlist.strings"
fi

# Pas de --options runtime (hardened runtime) : inutile en local et risquerait de
# restreindre le process-tap audio. On veut juste une signature STABLE pour TCC.
if codesign --force --deep --sign "$SIGN_IDENTITY" "$OUT" 2>/tmp/atelier-codesign.err; then
  echo "▸ signé : $(codesign -dvv "$OUT" 2>&1 | grep -m1 Authority= || echo "$SIGN_IDENTITY")"
else
  echo "⚠ signature '$SIGN_IDENTITY' a échoué ($(cat /tmp/atelier-codesign.err)) → repli adhoc"
  codesign --force --deep --sign - "$OUT" >/dev/null 2>&1 || true
fi
echo "▸ bundle: $OUT"

# Installe/rafraîchit la copie RUNTIME dans /Applications (disque INTERNE) : visible
# dans la liste des apps + indépendante du volume externe Crucial (qui peut se
# démonter). C'est CETTE copie que launchd lance au login et que le watchdog
# (le LaunchAgent `<identifiant>-watch`) relance après un crash. Sans ça, l'app vivait
# sur le volume externe → invisible dans la liste + introuvable si démonté.
# Build jetable sans installer : NO_INSTALL=1 ./Scripts/dev-build.sh. Le produit public n'est JAMAIS installé.
INSTALLED="/Applications/$APP.app"
if [ "${NO_INSTALL:-0}" != "1" ]; then
  rm -rf "$INSTALLED"
  cp -R "$OUT" "$INSTALLED"
  echo "▸ installé: $INSTALLED"
  TARGET="$INSTALLED"
  # La copie de construction part : chaque .app gardée sur le disque est une copie de plus sous le même identifiant pour
  # macOS, qui redemande alors le droit « réseau local » (23/12, une quarantaine de copies connues).
  rm -rf "$OUT"
else
  TARGET="$OUT"
fi

[ "${NO_OPEN:-0}" = "1" ] || open "$TARGET"
