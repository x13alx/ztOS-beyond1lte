#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# ztOS 0.6, shell 22 : refait les rendus du Store rangés ici : test-ecran
# (applis/magasin/tests) à 360 points (téléphone), puis à 600 points
# (tablette, noms en « -600 »). Banc natif du shell 3 (libflatpak comprise).
#   bash applis/magasin/rendus/refaire.sh
# Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
set -euo pipefail
ici=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
depot=$(cd "$ici/../../.." && pwd)
banc="$depot/scripts/banc-natif.sh"
construit=$(dirname "$(bash "$banc" sorties)")
marque=$(mktemp)	# seuls les rendus de ce passage sont repris
bash "$banc" applis magasin check-magasin > /dev/null
find "$construit/sorties" -maxdepth 1 -name 'magasin-*.png' -newer "$marque" -exec cp {} "$ici/" \;
ZMC_RENDER_WIDTH=600 bash "$banc" lancer sh "$depot/applis/outils/lancer-test.sh" "$construit" \
	"$construit/magasin/tests/test-ecran" | tail -n 1
find "$construit/sorties" -maxdepth 1 -name 'magasin-*-600.png' -newer "$marque" -exec cp {} "$ici/" \;
rm -f "$marque"
# Le mode d'exemple (visuels de la vitrine) : `ztstore --render PAGE FICHIER
# --exemple`, catalogue inventé, en français ; ni dépôt, ni Flatpak, ni réseau.
maison=$(mktemp -d)
mkdir -p "$maison/.config/ztmetro"
echo "language = fr" > "$maison/.config/ztmetro/config"
for p in 0 1 2 3; do
	bash "$banc" lancer env HOME="$maison" "$construit/bin/ztstore" --render "$p" "$ici/exemple-$p.png" --exemple
done
[ ! -e "$maison/.local/share/flatpak" ] || { echo "ECHEC : le mode d'exemple a créé une installation Flatpak" >&2; exit 1; }
rm -rf "${maison:?}"
ls "$ici"/*.png | wc -l
