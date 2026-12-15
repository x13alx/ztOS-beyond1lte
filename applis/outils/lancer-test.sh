#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS, applis/outils : lance un programme de test de applis/ (appelé par
# « make check »). Le test tourne dans un dossier personnel vide, jamais le
# vrai, en français, sans session Wayland ; ses sorties (PNG) vont dans
# ZC_TEST_SORTIE.
#   lancer-test.sh DOSSIER_DE_CONSTRUCTION PROGRAMME_DE_TEST
set -eu
o=$(cd "$1" && pwd)
t=$2
m="$o/maison/$(basename "$t")"
mkdir -p "$m/.config/ztmetro" "$o/sorties"
echo "language = fr" > "$m/.config/ztmetro/config"
echo "TEST $(basename "$t")"
exec env -u XDG_DATA_HOME -u XDG_CACHE_HOME -u XDG_CONFIG_HOME -u XDG_RUNTIME_DIR \
	-u WAYLAND_DISPLAY HOME="$m" ZC_TEST_SORTIE="$o/sorties" "$t"
