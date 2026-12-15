# shellcheck shell=bash
# Contrôles du correctif 0308 (shell 3) : zmc_list_show tient la ligne jusqu'au prochain dessin de la liste.
check "0308 : la ligne demandée est gardée" grep -q '^static struct { bool set; int page, row; } vl_show;' "$Z/core/zrnmetrocore.c"
check "0308 : placée au dessin de la liste" grep -q 'if (vl_show.set && vl_front >= 0 && vl_show.page == vl_front) {' "$Z/core/zrnmetrocore.c"
check "0308 : pas pour une liste figée" grep -q 'vl_front = vl_frozen ? -1 : zmc.page;' "$Z/core/zrnmetrocore.c"
