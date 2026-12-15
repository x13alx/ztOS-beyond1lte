#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Galerie de ztOS : refait les rendus de applis/galerie/rendus/ (à 360 et à
# 600 points), par l'essai des pages, au banc natif. Dans WSL, à la racine
# du dépôt :  sh applis/galerie/tests/rendus.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -eu
depot=$(cd "$(dirname "$0")/../../.." && pwd)
cd "$depot"
# le dossier commun/test (shell 16) ne compile pas encore : laissé de côté
communs=$(cd applis && ls commun/*.c commun/*/*.c | grep -v '^commun/tests/\|^commun/test/' | tr '\n' ' ')
GALERIE_RENDUS=1 scripts/banc-natif.sh applis galerie check-galerie "SRC_COMMUN=$communs" >/dev/null
sorties=$(scripts/banc-natif.sh sorties)
dest=applis/galerie/rendus
for nom in chrono chrono-6 albums vue vue-immersif vue-volet vue-menu retouche retouche-rognee corbeille; do
	for l in "" -600; do
		cp "$sorties/galerie-$nom$l.png" "$dest/$nom$l.png"
	done
done
ls "$dest"
