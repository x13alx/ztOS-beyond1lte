#!/bin/bash
# revue-s21.sh : le banc de la revue croisée du shell 2 sur la bibliothèque de
# téléphonie du shell 21 (scripts/revue/revue-s21.c). Il compile la
# bibliothèque telle qu'elle est (banc natif du shell 3), s'y lie, et liste
# les défauts encore là (« DEFAUT ») et les points sains (« OK »). Ce n'est pas
# un essai rapide : tant que le shell 21 n'a pas corrigé, il montre des
# défauts. Dans WSL, sans root. Écrit pour ztOS beyond1lte, 2026-12-14.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
cd "$SRC/applis" || exit 1
sc=$(ls commun/*.c commun/*/*.c | grep -v -e '^commun/tests/' -e '^commun/test/' | tr '\n' ' ')
bash "$SRC/scripts/banc-natif.sh" applis "SRC_COMMUN=$sc" all >/dev/null 2>&1 ||
	bash "$SRC/scripts/banc-natif.sh" applis SRC_COMMUN="$sc" all 2>&1 | tail -5
eval "$(bash "$SRC/scripts/banc-natif.sh" env)"
O=$(ls -td "$HOME"/banc-natif/construit/*/ | head -n 1)
T=$(mktemp -d)
gcc -O1 -g -std=gnu11 -Wall -Wno-unused-parameter -I commun -I commun/telephonie \
	"$SRC/scripts/revue/revue-s21.c" "$O/libzc.a" $(pkg-config --libs sqlite3) -lm -lpthread -o "$T/revue" 2>&1 | grep -v "^$" | head -20
"$T/revue"
rm -rf "${T:?}"
