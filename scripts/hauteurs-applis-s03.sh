#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 3 (suite de 20 h 50) : les pages des applis dont la hauteur
# déborde de la fenêtre de quelques points. Une telle page défile pour rien
# (x13alx, image b). Les tests de applis/ rendent leurs pages par zmc_render_png ;
# avec ZMC_RENDER_HAUTEURS=1 (correctif 0314) chaque rendu dit sa hauteur.
# Sortie : une ligne par page rendue qui déborde de moins de SEUIL points
# (défaut 60), puis le compte. Dans WSL : bash scripts/hauteurs-applis-s03.sh
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
export BANC_NATIF=${BANC_NATIF:-$HOME/banc-natif}
SEUIL=${SEUIL:-60}
J=$(mktemp)
trap 'rm -f "$J"' EXIT
ZMC_RENDER_HAUTEURS=1 bash "$SRC/scripts/banc-natif.sh" applis check > "$J" 2>&1
grep '^zmc-hauteur ' "$J" | sort -u > "$J.toutes"
echo "pages rendues : $(wc -l < "$J.toutes"), qui débordent : $(grep -c 'déborde de' "$J.toutes")"
echo "== débordent de moins de $SEUIL points (suspectes : une marge en trop)"
awk -v s="$SEUIL" '/déborde de/ { d = $NF + 0; sub(/\)$/, "", $NF); if (d < s) print }' "$J.toutes"
rm -f "$J.toutes"
