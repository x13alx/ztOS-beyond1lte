#!/bin/bash
# etape1-cable.sh : séance de relevés 052-2, étape 1, câble branché (console
# série). Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-12. Lancé par le collage, après « sudo -v » tapé à la main :
#   sudo -n bash /home/metro/releve-052-2/etape1-cable.sh
# LECTURE SEULE (règle 1) ; les gardes sont dans commun.sh. Durée : 1 min 15 s
# environ (dont 60 s pour S3). Les relevés vont dans /home/metro/releve-052-2/sortie/1*.txt,
# puis sont affichés pour le journal de PuTTY.
. "$(dirname "$0")/commun.sh"
DUREE_S3=${SEANCE_DUREE_S3:-60}

echo "== étape 1 (câble branché) : lecture seule ; durée attendue : 1 min 15 s environ"
echo "   Ne touche pas le téléphone jusqu'à « FIN DE L'ÉTAPE 1 » (écran allumé, sans activité)."
[ "$(cable)" = 1 ] || echo "AVERTISSEMENT : le chargeur ne voit pas d'entrée valide (online = $(cable))"
{
	section "1.0 contexte"
	date '+%F %T %Z'
	uname -r
	uname -v
	grep -E '^(VERSION|ZTOS_KERNEL)=' /etc/os-release
	echo "zbatt : online=$(cable) capacity=$(cat /run/zbatt/capacity 2>/dev/null) status=$(cat /run/zbatt/status 2>/dev/null)"
	echo "ecran=$(ecran) ($(sources_ecran))"
	echo "devmem : ${VRAI_DEVMEM:-ABSENT} ; python3 : $(command -v python3 || echo ABSENT) ; zmesure-b1lte : $(command -v zmesure-b1lte || echo ABSENT)"
	echo "paquet : $(cd "$D" && sha256sum tiers/releve-bt-complement-b1lte.sh s3-processus.py | tr '\n' ' ')"
} 2>&1 | masque > "$S/1.0-contexte.txt"

echo "-- a. Bluetooth : releve-bt-complement-b1lte (quelques secondes)"
releve_bt "$S/1a-bt-complement.txt"
echo "-- b. gpa1-6 (MAX77705), câble branché : 5 lectures à 1 s"
releve_gpa1 "$S/1b-gpa1-cable.txt"
echo "-- c. S3 : nouveaux processus pendant $DUREE_S3 s, écran allumé ($(date '+%T'))"
releve_s3 "$S/1c-s3-ecran-allume.txt" "$DUREE_S3"
mesures_systeme "$S/1d-systeme-cable.txt"

rends
echo
echo "================ SORTIE DE L'ÉTAPE 1 ================"
for f in "$S"/1*.txt; do echo; echo "################ ${f##*/}"; cat "$f"; done
echo
echo "================ FIN DE L'ÉTAPE 1 ($(date '+%T')) ================"
echo "Suite : débrancher le câble, puis sur le téléphone : sudo bash /home/metro/releve-052-2/repos.sh"
