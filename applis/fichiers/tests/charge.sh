#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : essai de charge de Fichiers (tests/charge.c), à la
# main, pas à chaque passage : 20 000 entrées, puis 5 Go factices copiés,
# annulés vers 40 %, repris. Natif, optimisé (-O2), sans sanitizer (on
# mesure). Environ une minute ; demande 10 Go libres sous $CHARGE_DIR
# (défaut : le dossier personnel ; pas /tmp, souvent en mémoire).
#   bash applis/fichiers/tests/charge.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -euo pipefail
ici=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src=$(cd "$ici/.." && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/zf-charge.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
modele=("$src"/zf-*.c "$src/../commun/zc-corbeille.c" "$src/../commun/zc-util.c")
gcc -std=c11 -D_GNU_SOURCE -O2 -g -Wall -I"$src" -I"$src/../commun" -o "$T/charge" "$ici/charge.c" "${modele[@]}" -lpthread
/usr/bin/time -v "$T/charge" 2> "$T/temps" || true
grep -E "Maximum resident|Elapsed" "$T/temps" | sed 's/^\t*/MESURE /'
