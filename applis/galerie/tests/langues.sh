#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : l'essai des langues du shell 3, réduit à la Galerie, avec
# la liste des phrases qui manquent. Depuis la racine du dépôt, dans WSL :
#   sh applis/galerie/tests/langues.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
liste=$(mktemp)
bash scripts/test-langues-applis.sh --liste "$liste" 2>&1 | grep -iE "galerie|^== "
# les phrases de la Galerie qui manquent, une par ligne
awk '/galerie/' "$liste" | head -200
rm -f "$liste"
