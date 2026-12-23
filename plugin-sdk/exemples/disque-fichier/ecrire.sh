#!/bin/sh
# Mesure l'occupation d'un volume et écrit reponse.json, que le Dashboard lit (transport « file »).
#
#   ./ecrire.sh [volume]        volume : /System/Volumes/Data par défaut, le volume où vivent tes fichiers
#
# C'est CE programme qui est planifié (launchd, cron), pas le Dashboard : si plus personne ne l'écrit, la réponse
# vieillit et le plugin devient muet après trois relectures (ici 15 min), et le mur le dit. L'écriture est atomique
# (fichier voisin puis `mv`) : le Dashboard ne lit jamais un fichier à moitié écrit.
set -eu
cd "$(dirname "$0")"
volume="${1:-/System/Volumes/Data}"

# df -k : colonnes « Filesystem 1024-blocks Used Available Capacity … » ; Used + Available = ce qu'on peut remplir.
mesure="$(df -k "$volume" | awk 'NR == 2 { print $3, $4 }')"
utilise="${mesure% *}"
libre="${mesure#* }"
pourcent="$(awk -v u="$utilise" -v l="$libre" 'BEGIN { t = u + l; if (t <= 0) { print 0 } else { printf "%.0f", 100 * u / t } }')"
libre_go="$(awk -v l="$libre" 'BEGIN { printf "%.0f", l / 1048576 }')"

if [ "$pourcent" -ge 95 ]; then statut=fail
elif [ "$pourcent" -ge 80 ]; then statut=warn
else statut=ok
fi

cat > reponse.json.tmp <<JSON
{
  "schema": 1,
  "generated_at_epoch": $(date +%s),
  "status": "$statut",
  "donnees": { "valeur": $pourcent, "min": 0, "max": 100, "libelle": "Disque", "unite": "%", "texte": "$pourcent %" }
}
JSON
mv reponse.json.tmp reponse.json
echo "Disque à $pourcent % ($libre_go Go libres) : reponse.json écrit." >&2
