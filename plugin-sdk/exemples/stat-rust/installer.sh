#!/bin/sh
# Compile le plugin et le dépose, prêt à lancer, dans le dossier donné :
#   ./installer.sh ~/chemin/vers/le/dossier-des-plugins/charge
# Puis : dashboard-plugin validate <dossier> && dashboard-plugin run <dossier>.
# Le Dashboard, lui, demande l'accord de la personne (Réglages > Plugins) avant de lancer quoi que ce soit.
set -eu
cible="${1:?usage : installer.sh <dossier de destination>}"
ici="$(cd "$(dirname "$0")" && pwd)"
cargo build --release --manifest-path "$ici/../../Cargo.toml" -p stat-rust
mkdir -p "$cible"
cp "$ici/plugin.json" "$cible/plugin.json"
cp "$ici/../../target/release/charge" "$cible/charge"
echo "Plugin déposé dans $cible"
