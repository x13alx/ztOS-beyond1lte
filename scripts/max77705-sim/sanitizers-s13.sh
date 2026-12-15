#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14, ztOS 0.6
#
# sanitizers-s13 : les bancs C du shell 13 sous AddressSanitizer et
# UndefinedBehaviorSanitizer (suite 1, « pour tous » ; même méthode que
# applis/commun/tests/asan.sh du shell 6). Un gcc enveloppe, placé devant dans
# le PATH, ajoute les options à chaque compilation et édition de liens ; les
# essais eux-mêmes ne changent pas. Dans WSL, depuis la racine du dépôt :
#   bash scripts/max77705-sim/sanitizers-s13.sh
# Code 0 : chaque essai sans KO et aucun rapport des sanitizers.
#
# ThreadSanitizer : sans objet ici. Nos bancs n'ont qu'un fil (les
# interruptions et les travaux du noyau sont joués l'un après l'autre par le
# banc) ; le verrouillage des pilotes est vérifié par lecture et par les
# scénarios, pas par des fils concurrents.
set -u
ICI=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ICI" || exit 2
W=$(mktemp -d)
trap 'rm -rf "${W:?}"' EXIT
VRAI=$(command -v gcc) || { echo "gcc introuvable"; exit 2; }
printf '#!/bin/sh\nexec %s "$@" -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined\n' "$VRAI" > "$W/gcc"
chmod +x "$W/gcc"
export ASAN_OPTIONS="detect_leaks=0:abort_on_error=0:halt_on_error=1"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1"

ko=0
# contre-épreuve : l'enveloppe instrumente vraiment (une lecture hors limites
# doit donner un rapport, sinon un vert ne prouverait rien)
printf 'int main(int c, char **v) { int t[4] = {0}; (void)v; return t[c + 3]; }\n' > "$W/hors.c"
PATH="$W:$PATH" gcc -o "$W/hors" "$W/hors.c" 2> /dev/null && "$W/hors" > "$W/hors.log" 2>&1
if grep -q -E "ERROR: AddressSanitizer|runtime error:" "$W/hors.log"; then echo "contre-épreuve : lecture hors limites vue (UBSan l'arrête avant ASan)"
else echo "contre-épreuve : les sanitizers ne voient rien, l'enveloppe ne marche pas"; exit 2; fi
for t in test-chargeur-b1lte test-prise-b1lte test-sondes-b1lte test-topsys-b1lte test-sim-decon2 test-sim-dp-d3 test-sim-phy-usb; do
	PATH="$W:$PATH" bash "scripts/$t.sh" > "$W/$t.log" 2>&1; c=$?
	r=$(grep -c -E "ERROR: AddressSanitizer|runtime error:" "$W/$t.log")
	d=$(grep -E "== [0-9]+ OK|: [0-9]+ OK, [0-9]+ KO|BILAN : " "$W/$t.log" | tail -n 1)
	echo "$t : code $c, $r rapport(s) ; ${d:-?}"
	if [ "$c" != 0 ] || [ "$r" != 0 ]; then
		grep -E -A8 "ERROR: AddressSanitizer|runtime error:|^KO" "$W/$t.log" | head -30
		ko=$((ko + 1))
	fi
done
echo "== $((7 - ko)) OK, $ko KO"
[ "$ko" = 0 ]
