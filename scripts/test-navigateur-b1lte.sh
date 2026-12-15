#!/bin/bash
# test-navigateur-b1lte : les essais du Navigateur (applis/navigateur, ztOS
# 0.6, shell 26) au banc natif x86-64 : adresses, onglets, base, pages
# rendues avec le moteur factice. Sans root, sans téléphone. La première fois,
# le cœur et commun/ sont compilés (une minute) ; ensuite quelques secondes.
# Écrit pour ztOS beyond1lte, 2026-12-14.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
sortie=$("$SRC/scripts/banc-natif.sh" applis navigateur check-navigateur 2>&1)
code=$?
echo "$sortie" | grep -E '^(OK|KO) |^== |warning|error' || true
ok=$(echo "$sortie" | grep -c '^OK ')
ko=$(echo "$sortie" | grep -c '^KO ')
[ "$code" = 0 ] || ko=$((ko + 1))
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
