#!/bin/bash
# Banc du processeur du mur (PLAN §1.8, « Budgets de performance »). Rejouable, il IMPRIME la table : états mesurés,
# CPU moyen de l'app et de WindowServer, budget, verdict. À jouer AVANT chaque PR qui touche le rendu (animation,
# fond, paroles, widget qui se redessine) ; code de sortie 1 si un budget est dépassé.
#
#   Scripts/banc-cpu.sh                         les quatre états
#   Scripts/banc-cpu.sh musique-ambient         un ou plusieurs états (repos-dashboard, musique-dashboard,
#                                               musique-ambient, cache)
#   BANC_CHAUFFE=30 BANC_MESURE=60 …            chauffe et fenêtre en secondes (30 s puis 60 s par défaut)
#   BANC_APP=/chemin/App.app                    l'app à mesurer (build/AtelierDashboard.app par défaut)
#   BANC_PAGE_AMBIENT=4                         numéro de la page Ambient (⌘N) ; vide = l'app y arrive seule dès
#                                               que la musique joue, et c'est le cas dans le mur actuel
#
# LE BANC NE TOUCHE JAMAIS À SPOTIFY (consigne du 23/11 : c'est la musique de la personne devant l'écran) : ni lecture, ni pause, ni morceau,
# ni volume, ni position. La musique est celle qui joue. Il la LIT seulement (`player state`, une propriété, jamais une
# commande ; Spotify absent = rien lu) pour dire ce que l'état mesuré contient vraiment : un état « musique » sans rien
# qui joue, ou un état « rien ne joue » pendant que ça joue, est imprimé NON MESURÉ au lieu d'un chiffre trompeur.
# Les chiffres de deux jours ne se comparent donc que si le MÊME morceau tournait : le banc imprime son titre.
#
# L'APP MESURÉE TOURNE EN MODE BANC (`open -n App.app --args --banc-sans-moteur`, cf. `ModeBanc.swift`) : ni moteur de surveillance
# (donc aucune alerte Telegram en double), ni synchro de cookies, ni drapeau d'unité privée, ni raccourci global, ni relance
# automatique, ni maintien de l'écran allumé, et PAS DE KIOSQUE sur la dalle Wokyis : sa fenêtre s'ouvre en fenêtre
# normale sur un écran qui n'est pas la dalle murale. ⚠ Une app construite AVANT ce mode ne connaît pas l'argument : elle
# démarrerait donc son moteur et prendrait la dalle. Le banc le VÉRIFIE (la chaîne `--banc-sans-moteur` doit figurer dans le binaire)
# et refuse de la mesurer ; pour un « avant », reconstruire le commit voulu avec `ModeBanc` posé dessus.
#
# L'ÉCRAN DOIT ÊTRE ALLUMÉ ET LA SESSION OUVERTE, sinon le chiffre ne dit rien du mur. Le 23/11, le même code a fait
# 15 à 27 % de processeur sur Ambient tant que les écrans étaient allumés, puis 5 à 7 % dès que macOS les a éteints
# (pmset : « Display is turned off » à 04:47:10) : écrans endormis, plus de lien d'affichage, les images animées
# viennent à un rythme bien plus bas et tout le rendu est perdu. Cette heure de mesures sous écran éteint ressemblait à
# un « bruit inexpliqué » de 3 contre 1. Le banc REFUSE donc (code 3) tant qu'un écran est endormi ou la session
# verrouillée ; BANC_ECRAN_ENDORMI_OK=1 le force, et la table porte alors la mention « ÉCRAN ENDORMI : non comparable
# aux budgets ». Il imprime aussi la charge (1 min) en fin d'état. Pour mesurer un changement : jouer l'AVANT puis
# l'APRÈS l'un derrière l'autre (BANC_APP=build/avant/AtelierDashboard.app), jamais contre un chiffre d'un autre jour.
#
# CE QUI EST MESURÉ, et pourquoi :
#   - l'app RELEASE SIGNÉE de build/ (`Scripts/dev-build.sh` avec NO_INSTALL=1 NO_OPEN=1), lancée par `open -n` comme
#     le fait l'utilisateur : un binaire de debug ou un test XCTest ne dit rien du rendu. JAMAIS /Applications (cet
#     exemplaire est celui qui tourne sur le mur : on n'y touche pas, et le script refuse de le mesurer) ;
#   - un processus NEUF par état (cache de glyphes, historique, layout vierges), 30 s de chauffe (les premières
#     secondes chargent la météo, les agendas, la sonde serveur), puis la moyenne de `ps cputime` sur 60 s : même mesure que le
#     moniteur d'activité, sans outil de plus. Le plus fort des six relevés de 10 s est imprimé à côté : une moyenne
#     basse peut cacher des rafales (c'est ce que les animations de 3 s font : ~1 s à pleine image toutes les 3 s) ;
#   - WindowServer à côté : un fond qui coûte peu à l'app mais beaucoup au compositeur se voit ici et nulle part ailleurs.
#
# Il envoie ⌘1 (ou ⌘N) à l'app pour changer de page : l'app passe au premier plan quelques secondes, puis le focus
# revient à l'application qui l'avait. Accessibilité requise pour le terminal. Le banc ne prend jamais la dalle Wokyis :
# l'app s'ouvre en fenêtre 960×540 sur l'écran principal, à 60 Hz ou plus selon lui (ses images sont donc plus nombreuses
# ou moins que sur la dalle 1280×720 à 60 Hz) : comparer des tables prises dans les mêmes conditions, et refaire la mesure
# devant la dalle, avec la personne qui s'en sert, avant de conclure sur un budget.
set -u
cd "$(dirname "$0")/.." || exit 1
RACINE=$(pwd -P)
APP="${BANC_APP:-$RACINE/build/AtelierDashboard.app}"
CHAUFFE="${BANC_CHAUFFE:-30}"
MESURE="${BANC_MESURE:-60}"
PAGE_AMBIENT="${BANC_PAGE_AMBIENT:-}"
COEURS=$(sysctl -n hw.ncpu 2>/dev/null || echo 8)
RELEVE=10  # secondes entre deux relevés de ps : la fenêtre se découpe en MESURE/RELEVE tranches

