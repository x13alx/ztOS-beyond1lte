#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS : cas de banc de la revue croisée de la Galerie (shell 25) par le
# shell 6. Prend les sources de la Galerie sur sa branche (sans rien y
# changer), les compile avec revue-s25.c sous ASan et UBSan, et lance les
# cas. Depuis la racine du dépôt : bash applis/commun/tests/revue-s25.sh [branche | dossier]
# (un dossier : les sources de la Galerie déjà extraites, quand git ne lit
# pas le dépôt, par exemple un worktree Windows vu de WSL).
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
BRANCHE=${1:-origin/06-s25-galerie}
T=$(mktemp -d)
cd "$RACINE" || exit 2
for f in gal.h gal-exif.c gal-format.c gal-temps.c gal-nettoyer.c gal-retouche.c; do
	if [ -d "$BRANCHE" ]; then
		cp "$BRANCHE/$f" "$T/$f" || exit 2
	else
		git show "$BRANCHE:applis/galerie/$f" > "$T/$f" || exit 2
	fi
done
cp applis/commun/tests/revue-s25.c "$T/"
eval "$(scripts/banc-natif.sh env)"
echo "sources : $BRANCHE"
cc -std=c11 -g -O1 -fsanitize=address,undefined -fsanitize-recover=all -fno-sanitize=float-cast-overflow -fsanitize=float-cast-overflow -I"$T" \
	$(pkg-config --cflags gdk-pixbuf-2.0 sqlite3) \
	"$T"/revue-s25.c "$T"/gal-exif.c "$T"/gal-format.c "$T"/gal-temps.c "$T"/gal-nettoyer.c "$T"/gal-retouche.c \
	$(pkg-config --libs gdk-pixbuf-2.0 sqlite3) -lm -o "$T/revue" || exit 1
mkdir "$T/fichiers"
DOSSIER="$T/fichiers" ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=print_stacktrace=0 \
	"$RACINE/scripts/banc-natif.sh" lancer "$T/revue" 2>&1 | sed "s|$T|<tmp>|g"
rm -rf "${T:?}"
