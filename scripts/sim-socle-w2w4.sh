#!/bin/bash
# sim-socle-w2w4.sh : simulation des commandes ACPM au PMIC S2MPS19 (W2), des
# masques d'interruption (W4) et des rails du tactile et du micro (W5, W6),
# avec le vrai code : notre sec-acpm.c (7.3.7 + patch-sec-s2mps19.py) et
# exynos-acpm-pmic.c de 7.3.7, sans modification, contre un modèle du PMIC
# (docs/versions/06-socle.md, section 17). Dans WSL, quelques secondes.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/sim-socle-w2w4.sh
#
# Comparaisons : les mots des commandes des rails sont ceux que zacpm-b1lte
# envoie en service depuis la 0.5 (scripts/test-zacpm-b1lte.sh, cas a et r) ;
# les valeurs finales des masques sont celles de Samsung (s2mps19_irq.c
# l.255-319 : INT1M..INT7M = 0xff, INTSRC_MASK = 0xfe). Variable : ZT_K.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# copie corrigée des fichiers touchés
C=$T/k
mkdir -p "$C/drivers/mfd" "$C/drivers/regulator" "$C/include/linux/mfd/samsung"
cp "$K"/drivers/mfd/sec-{acpm,common,irq}.c "$K/drivers/mfd/sec-core.h" "$C/drivers/mfd/"
cp "$K/drivers/regulator/Makefile" "$C/drivers/regulator/"
cp "$K/include/linux/mfd/samsung/"{core,rtc,s2mpg10,s2mpg11}.h "$C/include/linux/mfd/samsung/"
python3 -I "$R/scripts/patch-sec-s2mps19.py" "$C" "$R" || { ko "correctif"; exit 1; }

# en-têtes : linux/* -> kstub-pmic.h, sauf ceux du PMIC et du protocole ACPM (vrais)
# et linux/errno.h (celui du système : <errno.h> passe par lui)
I=$T/inc; mkdir -p "$I/linux/firmware/samsung" "$I/linux/mfd"
for h in array_size bitops bits bitfield device ktime types module of platform_device pm property regmap; do
	echo '#include "kstub-pmic.h"' > "$I/linux/$h.h"
done
cp "$K/include/linux/firmware/samsung/exynos-acpm-protocol.h" "$I/linux/firmware/samsung/"
cp -r "$C/include/linux/mfd/samsung" "$I/linux/mfd/"
gcc -std=gnu11 -Wall -Wno-type-limits -O1 -I "$R/scripts/sim-socle" -I "$I" \
	-DSEC_ACPM_C="\"$C/drivers/mfd/sec-acpm.c\"" -DACPM_PMIC_C="\"$K/drivers/firmware/samsung/exynos-acpm-pmic.c\"" \
	-o "$T/sim" "$R/scripts/sim-socle/sim-w2w4.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vrai code compilé contre le modèle ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 40 "$T/cc"; exit 1; }
grep -m 5 'warning:' "$T/cc"

# départ : valeurs des rails comme dans test-zacpm-b1lte (cas a, r), masques
# supposés à 0 (pire cas : tout démasqué)
printf 'common 02 00\npmic 56 ec\npmic 57 28\npmic 58 2c\npmic 60 30\n' > "$T/etat"
"$T/sim" "$T/etat" > "$T/o" 2>&1 || { ko "la simulation s'arrête"; cat "$T/o"; exit 1; }
sed 's/^/    /' "$T/o"
cmds() { awk -v e="$1" '/^== /{f=index($0, "== " e) == 1} f && /^CMD/' "$T/o"; }

