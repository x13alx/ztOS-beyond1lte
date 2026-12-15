# shellcheck shell=bash
# Contrôles du correctif 0315 (shell 3) : le curseur d'un champ de saisie, placé au doigt ; zmc_edit.
check "0315 : zmc_edit déclaré" grep -q '^bool zmc_edit(char \*text, size_t size, const char \*typed);' "$Z/core/zrnmetrocore.h"
check "0315 : une zone de champ (struct zmc_hit.text)" grep -q 'bool text;	/\* ztOS 0315' "$Z/core/zrnmetrocore.h"
check "0315 : un glissement le long du champ ne défile pas" grep -q 'and never becomes a scroll' "$Z/core/zrnmetrocore.c"
absent "0315 : plus de « | » ajouté au texte saisi" 'snprintf(shown, sizeof(shown), "%s%s", value, focused ? "|" : "");' "$Z/core/zrnmetrocore.c"
