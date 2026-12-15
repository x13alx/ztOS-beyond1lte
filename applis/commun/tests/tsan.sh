#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS, applis/commun/tests : les essais des pièces qui partagent des données
# entre fils, sous ThreadSanitizer (lot V2-3 du shell 6). Construit à part
# (dossier de construction du banc suivi de « -tsan »), ne touche pas à la
# construction ordinaire. Dans WSL, depuis la racine du dépôt :
#   bash applis/commun/tests/tsan.sh [essais...]
# tsan.supp fait taire les bibliothèques non instrumentées (glib, pango,
# glycin, cairo) ; une alerte restante passe par notre code. Code 0 : rien.
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$RACINE" || exit 2
O="$(dirname "$(scripts/banc-natif.sh sorties)")-tsan"
JOURNAL=$(mktemp -d)
export TSAN_OPTIONS="suppressions=$RACINE/applis/commun/tests/tsan.supp halt_on_error=0 second_deadlock_stack=1 report_signal_unsafe=0"
ESSAIS=${*:-test-concurrence test-travail test-vignettes test-grille test-selection test-roues test-cercles}
mauvais=0
for t in $ESSAIS; do
	if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=-O1 -g -fsanitize=thread -fno-omit-frame-pointer" \
		"$O/commun/tests/$t" > "$JOURNAL/construire.log" 2>&1; then
		tail -20 "$JOURNAL/construire.log"
		exit 1
	fi
	( cd "$JOURNAL" && ZC_TEST_SORTIE="$JOURNAL" "$RACINE/scripts/banc-natif.sh" lancer setarch -R "$O/commun/tests/$t" ) \
		> "$JOURNAL/$t.log" 2>&1
	code=$?
	alertes=$(grep -c "WARNING: ThreadSanitizer" "$JOURNAL/$t.log")
	echo "$t : code $code, $alertes alerte(s) ; $(grep -h "vérifications" "$JOURNAL/$t.log")"
	[ "$code" = 0 ] && [ "$alertes" = 0 ] || { mauvais=1; echo "  journal : $JOURNAL/$t.log"; }
done
[ "$mauvais" = 0 ] && echo "TSAN CONFORME" || echo "TSAN : à regarder"
exit "$mauvais"
