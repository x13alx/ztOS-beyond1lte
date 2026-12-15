#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : l'essai de charge (20 000 médias factices). Compile la
# galerie au banc natif, puis lance tests/test-charge avec GALERIE_CHARGE=1,
# dans un dossier personnel vide (outils/lancer-test.sh). Depuis la racine du
# dépôt, dans WSL :  sh applis/galerie/tests/charge.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
communs=$(cd applis && ls commun/*.c commun/*/*.c | grep -v '^commun/tests/\|^commun/test/' | tr '\n' ' ')
GALERIE_CHARGE=1 scripts/banc-natif.sh applis galerie check-galerie "SRC_COMMUN=$communs" 2>&1 |
	grep -E "MESURE|^KO|^OK|REUSSI|ECHEC|SAUTÉ|error"
