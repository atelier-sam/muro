#!/bin/bash
# Banc V2 § 2.0 : signe le binaire de mesure sous runtime durci, avec ou sans `allow-jit`, et le joue dans les deux
# modes (Cranelift : code natif ; Pulley : interpréteur). Aucune suppression : `signes/` est réécrit par `cp -f`.
#
# Avant de lancer, depuis la racine du dépôt (chaque commande sous la garde mémoire) :
#   cargo build --release --target wasm32-unknown-unknown --manifest-path plugin-sdk/essais/moteur-wasm/guest/Cargo.toml
#   cargo build --release --manifest-path plugin-sdk/essais/moteur-wasm/Cargo.toml
#   cargo build --release --features pulley --target-dir plugin-sdk/essais/moteur-wasm/target-pulley \
#       --manifest-path plugin-sdk/essais/moteur-wasm/Cargo.toml
# Puis : IDENTITE=<empreinte Developer ID> plugin-sdk/essais/moteur-wasm/mesurer.sh   (sans IDENTITE : signature ad hoc)
set -u
ici="$(cd "$(dirname "$0")" && pwd)"
identite="${IDENTITE:--}"
garde="$ici/../../../Scripts/garde-memoire.py"
signes="$ici/signes"
mkdir -p "$signes"

cp -f "$ici/target/release/essai-moteur-wasm" "$signes/cranelift-seul"
cp -f "$ici/target-pulley/release/essai-moteur-wasm" "$signes/avec-pulley"
"$signes/cranelift-seul" composant "$ici/guest/target/wasm32-unknown-unknown/release/essai_invite.wasm" "$signes/composant.wasm" || exit 1

signer() { # <binaire> <nom> [fichier .entitlements, sans l'extension]
  cp -f "$1" "$signes/$2"
  # `strip = true` de Cargo échoue sur ce Mac (rust-objcopy ne trouve pas libLLVM.dylib) : on retire les symboles ici,
  # AVANT de signer (la signature d'un binaire retouché ne vaut plus), pour que la taille mesurée soit celle livrée.
  strip "$signes/$2" || exit 1
  if [ -n "${3:-}" ]; then
    codesign --force --sign "$identite" --options runtime --entitlements "$ici/$3.entitlements" "$signes/$2" || exit 1
  else
    codesign --force --sign "$identite" --options runtime "$signes/$2" || exit 1
  fi
}
# Trois permissions essayées pour Cranelift : aucune, `allow-jit` (ce que le PLAN attendait), puis
# `allow-unsigned-executable-memory` (ce que Wasmtime demande en réalité : il n'emploie pas MAP_JIT).
signer "$signes/cranelift-seul" a-aucune
signer "$signes/cranelift-seul" a-allow-jit jit
signer "$signes/cranelift-seul" a-memoire-executable memoire-executable
signer "$signes/avec-pulley" b-aucune
signer "$signes/avec-pulley" b-memoire-executable memoire-executable

jouer() { # <nom> <mode> : trois passes, car la première paie les caches du système
  local nom="$1" mode="$2" code rss passe
  for passe in 1 2 3; do
    python3 "$garde" 4000 180 -- /usr/bin/time -l "$signes/$nom" mesurer "$mode" "$signes/composant.wasm" \
      > "$signes/$nom.$mode.$passe.out" 2> "$signes/$nom.$mode.$passe.err"
    code=$?
    rss=$(awk '/maximum resident set size/ { printf "%d", $1 / 1048576 }' "$signes/$nom.$mode.$passe.err")
    echo "== $nom / $mode / passe $passe : sortie $code, pic ${rss:-?} Mo, binaire $(stat -f %z "$signes/$nom") octets"
    if [ "$code" -eq 0 ]; then grep '^{' "$signes/$nom.$mode.$passe.out"; elif [ "$code" -eq 137 ]; then echo "tué par le système (137)"; fi
  done
}
for nom in a-aucune a-allow-jit a-memoire-executable; do jouer "$nom" cranelift; done
for nom in b-aucune b-memoire-executable; do jouer "$nom" cranelift; jouer "$nom" pulley; done
codesign -dv --entitlements - "$signes/b-memoire-executable" 2>&1 | grep -E "flags|Authority|allow-|TeamIdentifier" | head -5
