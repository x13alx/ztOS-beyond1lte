# shellcheck shell=bash
# Contrôles du correctif 0305 (shell 3) : champ neuf et genre du champ dits au clavier du shell.
check "0305 : genres de champ déclarés" grep -q '^enum { ZMC_KIND_TEXT, ZMC_KIND_DIGITS, ZMC_KIND_PHONE };' "$Z/core/zrnmetrocore.h"
check "0305 : zmc_textbox_kind défini" grep -q '^double zmc_textbox_kind(' "$Z/core/zrnmetrocore.c"
check "0305 : zmc_keyboard_kind défini" grep -q '^void zmc_keyboard_kind(int kind) {' "$Z/core/zrnmetrocore.c"
check "0305 : la ligne « osk show N [new] [kind=…] »" grep -q 'snprintf(line, sizeof(line), "osk show %d%s%s\\n", bottom, fresh ? " new" : "",' "$Z/core/zrnmetrocore.c"
