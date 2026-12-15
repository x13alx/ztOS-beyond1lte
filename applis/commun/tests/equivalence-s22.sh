#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS : compare les doubles des Fichiers (zf-texte.c du shell 22) aux pièces
# communes (zc-util). Depuis la racine du dépôt, dans WSL :
#   bash applis/commun/tests/equivalence-s22.sh DOSSIER_DES_SOURCES_DE_FICHIERS
# (zf-texte.c et zf-texte.h, extraits de la branche du shell 22). Les pièces
# communes viennent de libzc.a et libzmc.a de la construction du banc.
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
SRC=${1:?dossier des sources de Fichiers}
cd "$RACINE" || exit 2
O="$(dirname "$(scripts/banc-natif.sh sorties)")"
scripts/banc-natif.sh applis "$O/libzc.a" "$O/libzmc.a" > /dev/null 2>&1 || exit 1
eval "$(scripts/banc-natif.sh env)"
T=$(mktemp -d)
cc -std=c11 -D_GNU_SOURCE -O1 -I"$SRC" -Iapplis/commun -I"$(dirname "$(find "$HOME/banc-natif/arbres" -name zrnmetrocore.h -path '*core*' | head -1)")" \
	$(pkg-config --cflags cairo pangocairo gdk-pixbuf-2.0 sqlite3) \
	applis/commun/tests/equivalence-s22.c "$SRC/zf-texte.c" "$O/libzc.a" "$O/libzmc.a" \
	$(pkg-config --libs xkbcommon wayland-client wayland-egl egl glesv2 cairo pangocairo gdk-pixbuf-2.0 sqlite3 libsystemd) \
	-lm -lpthread -o "$T/equivalence" || exit 1
"$RACINE/scripts/banc-natif.sh" lancer "$T/equivalence"
rm -rf "${T:?}"
