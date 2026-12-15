#!/bin/sh
# /etc/zrecovery/reinstall du profil recovery (ztOS beyond1lte, 2026-12-12 ;
# docs/recovery/plan-de-construction.md, sections 14 et 15). Lancé par
# zrecovery après la saisie du mot de confirmation sur l'écran.
#
#   reinstall garder-donnees    l'interrupteur « garder mes données » allumé,
#                               ou aucune donnée de ztOS à garder
#   reinstall effacer-donnees   l'interrupteur éteint (l'écran l'a annoncé :
#                               « données effacées après la copie du système »)
#   (sans argument, ou mot inconnu) : code 2, rien fait.
#
# 1. Le système : « zflash ecrire-system » attend le PC
#    (scripts/flash-systeme.sh IMAGE.erofs, par le câble USB) et écrit la
#    partition system, tranche par tranche, chacune vérifiée avant l'écriture
#    et relue. userdata n'est pas ouverte pendant ce temps. Tant que le PC
#    n'a rien fait écrire, l'écran peut annuler (« annuler » : zflash rend 3,
#    verrou remis) : le crochet rend alors 3, rien n'a été écrit, rien ne suit.
# 2. Les données, APRÈS le système seulement :
#    - garder-donnees : si userdata porte déjà les données de ztOS (ext4
#      ZR_DATA), elles sont GARDÉES, rien n'y est écrit ; sinon elles sont
#      créées, vides.
#    - effacer-donnees : si elles existent, elles sont effacées et recréées
#      vides (« zdata effacer-userdata ») ; sinon créées, comme ci-dessus.
#    Le premier démarrage de ztOS remplit les données neuves.
#
# Codes : 0 tout est fait ; 1 échec ; 2 usage, rien fait ; 3 annulé avant
# toute écriture. L'étape en cours est écrite dans /run/zrecovery.etape par
# zflash et zdata ; le détail dans /run/zrecovery-travail.log. Rien n'est
# écrit ailleurs que dans system puis userdata ; EFS n'est jamais ouvert.
# Variables de TEST seulement : ZR_BIN (à la place de /bin), ZR_RUN (à la place de /run).
case "${1:-}:$#" in
garder-donnees:1|effacer-donnees:1) DONNEES=$1 ;;
*) echo "usage : reinstall garder-donnees | reinstall effacer-donnees" >&2; exit 2 ;;
esac
BIN=${ZR_BIN:-/bin}
RUN=${ZR_RUN:-/run}
E=$RUN/zrecovery.etape
L=$RUN/zrecovery-travail.log
# 0.6 (revue du shell 13, défaut I2b) : un seul crochet à la fois, verrou pris
# AVANT toute écriture ; le second sort (code 2) sans toucher à l'étape, au
# mode ni aux données. /run est en mémoire : le verrou ne survit pas à un
# redémarrage.
if ! mkdir "$RUN/zrecovery.encours" 2>/dev/null; then
	echo "reinstall $DONNEES : une reinstallation tient deja la file ($RUN/zrecovery.encours) : rien fait" >> "$L"
	exit 2
fi
trap 'rmdir "$RUN/zrecovery.encours" 2>/dev/null' EXIT
# (pas HUP : lancé par nohup depuis le PC, le crochet doit survivre à la fin
# de la session telnet)
trap 'exit 1' INT TERM
echo attente > "$E"
# 0.6 (revue du shell 13, défaut I2, b) : « PID MODE » de CETTE réinstallation,
# écrit avant zflash ; installer-depuis-pc.sh le relit (crochet vivant, mode
# garder-donnees) et n'envoie rien sinon ; l'état des données lu après le
# système va dans zrecovery.donnees (c : l'issue est vérifiée contre lui)
rm -f "$RUN/zrecovery.donnees"
echo "$$ $DONNEES" > "$RUN/zrecovery.mode"
S0=$(date +%s)	# durées au journal du travail (recovery 1.2)
echo "== reinstall $DONNEES $(date +%T)" >> "$L"
"$BIN/zflash" ecrire-system >> "$L" 2>&1
case $? in
0)	;;
3)	echo "reinstall : annule depuis l'ecran, rien n'a ete ecrit" >> "$L"; exit 3 ;;
*)	echo "reinstall : ecriture du systeme en echec" >> "$L"; exit 1 ;;
esac
S1=$(date +%s)
echo "reinstall : systeme ecrit et relu en $((S1 - S0)) s" >> "$L"
"$BIN/zdata" etat >> "$L" 2>&1
ETAT=$?
echo "$ETAT" > "$RUN/zrecovery.donnees"
case $ETAT:$DONNEES in
0:garder-donnees)	echo donnees-gardees > "$E" ;;
0:effacer-donnees)
	echo "reinstall : donnees effacees puis recreees (interrupteur eteint)" >> "$L"
	"$BIN/zdata" effacer-userdata >> "$L" 2>&1 || { echo "reinstall : effacement des donnees en echec" >> "$L"; exit 1; } ;;
3:*)	"$BIN/zdata" creer-userdata >> "$L" 2>&1 || { echo "reinstall : creation des donnees en echec" >> "$L"; exit 1; } ;;
*)	echo "reinstall : etat des donnees illisible" >> "$L"; exit 1 ;;
esac
sync
S2=$(date +%s)
echo "reinstall : donnees en $((S2 - S1)) s ; en tout $((S2 - S0)) s" >> "$L"
echo "== reinstall termine $(date +%T)" >> "$L"
exit 0
