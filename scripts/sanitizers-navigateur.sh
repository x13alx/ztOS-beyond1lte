#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# sanitizers-navigateur : les essais du Navigateur (applis/navigateur) sous
# AddressSanitizer + UndefinedBehaviorSanitizer, puis sous ThreadSanitizer,
# au banc natif, chacun construit à part (dossier de construction suivi de
# « -asan » ou « -tsan »), sans toucher à la construction ordinaire. Même
# méthode que applis/commun/tests/asan.sh et tsan.sh du shell 6.
#
#   bash scripts/sanitizers-navigateur.sh     (dans WSL, racine du dépôt)
#
# Code 0 : aucun essai en échec, aucun rapport. Écrit pour ztOS beyond1lte,
# 2026-12-14 (shell 26, suite 1).
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$RACINE" || exit 2
base="$(dirname "$(scripts/banc-natif.sh sorties)")"
JOURNAL=$(mktemp -d)
ko=0

passe() {	# passe NOM DRAPEAUX MOTIF_DE_RAPPORT
	local nom=$1 drapeaux=$2 motif=$3 code rapports
	scripts/banc-natif.sh applis "O=$base-$nom" "CFLAGS=-O1 -g $drapeaux -fno-omit-frame-pointer" \
		check-navigateur > "$JOURNAL/$nom.log" 2>&1
	code=$?
	rapports=$(grep -c -E "$motif" "$JOURNAL/$nom.log")
	grep -E "^== " "$JOURNAL/$nom.log" | sed "s/^/    /"
	echo "check-navigateur sous $nom : code $code, $rapports rapport(s)"
	if [ "$code" != 0 ] || [ "$rapports" != 0 ]; then
		grep -E -A14 "$motif" "$JOURNAL/$nom.log" | head -60
		echo "journal : $JOURNAL/$nom.log"
		ko=$((ko + 1))
	fi
}

# les fuites de la libc, de fontconfig et de pango à la sortie ne disent rien
export ASAN_OPTIONS="detect_leaks=0:abort_on_error=0:halt_on_error=0"
export UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=0"
passe asan "-fsanitize=address,undefined -fno-sanitize-recover=undefined" \
	"ERROR: AddressSanitizer|runtime error:"
# les suppressions du shell 6 (bibliothèques non instrumentées : fontconfig,
# pango, glib) ; TSAN_SUPP pour en donner un autre chemin
supp="${TSAN_SUPP:-$RACINE/applis/commun/tests/tsan.supp}"
export TSAN_OPTIONS="halt_on_error=0$([ -f "$supp" ] && echo ":suppressions=$supp")"
passe tsan "-fsanitize=thread" "WARNING: ThreadSanitizer"

[ "$ko" = 0 ] && rm -rf "${JOURNAL:?}"
echo "== sanitizers du Navigateur : $((2 - ko)) OK, $ko KO"
[ "$ko" = 0 ]
