# shellcheck shell=bash
# Contrôles du correctif 0303 (shell 3) : nouvelle taille prise entière (.resized).
check "0303 : rappel .resized dans struct zmc_app" grep -q 'void (\*resized)(void);' "$Z/core/zrnmetrocore.h"
check "0303 : resize_take défini" grep -q '^static bool resize_take(void) {' "$Z/core/zrnmetrocore.c"
absent "0303 : zmc.width n'est plus écrit sur-le-champ au configure" 'configure_resized' "$Z/core/zrnmetrocore.c"
check "0303 : rendus jusqu'à 2560 points" grep -q 'atoi(rw) <= 2560' "$Z/core/zrnmetrocore.c"
check "0303 : ZMC_RENDER_SCALE" grep -q 'getenv("ZMC_RENDER_SCALE")' "$Z/core/zrnmetrocore.c"
