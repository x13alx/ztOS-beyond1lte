# shellcheck shell=bash
# Contrôles du correctif 0311 (shell 3) : une colonne qui défile seule (.pane).
check "0311 : rappel .pane dans struct zmc_app" grep -q 'double (\*pane)(cairo_t \*cr, int page, double \*x, double \*w);' "$Z/core/zrnmetrocore.h"
check "0311 : la colonne posée sur les images GPU et Cairo" test "$(grep -c 'pane_draw(\(NULL, zmc.scale\|cr, scale\));	/\* ztOS 0311 \*/' "$Z/core/zrnmetrocore.c")" = 2
check "0311 : un doigt dans la colonne est à elle" grep -q 'if (pane_touch_down(id, wl_fixed_to_double(x), wl_fixed_to_double(y), time)) {	/\* ztOS 0311 \*/' "$Z/core/zrnmetrocore.c"
check "0311 : l'élan de la colonne, pas celui de la page" grep -q 'if (pane_coast()) {	/\* ztOS 0311' "$Z/core/zrnmetrocore.c"
