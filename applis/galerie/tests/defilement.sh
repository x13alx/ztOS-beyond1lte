#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : la mesure du défilement de la visionneuse sur des captures
# d'écran de 1440 x 3040 (tests/test-defilement.c). Compile la galerie au banc
# natif, puis lance l'essai avec GALERIE_DEFILEMENT=1. Depuis la racine du
# dépôt, dans WSL :  sh applis/galerie/tests/defilement.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
communs=$(cd applis && ls commun/*.c commun/*/*.c | grep -v '^commun/tests/\|^commun/test/' | tr '\n' ' ')
GALERIE_DEFILEMENT=1 scripts/banc-natif.sh applis galerie check-galerie "SRC_COMMUN=$communs" 2>&1 |
	grep -E "MESURE|^KO|REUSSI test-defilement|ECHEC test-defilement|error"
