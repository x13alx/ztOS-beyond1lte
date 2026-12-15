# shellcheck shell=bash
# Contrôles du correctif 0302 (shell 3) : pied fixe en bas de page (.footer).
check "0302 : rappel .footer dans struct zmc_app" grep -q 'double (\*footer)(cairo_t \*cr, int page);' "$Z/core/zrnmetrocore.h"
check "0302 : pied posé sur les images GPU" grep -q 'foot_draw(NULL, zmc.scale);	/\* ztOS 0302 \*/' "$Z/core/zrnmetrocore.c"
check "0302 : pied posé sur les images Cairo" grep -q 'foot_draw(cr, scale);	/\* ztOS 0302 \*/' "$Z/core/zrnmetrocore.c"
check "0302 : le contenu finit au-dessus du pied" grep -q '^static double safe_content(double h, int page) {' "$Z/core/zrnmetrocore.c"
absent "0302 : plus d'appel de safe_content à un argument" 'safe_content(zmc.app->render(cr, [a-z.]*));' "$Z/core/zrnmetrocore.c"
