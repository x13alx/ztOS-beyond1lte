#!/bin/bash
# Côté PC (WSL) de l'installation de ztOS par la recovery : envoie l'image du
# système (EROFS ZR_SYS, faite par scripts/mkimage-systeme-b1lte.sh) au
# téléphone, qui l'écrit dans la partition system (« zflash ecrire-system »,
# lancé par la recovery après le mot de confirmation saisi sur son écran).
# Écrit pour ztOS beyond1lte, 2026-12-12.
#
#   bash scripts/flash-systeme.sh IMAGE.erofs
#
# Même protocole et mêmes vérifications que scripts/flash-userdata.sh, qui
# fait le travail (manifeste, tranches de 256 Mio vérifiées avant écriture,
# relues, tranche 0 en dernier, reprise après coupure). Les données
# (userdata) ne passent pas par ici : la recovery les garde ou les crée
# elle-même, après l'écriture du système.
set -u
[ $# = 1 ] || { echo "usage : flash-systeme.sh IMAGE.erofs" >&2; exit 2; }
ZFLASH_FORMAT=erofs exec bash "$(dirname "$0")/flash-userdata.sh" "$1"
