#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS, applis/commun/tests : tous les essais de commun/ sous AddressSanitizer
# et UndefinedBehaviorSanitizer (suite 1 du shell 6). Construit à part
# (dossier de construction du banc suivi de « -asan »), sans toucher à la
# construction ordinaire. Dans WSL, depuis la racine du dépôt :
#   bash applis/commun/tests/asan.sh
# Code 0 : aucun essai en échec, aucun rapport des sanitizers.
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$RACINE" || exit 2
O="$(dirname "$(scripts/banc-natif.sh sorties)")-asan"
JOURNAL=$(mktemp -d)
# les fuites de la libc, de fontconfig et de pango à la sortie ne nous disent rien
export ASAN_OPTIONS="detect_leaks=0:abort_on_error=0:halt_on_error=0"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=0"
scripts/banc-natif.sh applis "O=$O" \
	"CFLAGS=-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined" \
	check-commun > "$JOURNAL/check.log" 2>&1
code=$?
grep -E "vérifications|REUSSI|ECHEC|ÉCHEC|OK, " "$JOURNAL/check.log" | grep -v "^OK "
rapports=$(grep -c -E "ERROR: AddressSanitizer|runtime error:" "$JOURNAL/check.log")
echo "check-commun sous ASan et UBSan : code $code, $rapports rapport(s)"
if [ "$code" != 0 ] || [ "$rapports" != 0 ]; then
	grep -E -A12 "ERROR: AddressSanitizer|runtime error:" "$JOURNAL/check.log" | head -60
	echo "journal : $JOURNAL/check.log"
	echo "ASAN : à regarder"
	exit 1
fi
rm -rf "${JOURNAL:?}"
echo "ASAN UBSAN CONFORME"
