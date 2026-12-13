#!/bin/bash
# repos.sh : séance de relevés 052-2, étape 2, CÂBLE DÉBRANCHÉ, ÉCRAN ÉTEINT
# (écart S1 de la séance 052-1 : la mesure « sans câble » avait été faite
# écran allumé). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-12. Lancé à la main depuis le terminal du téléphone :
#   sudo bash /home/metro/releve-052-2/repos.sh
# LECTURE SEULE (règle 1) ; gardes dans commun.sh. Journal :
# /home/metro/releve-052-2/sortie/2-repos.txt (relu à l'étape 3, câble rebranché).
# Déroulé, 13 min 30 s environ (15 min au plus) :
#   attente de l'écran éteint (2 min au plus ; sinon ARRÊT sans mesure) ;
#   60 s pour que le courant se pose ;
#   21 mesures de zmesure-b1lte, une toutes les 30 s (10 min), chacune avec
#   l'état du câble et de l'écran, et les quatre sources de l'écran
#   (enabled et dpms du connecteur DSI, screen= de zenergie-b1lte, bl_power) ;
# L'écran est lu par ecran() de commun.sh (connecteur DSI ; correction du
# 2026-12-12 : bl_power reste à 0 écran éteint). La colonne « ecran » du CSV
# vient du zmesure-b1lte de l'image 0.5.1, encore à l'ancienne règle
# (bl_power) : elle vaut 1 même écran éteint ; seules les lignes « mesure »
# de ce journal font foi.
#   S3 écran éteint (60 s), puis gpa1-6 sans câble (5 s).
# Le terminal peut se fermer ou l'écran s'éteindre : le relevé continue
# (SIGHUP ignoré, tout est écrit dans le fichier).
. "$(dirname "$0")/commun.sh"
trap '' HUP
ATTENTE_ECRAN=${SEANCE_ATTENTE_ECRAN:-120}
POSE=${SEANCE_POSE:-60}
PAS=${SEANCE_PAS:-30}
N=${SEANCE_N:-21}
DUREE_S3=${SEANCE_DUREE_S3:-60}
L=$S/2-repos.txt
dit() { echo "$*" >> "$L"; echo "$*" 2>/dev/null; return 0; }

if [ "$(cable)" != 0 ]; then
	echo "ARRÊT : le chargeur voit encore une entrée (online = $(cable)). Débranche le câble, attends 5 s, puis relance."
	exit 1
fi
: > "$L"
dit "== étape 2 (câble débranché, écran éteint), début $(date '+%F %T')"
dit "ÉTEINS L'ÉCRAN MAINTENANT (appui court sur le bouton marche). Ne touche plus le téléphone,"
dit "ne rebranche pas le câble. Fin prévue vers $(date -d "+$((POSE + PAS * (N - 1) + DUREE_S3 + 60)) sec" '+%H:%M')."
e=$(ecran) t=0
while [ "$e" != 0 ] && [ "$t" -lt "$ATTENTE_ECRAN" ]; do sleep 2; t=$((t + 2)); e=$(ecran); done
if [ "$e" != 0 ]; then
	dit "ARRÊT : écran pas vu éteint (ecran=$e ; $(sources_ecran)) après $ATTENTE_ECRAN s : aucune mesure faite."
	dit "Relance : sudo bash /home/metro/releve-052-2/repos.sh, puis éteins l'écran tout de suite."
	rends
	exit 1
fi
dit "-- écran éteint après $t s ($(date '+%T') ; $(sources_ecran)) ; $POSE s pour que le courant se pose"
sleep "$POSE"
mesures_systeme "$S/2a-systeme-debut.txt"
dit "-- mesures : une toutes les $PAS s, $N en tout"
eteint=0
for ((i = 1; i <= N; i++)); do
	ZM_LOG=$S/mesures-repos zmesure-b1lte mesure >> "$L" 2>&1
	e=$(ecran) c=$(cable)
	[ "$e" = 0 ] && eteint=$((eteint + 1))
	m=""; [ "$e" = 0 ] || m="  <<< ÉCRAN ALLUMÉ"; [ "$c" = 0 ] || m="$m  <<< CÂBLE BRANCHÉ"
	m="$m$(accord_ecran)"
	dit "   mesure $i/$N à $(date '+%T') : online=$c ecran=$e ($(sources_ecran))$m"
	[ "$i" = "$N" ] || sleep "$PAS"
done
mesures_systeme "$S/2a-systeme-fin.txt"
{
	echo "-- mesures écran éteint : $eteint sur $N ; online à la fin : $(cable)"
	echo "-- la colonne « ecran » du CSV ci-dessous vient du zmesure-b1lte de l'image (ancienne règle, bl_power) : ne pas la lire"
	section "zmesure-b1lte resume, sur cette mesure de repos"
	ZM_LOG=$S/mesures-repos zmesure-b1lte resume 20m
	section "mesures"
	cat "$S/mesures-repos/mesures.csv"
} 2>&1 | masque >> "$L"
dit "-- S3 : nouveaux processus pendant $DUREE_S3 s, écran éteint ($(date '+%T'))"
releve_s3 "$S/2b-s3-ecran-eteint.txt" "$DUREE_S3"
dit "-- gpa1-6 (MAX77705), sans câble"
releve_gpa1 "$S/2c-gpa1-sans-cable.txt"
rends
dit "== TERMINÉ à $(date '+%T') (écran éteint à $eteint mesures sur $N). Tu peux rallumer l'écran et rebrancher le câble."
