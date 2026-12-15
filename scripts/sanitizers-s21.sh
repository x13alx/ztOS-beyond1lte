#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 21 : la bibliothèque de téléphonie (zct) et les applis du
# shell 21 (Contacts, Téléphone, PIN, zct-google) sous AddressSanitizer +
# UndefinedBehaviorSanitizer, puis sous ThreadSanitizer. Chaque passage est
# construit dans un dossier à lui (celui du banc suivi de « -asan » ou
# « -tsan »), comme applis/commun/tests/tsan.sh du shell 6 : la construction
# ordinaire n'est pas touchée. Dans WSL, depuis la racine du dépôt :
#   bash scripts/sanitizers-s21.sh [asan|tsan]     (les deux par défaut)
# Dernière ligne : « == N OK, N KO ». Long (deux constructions complètes) :
# pas un essai rapide.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$RACINE" || exit 2
BASE="$(dirname "$(scripts/banc-natif.sh sorties)")"
BANC="${BANC_NATIF:-$HOME/banc-natif}"	# le test tourne dans un dossier personnel vide : le banc reste celui-ci
TESTS="commun/telephonie/tests/test-zct contacts/tests/test-contacts telephone/tests/test-telephone pin/tests/test-ecran-pin"
JOURNAL=$(mktemp -d)
ok=0
ko=0
passer() {	# NOM CFLAGS OPTIONS
	local nom=$1 cflags=$2 O="$BASE-$1"
	export ASAN_OPTIONS="detect_leaks=1:abort_on_error=0:halt_on_error=0"
	export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=0"
	export TSAN_OPTIONS="suppressions=$RACINE/applis/commun/tests/tsan.supp halt_on_error=0 report_signal_unsafe=0"
	export LSAN_OPTIONS="suppressions=$RACINE/scripts/sanitizers-s21.supp"
	for t in $TESTS; do
		if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=$cflags" "$O/$t" > "$JOURNAL/$nom-construire.log" 2>&1; then
			tail -15 "$JOURNAL/$nom-construire.log"
			echo "KO $nom : $t ne se construit pas"
			ko=$((ko + 1))
			continue
		fi
		local maison
		maison=$(mktemp -d)
		mkdir -p "$maison/.config/ztmetro"
		echo "language = fr" > "$maison/.config/ztmetro/config"
		( cd "$maison" && env -u XDG_DATA_HOME -u XDG_CONFIG_HOME -u WAYLAND_DISPLAY HOME="$maison" BANC_NATIF="$BANC" \
			ZC_TEST_SORTIE="$maison" "$RACINE/scripts/banc-natif.sh" lancer setarch -R "$O/$t" ) \
			> "$JOURNAL/$nom-$(basename "$t").log" 2>&1
		local code=$?
		local alertes
		alertes=$(grep -cE "ERROR: AddressSanitizer|ERROR: LeakSanitizer|runtime error:|WARNING: ThreadSanitizer" \
			"$JOURNAL/$nom-$(basename "$t").log")
		if [ "$code" = 0 ] && [ "$alertes" = 0 ]; then
			ok=$((ok + 1))
			echo "OK $nom : $(basename "$t") (code 0, aucune alerte)"
		else
			ko=$((ko + 1))
			echo "KO $nom : $(basename "$t") (code $code, $alertes alerte(s)) ; journal $JOURNAL/$nom-$(basename "$t").log"
			grep -m3 -E "ERROR: |runtime error:|WARNING: ThreadSanitizer|SUMMARY" "$JOURNAL/$nom-$(basename "$t").log"
		fi
		rm -rf "${maison:?}"
	done
}
quoi=${1:-tout}
if [ "$quoi" = tout ] || [ "$quoi" = asan ]; then
	passer asan "-O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined"
fi
if [ "$quoi" = tout ] || [ "$quoi" = tsan ]; then
	passer tsan "-O1 -g -fsanitize=thread -fno-omit-frame-pointer"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
