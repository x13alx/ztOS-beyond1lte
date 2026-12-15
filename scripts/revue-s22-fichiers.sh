#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Revue croisée du shell 22 par le shell 24 (vague 2) : compile les pièces
# d'opérations et de chemins de applis/fichiers/ et la corbeille commune
# (applis/commun/zc-corbeille.c), sans les modifier, avec
# scripts/revue-s22-fichiers.c, et joue les scénarios de la revue dans un
# dossier personnel temporaire. Quelques secondes, dans WSL, sans root.
#
#   scripts/revue-s22-fichiers.sh [ARBRE]
#
# ARBRE : un dossier qui contient applis/ (défaut : ce dépôt). Pour relire la
# branche du shell 22 sans toucher au worktree, depuis Git Bash :
#   git archive origin/06-s22-fichiers applis | tar -x -C <dossier>
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -euo pipefail
ICI=$(cd "$(dirname "$0")/.." && pwd)
A=$(cd "${1:-$ICI}" && pwd)
F=$A/applis/fichiers C=$A/applis/commun
T=$(mktemp -d)
# zc-util.c (chemins XDG) sans le cœur : sa partie qui traduit est ailleurs
gcc -std=gnu11 -O1 -g -Wall -Wno-unused-result -D_GNU_SOURCE -I"$F" -I"$C" -o "$T/revue" \
	"$ICI/scripts/revue-s22-fichiers.c" "$F"/zf-ops.c "$F"/zf-chemin.c "$F"/zf-supprime.c "$F"/zf-texte.c \
	"$C/zc-corbeille.c" "$C/zc-util.c" -lpthread
r=0
"$T/revue" "$T" || r=$?
rm -rf --one-file-system "${T:?}"
exit "$r"
