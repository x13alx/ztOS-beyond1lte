#!/bin/bash
# etape1-cable.sh : relevé de référence, étape 1, câble branché (console
# série). Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-12. Lancé par le collage, après « sudo -v » tapé à la main :
#   sudo -n bash /home/metro/reference-052/etape1-cable.sh
# LECTURE SEULE (règle 1) ; les gardes sont dans commun.sh. Durée : 20 à 40 s
# (plus l'attente de la fin du démarrage, 5 min au plus, si le téléphone vient
# de démarrer). Relève le contexte, la durée de ce démarrage et la mémoire,
# puis les affiche pour le journal de PuTTY.
. "$(dirname "$0")/commun.sh"

echo "== étape 1 (câble branché) : lecture seule ; 20 à 40 s"
echo "   Ne touche pas le téléphone jusqu'à « FIN DE L'ÉTAPE 1 »."
[ "$(cable)" = 1 ] || echo "AVERTISSEMENT : le chargeur ne voit pas d'entrée valide (online = $(cable))"
etat=$(timeout "${SEANCE_ATTENTE_DEMARRAGE:-300}" systemctl is-system-running --wait 2>&1)
echo "   fin du démarrage : $etat"
{ contexte; echo "is-system-running : $etat"; } 2>&1 | masque > "$S/1.0-contexte.txt"
echo "-- a. durée du démarrage (journal, systemd-analyze)"
releve_demarrage "$S/1a-demarrage.txt"
echo "-- b. mémoire (câble branché, écran allumé)"
releve_memoire "$S/1b-memoire.txt"

rends
echo
echo "================ SORTIE DE L'ÉTAPE 1 ================"
for f in "$S"/1*.txt; do echo; echo "################ ${f##*/}"; cat "$f"; done
echo
echo "================ FIN DE L'ÉTAPE 1 ($(date '+%T')) ================"
echo "Suite : débrancher le câble, puis sur le téléphone : sudo bash /home/metro/reference-052/mesure.sh"
