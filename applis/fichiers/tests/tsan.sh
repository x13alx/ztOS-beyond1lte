#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS, shell 22 : les essais de Fichiers et du Store qui ont des fils (fil
# de lecture, recherche, opérations, mesure, instance ; travaux du Store sur
# libflatpak), sous ThreadSanitizer. Même méthode que le banc du shell 6
# (applis/commun/tests/tsan.sh) : construction à part (« -tsan »), sans
# toucher à la construction ordinaire ; ses suppressions (tsan.supp) font
# taire les bibliothèques non instrumentées. Dans WSL, depuis la racine :
#   bash applis/fichiers/tests/tsan.sh [chemin/test ...]
# Code 0 : aucune alerte qui passe par notre code.
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$RACINE" || exit 2
O="$(dirname "$(scripts/banc-natif.sh sorties)")-tsan"
JOURNAL=$(mktemp -d)
# les suppressions du shell 6, plus les miennes (libostree, libflatpak)
cat "$RACINE/applis/commun/tests/tsan.supp" "$RACINE/applis/fichiers/tests/tsan-s22.supp" > "$JOURNAL/tsan.supp"
export TSAN_OPTIONS="suppressions=$JOURNAL/tsan.supp halt_on_error=0 second_deadlock_stack=1 report_signal_unsafe=0"
ESSAIS=${*:-fichiers/tests/test-dossier fichiers/tests/test-listes fichiers/tests/test-ops fichiers/tests/test-instance fichiers/tests/test-vue magasin/tests/test-travaux magasin/tests/test-ecran}
mauvais=0
for t in $ESSAIS; do
	if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=-O1 -g -fsanitize=thread -fno-omit-frame-pointer" \
		"$O/$t" > "$JOURNAL/construire.log" 2>&1; then
		tail -20 "$JOURNAL/construire.log"
		exit 1
	fi
	n=$(basename "$t")
	# Store : libostree (non instrumentée) relâche ses GRecMutex de glib
	# d'une manière que TSan prend pour une faute, et aucune suppression
	# ne prend ce rapport-là. Pour ces essais seulement : plus de rapport de
	# mauvais usage de mutex ; les courses de données restent toutes vues.
	opts=$TSAN_OPTIONS
	case $t in magasin/*) opts="$opts report_mutex_bugs=0" ;; esac
	( export TSAN_OPTIONS="$opts"; cd "$JOURNAL" && ZC_TEST_SORTIE="$JOURNAL" "$RACINE/scripts/banc-natif.sh" lancer setarch -R \
		sh "$RACINE/applis/outils/lancer-test.sh" "$O" "$O/$t" ) > "$JOURNAL/$n.log" 2>&1
	code=$?
	alertes=$(grep -c "WARNING: ThreadSanitizer" "$JOURNAL/$n.log")
	echo "$n : code $code, $alertes alerte(s) ; $(grep -hE "contrôles|vérifications" "$JOURNAL/$n.log" | tail -1)"
	[ "$code" = 0 ] && [ "$alertes" = 0 ] || { mauvais=1; echo "  journal : $JOURNAL/$n.log"; }
done
[ "$mauvais" = 0 ] && echo "TSAN CONFORME" || echo "TSAN : à regarder"
exit "$mauvais"
