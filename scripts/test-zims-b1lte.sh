#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Enveloppe pour les essais rapides : téléphonie de zmodemd à vide (0.6 ;
# scripts/test-zims.py et test-zims-appels.py, dans WSL). Une seule ligne
# « == N OK, N KO » à la fin : la somme des deux (tests-rapides.sh ne lit
# que la dernière).
set -uo pipefail
ici="$(dirname "${BASH_SOURCE[0]}")"
ok=0
ko=0
for t in test-zims.py test-zims-appels.py; do
	sortie=$(python3 -I "$ici/$t" 2>&1)
	code=$?
	printf '%s\n' "$sortie" | sed 's/^== /   == /'
	l=$(printf '%s\n' "$sortie" | grep -E '^== [0-9]+ OK, [0-9]+ KO$' | tail -n 1)
	if [ -z "$l" ] || [ "$code" -ne 0 ] && [ "${l#*, }" = "0 KO" ]; then
		echo "KO $t : fin anormale (code $code)"
		ko=$((ko + 1))
	fi
	set -- $l
	ok=$((ok + ${2:-0}))
	ko=$((ko + ${4:-0}))
done
echo "== $ok OK, $ko KO"
[ "$ko" -eq 0 ]
