#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS, applis/appareil/tests : les essais de l'Appareil photo sous
# AddressSanitizer et UndefinedBehaviorSanitizer, puis sous
# ThreadSanitizer (le cache de vignettes travaille sur un autre fil), sur le
# modèle de applis/commun/tests/asan.sh et tsan.sh du shell 6. Construit à
# part (dossiers -asan-appareil et -tsan-appareil), sans toucher à la
# construction ordinaire. Dans WSL, depuis la racine du dépôt :
#   bash applis/appareil/tests/sanitiseurs.sh
# Code 0 : aucun essai en échec, aucun rapport. Fin : « == N OK, N KO ».
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$RACINE" || exit 2
BASE=$(dirname "$(scripts/banc-natif.sh sorties)")
J=$(mktemp -d)
ok=0 ko=0

# 1. ASan + UBSan, l'essai complet
export ASAN_OPTIONS="detect_leaks=0:abort_on_error=0:halt_on_error=0"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=0"
scripts/banc-natif.sh applis "O=$BASE-asan-appareil" \
	"CFLAGS=-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined" \
	check-appareil > "$J/asan.log" 2>&1
code=$?
r=$(grep -c -E "ERROR: AddressSanitizer|runtime error:" "$J/asan.log")
echo "check-appareil sous ASan et UBSan : code $code, $r rapport(s) ; $(grep -E "REUSSI|ECHEC" "$J/asan.log" | tail -1)"
if [ "$code" = 0 ] && [ "$r" = 0 ]; then ok=$((ok + 1)); else
	ko=$((ko + 1)); grep -E -A12 "ERROR: AddressSanitizer|runtime error:|^KO" "$J/asan.log" | head -40; fi

# 2. TSan : l'essai, construit avec -fsanitize=thread, lancé sans ASLR
SUPP=$RACINE/applis/appareil/tests/tsan.supp
export TSAN_OPTIONS="halt_on_error=0 second_deadlock_stack=1 report_signal_unsafe=0 suppressions=$SUPP"
O=$BASE-tsan-appareil
if scripts/banc-natif.sh applis "O=$O" "CFLAGS=-O1 -g -fsanitize=thread -fno-omit-frame-pointer" \
	"$O/appareil/tests/test-appareil" > "$J/tsan-construire.log" 2>&1; then
	( cd "$J" && ZC_TEST_SORTIE="$J" "$RACINE/scripts/banc-natif.sh" lancer setarch -R "$O/appareil/tests/test-appareil" ) \
		> "$J/tsan.log" 2>&1
	code=$?
	a=$(grep -c "WARNING: ThreadSanitizer" "$J/tsan.log")
	echo "test-appareil sous TSan : code $code, $a alerte(s) ; $(grep -E "REUSSI|ECHEC" "$J/tsan.log" | tail -1)"
	if [ "$code" = 0 ] && [ "$a" = 0 ]; then ok=$((ok + 1)); else
		ko=$((ko + 1)); grep -A20 "WARNING: ThreadSanitizer" "$J/tsan.log" | head -40; fi
else
	ko=$((ko + 1)); echo "construction TSan en échec"; tail -20 "$J/tsan-construire.log"
fi
[ "$ko" = 0 ] && rm -rf "${J:?}" || echo "journaux : $J"
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
