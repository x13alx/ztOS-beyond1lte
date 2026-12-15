#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : compile et lance les tests du modèle du Store
# (applis/magasin/zm-*.c), en natif x86-64, ASan et UBSan, dans le banc du
# shell 3 (glib, gio et libflatpak : scripts/banc-natif.sh, lot « magasin »).
# L'écran (test-ecran) demande le cœur : il passe par le Makefile commun
# (banc-natif.sh applis magasin check-magasin).
# Tout se fait dans un dossier temporaire, effacé à la fin.
#   bash applis/magasin/tests/lance.sh [nom…]      (nom : catalogue → test-catalogue.c)
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -euo pipefail
ici=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
src=$(cd "$ici/.." && pwd)
depot=$(cd "$src/../.." && pwd)
eval "$(bash "$depot/scripts/banc-natif.sh" env)"
CC=${CC:-gcc}
T=$(mktemp -d "${TMPDIR:-/tmp}/zm-tests.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
# shellcheck disable=SC2207
drapeaux=($(pkg-config --cflags --libs gio-2.0 glib-2.0 flatpak))
modele=("$src"/zm-*.c)
tests=("$@")
if [ "${#tests[@]}" -eq 0 ]; then
	for f in "$ici"/test-*.c; do
		n=$(basename "$f" .c)
		tests+=("${n#test-}")
	done
fi
echecs=0
for n in "${tests[@]}"; do
	[ "$n" = ecran ] && continue	# demande le cœur : tests/ecran.sh
	"$CC" -std=c11 -g -O1 -Wall -Wextra -Werror -Wno-unused-parameter -fsanitize=address,undefined \
		-fno-omit-frame-pointer -DFILTRE_LIVRE="\"$src/image/flathub.filtre\"" -I"$src" \
		-o "$T/test-$n" "$ici/test-$n.c" "${modele[@]}" "${drapeaux[@]}"
	# glib garde des caches à vie : pas de faux positifs de fuite
	if ! TMPDIR="$T" ASAN_OPTIONS=detect_leaks=0 "$T/test-$n"; then echecs=$((echecs + 1)); fi
done
if [ "$echecs" -ne 0 ]; then
	echo "ÉCHEC : $echecs test(s) en échec"
	exit 1
fi
echo "Store : tous les tests passent (${#tests[@]})"
