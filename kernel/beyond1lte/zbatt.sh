#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/zbatt.sh
# zbatt: the Galaxy S10 5G's battery and charger, read from the MAX77705
# over I2C. Read-only: no register of the fuel gauge or the charger is
# written (CLAUDE.md rule 5: battery and charger settings stay stock); only
# the AP's ADC is driven, for the NTC temperatures.
#
# Added for OmonullOS, October 2026. Needs the I2C bus that pre-usb.sh's
# muic step brings up (build-boot.sh --muic); installed as /bin/zbatt.
# Tested on the phone (2026-10-17, bx9, run from /tmp over telnet; the
# limits line on bx13).
#
# Why not the mainline drivers: max77705_charger rewrites a dozen charger
# settings at probe (timers, currents, input limits) and enables charging;
# max17042_battery (as max77705-battery) rewrites the gauge's CGAIN,
# MiscCFG and LearnCFG. Neither is checked against the stock values yet.
#
# Sources: Samsung's drivers/battery_v2/max77705_{fuelgauge,charger}.c and
# include/linux/battery/fuelgauge/max17050_fuelgauge.h; this phone's tree:
# fuelgauge,fg_resistor = 2 (5 mOhm sense resistor), capacity 4400 mAh.
#   gauge 0x36 (16-bit, little endian): 0x05 RepCap, 0x06 RepSOC, 0x08 Temp
#     (written by Samsung's driver from its thermistor: stale here), 0x09
#     VCell, 0x0a Current, 0x0b AvgCurrent, 0x10 FullCapRep, 0x17 Cycles,
#     0x18 DesignCap, 0x19 AvgVCell, 0x00 Status
#   charger 0x69: 0xb2 INT_OK, 0xb3-0xb5 DETAILS_00-02, 0xb7-0xc3 CNFG_00-12

BUS=$(ls -d /sys/bus/platform/devices/15d60000.i2c/i2c-* 2>/dev/null | head -n1)
BUS=${BUS##*/i2c-}
[ -n "$BUS" ] || { echo "zbatt: no I2C bus for 15d60000.i2c (needs --muic)" >&2; exit 1; }

r16() {	# r16 <reg>: unsigned 16-bit gauge register
	set -- $(i2ctransfer -y "$BUS" w1@0x36 "$1" r2 2>/dev/null)
	[ $# -eq 2 ] || { echo -1; return; }
	echo $(( ($2 << 8) | $1 ))
}

s16() {	# s16 <reg>: signed
	v=$(r16 "$1")
	[ "$v" -ge 32768 ] && v=$((v - 65536))
	echo "$v"
}

r8() {
	v=$(i2cget -y "$BUS" 0x69 "$1" 2>/dev/null)
	echo "${v:-?}"
}

soc=$(r16 0x06)
vcell=$(r16 0x09)
avgv=$(r16 0x19)
cur=$(s16 0x0a)
avgc=$(s16 0x0b)
temp=$(s16 0x08)
# VCell: 78.125 uV per LSB; current: 1.5625 uV / 5 mOhm = 0.3125 mA per LSB;
# capacities: 1 mAh per LSB at 5 mOhm; cycles: 1 % per LSB
echo "battery: $((soc >> 8)).$(( (soc & 255) * 10 / 256 ))%" \
	"$((vcell * 78125 / 1000000)) mV (avg $((avgv * 78125 / 1000000)) mV)" \
	"$((cur * 3125 / 10000)) mA (avg $((avgc * 3125 / 10000)) mA, + = charging)"
echo "capacity: $(r16 0x05) of $(r16 0x10) mAh (design $(r16 0x18) mAh)," \
	"cycles $(( $(r16 0x17) / 100 )), gauge temp $((temp / 256)) C (stale without Samsung's driver)," \
	"status $(printf 0x%04x "$(r16 0x00)")"

d0=$(r8 0xb3)
d1=$(r8 0xb4)
c0=$(r8 0xb7)
case $(( (d0 >> 5) & 3 )) in
	3) chgin="valid" ;;
	2) chgin="over voltage" ;;
	1) chgin="weak (below battery + headroom)" ;;
	*) chgin="none" ;;
esac
case $((d1 & 15)) in
	0|1|2) chg="charging (dtls $((d1 & 15)))" ;;
	3|4) chg="full / top-off (dtls $((d1 & 15)))" ;;
	5|6|7) chg="not charging (dtls $((d1 & 15)))" ;;
	8|10|11) chg="off (dtls $((d1 & 15)))" ;;
	*) chg="dtls $((d1 & 15))" ;;
