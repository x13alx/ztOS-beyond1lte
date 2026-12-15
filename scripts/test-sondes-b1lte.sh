#!/bin/bash
# test-sondes-b1lte.sh : les sondes de température lues par le noyau (0.6,
# lot L3, docs/versions/06-sondes.md). Écrit pour ztOS beyond1lte, 2026-12-14.
#   B : le banc compile le VRAI module avec de faux en-têtes et le fait
#       tourner (scripts/max77705-sim/sim-sondes.c, 11 scénarios) ;
#   T : la table du module, pour tout brut de 0 à 4095 et les trois sondes,
#       comparée à lire_ntc de zchg (kernel/beyond1lte/zchg-b1lte.sh, en
#       service) : même valeur dans la table, bouts bornés hors de la table ;
#   D : le dtsi (dtc) : nœud, trois zones, point critique de la batterie ;
#   Z : lire_adc de zchg : le brut vient du noyau quand le module tient
#       l'ADC (mode reel), de devmem sinon ; jamais des deux ;
#   E : les écritures du module, lues dans sa source : trois writel, pas plus.
# Lancement : dans WSL, bash scripts/test-sondes-b1lte.sh (gcc, dtc). Moins
# de 10 s ; rien n'est compilé pour le téléphone.
set -u
ICI=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); }
ko() { KO=$((KO + 1)); echo "ECHEC : $*"; }
verif() { local m=$1; shift; if "$@"; then ok; else ko "$m"; fi; }

M=$ICI/kernel/beyond1lte/chargeur/zsondes-b1lte.c
S=$ICI/scripts/max77705-sim
Z=$ICI/kernel/beyond1lte/zchg-b1lte.sh
D=$ICI/kernel/beyond1lte/exynos9820-beyond1lte-sondes.dtsi

# --- B : le banc
mkdir -p "$T/inc/linux"
for h in $(sed -n 's/^#include <linux\/\(.*\)\.h>$/\1/p' "$M"); do
	: > "$T/inc/linux/$h.h"
done
if gcc -std=gnu11 -Wall -Werror -I"$T/inc" -include "$S/kfake-sondes.h" -c "$M" -o "$T/mod.o" &&
	gcc -std=gnu11 -Wall -Wextra -Werror -I"$S" -c "$S/sim-sondes.c" -o "$T/sim.o" &&
	gcc "$T/mod.o" "$T/sim.o" -o "$T/sim"; then
	ok
	if "$T/sim" > "$T/sim.log"; then ok; else ko "banc"; grep -v '^OK ' "$T/sim.log"; fi
	grep -q '^OK : 11 scenarios$' "$T/sim.log" && ok || ko "banc : pas « OK : 11 scenarios »"
	verif "banc : aucune ligne KO" eval '! grep -q "^KO" "$T/sim.log"'
else
	ko "compilation du banc"
	echo "sondes : $OK OK, $KO ECHEC"
	exit 1
fi

