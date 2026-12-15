#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : relance la mesure du défilement déjà construite (après
# tests/defilement.sh), pour une autre hauteur de fenêtre en points :
#   sh applis/galerie/tests/defilement-relancer.sh 740
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
o=$(dirname "$(scripts/banc-natif.sh sorties)")
banc=$(dirname "$(dirname "$o")")
racine="$banc/racine"
export LD_LIBRARY_PATH="$racine/usr/lib/x86_64-linux-gnu:$racine/usr/lib/x86_64-linux-gnu/pulseaudio"
export GALERIE_DEFILEMENT=1 GALERIE_DEFILEMENT_H="${1:-760}"
cd applis && sh outils/lancer-test.sh "$o" "$o/galerie/tests/test-defilement" 2>&1 |
	grep -E "MESURE|^KO|REUSSI|ECHEC"
