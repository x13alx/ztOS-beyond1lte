# Contrôles du correctif 0509 (deux volets sur écran large), lus par
# test-parametres-06.sh et par ztmetro-controles.d/0509-*.sh ($Z, $ZS, check).
echo "== 0509 : deux volets sur écran large"
check "0509 : .pane et .render de l'appli passent par settings_pane et settings_render" \
	grep -qF '.render = settings_render, .activate = activate, .slide = slide, .pane = settings_pane,' "$ZS"
check "0509 : à partir de 600 points ; pas sur l'accueil, les fonds, le boost, le PIN seul, une appli seule" bash -c \
	'grep -q "^#define PANE_FROM 600" "$1" &&
	 sed -n "/^static bool pane_page(int page) {\$/,/^}\$/p" "$1" | grep -qF "case PAGE_MAIN: case PAGE_APPS: case PAGE_WALLS: case PAGE_WALL_PREVIEW: case PAGE_BOOST: case PAGE_SIM_PIN:" &&
	 grep -qF "if (zmc.width < PANE_FROM || pin_only || app_direct) return false;" "$1"' _ "$ZS"
check "0509 : la page décalée garde ses zones de toucher au bon endroit (décalées, aussi après un menu)" bash -c \
	'b=$(sed -n "/^static double settings_render(/,/^}\$/p" "$1");
	 grep -qF "if (zmc.n_hits < first) first = 0;" <<< "$b" && grep -qF "zmc.hits[i].x += pw;" <<< "$b" &&
	 grep -qF "zmc.width = full - pw;" <<< "$b" && grep -qF "zmc.width = full;" <<< "$b"' _ "$ZS"
check "0509 : la colonne à l'échelle 0,8, ses zones de toucher aussi" bash -c \
	'b=$(sed -n "/^static double settings_pane(/,/^}\$/p" "$1");
	 grep -qF "cairo_scale(cr, PANE_SCALE, PANE_SCALE);" <<< "$b" && grep -qF "zmc.hits[i].h *= PANE_SCALE;" <<< "$b"' _ "$ZS"
check "0509 : l'accueil et la colonne dessinent les mêmes entrées (main_entries)" bash -c \
	'sed -n "/^static double draw_main(cairo_t \*cr) {\$/,/^}\$/p" "$1" | grep -qF "return main_entries(cr, y);" &&
	 grep -qF "double h = main_entries(cr, 12);" "$1"' _ "$ZS"
