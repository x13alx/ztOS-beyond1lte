#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : ses essais sous les analyseurs, sur le modèle du banc du
# shell 6 (applis/commun/tests/tsan.sh) : AddressSanitizer et
# UndefinedBehaviorSanitizer, puis ThreadSanitizer. Chaque passe est construite
# à part (dossier de construction du banc suivi de « -asan » ou « -tsan »),
# sans toucher à la construction ordinaire. Dans WSL, depuis la racine :
#   bash applis/galerie/tests/analyseurs.sh [asan|tsan|tout]
# tsan.supp (shell 6) fait taire les bibliothèques non instrumentées (glib,
# pango, cairo…) ; libmpv et gdk-pixbuf, non instrumentées non plus, sont
# ajoutées par galerie-tsan.supp. Une alerte restante passe par notre code.
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$RACINE" || exit 2
QUOI=${1:-tout}
BASE="$(dirname "$(scripts/banc-natif.sh sorties)")"
COMMUNS=$(cd applis && ls commun/*.c commun/*/*.c | grep -v '^commun/tests/\|^commun/test/' | tr '\n' ' ')
# test-defilement : les textures remplies sur le fil de la boucle pendant que
# le fil de travail décode (GPU simulé), lancé ici avec GALERIE_DEFILEMENT=1
ESSAIS="test-donnees test-ecran test-defilement test-retours"
export GALERIE_DEFILEMENT=1
# (les limites de temps des essais sont dites, pas comptées, sous analyseur)
export GALERIE_ANALYSEUR=1
mauvais=0

passe() {	# nom, drapeaux, motif d'alerte
	local nom=$1 drapeaux=$2 motif=$3
	local O="$BASE-$nom" J
	J=$(mktemp -d)
	for t in $ESSAIS; do
		if ! scripts/banc-natif.sh applis "O=$O" "CFLAGS=-O1 -g $drapeaux -fno-omit-frame-pointer" \
				"SRC_COMMUN=$COMMUNS" "$O/galerie/tests/$t" > "$J/construire.log" 2>&1; then
			tail -20 "$J/construire.log"
			exit 1
		fi
		( cd applis && ZC_TEST_SORTIE="$J" "$RACINE/scripts/banc-natif.sh" lancer setarch -R \
			sh outils/lancer-test.sh "$O" "$O/galerie/tests/$t" ) > "$J/$t.log" 2>&1
		local code=$? alertes
		alertes=$(grep -c "$motif" "$J/$t.log")
		echo "$nom $t : code $code, $alertes alerte(s) ; $(grep -hE "REUSSI|ECHEC|contrôles" "$J/$t.log" | tail -1)"
		if [ "$code" != 0 ] || [ "$alertes" != 0 ]; then
			mauvais=1
			grep -m3 -A12 "$motif" "$J/$t.log" | sed "s|$RACINE/||" | head -60
			echo "  journal : $J/$t.log"
		fi
	done
}

if [ "$QUOI" = asan ] || [ "$QUOI" = tout ]; then
	# fuites : glib, pango et fontconfig gardent des caches jusqu'à la fin ;
	# les fuites ne sont pas comptées, les accès faux et l'UB le sont
	export ASAN_OPTIONS="detect_leaks=0 abort_on_error=0 halt_on_error=0"
	export UBSAN_OPTIONS="print_stacktrace=1 halt_on_error=0"
	passe asan "-fsanitize=address,undefined" "ERROR: AddressSanitizer\|runtime error"
fi
if [ "$QUOI" = tsan ] || [ "$QUOI" = tout ]; then
	cat applis/commun/tests/tsan.supp applis/galerie/tests/galerie-tsan.supp > "$BASE-tsan.supp" 2>/dev/null
	export TSAN_OPTIONS="suppressions=$BASE-tsan.supp halt_on_error=0 second_deadlock_stack=1 report_signal_unsafe=0"
	passe tsan "-fsanitize=thread" "WARNING: ThreadSanitizer"
fi
[ "$mauvais" = 0 ] && echo "ANALYSEURS CONFORMES" || echo "ANALYSEURS : à regarder"
exit "$mauvais"
