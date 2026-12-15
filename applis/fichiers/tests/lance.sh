#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Fichiers : tests unitaires du modèle, sans écran et sans le cœur.
# Natif (x86-64 dans WSL, ou arm64 dans la racine) : il ne faut que gcc et la
# libc. Moins de dix secondes.
#
#   bash applis/fichiers/tests/lance.sh            tous les tests
#   bash applis/fichiers/tests/lance.sh dossier    un seul
#
# Les binaires vont dans un dossier temporaire hors du dépôt, retiré à la fin.
set -euo pipefail

ici="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$(dirname "$ici")"
T="$(mktemp -d "${TMPDIR:-/tmp}/zf-tests-XXXXXX")"
trap 'rm -rf --one-file-system "${T:?}"' EXIT

CC="${CC:-gcc}"
CFLAGS="-std=c11 -D_GNU_SOURCE -O1 -g -Wall -Wextra -Werror -fsanitize=address,undefined -fno-omit-frame-pointer"

# un test = tests/test-<nom>.c, lié à tous les zf-*.c du modèle
modele=()
for f in "$src"/zf-*.c; do modele+=("$f"); done
# la corbeille commune (shell 3) et ce dont elle dépend (zc-util, shell 6) : libc seulement
modele+=("$src/../commun/zc-corbeille.c" "$src/../commun/zc-util.c")

tests=("$@")
if [ "${#tests[@]}" -eq 0 ]; then
	for f in "$ici"/test-*.c; do
		n="$(basename "$f" .c)"
		[ "$n" = test-vue ] && continue	# demande le cœur : passé par le Makefile (check-fichiers)
		tests+=("${n#test-}")
	done
fi

echecs=0
for n in "${tests[@]}"; do
	# shellcheck disable=SC2086
	"$CC" $CFLAGS -I"$src" -I"$src/../commun" -o "$T/test-$n" "$ici/test-$n.c" "${modele[@]}" -lpthread
	if ! TMPDIR="$T" "$T/test-$n"; then echecs=$((echecs + 1)); fi
done

if [ "$echecs" -ne 0 ]; then
	echo "ÉCHEC : $echecs test(s) en échec"
	exit 1
fi
echo "Fichiers : tous les tests passent (${#tests[@]})"
