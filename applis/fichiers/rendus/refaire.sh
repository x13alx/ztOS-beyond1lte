#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : refait les rendus de Fichiers rangés ici, pour que x13alx
# les juge : test-vue (applis/fichiers/tests) à 360 points (téléphone), puis
# à 600 points (tablette, noms en « -600 »). Banc natif du shell 3, dans WSL.
#   bash applis/fichiers/rendus/refaire.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -euo pipefail
ici=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
depot=$(cd "$ici/../../.." && pwd)
banc="$depot/scripts/banc-natif.sh"
construit=$(dirname "$(bash "$banc" sorties)")
marque=$(mktemp)	# seuls les rendus de ce passage sont repris
bash "$banc" applis fichiers check-fichiers > /dev/null
find "$construit/sorties" -maxdepth 1 -name 'fichiers-*.png' -newer "$marque" -exec cp {} "$ici/" \;
ZMC_RENDER_WIDTH=600 bash "$banc" lancer sh "$depot/applis/outils/lancer-test.sh" "$construit" \
	"$construit/fichiers/tests/test-vue" | tail -n 1
find "$construit/sorties" -maxdepth 1 -name 'fichiers-*-600.png' -newer "$marque" -exec cp {} "$ici/" \;
rm -f "$marque"
ls "$ici"/*.png | wc -l
