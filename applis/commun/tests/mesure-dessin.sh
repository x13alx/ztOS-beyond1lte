#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# ztOS : le temps de dessin des pièces communes (mesure-dessin.c), au banc
# natif, construction ordinaire (-O2). Dans WSL, depuis la racine du dépôt :
#   bash applis/commun/tests/mesure-dessin.sh
# Code 0 : l'image la plus lente de chaque pièce sous 8 ms.
#
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
RACINE=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$RACINE" || exit 2
O="$(dirname "$(scripts/banc-natif.sh sorties)")"
scripts/banc-natif.sh applis "$O/libzc.a" "$O/libzmc.a" > /dev/null 2>&1 || exit 1
eval "$(scripts/banc-natif.sh env)"
T=$(mktemp -d)
CORE=$(dirname "$(find "$HOME/banc-natif/arbres" -name zrnmetrocore.h -path '*core*' | head -1)")
cc -std=c11 -D_GNU_SOURCE -O2 -Iapplis/commun -I"$CORE" \
	$(pkg-config --cflags cairo pangocairo gdk-pixbuf-2.0 sqlite3) \
	applis/commun/tests/mesure-dessin.c "$O/libzc.a" "$O/libzmc.a" \
	$(pkg-config --libs xkbcommon wayland-client wayland-egl egl glesv2 cairo pangocairo gdk-pixbuf-2.0 sqlite3 libsystemd) \
	-lm -lpthread -o "$T/mesure" || exit 1
echo "charge du PC avant : $(cut -d' ' -f1-3 /proc/loadavg) ($(nproc) cœurs)"
HOME="$T" "$RACINE/scripts/banc-natif.sh" lancer "$T/mesure"
code=$?
echo "charge du PC après : $(cut -d' ' -f1-3 /proc/loadavg)"
rm -rf "${T:?}"
exit $code
