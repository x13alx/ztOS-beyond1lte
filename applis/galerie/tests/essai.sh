#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : essais sans écran de la couche de données, en natif
# (x86-64, gcc du poste, quelques secondes). À lancer dans WSL :
#
#   applis/galerie/tests/essai.sh
#
# Se sert du banc natif du shell 3 (~/banc-natif/env.sh) s'il est là, pour
# sqlite3.h. Compile avec ASan et UBSan : les lecteurs d'en-têtes et d'EXIF
# reçoivent des fichiers coupés et abîmés, toute lecture hors bornes s'arrête.
set -eu
ici=$(cd "$(dirname "$0")" && pwd)
src=$(dirname "$ici")
[ -f "$HOME/banc-natif/env.sh" ] && . "$HOME/banc-natif/env.sh"
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export TMPDIR="$T"

gcc -std=c11 -D_GNU_SOURCE -Wall -Wextra -Wno-unused-parameter -O1 -g \
	-fsanitize=address,undefined -fno-sanitize-recover=undefined \
	-o "$T/test-donnees" "$ici/test-donnees.c" \
	"$src"/gal-base.c "$src"/gal-temps.c "$src"/gal-exif.c "$src"/gal-format.c \
	"$src"/gal-balayage.c "$src"/gal-index.c "$src"/gal-corbeille.c "$src"/gal-nettoyer.c "$src"/gal-retouche.c "$src"/gal-fichier.c \
	"$src"/../commun/zc-corbeille.c "$src"/../commun/zc-util.c -I"$src"/../commun \
	$(pkg-config --cflags --libs gdk-pixbuf-2.0) -lsqlite3 -lm
ASAN_OPTIONS=detect_leaks=1 "$T/test-donnees"
