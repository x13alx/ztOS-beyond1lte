#!/bin/sh
# /etc/zrecovery/console du profil recovery (ztOS beyond1lte, recovery 1.2,
# 2026-12-12 ; décision de x13alx : une action « console série » dans la
# recovery, docs/versions/052-recovery.md, section 12). Lancé par zrecovery
# quand l'interrupteur « console série de ztOS » de l'accueil est touché.
#
#   console on    zdata console-on  : pose le témoin var/lib/ztos/console-serie.on
#   console off   zdata console-off : le retire
#   (sans mot, ou mot inconnu : usage, code 2, rien appelé, rien écrit)
#
# Rien d'autre : zdata porte toutes les gardes (userdata par son nom et sa
# taille, données ZR_DATA valides et déjà démarrées, témoin fichier
# ordinaire, démontage, verrou remis). Tout est écrit dans le journal du
# travail. Code : celui de zdata (0 fait ou déjà fait, 3 pas de données,
# 6 données jamais démarrées, 1 refus ou échec, 2 occupé).
# Variables de TEST seulement : ZR_BIN (à la place de /bin), ZR_RUN (à la place de /run).
case "${1:-}:$#" in
on:1) ZMODE=console-on ;;
off:1) ZMODE=console-off ;;
*) echo "usage : console on | console off" >&2; exit 2 ;;
esac
BIN=${ZR_BIN:-/bin}
RUN=${ZR_RUN:-/run}
L=$RUN/zrecovery-travail.log
echo "== console $1 $(date +%T)" >> "$L"
"$BIN/zdata" "$ZMODE" >> "$L" 2>&1
c=$?
echo "== console $1 : code $c $(date +%T)" >> "$L"
exit $c