! grep -q '^REFUS' "$T/o" && [ "$(grep -c '^CMD' "$T/o")" = 15 ] && ok "15 commandes, aucune refusée" || ko "commandes : $(grep -c '^CMD' "$T/o")"
[ "$(grep '^CMD' "$T/o" | grep -vc 'canal 2 ')" = 0 ] && [ "$(grep '^CMD' "$T/o" | grep -vc ' UPDATE ')" = 0 ] && [ "$(grep '^CMD' "$T/o" | grep -vc 'speedy 0 ')" = 0 ] &&
	ok "toutes sur le canal ACPM 2, SPEEDY 0, fonction UPDATE seulement" || ko "canal, SPEEDY ou fonction"
[ "$(cmds W4a | grep -o 'common 0x02 valeur 0xff masque 0xff')" = "common 0x02 valeur 0xff masque 0xff" ] && ok "W4a : INT_MASK commun, tout masqué" || ko "W4a"
w=$(cmds W4b | awk '{print $9}' | tr '\n' ' ')
[ "$w" = "0x07 0x08 0x09 0x0a 0x0b 0x0c 0x0d " ] && [ "$(cmds W4b | grep -c 'valeur 0xff masque 0xff')" = 7 ] &&
	ok "W4b : INT1M..INT7M (0x07..0x0d) = 0xff, comme Samsung" || ko "W4b : $w"
cmds W4c | grep -q 'common 0x02 valeur 0xfe masque 0xff speedy 0 : 0xff -> 0xfe' && ok "W4c : INT_MASK commun = 0xfe (bit PMIC démasqué), comme Samsung" || ko "W4c"
# mots de zacpm-b1lte (sans le numéro de séquence, bits 21:16, ajouté par exynos-acpm.c)
Z=$R/scripts/test-zacpm-b1lte.sh
grep -q 'w1=0x00c08002 (reg 0x58' "$Z" && grep -q 'w1=0x00c0c002 (reg 0x60' "$Z" || ko "référence zacpm introuvable"
cmds "W5 tactile on" | sed -n 1p | grep -q 'w0=0x00000158 w1=0x00c08002 .* 0x2c -> 0xac' &&
	cmds "W5 tactile on" | sed -n 2p | grep -q 'w0=0x00000160 w1=0x00c0c002 .* 0x30 -> 0xf0' &&
	ok "W5 on : 0x58 puis 0x60, mêmes mots que zacpm-b1lte (w1 0x00c08002, 0x00c0c002), 0x2c -> 0xac, 0x30 -> 0xf0" || ko "W5 on"
cmds "W5 tactile off" | sed -n 1p | grep -q 'w0=0x00000160 w1=0x00c00002 .* 0xf0 -> 0x30' &&
	cmds "W5 tactile off" | sed -n 2p | grep -q 'w0=0x00000158 w1=0x00c00002 .* 0xac -> 0x2c' &&
	ok "W5 off : 0x60 puis 0x58, bits 7:6 effacés, tension gardée" || ko "W5 off"
cmds "W6" | sed -n 1p | grep -q 'w0=0x00000157 w1=0x00c0c002 .* 0x28 -> 0xe8' && cmds "W6" | sed -n 2p | grep -q '0xe8 -> 0x28' &&
	ok "W6 : 0x57 0x28 -> 0xe8 -> 0x28, mot de zacpm-b1lte codec (w1 0x00c0c002)" || ko "W6"
a=$(grep '^CMD' "$T/o" | awk '{print $8, $9}' | sort -u | tr '\n' ' ')
[ "$a" = "common 0x02 pmic 0x07 pmic 0x08 pmic 0x09 pmic 0x0a pmic 0x0b pmic 0x0c pmic 0x0d pmic 0x57 pmic 0x58 pmic 0x60 " ] &&
	ok "registres touchés : exactement la table d'écriture du correctif" || ko "registres : $a"
grep -q '^CMD.* 0x56 \|^CMD.* 0x5a ' "$T/o" && ko "LDO17M ou LDO21M touchée" || ok "LDO17M et LDO21M jamais touchées"

echo "sim-socle-w2w4 : $OK OK, $KO KO"
[ "$KO" = 0 ]