esac
echo "charger: input $chgin, $chg, battery dtls $(( (d1 >> 4) & 7 ))," \
	"mode $((c0 & 15)), charger watchdog $( [ $(( (c0 >> 4) & 1 )) -eq 1 ] && echo on || echo off)"
# Limits as Samsung's driver reads them: CNFG_09 (0xc0) CHGIN_ILIM bits 6:0,
# (code + 1) * 25 mA, 100 mA at 0-3; CNFG_02 (0xb9) CHG_CC bits 5:0, 50 mA
# per step, 100 mA at 0-2. Whatever S-Boot set for the cable it saw at boot.
ilim=$(( $(r8 0xc0) & 0x7f ))
cc=$(( $(r8 0xb9) & 0x3f ))
[ $ilim -le 3 ] && ilim=100 || ilim=$(( (ilim + 1) * 25 ))
[ $cc -le 2 ] && cc=100 || cc=$((cc * 50))
echo "limits: input $ilim mA, charge $cc mA (set by S-Boot)"
# NTC temperatures through the AP's ADC (0x15c40000, exynos-adc-v3, the
# CMGP block S-Boot leaves running): the battery (channel 4), the charger
# (3) and the USB port (1), as Samsung's sec_battery reads them (io-channels
# adc-temp, adc-chg-temp, adc-usb-temp). The only writes in this script go
# to that ADC: CON2's channel select and CON1's start bit, then INT_ST to
# clear (Samsung's exynos_adc.c v2/v3 conversion). Tables from the stock
# tree (battery,*_table_adc/_data, 0.1 C): linear between points, as
# sec_battery does.
#
# Modifié pour ztOS beyond1lte (2026-12-12, décision de x13alx, branche
# 052-reveils ; comme lire_adc de zchg-b1lte.sh, journal du 2026-12-12) :
# - plus de « $(( $(devmem $ADC 32) | 1 )) » : une lecture vide (devmem tué)
#   y est une erreur fatale du shell. CON2 et CON1 sont lus dans une
#   variable et vérifiés ; illisibles : plus d'écriture, verrou rendu, -1
#   (comme une conversion qui ne finit pas) ;
# - zbatt tué (TERM, INT : Ctrl+C, HUP : session fermée) pendant la lecture
#   laissait /run/adc.lock (environ 1 fois sur 10 sous TERM) : zchg n'avait
#   plus de températures (santé ntc, arrêt de la charge). Le verrou est
#   maintenant le FICHIER /run/adc.lock, qui contient le PID de son
#   détenteur (le même schéma que zchg, voir prendre_adc / rendre_adc dans
#   zchg-b1lte.sh) : pris par le shell lui-même (set -C, aucun processus
#   lancé), rendu par rm seulement s'il contient notre PID. Le piège (INT,
#   TERM, HUP) le rend, puis zbatt meurt par le même signal, comme avant ;
# - lire_adc pose RA au lieu d'un $(adc …) : sans sous-shell, le piège voit
#   le verrou. Mêmes accès à l'ADC, dans le même ordre, mêmes valeurs ;
#   aucune écriture nouvelle (règle 11). Sortie inchangée ;
# - verrou laissé par un détenteur mort (KILL) : repris, sans processus
#   lancé, par marqueur exclusif /run/adc.lock.mort.<PID> (même schéma et
#   mêmes limites que zchg, voir prendre_adc dans zchg-b1lte.sh).
ADC=0x15c40000
pid_mort() { case $1 in '' | *[!0-9]*) return 1 ;; esac; [ ! -d "/proc/$1" ]; }
prendre_adc() {
	set -C; { echo $$ > /run/adc.lock; } 2>/dev/null; r=$?; set +C
	[ $r = 0 ] && return 0
	p=; { read -r p < /run/adc.lock; } 2>/dev/null
	pid_mort "$p" || return 1
	m=/run/adc.lock.mort.$p
	while :; do
		set -C; { echo $$ > "$m"; } 2>/dev/null; r=$?; set +C
		[ $r = 0 ] && break
		q=; { read -r q < "$m"; } 2>/dev/null
		pid_mort "$q" || return 1
		m=$m.$q
	done
	q=; { read -r q < /run/adc.lock; } 2>/dev/null
	[ "$q" = "$p" ] || return 1
	{ echo $$ > /run/adc.lock; } 2>/dev/null
}
rendre_adc() {	# rm seulement si le verrou est à zbatt ; refait si rm a été tué
	for n in 1 2; do
		p=; { read -r p < /run/adc.lock; } 2>/dev/null
		[ "$p" = "$$" ] || return 0
		rm -f /run/adc.lock
	done
}
tue_soi() {	# tue_soi INT|TERM|HUP : verrou rendu s'il est à zbatt, puis le signal
	trap '' INT TERM HUP
	set +C
	rendre_adc
	trap - "$1"
	kill -"$1" $$
	exit 1
}
nombre() { case $1 in '' | *[!0-9A-Fa-fx]*) return 1 ;; esac; }
lire_adc() {	# lire_adc <channel>: RA = 12-bit raw value, or -1 (/run/adc.lock: zchg)
	k=0
	until prendre_adc; do
		k=$((k + 1)); [ $k -gt 20 ] && { RA=-1; return; }; sleep 0.1
	done
	c2=$(devmem $((ADC + 4)) 32)
	nombre "$c2" || { rendre_adc; RA=-1; return; }
	devmem $((ADC + 4)) 32 $(( (c2 & ~0xf) | $1 ))
	c1=$(devmem $ADC 32)
	nombre "$c1" || { rendre_adc; RA=-1; return; }
	devmem $ADC 32 $(( c1 | 1 ))
	i=0
	while [ $i -lt 100 ]; do
		d=$(devmem $((ADC + 8)) 32)
		[ $((d >> 31)) -eq 1 ] && break
		i=$((i + 1))
	done
	devmem $((ADC + 0x14)) 32 1
	rendre_adc
	if [ $i -lt 100 ]; then RA=$((d & 0xfff)); else RA=-1; fi
}
trap 'tue_soi INT' INT; trap 'tue_soi TERM' TERM; trap 'tue_soi HUP' HUP
ntc() {	# ntc <raw> <adc table> <temp table>: 0.1 C, tables low ADC first
	set -- "$1" $2 -- $3
	raw=$1; shift
	n=0; for x; do [ "$x" = -- ] && break; n=$((n + 1)); done
	i=0; pa=; pt=
	for x; do
		[ "$x" = -- ] && break
		eval "ta=\${$((n + 2 + i))}"
		if [ "$raw" -le "$x" ]; then
			[ -z "$pa" ] && { echo "$ta"; return; }
			echo $(( pt + (ta - pt) * (raw - pa) / (x - pa) ))
			return
		fi
		pa=$x; pt=$ta; i=$((i + 1))
	done
	echo "$pt"
}
T_DATA="900 850 800 750 700 650 600 550 500 450 400 350 300 250 200 150 100 50 0 -50 -100 -150 -200"
# Modifié pour ztOS beyond1lte (phase 2d, novembre 2026) : tables NTC du S10,
# arbre « live » (releves/06-live.dts) l.15761 battery,temp_table_adc,
# l.15765 battery,chg_temp_table_adc, l.15763 battery,usb_temp_table_adc ;
# températures l.15762/15764/15766 (identiques à T_DATA). Affichage seulement.
T_BAT="328 378 437 504 585 680 788 914 1059 1224 1407 1608 1828 2058 2291 2425 2747 2963 3153 3321 3467 3590 3689"
T_CHG="282 333 392 460 541 636 745 867 1016 1182 1366 1562 1787 2011 2256 2466 2712 2931 3123 3296 3443 3570 3673"
T_USB="294 346 408 482 567 667 780 911 1058 1224 1405 1604 1816 2039 2259 2473 2688 2884 3060 3213 3346 3445 3544"
c10() { [ "$1" -lt 0 ] && echo "-$(( -$1 / 10 )).$(( -$1 % 10 ))" || echo "$(($1 / 10)).$(($1 % 10))"; }
lire_adc 4; tb=$RA; lire_adc 3; tc=$RA; lire_adc 1; tu=$RA
echo "ntc: battery $(c10 "$(ntc "$tb" "$T_BAT" "$T_DATA")") C, charger $(c10 "$(ntc "$tc" "$T_CHG" "$T_DATA")") C," \
	"usb port $(c10 "$(ntc "$tu" "$T_USB" "$T_DATA")") C (adc $tb $tc $tu)"
if [ "$1" = -v ]; then
	l="charger regs:"
	for r in 0xb2 0xb3 0xb4 0xb5 0xb7 0xb8 0xb9 0xba 0xbb 0xbc 0xbd 0xbe 0xbf 0xc0 0xc1 0xc2 0xc3; do
		l="$l $r=$(r8 $r)"
	done
	echo "$l"
fi
