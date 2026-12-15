#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : l'essai des retours de x13alx (tests/test-retours.c) au banc
# natif, construit avec la galerie. Depuis la racine du dépôt, dans WSL :
#   sh applis/galerie/tests/retours.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
communs=$(cd applis && ls commun/*.c commun/*/*.c | grep -v '^commun/tests/\|^commun/test/' | tr '\n' ' ')
scripts/banc-natif.sh applis galerie check-galerie "SRC_COMMUN=$communs" > /tmp/s25-retours.txt 2>&1
grep -E "MESURE|^KO|REUSSI test-retours|ECHEC test-retours|error|REUSSI test-ecran|ECHEC test-ecran" /tmp/s25-retours.txt
