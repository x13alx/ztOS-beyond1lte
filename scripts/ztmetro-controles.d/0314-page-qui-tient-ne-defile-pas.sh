# shellcheck shell=bash
# Contrôles du correctif 0314 (shell 3) : une page qui tient à l'écran ne défile pas.
check "0314 : pas de rebond pour une page qui tient" grep -q 'ztOS 0314: a page that fits on the screen does not move at all' "$Z/core/zrnmetrocore.c"
check "0314 : relevé des hauteurs au rendu (ZMC_RENDER_HAUTEURS)" grep -q 'getenv("ZMC_RENDER_HAUTEURS")' "$Z/core/zrnmetrocore.c"
