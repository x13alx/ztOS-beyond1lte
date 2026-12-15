#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 : les essais de mon code C (cœur corrigé 0300 à 0309 et
# pièces de applis/commun écrites par le shell 3, appli modèle) sous ASan et
# UBSan, puis sous ThreadSanitizer (applis/commun/tests/tsan.sh, banc du
# shell 6). Constructions à part (dossier du banc suivi de « -asan » ou
# « -tsan ») : la construction ordinaire n'est pas touchée. Dans WSL, depuis
# la racine du dépôt : bash scripts/sanitizers-s03.sh
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$RACINE" || exit 2
export BANC_NATIF=${BANC_NATIF:-$HOME/banc-natif}
ESSAIS="commun/tests/test-coeur commun/tests/test-corbeille commun/tests/test-forme commun/tests/test-socle modele/tests/test-modele"
S=$(scripts/banc-natif.sh sorties | tail -1)
O="$(dirname "$S")-asan"
mauvais=0

# ---- ASan et UBSan ----
F="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer"
cibles=""
for t in $ESSAIS; do cibles="$cibles $O/$t"; done
# shellcheck disable=SC2086
if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=$F" $cibles > "$O.construire.log" 2>&1; then
	tail -20 "$O.construire.log"
	echo "ASAN : construction ratée"
	exit 1
fi
for t in $ESSAIS; do
	j="$O/$(basename "$t").log"
	LSAN_OPTIONS="suppressions=$RACINE/scripts/lsan-s03.supp:print_suppressions=0" \
	ASAN_OPTIONS=detect_leaks=1:abort_on_error=0 UBSAN_OPTIONS=print_stacktrace=1 \
		scripts/banc-natif.sh lancer bash applis/outils/lancer-test.sh "$O" "$O/$t" > "$j" 2>&1
	code=$?
	alertes=$(grep -cE "ERROR: AddressSanitizer|ERROR: LeakSanitizer|runtime error:" "$j")
	echo "asan $(basename "$t") : code $code, $alertes alerte(s) ; $(grep -hE '^(REUSSI|ECHEC) ' "$j")"
	[ "$code" = 0 ] && [ "$alertes" = 0 ] || { mauvais=1; echo "  journal : $j"; }
done

# ---- ThreadSanitizer (le banc du shell 6) ----
# (pas test-socle ni test-modele : tsan.sh les lance hors de lancer-test.sh,
# sans la configuration de langue qu'ils vérifient)
if bash applis/commun/tests/tsan.sh test-coeur test-corbeille test-forme; then
	:
else
	mauvais=1
fi
[ "$mauvais" = 0 ] && echo "SANITIZERS CONFORMES" || echo "SANITIZERS : à regarder"
exit "$mauvais"
