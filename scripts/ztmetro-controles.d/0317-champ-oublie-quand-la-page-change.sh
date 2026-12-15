# shellcheck shell=bash
# Contrôles du correctif 0317 (shell 3) : le champ en saisie est oublié quand la page change ou que le clavier se ferme.
check "0317 : oublié à chaque changement de page" grep -q 'saisie_oublier();	/\* ztOS 0317: another page' "$Z/core/zrnmetrocore.c"
check "0317 : oublié au changement d'onglet" grep -q "saisie_oublier();	/\* ztOS 0317: the other tab" "$Z/core/zrnmetrocore.c"
check "0317 : oublié quand le clavier se ferme" grep -q 'saisie_oublier();	/\* ztOS 0317: the typing is over' "$Z/core/zrnmetrocore.c"
