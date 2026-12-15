#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 21, lot 7 : banc de la synchronisation Google des contacts
# vers la base de téléphonie. Compile l'outil zct-google sur le banc natif
# (scripts/banc-natif.sh), puis lance applis/zct-google/tests/test_synchro.py
# contre un faux serveur Google sur 127.0.0.1. Aucun réseau, aucun compte.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
ICI="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ICI" || exit 1
sortie=$(scripts/banc-natif.sh applis zct-google 2>&1)
outil=$(find "${BANC_NATIF:-$HOME/banc-natif}/construit" -path '*/bin/zct-google' -newer applis/zct-google/outil.c 2>/dev/null | head -n 1)
[ -n "$outil" ] || outil=$(find "${BANC_NATIF:-$HOME/banc-natif}/construit" -path '*/bin/zct-google' 2>/dev/null | head -n 1)
if [ -z "$outil" ]; then
	echo "$sortie" | tail -5
	echo "KO zct-google pas compilé"
	echo "== 0 OK, 1 KO"
	exit 1
fi

resultat=$(ZCT_GOOGLE_OUTIL="$outil" scripts/banc-natif.sh lancer python3 -I applis/zct-google/tests/test_synchro.py 2>&1)
echo "$resultat" | tail -4
n=$(echo "$resultat" | sed -n 's/^Ran \([0-9]*\) test.*/\1/p')
if echo "$resultat" | grep -q '^OK'; then
	echo "== ${n:-0} OK, 0 KO"
	exit 0
fi
k=$(( $(echo "$resultat" | sed -n 's/.*failures=\([0-9]*\).*/\1/p' | head -n 1 | grep . || echo 0) + $(echo "$resultat" | sed -n 's/.*errors=\([0-9]*\).*/\1/p' | head -n 1 | grep . || echo 0) ))
[ "$k" -gt 0 ] || k=1
echo "== $(( ${n:-0} - ${k:-1} )) OK, ${k:-1} KO"
exit 1