# --- Garde-fous sur l'app mesurée -------------------------------------------------------------------------------
case "$(cd "$(dirname "$APP")" 2>/dev/null && pwd -P)/$(basename "$APP")" in
  /Applications/*) echo "REFUS : $APP est l'exemplaire installé (celui du mur). Mesurer l'app de build/."; exit 2 ;;
esac
[ -d "$APP" ] || { echo "ABSENT : $APP (le construire : NO_INSTALL=1 NO_OPEN=1 Scripts/dev-build.sh)"; exit 2; }
codesign --verify --deep --strict "$APP" 2>/dev/null || { echo "REFUS : $APP n'est pas signée (une app non signée perd ses accès : mesure fausse)"; exit 2; }
BIN="$APP/Contents/MacOS/AtelierDashboard"
[ -x "$BIN" ] || { echo "ABSENT : $BIN"; exit 2; }
# Une app sans mode banc lancerait son moteur de surveillance et prendrait la dalle Wokyis : on ne la mesure pas.
strings -a "$BIN" 2>/dev/null | grep -qF -- '--banc-sans-moteur' || {
  echo "REFUS : $APP ne connaît pas le mode --banc (ModeBanc.swift) : elle lancerait son moteur de surveillance et se mettrait"
  echo "  en kiosque sur la dalle murale. Reconstruire ce commit AVEC le mode banc (NO_INSTALL=1 NO_OPEN=1 Scripts/dev-build.sh)."
  exit 2
}

# --- Écran allumé, session ouverte -------------------------------------------------------------------------------
# CoreGraphics par ctypes (aucun outil à compiler) : un écran en ligne endormi, ou la session verrouillée, et l'app
# ne dessine pas pour de vrai. Les touches ⌘N envoyées par `aller_a_la_page` iraient aussi à la fenêtre de verrouillage.
etat_ecrans() {   # imprime « ok » ou la raison
  python3 - <<'PY'
import ctypes
cg = ctypes.CDLL('/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics')
cg.CGDisplayIsAsleep.argtypes = [ctypes.c_uint32]
cg.CGGetOnlineDisplayList.argtypes = [ctypes.c_uint32, ctypes.POINTER(ctypes.c_uint32), ctypes.POINTER(ctypes.c_uint32)]
ids = (ctypes.c_uint32 * 16)(); n = ctypes.c_uint32(0)
cg.CGGetOnlineDisplayList(16, ids, ctypes.byref(n))
endormis = [ids[i] for i in range(n.value) if cg.CGDisplayIsAsleep(ids[i])]
cf = ctypes.CDLL('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation')
cg.CGSessionCopyCurrentDictionary.restype = ctypes.c_void_p
cf.CFDictionaryGetValue.restype = ctypes.c_void_p
cf.CFDictionaryGetValue.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
cf.CFStringCreateWithCString.restype = ctypes.c_void_p
cf.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
cf.CFBooleanGetValue.argtypes = [ctypes.c_void_p]
d = cg.CGSessionCopyCurrentDictionary()
verrouillee = False
if d:
    cle = cf.CFStringCreateWithCString(None, b'CGSSessionScreenIsLocked', 0x08000100)
    v = cf.CFDictionaryGetValue(d, cle)
    verrouillee = bool(v) and bool(cf.CFBooleanGetValue(v))
if endormis:
    print("%d écran(s) en ligne sur %d endormi(s)" % (len(endormis), n.value))
elif verrouillee:
    print("session verrouillée")
else:
    print("ok")
PY
}
ECRAN=$(etat_ecrans 2>/dev/null)
[ -n "$ECRAN" ] || ECRAN="état des écrans illisible"
ECRAN_ENDORMI=0
if [ "$ECRAN" != ok ]; then
  if [ "${BANC_ECRAN_ENDORMI_OK:-}" = 1 ]; then
    ECRAN_ENDORMI=1
  else
    echo "REFUS : $ECRAN. Une app dont l'écran dort ne dessine pas pour de vrai : le chiffre serait environ trois fois trop bas et ne"
    echo "  se compare à aucun budget (mesuré le 23/11). Allumer les écrans et ouvrir la session, puis rejouer ; BANC_ECRAN_ENDORMI_OK=1"
    echo "  force la mesure (la table le dit)."
    exit 3
  fi
fi

etats=("$@")
[ ${#etats[@]} -eq 0 ] && etats=(repos-dashboard musique-dashboard musique-ambient cache)

# --- Budgets (PLAN §1.8), en % d'UN cœur ------------------------------------------------------------------------
budget_de() {
  case "$1" in
    repos-dashboard)   echo 2 ;;
    musique-dashboard) echo 6 ;;
    musique-ambient)   echo 8 ;;
    cache)             echo 0.5 ;;
    *) echo "" ;;
  esac
}
titre_de() {
  case "$1" in
    repos-dashboard)   echo "Dashboard, rien ne joue" ;;
    musique-dashboard) echo "Dashboard, musique en lecture" ;;
    musique-ambient)   echo "Ambient plein cadre, musique en lecture" ;;
    cache)             echo "App cachée, musique en lecture" ;;
  esac
}
for e in "${etats[@]}"; do
  [ -n "$(budget_de "$e")" ] || { echo "ÉTAT INCONNU : $e (repos-dashboard musique-dashboard musique-ambient cache)"; exit 2; }
done

# --- Spotify : LU seulement, jamais piloté ------------------------------------------------------------------------
# `player state` et `name of current track` sont des propriétés en lecture ; aucune commande n'est envoyée à Spotify
# dans ce script (la garde `GardeCpuMurTests` le vérifie : ni `play`, ni `pause`, ni `set sound volume`). Spotify
# absent : on ne le lance pas (un `tell application` le démarrerait), on dit « rien ne joue ».
PID_APP=""
musique_etat() {   # playing | paused | stopped | absent
  pgrep -x Spotify >/dev/null 2>&1 || { echo absent; return; }
  osascript -e 'tell application "Spotify" to return player state as string' 2>/dev/null || echo absent
}
musique_titre() {
  pgrep -x Spotify >/dev/null 2>&1 || return 0
  osascript -e 'tell application "Spotify" to return (name of current track) & " — " & (artist of current track)' 2>/dev/null
}

charge_1min() {   # charge moyenne sur 1 minute, un chiffre (sysctl vm.loadavg : « { 9.80 29.76 73.61 } »)
  sysctl -n vm.loadavg 2>/dev/null | awk '{ printf "%.1f", $2 }'
}

restaurer() {
  [ -n "$PID_APP" ] && kill "$PID_APP" 2>/dev/null   # SEULEMENT le processus lancé par ce banc
  # Rien d'autre à rendre : le banc n'a rien changé (ni Spotify, ni volume, ni écran, ni fenêtre du mur).
}
trap restaurer EXIT
trap 'exit 130' INT TERM

# --- Mesure -----------------------------------------------------------------------------------------------------
cpu_secondes() {   # temps processeur cumulé d'un pid, en secondes (ps : M:SS.cc ou H:MM:SS.cc)
  ps -o cputime= -p "$1" 2>/dev/null | awk -F'[:.]' 'NF==3{print $1*60+$2+$3/100; next} NF>=4{print $1*3600+$2*60+$3+$4/100}'
}
pid_windowserver=$(pgrep -x WindowServer | head -1)

aller_a_la_page() {   # $1 = numéro de page ; l'app doit être au premier plan pour recevoir la touche
  local n=$1 devant
  osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $PID_APP) to true" >/dev/null 2>&1
  sleep 1
  devant=$(osascript -e 'tell application "System Events" to get unix id of first process whose frontmost is true' 2>/dev/null)
  if [ "$devant" = "$PID_APP" ]; then
    osascript -e "tell application \"System Events\" to keystroke \"$n\" using command down" >/dev/null 2>&1
  else
    echo "  (page $n NON envoyée : l'app n'est pas au premier plan, premier plan = $devant)" >&2
  fi
}

lancer() {
  # Les restes d'un banc précédent (même chemin d'app) se ferment d'abord ; l'exemplaire installé a un AUTRE chemin.
  local p
  for p in $(pgrep -f "$BIN"); do kill "$p" 2>/dev/null; done
  sleep 2
  # `--banc` (`ModeBanc`) : ni moteur de surveillance, ni kiosque sur la dalle murale, ni écran maintenu allumé.
  open -n "$APP" --args --banc-sans-moteur
  local essais=0
  PID_APP=""
  while [ -z "$PID_APP" ] && [ $essais -lt 20 ]; do
    sleep 1; essais=$((essais + 1))
    PID_APP=$(pgrep -f "$BIN" | head -1)
  done
  [ -n "$PID_APP" ] || { echo "L'app ne démarre pas"; return 1; }
}

mesurer_etat() {   # $1 = état ; remplit R_MOY R_MAX R_WS R_RSS
  local etat=$1 frontal debut fin cpu0 cpu1 ws0 ws1 moy_total=0 tranches=0 t max=0 taches musique
  R_TITRE=""; R_NOTE=""
  # La musique est celle qui joue : on la LIT (jamais on la pilote) et on dit si elle ne correspond pas à l'état.
  musique=$(musique_etat)
  case "$etat" in
    repos-dashboard)
      if [ "$musique" = playing ]; then R_NOTE="de la musique joue (Spotify) : état « rien ne joue » impossible sans l'arrêter, ce que le banc ne fait jamais"; return 4; fi ;;
    *)
      if [ "$musique" != playing ]; then R_NOTE="rien ne joue (Spotify : $musique) : le banc ne lance jamais la musique, attendre qu'elle joue"; return 4; fi ;;
  esac
  R_TITRE=$(musique_titre)
  frontal=$(osascript -e 'tell application "System Events" to get name of first process whose frontmost is true' 2>/dev/null)
  lancer || return 1
  sleep 6
  case "$etat" in
    repos-dashboard|musique-dashboard) aller_a_la_page 1 ;;
    musique-ambient) [ -n "$PAGE_AMBIENT" ] && aller_a_la_page "$PAGE_AMBIENT" ;;
    cache) osascript -e "tell application \"System Events\" to set visible of (first process whose unix id is $PID_APP) to false" >/dev/null 2>&1 ;;
  esac
  [ -n "$frontal" ] && osascript -e "tell application \"System Events\" to set frontmost of process \"$frontal\" to true" >/dev/null 2>&1
  sleep "$CHAUFFE"
  tranches=$((MESURE / RELEVE))
  [ $tranches -ge 1 ] || tranches=1
  cpu0=$(cpu_secondes "$PID_APP"); ws0=$(cpu_secondes "$pid_windowserver"); debut=$(date +%s)
  R_MAX=0
  for ((t = 0; t < tranches; t++)); do
    local a b
    a=$(cpu_secondes "$PID_APP"); sleep "$RELEVE"; b=$(cpu_secondes "$PID_APP")
    R_MAX=$(awk -v a="$a" -v b="$b" -v d="$RELEVE" -v m="$R_MAX" 'BEGIN{ x=(b-a)/d*100; print (x>m ? x : m) }')
  done
  cpu1=$(cpu_secondes "$PID_APP"); ws1=$(cpu_secondes "$pid_windowserver"); fin=$(date +%s)
  R_MOY=$(awk -v a="$cpu0" -v b="$cpu1" -v d="$((fin - debut))" 'BEGIN{ printf "%.1f", (b-a)/d*100 }')
  R_WS=$(awk -v a="$ws0" -v b="$ws1" -v d="$((fin - debut))" 'BEGIN{ printf "%.1f", (b-a)/d*100 }')
  R_CHARGE=$(charge_1min)
  R_RSS=$(ps -o rss= -p "$PID_APP" | awk '{ printf "%d", $1/1024 }')
  R_MAX=$(awk -v m="$R_MAX" 'BEGIN{ printf "%.1f", m }')
  # La musique a-t-elle changé PENDANT la mesure (pause, autre morceau) ? Alors le chiffre mêle deux états.
  if [ "$(musique_etat)" != "$musique" ]; then R_NOTE="la lecture a changé pendant la mesure ($musique -> $(musique_etat)) : chiffre à ne pas lire"; fi
  if [ -n "$R_TITRE" ] && [ "$(musique_titre)" != "$R_TITRE" ]; then R_NOTE="le morceau a changé pendant la mesure : chiffre mêlant deux morceaux"; fi
  kill "$PID_APP" 2>/dev/null; PID_APP=""
  sleep 1
}

echo "Banc CPU — $(basename "$APP") ($(codesign -dv "$APP" 2>&1 | awk -F= '/^Identifier=/{print $2}'), build $(defaults read "$APP/Contents/Info" CFBundleVersion 2>/dev/null))"
echo "chauffe ${CHAUFFE} s, mesure ${MESURE} s, relevés de ${RELEVE} s, mode --banc (sans moteur ni kiosque), Spotify lu seulement — budgets : PLAN §1.8"
[ $ECRAN_ENDORMI -eq 1 ] && echo "⚠ ÉCRAN ENDORMI ($ECRAN) : non comparable aux budgets, seulement à un AVANT mesuré dans le même état. Les pages (⌘N) ne sont pas fiables."
printf '%-42s %8s %8s %8s %8s %8s  %s\n' "état" "app %" "pic 10s" "WS %" "RSS Mo" "charge" "budget"
echec=0
chargee=0
inmesure=0
for e in "${etats[@]}"; do
  mesurer_etat "$e"; rc=$?
  if [ $rc -eq 4 ]; then printf '%-42s NON MESURÉ : %s\n' "$(titre_de "$e")" "$R_NOTE"; inmesure=1; continue; fi
  if [ $rc -ne 0 ]; then printf '%-42s %s\n' "$(titre_de "$e")" "ÉCHEC du lancement"; echec=1; continue; fi
  b=$(budget_de "$e")
  verdict=$(awk -v m="$R_MOY" -v b="$b" 'BEGIN{ print (m <= b ? "OK" : "DÉPASSÉ") }')
  [ "$verdict" = OK ] || echec=1
  haute=$(awk -v c="$R_CHARGE" -v n="$COEURS" 'BEGIN{ print (c > n ? "oui" : "non") }')
  [ "$haute" = oui ] && chargee=1
  printf '%-42s %8s %8s %8s %8s %8s  ≤ %s %%  %s%s\n' "$(titre_de "$e")" "$R_MOY" "$R_MAX" "$R_WS" "$R_RSS" "$R_CHARGE" "$b" "$verdict" \
    "$([ "$haute" = oui ] && echo '  (charge élevée)')"
  [ -n "$R_TITRE" ] && echo "    morceau : $R_TITRE"
  [ -n "$R_NOTE" ] && { echo "    ⚠ $R_NOTE"; inmesure=1; }
done
if [ $inmesure -eq 1 ]; then
  echo "⚠ au moins un état n'a pas pu être mesuré (voir NON MESURÉ / ⚠ ci-dessus) : la table est INCOMPLÈTE. Code de sortie 4 si rien d'autre n'a échoué."
fi
if [ $chargee -eq 1 ]; then
  echo "⚠ charge machine > ${COEURS} cœurs pendant la mesure : le chiffre peut dépendre de la machine autant que de l'app. Rejouer au calme, ou"
  echo "  jouer l'AVANT au même moment (BANC_APP=…) et comparer les deux tables : jamais à un chiffre d'un autre jour."
fi
[ $echec -ne 0 ] && exit 1
[ $inmesure -eq 1 ] && exit 4
exit 0
