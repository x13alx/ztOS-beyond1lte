#!/bin/bash
# run.sh : lance une partie de la séance groupée de la 0.5.2
# (docs/procedures/seance-052-groupee.md). Écrit pour ztOS beyond1lte par
# x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   sudo -n bash /home/metro/seance-052g/run.sh PARTIE
#
# PARTIE : avant, socle-s0, systeme, mfc, cam, max77705, max-sans-cable, max-rebranche, vibreur,
# bt-c, bt-on, bt-d, bt-off, bt-f, fin, recovery-retour, micro-gain, micro-veille,
# modem-prepare, modem-sim, modem-reel, modem-reprise, modem-tiroir, modem-mesures,
# modem-arret (ces neuf : parties du shell 11, par p052).
# Sortie à l'écran et dans sortie/PARTIE-AAAAMMJJ-HHMMSS.txt (masquée).
set -u
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
P=${1:-}
case $P in
avant|socle-s0|systeme|mfc|cam|max77705|max-sans-cable|max-rebranche|vibreur|bt-c|bt-on|bt-d|bt-off|bt-f|fin|recovery-retour|micro-gain|micro-veille|modem-prepare|modem-sim|modem-reel|modem-reprise|modem-tiroir|modem-mesures|modem-arret) ;;
*) echo "usage : sudo -n bash $D/run.sh PARTIE (partie inconnue : « ${P:0:30} »)"; exit 2 ;;
esac
[ -r "$D/parties/$P.sh" ] || { echo "REFUS : $D/parties/$P.sh absent"; exit 2; }
. "$D/commun.sh"
# toutes les parties gardent leur sortie dans le dossier de la séance (W0) ;
# socle-s0 et mfc n'écrivent rien d'autre (leur relevé y va aussi)
mkdir -p "$S" || { echo "REFUS : $S impossible à créer"; exit 1; }
F=$S/$P-$(date +%Y%m%d-%H%M%S).txt
echo "== séance 052 groupée, partie $P, $(date '+%F %T'), noyau $(boot_courant), online=$(cable), batterie $(capacite) %"
{
	. "$D/parties/$P.sh"
	verdict
} 2>&1 | masque | tee "$F"
rends
