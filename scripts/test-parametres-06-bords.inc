# Contrôles du correctif 0500 (bordures gris clair dans Paramètres), lus par
# test-parametres-06.sh et par ztmetro-controles.d/0500-*.sh ($Z, $ZS, $ZE, check).
echo "== 0500 : bordures gris clair, plus claires au toucher"
check "0500 : core/ztedge.h, repos #8a8a8a, toucher #c8c8c8, trait 1,5" bash -c \
	'grep -q "ZT_EDGE_REST	(0x8a / 255.0)" "$1" && grep -q "ZT_EDGE_TOUCH	(0xc8 / 255.0)" "$1" && grep -q "ZT_EDGE_W	1.5" "$1"' _ "$ZE"
check "0500 : ztedge.h n'inclut pas le cœur (le shell peut s'en servir)" bash -c '! grep -q zrnmetrocore "$1"' _ "$ZE"
check "0500 : Paramètres inclut ztedge.h" grep -q '^#include "ztedge.h"' "$ZS"
# plus aucun trait blanc de 2 ou 3 points dans Paramètres : chaque
# cairo_set_source_rgb(cr, 1, 1, 1) suivi d'un cairo_set_line_width puis d'un
# rectangle ou d'un arc tracé était une bordure
check "0500 : plus de bordure blanche (blanc, épaisseur, rectangle ou arc, trait) dans ztsettings.c" bash -c \
	'! perl -0ne "exit 0 if /cairo_set_source_rgb\(cr, 1, 1, 1\);\s*cairo_set_line_width\(cr, 2\);\s*(cairo_new_path\(cr\);\s*)?cairo_(rectangle|arc)\(/; exit 1" "$1"' _ "$ZS"
check "0500 : même contrôle dans passcodepage.h" bash -c \
	'! perl -0ne "exit 0 if /cairo_set_source_rgb\(cr, 1, 1, 1\);\s*cairo_set_line_width\(cr, [23]\);\s*cairo_rectangle\(/; exit 1" "$1"' _ "$Z/settings/passcodepage.h"
check "0500 : la boîte de l'accent : bordure par zt_edge_rect, plus claire sous le doigt" bash -c \
	'fn() { sed -n "/^static double draw_theme(cairo_t \*cr) {\$/,/^}\$/p" "$1"; }; fn "$1" | grep -q "edge_hit(0, y - 4, zmc.width, 50, ACT_ACCENT_OPEN, 0)" && fn "$1" | grep -q "zt_edge_rect(cr, MARGIN, y, zmc.width - 2 \* MARGIN, 42, box_down)"' _ "$ZS"
check "0500 : les boutons ronds de l'aperçu : anneau par zt_edge_ring" bash -c \
	'sed -n "/^static void wall_preview_button(/,/^}\$/p" "$1" | grep -q "zt_edge_ring(cr, cx, cy, r + ZT_EDGE_W / 2, down)"' _ "$ZS"
check "0500 : un toucher bordé fait redessiner la page (hit « button »), comme zmc_button" bash -c \
	'sed -n "/^static bool edge_hit(/,/^}\$/p" "$1" | grep -q "action, arg, false, true }"' _ "$ZS"
check "0500 : les cases vides du code : zt_edge_rect" grep -q 'zt_edge_rect(cr, bx, y + 2, 22, 30, false)' "$Z/settings/passcodepage.h"
check "0500 : la marque de l'accent choisi reste blanche, 3 points (une marque n'est pas une bordure)" bash -c \
	'[ "$(grep -c "cairo_rectangle(cr, x + 1.5, sy + 1.5, side - 3, side - 3);" "$1")" = 1 ]' _ "$ZS"

