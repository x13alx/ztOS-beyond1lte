# shellcheck shell=bash
# Contrôles du correctif 0309 (shell 3) : un pivot à deux onglets sur un écran large ne répète pas son premier titre.
check "0309 : au repos, le troisième titre seulement s'il déborde" grep -q 'if (zmc.pivot_after || x3 + pivot_title_width(cr, third) > zmc.width) {' "$Z/core/zrnmetrocore.c"
check "0309 : pendant le glissement, deux onglets et le suivant en fondu" grep -q 'bool fits = !zmc.pivot_after && MARGIN - 3 + a + b + (a - 16) <= zmc.width;' "$Z/core/zrnmetrocore.c"
