#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : construit l'essai au banc (compte ordinaire), puis le
# relance en root par en-root.sh. Depuis Windows : wsl -e sh <ce fichier>
# (demande sudo sans mot de passe pour root dans WSL : sinon, lancer
# en-root.sh avec wsl -u root et le dossier affiché).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot" || exit 2
sh applis/galerie/tests/banc.sh ecran
o=$(dirname "$(scripts/banc-natif.sh sorties)")
echo "$o"
