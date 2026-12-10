#!/bin/bash
# prepare-afc-b1lte : les fichiers de la SÉANCE de la charge rapide (marches
# A2 à A4, décision de x13alx du 2026-12-06) pour le BOOT d'essai unique
# (docs/seances/boot-unique-051.md). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-06 ; refait le 2026-12-07.
#
#   scripts/prepare-afc-b1lte.sh DOSSIER
#
# Écrit dans DOSSIER : zchg (kernel/beyond1lte/zchg-b1lte.sh tel quel, qui lit
# la séance), seance.sh, pose-afc.sh, afc.sh, defaire-afc.sh, SHA256SUMS.
# wdt-pet.sh, guards/zchg et zchg-b1lte.service ne sont plus remplacés : le
# BOOT reste en zboot.chg=reel, où zchg relance déjà seul le chien de garde du
# chargeur ; zboot.chg=afc y reste refusé.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
D=${1:?dossier de sortie}
L="zchg seance.sh pose-afc.sh afc.sh defaire-afc.sh"
mkdir -p "$D"
# ZCHG_SOURCE : un autre zchg que celui du dépôt (pour ne pas servir, dans une
# séance en cours, un zchg pas encore essayé sur le téléphone)
cp "${ZCHG_SOURCE:-$REPO/kernel/beyond1lte/zchg-b1lte.sh}" "$D/zchg"
for f in seance.sh pose-afc.sh afc.sh defaire-afc.sh; do cp "$REPO/scripts/telephone/$f" "$D/$f"; done
cd "$D"
for f in $L; do sh -n "$f"; done
sha256sum $L > SHA256SUMS
cat SHA256SUMS
