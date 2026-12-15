# Contrôles du correctif 0505 (titre court de la page des développeurs), lus par
# test-parametres-06.sh et par ztmetro-controles.d/0505-*.sh ($Z, $ZS, check).
echo "== 0505 : titre court des options pour les développeurs"
check "0505 : la page prend le titre « developers »" bash -c \
	'sed -n "/^static double draw_devopts(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -qF "zmc_header(cr, \"developers\");"' _ "$ZS"
check "0505 : l'entrée de « à propos » garde son libellé long" grep -qF 'zmc_entry(cr, y, "developer options",' "$ZS"
check "0505 : « développeurs » et « Entwickler »" bash -c \
	'grep -qF "{ \"developers\", \"développeurs\" }," "$1" && grep -qF "{ \"developers\", \"Entwickler\" }," "$2"' _ "$Z/core/ztlang-fr.h" "$Z/core/ztlang-de.h"
