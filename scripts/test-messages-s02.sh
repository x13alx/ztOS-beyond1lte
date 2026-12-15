#!/bin/bash
# test-messages-s02.sh : l'appli Messages (applis/messages, shell 2 de la 0.6)
# compilée et essayée sur le banc natif du shell 3 (scripts/banc-natif.sh),
# sans écran ni modem : base d'exemple jetable, faux tube. Dernière ligne :
# « == N OK, N KO », pour scripts/tests-rapides.sh. Dans WSL, sans root, 5 s.
# Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
# commun/test/ (un essai du shell 16 rangé hors de commun/tests/) ne compile
# pas dans libzc.a sur 06-integration (ZBT_DELAI_SERVICES_MS n'est que dans
# bt.c) : écarté ici comme le Makefile écarte commun/tests/, pour que cet
# essai ne juge que Messages (signalé aux shells 16 et 3, fichier « prêt »).
sc=$(cd "$SRC/applis" && ls commun/*.c commun/*/*.c | grep -v -e '^commun/tests/' -e '^commun/test/' | tr '\n' ' ')
sortie=$(bash "$SRC/scripts/banc-natif.sh" applis messages check-messages SRC_COMMUN="$sc" 2>&1)
rc=$?
printf '%s\n' "$sortie" | grep -E '^(OK|KO) '
bilan=$(printf '%s\n' "$sortie" | grep -E '^== [0-9]+ OK, [0-9]+ KO$' | awk '{ o += $2; k += $4 } END { if (NR) printf "== %d OK, %d KO\n", o, k }')
if [ -z "$bilan" ]; then
	printf '%s\n' "$sortie" | tail -n 20
	echo "== 0 OK, 1 KO"
	exit 1
fi
echo "$bilan"
[ "$rc" = 0 ]
