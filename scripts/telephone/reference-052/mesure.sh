#!/bin/bash
# mesure.sh : relevé de référence, étape 2, CÂBLE DÉBRANCHÉ : écran allumé,
# puis écran éteint. Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-12. Lancé à la main depuis le terminal du téléphone :
#   sudo bash /home/metro/reference-052/mesure.sh
# LECTURE SEULE (règle 1) ; gardes dans commun.sh. Journal :
# /home/metro/reference-052/sortie/2-mesure.txt (relu à l'étape 3).
# Déroulé, 23 min environ (28 min au plus) :
#   A. écran ALLUMÉ (le terminal reste affiché, on ne touche à rien) :
#      60 s de pose, puis 20 échantillons à 30 s (10 min) ;
#   « ÉTEINS L'ÉCRAN MAINTENANT » (l'heure est annoncée au départ) : attente
#      de l'écran éteint, 5 min au plus (sinon ARRÊT, la phase A est gardée) ;
#   B. écran ÉTEINT : 60 s de pose, puis 20 échantillons à 30 s (10 min) ;
#   C. mémoire au repos, écran éteint (quelques secondes).
# Chaque phase : processeur occupé, créations de processus par seconde (sans
# celles du script), changements de contexte, interruptions, courant moyen de
# la batterie, niveau, températures. L'écran est lu comme dans la séance 052-2
# (connecteur DSI, sinon dpms, sinon screen=), et chaque échantillon le porte.
# Le terminal peut se fermer ou l'écran s'éteindre : le relevé continue
# (SIGHUP ignoré, tout est écrit dans le fichier).
. "$(dirname "$0")/commun.sh"
trap '' HUP
ATTENTE_ECRAN=${SEANCE_ATTENTE_ECRAN:-300}
L=$S/2-mesure.txt
dit() { echo "$*" >> "$L"; echo "$*" 2>/dev/null; return 0; }

if [ "$(cable)" != 0 ]; then
	echo "ARRÊT : le chargeur voit encore une entrée (online = $(cable)). Débranche le câble, attends 5 s, puis relance."
	exit 1
fi
if [ "$(ecran)" != 1 ]; then
	echo "ARRÊT : l'écran n'est pas vu allumé (ecran=$(ecran) ; $(sources_ecran)). Rallume-le, puis relance."
	exit 1
fi
: > "$L"; : > "$S/resume.txt"
# fin de la phase A : pose, échantillons, plus 30 s pour zmesure-b1lte et les
# lectures (un appui un peu tôt ne fait qu'un ou deux échantillons « éteint »)
fa=$((POSE + PAS * N + 30))
dit "== étape 2 (câble débranché), début $(date '+%F %T')"
dit "Phase A, écran ALLUMÉ : ne touche plus le téléphone, laisse ce terminal affiché."
dit ">>> À $(date -d "+$fa sec" '+%H:%M') : ÉTEINS L'ÉCRAN (appui court sur le bouton marche). <<<"
dit "    (tu as jusqu'à $(date -d "+$((fa + ATTENTE_ECRAN)) sec" '+%H:%M') ; fin du relevé vers $(date -d "+$((fa + 60 + POSE + PAS * N + 30)) sec" '+%H:%M'))"
dit "-- départ : ecran=$(ecran) $(sources_ecran)$(accord_ecran)"

phase A-ecran-allume 1
dit "-- phase A finie à $(date '+%T') : écran allumé à $PHASE_BON échantillons sur $N"
[ "$PHASE_BON" -ge $((N * 9 / 10)) ] || dit "   <<< PHASE A INCOMPLÈTE : l'écran ne l'était pas tout le temps (voir A-ecran-allume.txt)"

dit ""
dit ">>> ÉTEINS L'ÉCRAN MAINTENANT (appui court sur le bouton marche), puis ne touche plus à rien. <<<"
e=$(ecran) t=0
while [ "$e" != 0 ] && [ "$t" -lt "$ATTENTE_ECRAN" ]; do sleep 2; t=$((t + 2)); e=$(ecran); done
if [ "$e" != 0 ]; then
	dit "ARRÊT : écran pas vu éteint (ecran=$e ; $(sources_ecran)) après $ATTENTE_ECRAN s : phase B non faite (phase A gardée)."
	dit "Recopie cette ligne pour Claude ; l'étape 3 rapporte quand même la phase A."
	rends
	exit 1
fi
dit "-- écran éteint après $t s ($(date '+%T') ; $(sources_ecran)$(accord_ecran))"
phase B-ecran-eteint 0
dit "-- phase B finie à $(date '+%T') : écran éteint à $PHASE_BON échantillons sur $N"
[ "$PHASE_BON" -ge $((N * 9 / 10)) ] || dit "   <<< PHASE B INCOMPLÈTE : l'écran s'est rallumé (voir B-ecran-eteint.txt)"
dit "-- C. mémoire au repos, écran éteint"
releve_memoire "$S/2c-memoire-repos.txt"
{ echo; echo "######## résumé"; cat "$S/resume.txt"; } >> "$L"
rends
dit "== TERMINÉ à $(date '+%T'). Tu peux rallumer l'écran et rebrancher le câble."