# --- T : la table contre lire_ntc de zchg
eval "$(sed -n '/^T_DATA=/p; /^T_BAT=/p; /^T_CHG=/p; /^T_USB=/p' "$Z")"
eval "$(sed -n '/^lire_ntc() {$/,/^}$/p' "$Z")"
verif "T0 lire_ntc et les tables de zchg trouvées" eval '[ -n "${T_DATA:-}" ] && [ -n "${T_BAT:-}" ] && [ -n "${T_CHG:-}" ] && [ -n "${T_USB:-}" ] && declare -F lire_ntc >/dev/null'
"$T/sim" table > "$T/table.txt"
verif "T1 table complète (3 x 4096 lignes)" eval '[ "$(wc -l < "$T/table.txt")" = 12288 ]'
compare() {	# compare NOM TABLE : nombre d'écarts avec zchg
	local nom=$1 tab=$2 n b t premier dernier ecarts=0 dedans=0
	set -- $tab; premier=$1; shift $(($# - 1)); dernier=$1
	while read -r n b t; do
		[ "$n" = "$nom" ] || continue
		if [ "$b" -lt "$premier" ]; then
			[ "$t" = 900 ] || ecarts=$((ecarts + 1))
		elif [ "$b" -gt "$dernier" ]; then
			[ "$t" = -200 ] || ecarts=$((ecarts + 1))
		else
			lire_ntc "$b" "$tab"
			[ "$t" = "$RN" ] || ecarts=$((ecarts + 1))
			dedans=$((dedans + 1))
		fi
	done < "$T/table.txt"
	[ "$dedans" = $((dernier - premier + 1)) ] || ecarts=$((ecarts + 1))
	echo "$ecarts"
}
verif "T2 batterie : égale à zchg sur toute la table" eval '[ "$(compare batterie "$T_BAT")" = 0 ]'
verif "T3 chargeur : égale à zchg sur toute la table" eval '[ "$(compare chargeur "$T_CHG")" = 0 ]'
verif "T4 prise USB : égale à zchg sur toute la table" eval '[ "$(compare usb "$T_USB")" = 0 ]'
verif "T5 monotone : jamais plus chaud quand le brut monte" eval '
	awk "{ if (\$1 == n && \$3 > t) bad++; n = \$1; t = \$3 } END { exit bad ? 1 : 0 }" "$T/table.txt"'

# --- D : le dtsi
cat > "$T/a.dts" <<EOF
/dts-v1/;
/ { #address-cells = <1>; #size-cells = <1>;
	soc: soc@0 { #address-cells = <1>; #size-cells = <1>; ranges; };
	thermal-zones { };
};
$(sed 's|^// SPDX.*||' "$D")
EOF
if dtc -q -I dts -O dtb -o "$T/a.dtb" "$T/a.dts" 2> "$T/dtc.err"; then
	ok
	N=/soc@0/adc@15c40000
	verif "D1 compatible du nœud" eval '[ "$(fdtget -t s "$T/a.dtb" $N compatible)" = "ztos,exynos9820-sondes" ]'
	verif "D2 reg 0x15c40000 0x100" eval '[ "$(fdtget -t x "$T/a.dtb" $N reg)" = "15c40000 100" ]'
	verif "D3 une cellule de capteur" eval '[ "$(fdtget -t u "$T/a.dtb" $N "#thermal-sensor-cells")" = 1 ]'
	verif "D4 ni interruption ni horloge dans le nœud" eval '[ "$(fdtget -p "$T/a.dtb" $N | sort | tr "\n" " ")" = "#thermal-sensor-cells compatible phandle reg " ]'
	verif "D5 trois zones, noms de moins de 20 caractères" eval '
		[ "$(fdtget -l "$T/a.dtb" /thermal-zones | sort | tr "\n" " ")" = "sonde-bat-thermal sonde-chg-thermal sonde-usb-thermal " ]'
	P=$(fdtget -t u "$T/a.dtb" $N phandle)
	verif "D6 cellules 0, 1, 2 : batterie, chargeur, prise" eval '
		[ "$(fdtget -t u "$T/a.dtb" /thermal-zones/sonde-bat-thermal thermal-sensors)" = "$P 0" ] &&
		[ "$(fdtget -t u "$T/a.dtb" /thermal-zones/sonde-chg-thermal thermal-sensors)" = "$P 1" ] &&
		[ "$(fdtget -t u "$T/a.dtb" /thermal-zones/sonde-usb-thermal thermal-sensors)" = "$P 2" ]'
	C=/thermal-zones/sonde-bat-thermal/trips/sonde-bat-critique
	verif "D7 batterie : critique à 60 °C, hystérésis 2 °C, relevé 5 s" eval '
		[ "$(fdtget -t u "$T/a.dtb" $C temperature)" = 60000 ] && [ "$(fdtget -t u "$T/a.dtb" $C hysteresis)" = 2000 ] &&
		[ "$(fdtget -t s "$T/a.dtb" $C type)" = critical ] &&
		[ "$(fdtget -t u "$T/a.dtb" /thermal-zones/sonde-bat-thermal polling-delay)" = 5000 ]'
	verif "D8 chargeur et prise : ni point ni relevé périodique" eval '
		[ -z "$(fdtget -l "$T/a.dtb" /thermal-zones/sonde-chg-thermal)" ] && [ -z "$(fdtget -l "$T/a.dtb" /thermal-zones/sonde-usb-thermal)" ] &&
		[ "$(fdtget -t u "$T/a.dtb" /thermal-zones/sonde-chg-thermal polling-delay)" = 0 ] &&
		[ "$(fdtget -t u "$T/a.dtb" /thermal-zones/sonde-usb-thermal polling-delay)" = 0 ]'
	verif "D9 la zone de la jauge (batterie-thermal) n'est pas touchée" eval '! grep -q "batterie-thermal {" "$D"'
else
	ko "dtc refuse le dtsi : $(cat "$T/dtc.err")"
fi

# --- Z : lire_adc de zchg, noyau ou devmem (sous dash, comme sur le téléphone)
{
	echo 'nombre() { case $1 in "" | *[!0-9A-Fa-fx]*) return 1 ;; esac; }'
	echo 'prendre_adc() { :; }; rendre_adc() { :; }; sleep() { :; }'
	echo 'devmem() { echo "$*" >> "$F/devmem"; case $# in 2) case $1 in 365166600) echo 0x80000abc ;; *) echo 0x00000060 ;; esac ;; esac; }'
	echo 'ADC=0x15c40000'
	sed -n '/^lire_adc() {$/,/^}$/p' "$Z" | sed "s|/sys/bus/platform|\$F/bus|; s|/sys/module|\$F/module|"
	echo 'lire_adc "$1"; echo "RA=$RA"'
} > "$T/lire_adc.sh"
SH=$(command -v dash || command -v bash)
faux() {	# faux DOSSIER MODE CONTENU : un faux /sys avec le module lié
	mkdir -p "$1/bus/drivers/zsondes-b1lte/15c40000.adc" "$1/module/zsondes_b1lte/parameters"
	echo "$2" > "$1/module/zsondes_b1lte/parameters/mode"
	[ "$3" = illisible ] && mkdir "$1/bus/drivers/zsondes-b1lte/15c40000.adc/brut4" ||
		echo "$3" > "$1/bus/drivers/zsondes-b1lte/15c40000.adc/brut4"
}
mkdir "$T/z1"
verif "Z1 sans module : devmem, comme avant (0xabc = 2748)" eval '
	[ "$(F=$T/z1 "$SH" "$T/lire_adc.sh" 4)" = "RA=2748" ] && [ "$(wc -l < "$T/z1/devmem")" -ge 5 ]'
faux "$T/z2" reel 1828
verif "Z2 module en reel : brut lu au noyau, devmem jamais appelé" eval '
	[ "$(F=$T/z2 "$SH" "$T/lire_adc.sh" 4)" = "RA=1828" ] && [ ! -e "$T/z2/devmem" ]'
faux "$T/z3" reel illisible
verif "Z3 reel, lecture impossible : RA=-1, pas de repli sur devmem" eval '
	[ "$(F=$T/z3 "$SH" "$T/lire_adc.sh" 4 2>/dev/null)" = "RA=-1" ] && [ ! -e "$T/z3/devmem" ]'
faux "$T/z4" dry 1828
verif "Z4 module en dry : devmem (le noyau ne touche pas l ADC)" eval '
	[ "$(F=$T/z4 "$SH" "$T/lire_adc.sh" 4)" = "RA=2748" ] && [ -e "$T/z4/devmem" ]'
faux "$T/z5" reel "18x8"
verif "Z5 reel, contenu qui n est pas un nombre : RA=-1" eval '
	[ "$(F=$T/z5 "$SH" "$T/lire_adc.sh" 4)" = "RA=-1" ] && [ ! -e "$T/z5/devmem" ]'
verif "Z6 reel, canal sans fichier (3) : devmem" eval '
	[ "$(F=$T/z2 "$SH" "$T/lire_adc.sh" 3)" = "RA=2748" ]'

# --- E : les écritures, dans la source
verif "E1 trois writel, pas plus" eval '[ "$(grep -c "writel(" "$M")" = 3 ]'
verif "E2 CON2 : le canal seul" eval 'grep -qF "writel((c2 & ~ZS_CON2_CANAL) | canal, zs->base + ZS_CON2);" "$M"'
verif "E3 CON1 : le bit de départ seul" eval 'grep -qF "writel(c1 | ZS_CON1_DEPART, zs->base + ZS_CON1);" "$M"'
verif "E4 INT_ST : 1" eval 'grep -qF "writel(1, zs->base + ZS_INT_ST);" "$M"'
verif "E5 aucune autre voie d écriture (iowrite, regmap, memcpy_toio)" eval '! grep -qE "iowrite|regmap_|memcpy_toio|__raw_writel|writeb|writew|writeq" "$M"'
verif "E6 mode=dry par défaut" eval 'grep -qF "static char *mode = \"dry\";" "$M"'
verif "E7 tables du module égales à celles de zchg" eval '
	( for p in "0x148:$T_BAT" "0x11a:$T_CHG" "0x126:$T_USB"; do
		a=$(sed -n "/${p%%:*}, /,/} },/p" "$M" | grep -o "0x[0-9a-f]*" | while read -r x; do printf "%d " "$x"; done)
		[ "${a% }" = "${p#*:}" ] || exit 1
	done )'

echo "sondes : $OK OK, $KO ECHEC"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
