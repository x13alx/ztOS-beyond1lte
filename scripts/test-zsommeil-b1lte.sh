#!/bin/bash
# test-zsommeil-b1lte.sh : simulation de la séquence de veille profonde
# (kernel/beyond1lte/veille/zsommeil-seq.h, utilisée par zsommeil-b1lte.ko),
# 0.6, ligne 11, marche P1 (docs/versions/06-veille.md). Règle 11 : chaque
# écriture est relue sur des registres factices avant toute demande d'accord.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
# Lancement (WSL, racine du dépôt) : bash scripts/test-zsommeil-b1lte.sh
# Durée : 2 s.
#
#   S1 armée : valeurs de la PMUCAL (INFORM 4, porte EINT seule, Power et PMIC
#      seuls réveillent, statuts effacés, CPU0 coupé sur WFI, Q-channels 2 et
#      4, durées de reprise de pmucal_lpm_init)
#   S2 aucune écriture hors de la liste W6 à W11 (section 5 du document)
#   S3 désarmée (réveil précoce) : tout revient, SAUF la liste annoncée
#   S4 CP_INT_EN : bit 6 déjà posé au départ, laissé ; absent, retiré
#   S5 ordre : masques avant INFORM 4, INFORM 4 avant enter_sleep ; INFORM 0
#      avant les durées remises
#   S6 après un vrai sommeil : groupe 2 effacé (exit_sleep), SYSTEM_CTRL
#      intact
#   S7 après un vrai sommeil seulement : rétention des plots lâchée (TOP_OUT
#      bits 10 à 19), en dernier
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
NOK=0 NKO=0
ok() { echo "  ok  $*"; NOK=$((NOK + 1)); }
ko() { echo "  KO  $*"; NKO=$((NKO + 1)); }
chk() { if eval "$1"; then ok "$2"; else ko "$2"; fi; }
# ZV_CFLAGS : options en plus (scripts/test-sanitiseurs-s12.sh : ASan, UBSan)
# shellcheck disable=SC2086
gcc -std=gnu11 -O2 -Wall -Wextra -Werror ${ZV_CFLAGS:-} -o "$T/sim" kernel/beyond1lte/veille/test/zsommeil-sim.c || exit 2
[ -z "${ZV_CFLAGS:-}" ] || echo "  (compilé avec : $ZV_CFLAGS)"
"$T/sim" 0xf3 > "$T/a"; "$T/sim" 0xb3 > "$T/b"; "$T/sim" 0xf3 reel > "$T/r"

chk 'grep -qx "A INFORM 4 PORTE 00001000 PORTE2 00000000 MASQUE ffeffffd MASQUE2 ffffffff STAT 00000000 00000000 CP 000000f3 CL0 a5000419 GRP2 00000001 QCH0 2" "$T/a"' "S1 PMU armée : INFORM 4, porte EINT (bit 12), réveil Power (bit 20) et PMIC (bit 1), CPU0 coupé sur WFI"
chk 'grep -qx "A QCH_CORE 4 4 4 4 4 4 4 4" "$T/a" && grep -qx "A LPM a5000282 000007d0 00000528 0000008c 00000000 0000066c" "$T/a"' "S1 Q-channels à 4, durées de reprise de pmucal_lpm_init"
autorises='PMU f920|PMU 060c|PMU 061c|PMU 0860|PMU 1044|PMU f044|PMU b044|PMU 3944|PMU 3950|PMU 3954|PMU 3964|PMU 3a10|PMU 0a08|PMU 0e00|PMU 0e04|PMU 0e08|PMU 0e0c|PMU 0284|INTR 010c|INTR 0200|INTR 020c|INTR 040c|INTR 1a0c|INTR 1b0c|INTR 1f0c|CPUCL0 30b4|CORE 30b4|CORE 30b8|CORE 30bc|CORE 30c0|CORE 30e0|CORE 30e4|CORE 30e8|CORE 30ec|TOP 0884|TOP 08a0'
hors=$(cat "$T/a" "$T/b" "$T/r" | awk '/^E / { print $2, $3 }' | sort -u | grep -vxE "$autorises" | paste -sd' ')
chk '[ -z "$hors" ]' "S2 aucune écriture hors de la liste (vu hors liste : ${hors:-rien})"
annonce='PMU 060c|PMU 061c|PMU 0860|PMU 3944|PMU 3950|PMU 3954|PMU 3964|PMU 3a10|INTR 0108|INTR 0408|INTR 1a08|INTR 1b08|INTR 1f08'
change=$(awk '/CHANGE$/ { print $2, $3 }' "$T/a" | paste -sd'|')
chk '[ "$change" = "$annonce" ]' "S3 à blanc : tout revient sauf masques EINT, INFORM 0, portes de réveil 0, statuts, SYSTEM_CTRL bit 14, attentes effacées"
chk 'grep -qx "R PMU 3044 000000f3 000000f3" "$T/a" && grep -qx "R PMU 3044 000000b3 000000b3" "$T/b"' "S4 CP_INT_EN : bit 6 laissé s'il était là (0xf3), retiré sinon (0xb3)"
e=$(grep '^E ' "$T/a" | nl -ba)
n() { echo "$e" | grep -m1 "$1" | awk '{print $1}'; }
chk '[ "$(n "PMU 060c")" -lt "$(n "PMU 0860 00000004")" ] && [ "$(n "PMU 0860 00000004")" -lt "$(n "PMU f044 00000006")" ] && [ "$(n "PMU 0860 00000000")" -lt "$(n "PMU 0e00 a5000380")" ]' "S5 ordre : masques, INFORM 4, enter_sleep ; INFORM 0 avant les durées remises"
chk 'grep -q "^E INTR 020c" "$T/r" && ! grep -q "^E INTR 020c" "$T/a" && ! grep -q "^E PMU 3a10" "$T/r"' "S6 après un sommeil : groupe 2 effacé, SYSTEM_CTRL intact"
chk '[ "$(grep -c "^E PMU f920 " "$T/r")" = 10 ] && [ "$(grep "^E PMU f920 " "$T/r" | awk "{print \$4}" | paste -sd" ")" = "0000000a 0000000b 0000000c 0000000d 0000000e 0000000f 00000010 00000011 00000012 00000013" ] && ! grep -q "^E PMU f920" "$T/a" "$T/b" && [ "$(grep -n "^E PMU f920" "$T/r" | head -1 | cut -d: -f1)" -gt "$(grep -n "^E PMU 0284" "$T/r" | tail -1 | cut -d: -f1)" ]' "S7 plots : TOP_OUT bits 10 à 19 posés un à un, après tout le reste, seulement après un vrai sommeil"
chk 'grep -qE "^R PMU 3920 [0-9a-f]{8} [0-9a-f]{3}ff[c-f][0-9a-f]{2} CHANGE$" "$T/r"' "S7 plots : TOP_OUT relu, bits 10 à 19 à 1"
echo "    écritures par passage : $(grep -c '^E ' "$T/a") (à blanc), $(grep -c '^E ' "$T/r") (après un sommeil)"
echo
if [ "$NKO" = 0 ]; then echo "TOUT OK ($NOK contrôles)"; else echo "$NKO KO, $NOK OK"; exit 1; fi
