#!/bin/bash
# sans-cable.sh : séance de relevés 052-1, étape 2, CÂBLE DÉBRANCHÉ. Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
# Lancé à la main depuis le terminal du téléphone (la console série n'existe
# plus sans câble) :
#   sudo bash ~/releve-052/sans-cable.sh
# LECTURE SEULE (règle 1) ; gardes dans commun.sh. Tout va dans
# ~/releve-052/sortie/2-sans-cable.txt (relu à l'étape 3, câble rebranché).
# Déroulé, 7 min environ :
#   60 s d'attente (écran à éteindre, courant qui se pose) ;
#   relevé du MAX77705 « sans-cable » ;
#   /proc/interrupts et /proc/stat au début ;
#   11 mesures de zmesure-b1lte, une toutes les 30 s (5 min) ;
#   /proc/interrupts et /proc/stat à la fin ; résumé de zmesure.
# Le terminal peut se fermer ou l'écran s'éteindre : le relevé continue
# (SIGHUP ignoré, tout est écrit dans le fichier).
. "$(dirname "$0")/commun.sh"
trap '' HUP
ATTENTE=${SEANCE_ATTENTE:-60}
PAS=${SEANCE_PAS:-30}
N=${SEANCE_N:-11}
L=$S/2-sans-cable.txt
dit() { echo "$*" >> "$L"; echo "$*" 2>/dev/null; return 0; }

if [ "$(cable)" != 0 ]; then
	echo "ARRÊT : le chargeur voit encore une entrée (online = $(cable)). Débranche le câble, attends 5 s, puis relance."
	exit 1
fi
: > "$L"
dit "== étape 2 (câble débranché), début $(date '+%F %T')"
dit "Éteins l'écran maintenant (appui court sur le bouton marche) et ne rebranche pas le câble."
dit "Fin prévue vers $(date -d "+$((ATTENTE + PAS * (N - 1) + 30)) sec" '+%H:%M')."
sleep "$ATTENTE"
dit "-- online au départ : $(cable)"
releve_max sans-cable "$S/2a-max77705-sans-cable.txt"
dit "-- relevé du MAX77705 fait"
mesures_systeme "$S/2c-systeme-debut.txt"
dit "-- mesures (une toutes les $PAS s, $N en tout)"
for ((i = 1; i <= N; i++)); do
	ZM_LOG=$S/mesures-sans-cable zmesure-b1lte mesure >> "$L" 2>&1
	dit "   mesure $i/$N à $(date '+%T'), online=$(cable)"
	[ "$i" = "$N" ] || sleep "$PAS"
done
mesures_systeme "$S/2c-systeme-fin.txt"
{
	echo "-- online à la fin : $(cable)"
	section "zmesure-b1lte resume, sur la séance sans câble"
	ZM_LOG=$S/mesures-sans-cable zmesure-b1lte resume 15m
	section "mesures"
	cat "$S/mesures-sans-cable/mesures.csv"
} 2>&1 | masque >> "$L"
rends
dit "== TERMINÉ à $(date '+%T'). Tu peux rebrancher le câble."
