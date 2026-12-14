#!/bin/bash
# controle-nom-ztos : refuse l'ancien nom du système dans une racine d'image.
# Décision de x13alx du 2026-12-13 : le système s'appelle « ztOS » ; « ZT Metro
# OS » (et ses variantes : ZT Metro, ztMetro OS…) est abandonné partout ;
# seule l'interface garde son nom, ztMETRO. Fichiers binaires compris (le
# nom compilé dans ztmetro y serait).
# Écrit pour ztOS beyond1lte, 2026-12-13.
#
#   bash scripts/controle-nom-ztos.sh RACINE
#
# Sortie : NOM_ZTOS_OK, ou NOM_ZTOS_REFUS et les fichiers trouvés (code 1).
set -u
export LC_ALL=C
R=${1:-}
[ -n "$R" ] && [ -d "$R" ] || { echo "usage : controle-nom-ztos.sh RACINE" >&2; exit 2; }
# « ZT Metro » seul, ou « ztMetro OS », « ZT-Metro OS »… : jamais « ztmetro »
# seul (le nom de l'interface et de ses fichiers).
MOTIF='zt[ _-]metro|ztmetro[ _-]os\b'
T=$(grep -rlaiE --no-messages -- "$MOTIF" "$R" 2>/dev/null | head -n 20)
if [ -n "$T" ]; then
	echo "$T" | sed "s#^$R#  #"
	echo "NOM_ZTOS_REFUS : l'ancien nom du système est dans l'image"
	exit 1
fi
echo "NOM_ZTOS_OK"
