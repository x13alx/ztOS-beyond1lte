#!/bin/bash
# sim-socle-w7.sh : simulation de l'écriture W7 du socle, la RTC du S2MPS19
# par le noyau (docs/versions/06-socle.md section 20). Le vrai rtc-s5m.c de
# Linux 7.3.7 corrigé (patch-rtc-s5m-s2mps19.py), notre sec-acpm.c corrigé
# et exynos-acpm-pmic.c corrigé (patch-acpm-exynos9820.py, mot 3 à 0), sans
# modification, contre un modèle de la RTC (scripts/sim-socle/sim-w7.c).
# Dans WSL, quelques secondes. Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-14.
#
#   bash scripts/sim-socle-w7.sh [-v]        -v : toute la sortie du modèle
# Comparaisons : registres et bits de zrtc-b1lte (en service), valeurs de
# Samsung (rtc-s2mps19.c). Variable : ZT_K.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
K=${ZT_K:-$HOME/src/linux-7.3.7}
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

# copies corrigées : ACPM (pmic), MFD, RTC
C=$T/k
mkdir -p "$C/drivers/mfd" "$C/drivers/regulator" "$C/drivers/rtc" "$C/drivers/firmware/samsung" "$C/include/linux/mfd/samsung"
cp "$K"/drivers/mfd/sec-{acpm,common,irq}.c "$K/drivers/mfd/sec-core.h" "$C/drivers/mfd/"
cp "$K/drivers/regulator/Makefile" "$C/drivers/regulator/"
cp "$K/drivers/rtc/rtc-s5m.c" "$C/drivers/rtc/"
cp "$K"/drivers/firmware/samsung/*.[ch] "$C/drivers/firmware/samsung/"
cp "$K/include/linux/mfd/samsung/"*.h "$C/include/linux/mfd/samsung/"
python3 -I "$R/scripts/patch-acpm-exynos9820.py" "$C" && python3 -I "$R/scripts/patch-sec-s2mps19.py" "$C" "$R" &&
	python3 -I "$R/scripts/patch-rtc-s5m-s2mps19.py" "$C" && ok "trois correctifs posés sur une copie de 7.3.7 (ACPM, S2MPS19, RTC)" || { ko "correctifs"; exit 1; }

I=$T/inc; mkdir -p "$I/linux/firmware/samsung" "$I/linux/mfd"
for h in array_size bitops bits bitfield device ktime types module of platform_device pm property regmap \
	i2c bcd reboot rtc delay; do
	echo '#include "kstub-rtc.h"' > "$I/linux/$h.h"
done
cp "$K/include/linux/firmware/samsung/exynos-acpm-protocol.h" "$I/linux/firmware/samsung/"
cp -r "$C/include/linux/mfd/samsung" "$I/linux/mfd/"
gcc -std=gnu11 -Wall -Wno-type-limits -O1 -I "$R/scripts/sim-socle" -I "$I" \
	-DSEC_ACPM_C="\"$C/drivers/mfd/sec-acpm.c\"" -DACPM_PMIC_C="\"$C/drivers/firmware/samsung/exynos-acpm-pmic.c\"" \
	-DRTC_C="\"$C/drivers/rtc/rtc-s5m.c\"" -o "$T/sim" "$R/scripts/sim-socle/sim-w7.c" 2> "$T/cc"
[ -x "$T/sim" ] && ok "vrai code compilé contre le modèle ($(grep -c 'warning:' "$T/cc") avertissement(s))" || { ko "compilation"; head -n 40 "$T/cc"; exit 1; }
grep -m 5 'warning:' "$T/cc"

"$T/sim" > "$T/o" 2>&1 || { ko "la simulation s'arrête"; cat "$T/o"; exit 1; }
if [ "${1:-}" = -v ]; then sed 's/^/    /' "$T/o"; else grep -E '^(==|SONDE|HEURE|LUE|ALARME|BILAN|ECRITS|REFUS|FAUTE|COMPTEUR)' "$T/o" | sed 's/^/    /'; fi
entre() { awk -v a="== $1" -v b="== $2" 'index($0, a) == 1 {f=1} index($0, b) == 1 {f=0} f' "$T/o"; }
cmds() { entre "$1" "$2" | grep '^CMD' | sed 's/^CMD    canal 2 w0=0x[0-9a-f]* w1=0x[0-9a-f]* w2=0x[0-9a-f]* w3=0x[0-9a-f]* : //' | tr '\n' '|'; }

! grep -q '^FAUTE  ' "$T/o" && ok "aucune faute : mot 3 à 0 dans chaque commande simple, canal 2, SPEEDY 0, tables du regmap respectées" || ko "fautes : $(grep -c '^FAUTE  ' "$T/o")"
# une lecture simple passe par le bus de sec-acpm.c (regmap : bus->read d'un
# octet) : BULK_READ de 1, comme dans le vrai noyau ; Samsung se sert de
# BULK_READ pour l'heure (acpm_mfd.c, rtc-s2mps19.c)
[ "$(cmds 1 2)" = "BULK_READ rtc 0x00 x1 -> 02|BULK_READ rtc 0x03 x1 -> f0|" ] && grep -q '^BILAN  sonde : commandes 2, ecritures 0' "$T/o" &&
	ok "sonde : deux lectures (CTRL, CAP_SEL), AUCUNE écriture (7.3.7 réécrirait CTRL puis AUDR)" || ko "sonde : $(cmds 1 2)"
grep -q '^IRQ    42 « rtc-alarm0 »' "$T/o" && grep -q 'rtc enregistrée, alarme oui' "$T/o" && ok "sonde : interruption « alarm » (RTCA0) demandée, RTC enregistrée avec alarme" || ko "sonde : interruption ou enregistrement"
[ "$(cmds 2 3)" = "UPDATE rtc 0x02 valeur 0x01 masque 0x01 : 0x00 -> 0x00|BULK_READ rtc 0x05 x7 -> 1e 14 0a 02 0e 0c 1a|" ] &&
	entre 2 3 | grep -q '^ATTEND 1000 us' && entre 2 3 | grep -q '^HEURE  lue 2026-12-14 10:20:30' &&
	ok "lecture : RUDR (masqué, comme zrtc-b1lte), 1 ms, 7 registres de 0x05 ; 2026-12-14 10:20:30" || ko "lecture : $(cmds 2 3)"
c=$(cmds 3 4)
[ "${c%%|BULK_READ rtc 0x02*}" = "BULK_WRITE rtc 0x05 x7 <- 07 15 0a 02 0e 0c 1a|UPDATE rtc 0x02 valeur 0x02 masque 0x02 : 0x00 -> 0x00" ] &&
	grep -q '^COMPTEUR 10:21:07' "$T/o" && grep -q '^HEURE  relue 2026-12-14 10:21:07' "$T/o" &&
	ok "écriture (RTC_SYSTOHC) : 7 registres de 0x05 puis WUDR (bit 1) ; le compteur prend l'heure" || ko "écriture : $c"
e=$(entre 4 5 | grep '^ALARME')
[ "$e" = "ALARME armee : 80 80 87 04 8f 8c 9a" ] && ok "alarme : 07:00:00 le 15/12/2026, bit d'armement (7) sur seconde, minute, heure, jour, mois, année ; jour de semaine (0x04) non armé (Samsung l'arme aussi : sans effet, la date suffit)" || ko "alarme : $e"
[ "$(entre 4 5 | grep -c '^CMD.* UPDATE rtc 0x02 valeur 0x10 masque 0x10')" -ge 2 ] && ok "alarme : AUDR (bit 4) après chaque écriture de l'alarme" || ko "alarme : AUDR"
entre 5 6 | grep -q '^LUE    code 0, armee 1, en attente 0' && entre 5 6 | grep -q '^LUE    code 0, armee 1, en attente 1' &&
	entre 5 6 | grep -q '^CMD.* BULK_READ pmic 0x0f x1' && ok "lecture de l'alarme : armée ; en attente par STATUS2 bit 2 (pmic 0x0f), comme Samsung et zrtc-b1lte" || ko "lecture de l'alarme"
[ "$(entre 6 7 | grep '^ALARME')" = "ALARME armee : 00 00 07 04 0f 0c 1a" ] && ok "désarmement : bits d'armement effacés, AUDR" || ko "désarmement : $(entre 6 7 | grep '^ALARME')"
w=$(grep '^ECRITS' "$T/o")
[ "$w" = "ECRITS rtc:0x02 rtc:0x05 rtc:0x06 rtc:0x07 rtc:0x08 rtc:0x09 rtc:0x0a rtc:0x0b rtc:0x0c rtc:0x0d rtc:0x0e rtc:0x0f rtc:0x10 rtc:0x11 rtc:0x12" ] &&
	ok "registres écrits : UPDATE, heure (0x05-0x0b), alarme 0 (0x0c-0x12) ; jamais CTRL, WTSR_SMPL, CAP_SEL, MSEC, alarme 1, ni le bloc pmic ou common" || ko "registres écrits : $w"
for s in "7 8:perdue-ctrl:CTRL 0x00" "8 9:perdue-capsel:CAP_SEL 0x00" "9 fin:bcd:CTRL 0x03 (BCD)"; do
	a=${s%%:*} r=${s#*:}; n=${r%%:*}; l=${r#*:}
	entre "${a% *}" "${a#* }" | grep -q '^SONDE  -19' && grep -q "^BILAN  $n : commandes 2, ecritures 0" "$T/o" &&
		ok "sonde, $l : refusée (-ENODEV), rien écrit" || ko "sonde, $l"
done
# zrtc-b1lte en service : mêmes registres, mêmes bits
Z=$R/kernel/beyond1lte/rtc/zrtc-b1lte.c
grep -q '^#define ZR_RTC_UPDATE	0x02' "$Z" && grep -q '^#define ZR_RTC_SEC	0x05' "$Z" && grep -q '^#define ZR_RTC_A0SEC	0x0c' "$Z" &&
	grep -q '^#define ZR_RUDR		0x01' "$Z" && grep -q '^#define ZR_WUDR		0x02' "$Z" && grep -q '^#define ZR_AUDR		0x10' "$Z" &&
	ok "zrtc-b1lte (en service) : UPDATE 0x02, SEC 0x05, A0SEC 0x0c, RUDR 0x01, WUDR 0x02, AUDR 0x10 : les mêmes" || ko "zrtc-b1lte : constantes"

echo "sim-socle-w7 : $OK OK, $KO KO"
[ "$KO" = 0 ]
