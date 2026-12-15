# shellcheck shell=bash
# Contrôles du correctif 0313 (shell 3) : zmc_render_png pose la page en avant.
check "0313 : zmc_render_png pose zmc.page" grep -q '^	zmc.page = page;$' "$Z/core/zrnmetrocore.c"
