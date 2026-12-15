#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : relance un essai déjà construit au banc natif, sous root
# (comme dans la racine arm64 émulée, où les essais de l'image tournent en
# root : un droit de fichier n'y arrête rien). Dans WSL, depuis la racine du
# dépôt, en root (wsl -u root) :  sh applis/galerie/tests/en-root.sh [test-ecran]
# Le banc est celui du compte qui l'a construit (BANC_NATIF, sinon ~alx).
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -u
depot=$(cd "$(dirname "$0")/../../.." && pwd)
essai=${1:-test-ecran}
banc=${BANC_NATIF:-$(getent passwd 1000 | cut -d: -f6)/banc-natif}
# la construction de CE dépôt (dossier donné par banc-natif.sh sorties, ou en 2e argument)
o=${2:-}
[ -n "$o" ] && [ -x "$o/galerie/tests/$essai" ] || { echo "usage : en-root.sh ESSAI DOSSIER_DE_CONSTRUCTION"; exit 2; }
racine="$banc/racine"
export LD_LIBRARY_PATH="$racine/usr/lib/x86_64-linux-gnu:$racine/usr/lib/x86_64-linux-gnu/pulseaudio"
echo "en tant que : $(id -un) ; construction : $o"
cd "$depot/applis" && sh outils/lancer-test.sh "$o" "$o/galerie/tests/$essai" 2>&1 | grep -E "^KO|REUSSI|ECHEC"
