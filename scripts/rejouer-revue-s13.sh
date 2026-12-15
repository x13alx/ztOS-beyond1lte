#!/bin/bash
# rejouer-revue-s13.sh : rejoue un banc de revue du shell 13 (pris sur sa
# branche) contre l'état COMMITÉ d'une branche (la mienne par défaut).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
# Lecture seule : tout se passe dans un dossier temporaire.
#
#   bash scripts/rejouer-revue-s13.sh BANC [BRANCHE] [BRANCHE_DU_BANC]
#   BANC : chemin du banc dans la branche du shell 13, par exemple
#          scripts/revue-usb-shell/test-revue-usb-shell.sh
set -u
BANC=${1:?banc}
BR=${2:-06-s11-socle}
BB=${3:-origin/06-s13-max77705}
G=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d) || exit 2
trap 'rm -rf -- "${T:?}"' EXIT
mkdir -p "$T/d" "$T/b"
git -C "$G" archive "$BR" scripts kernel/beyond1lte devices/samsung-beyond1lte | tar -x -C "$T/d" || exit 2
git -C "$G" archive "$BB" "$(dirname "$BANC")" | tar -x -C "$T/b" || exit 2
bash "$T/b/$BANC" "$T/d"
