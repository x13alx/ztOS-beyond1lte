#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : épreuve complète du Store (tests/epreuve.c), à la
# main : cycle complet, réseau coupé au milieu, disque plein. Le disque
# plein est un tmpfs de 8 Mo monté dans un espace de noms (unshare -rm) :
# aucun droit de root réel, rien de monté hors du processus. Une minute.
#   bash applis/magasin/tests/epreuve.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -euo pipefail
ici=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src=$(cd "$ici/.." && pwd)
depot=$(cd "$src/../.." && pwd)
eval "$(bash "$depot/scripts/banc-natif.sh" env)"
T=$(mktemp -d "${TMPDIR:-/tmp}/zm-epreuve.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
# shellcheck disable=SC2207
drapeaux=($(pkg-config --cflags --libs gio-2.0 glib-2.0 flatpak))
gcc -std=c11 -g -O1 -Wall -Wno-unused-parameter -fsanitize=address,undefined -I"$src" \
	-o "$T/epreuve" "$ici/epreuve.c" "$src"/zm-*.c "${drapeaux[@]}"
mkdir -p "$T/petit"
# dans l'espace de noms : le tmpfs, puis l'épreuve (variables gardées)
ASAN_OPTIONS=detect_leaks=0 EPREUVE_PETIT="$T/petit" \
	unshare -rm sh -c 'mount -t tmpfs -o size=8m none "$EPREUVE_PETIT" && exec "$0"' "$T/epreuve"
