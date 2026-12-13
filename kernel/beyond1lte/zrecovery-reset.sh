#!/bin/sh
# /etc/zrecovery/reset du profil recovery (ztOS beyond1lte, 2026-12-12 ;
# docs/recovery/plan-de-construction.md, section 14). Lancé par zrecovery
# après la saisie du mot de confirmation sur l'écran ; code 0 = fait.
#
# Remise à zéro : toutes les données de ztOS sont effacées (userdata entière,
# par blkdiscard relu), puis un système de fichiers ZR_DATA vide est recréé.
# Le système (partition system) et la recovery ne sont pas touchés ; EFS
# n'est jamais ouvert. Le premier démarrage de ztOS remplit les données.
# Variables de TEST seulement : ZR_BIN (à la place de /bin), ZR_RUN (à la place de /run).
BIN=${ZR_BIN:-/bin}
RUN=${ZR_RUN:-/run}
E=$RUN/zrecovery.etape
L=$RUN/zrecovery-travail.log
echo effacement > "$E"
echo "== reset $(date +%T)" >> "$L"
"$BIN/zdata" effacer-userdata >> "$L" 2>&1 || { echo "reset : echec" >> "$L"; exit 1; }
sync
echo "== reset termine $(date +%T)" >> "$L"
exit 0
