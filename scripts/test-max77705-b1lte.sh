#!/bin/bash
# test-max77705-b1lte : ligne 4 de la 0.5.2, simulation de la marche 1
# et de la marche 2 (écrite) (MAX77705 tenu par le noyau ;
# docs/versions/052-max77705.md). Écrit pour ztOS beyond1lte, 2026-12-12.
# Sans root, rien sur le téléphone, < 1 min (4 s). Tout écart : KO, code 1.
#
#   scripts/test-max77705-b1lte.sh            (dans WSL)
#
# Le VRAI code des pilotes de Linux 7.3.7 (cœur drivers/mfd/max77705.c,
# chargeur drivers/power/supply/max77705_charger.c, jauge
# drivers/power/supply/max17042_battery.c, vibreur
# drivers/input/misc/max77693-haptic.c, voyants drivers/leds/leds-max77705.c)
# est compilé par le gcc du PC avec de faux en-têtes noyau
# (scripts/max77705-sim/kfake.h, kfake.c) et tourne contre une fausse puce
# partie de l'état relevé après S-Boot. Chaque écriture est journalisée
# (« ECRIT adresse:registre ancien -> nouveau [phase] ») puis comparée à la
# valeur de Samsung (scripts/max77705-sim/sim.c, sources citées).
#
# A : les sites d'écriture des pilotes (grep), pour savoir ce que la
#     simulation doit couvrir.
# B : cœur de 7.3.7 tel quel, révision 2 : refus.
# C : cœur avec le correctif de révision (scripts/patch-max77705-rev2.py,
#     appliqué à une copie ; PASS2 seule, règle prise chez OM 20f4947 et B0
#     e4852ec3 : max77705-private.h:60, max77705.c:107-109) : marche 2
#     (cœur + jauge), avec et sans alerte de jauge, jauge sans rsns, marche 3
#     (vibreur), et pour mémoire le chargeur (marche 4, hors lot).
# M : (2026-12-12, second lot) la marche 2 TELLE QU'ÉCRITE : DTB compilés
#     (cpp + dtc) depuis nos fichiers, avec et sans
#     exynos9820-beyond1lte-max77705.dtsi, relus par fdtget et donnés au
#     banc (dt-gen.h) : exactement 0x66:0x02, 0x66:0x23, 0x36:0x03 ; rien à
#     0x69 ni à 0x25 ; sans le dtsi, aucun nœud et aucune écriture.
# E : choix_max77705 et controle_dtb_max77705, extraits de build-boot, sur
#     ces DTB et sur 13 pièges ; câblage de MAX77705=1 dans build-boot.
# Z : un seul propriétaire : vcell de zchg et ic de pre-usb, avec et sans la
#     jauge tenue par le noyau (faux sysfs, faux i2cget, sous dash).
# R : (2026-12-12) dtsi, marche2, marche3 et chargeur-cable rejoués depuis
#     le relevé avec câble (sim.c, releve_cable ; « sim SCÉNARIO releve ») ;
#     R7 compare la table au relevé brut hors Git (RELEVE), s'il est là.
#     RS : (quatrième lot) dtsi, marche2, marche3 et chargeur-sans-cable
#     depuis le relevé sans câble (releve_sans_cable ; « sim SCÉNARIO
#     releve-sans-cable ») ; RS7 compare la table au relevé brut (RELEVE_SC).
#     RL : (sixième lot) la ligne gpa1-6 relevée basse sous #97 : le #101
#     rejoué depuis elle (« sim ligne* releve ») ; masque puis request_irq.
# V : (2026-12-12, marche 3, branche 052-max77705-m3) le plafond de 75 %
#     (scripts/patch-max77693-haptic-plafond.py, sur une copie du pilote,
#     utilisée par TOUS les scénarios) ; le DTB de la marche 3 (avec
#     exynos9820-beyond1lte-vibreur.dtsi) : sonde sans écriture de plus, puis
#     MCONFIG 0x82 -> 0xc2 -> 0x82 seulement, depuis l'état supposé et les
#     deux relevés ; les états du PWM (lignes « PWM ») gardés pour
#     scripts/test-vibreur-b1lte.sh (VIB_PWM=fichier) ; controle_dtb_max77705
#     avec VO=1.
# Variables : LINUX (défaut ~/src/linux-7.3.7 ; il faut aussi ses
# arch/arm64/boot/dts/exynos et scripts/dtc/include-prefixes), et dtc, fdtget, cpp.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SIM=$SRC/scripts/max77705-sim
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

[ -f "$LINUX/drivers/mfd/max77705.c" ] || { echo "KO  Linux 7.3.7 absent : $LINUX"; exit 1; }
grep -q '^SUBLEVEL = 7$' "$LINUX/Makefile" && grep -q '^PATCHLEVEL = 3$' "$LINUX/Makefile" &&
	grep -q '^VERSION = 7$' "$LINUX/Makefile" || { echo "KO  $LINUX n'est pas 7.3.7"; exit 1; }

MFD=drivers/mfd/max77705.c
CHG=drivers/power/supply/max77705_charger.c
FG=drivers/power/supply/max17042_battery.c
HAP=drivers/input/misc/max77693-haptic.c
LED=drivers/leds/leds-max77705.c

# A : sites d'écriture (appels qui écrivent à la puce), par pilote
ecr() { grep -cE 'regmap_(write|update_bits|field_write|set_bits|clear_bits|write_bits)\(' "$LINUX/$1"; }
echo "== A : sites d'écriture dans 7.3.7"
for f in $MFD $CHG $FG $HAP $LED; do printf '   %-45s %s\n' "$f" "$(ecr $f)"; done
egal "A1 cœur : une seule écriture (MAINCTRL1, l.112)" "1" "$(ecr $MFD)"
egal "A2 cœur : la révision 3 seule acceptée (l.108)" "1" "$(grep -c 'if (pmic_rev != MAX77705_PASS3)' "$LINUX/$MFD")"
vrai "A3 jauge : table i2c sans max77705-battery" \
	test "$(sed -n '/^static const struct i2c_device_id max17042_id\[\]/,/^};/p' "$LINUX/$FG" | grep -c max77705)" = 0
vrai "A4 jauge : max77705-battery dans la table plate-forme" \
	test "$(sed -n '/^static const struct platform_device_id max17042_platform_id\[\]/,/^};/p' "$LINUX/$FG" | grep -c '"max77705-battery"')" = 1
vrai "A5 simple-mfd-i2c : cellules max77705-battery et max77705-hwmon" \
	test "$(sed -n '/max77705_sensor_cells\[\] = {/,/^};/p' "$LINUX/drivers/mfd/simple-mfd-i2c.c" | grep -c 'max77705-\(battery\|hwmon\)')" = 2

# faux en-têtes : ceux de la puce sont ceux de 7.3.7, le reste renvoie à kfake.h
I=$T/inc
mkdir -p "$I/linux/mfd" "$I/linux/power" "$I/linux/regulator"
for h in mfd/max77705-private.h mfd/max77693-common.h mfd/max77693.h mfd/max77693-private.h \
	mfd/max77843-private.h power/max77705_charger.h power/max17042_battery.h; do
	cp "$LINUX/include/linux/$h" "$I/linux/$h"
done
for h in i2c interrupt mfd/core pm module regmap of devm-helpers platform_device power_supply \
	acpi init slab delay err input pwm string_choices workqueue regulator/consumer \
	led-class-multicolor leds; do
	echo '#include "kfake.h"' > "$I/linux/$h.h"
done
mkdir -p "$T/src"
for f in $MFD $CHG $FG $HAP $LED; do cp "$LINUX/$f" "$T/src/"; done
# le VRAI correctif de révision (scripts/patch-max77705-rev2.py, celui que
# build-boot applique), sur une copie de l'arbre
PR=$SRC/scripts/patch-max77705-rev2.py
mkdir -p "$T/k/drivers/mfd"
cp "$T/src/max77705.c" "$T/k/drivers/mfd/max77705.c"
vrai "A6 correctif : s'applique" python3 -I "$PR" "$T/k"
cp "$T/k/drivers/mfd/max77705.c" "$T/src/max77705-rev2.c"
vrai "A6b correctif : idempotent (2e passage sans effet)" bash -c 'python3 -I "$1" "$2" && cmp -s "$2/drivers/mfd/max77705.c" "$3"' _ "$PR" "$T/k" "$T/src/max77705-rev2.c"
egal "A6c correctif : la condition devient PASS2 seule, plus un commentaire et un message" \
	"< 	if (pmic_rev != MAX77705_PASS3)|> 	/* ztos beyond1lte: MD15 PASS2 only (scripts/patch-max77705-rev2.py) */|> 	if (pmic_rev != MAX77705_PASS2)|> 	dev_info(dev, \"Rev.0x%x accepted (beyond1lte)\\n\", pmic_rev);" \
	"$(diff "$T/src/max77705.c" "$T/src/max77705-rev2.c" | grep '^[<>]' | paste -sd'|')"
vrai "A6d correctif : refuse un arbre où la ligne a changé" bash -c '
	mkdir -p "$2/x/drivers/mfd"; sed "s/MAX77705_PASS3)/MAX77705_PASS1)/" "$3" > "$2/x/drivers/mfd/max77705.c"; ! python3 -I "$1" "$2/x" 2>/dev/null' _ "$PR" "$T" "$T/src/max77705.c"
# V : le VRAI plafond du vibreur (scripts/patch-max77693-haptic-plafond.py,
# celui que build-boot applique), sur une copie ; la copie corrigée sert à
# tous les scénarios (c'est le pilote que le BOOT compile)
PP=$SRC/scripts/patch-max77693-haptic-plafond.py
mkdir -p "$T/k/drivers/input/misc"
cp "$T/src/max77693-haptic.c" "$T/k/drivers/input/misc/max77693-haptic.c"
vrai "V1 plafond : s'applique" python3 -I "$PP" "$T/k"
cp "$T/k/drivers/input/misc/max77693-haptic.c" "$T/src/max77693-haptic-plafond.c"
vrai "V1b plafond : idempotent (2e passage sans effet)" bash -c 'python3 -I "$1" "$2" && cmp -s "$2/drivers/input/misc/max77693-haptic.c" "$3"' _ "$PP" "$T/k" "$T/src/max77693-haptic-plafond.c"
egal "V1c plafond : quatre lignes ajoutées, la MAX77705 seule, rapport divisé par 2" \
	"> 	/* ztos beyond1lte: MAX77705 drive capped at 75 % (Samsung's|> 	 * haptic,duty 0x8f0d of 0xbebc; scripts/patch-max77693-haptic-plafond.py) */|> 	if (haptic->dev_type == TYPE_MAX77705)|> 		haptic->pwm_duty /= 2;" \
	"$(diff "$T/src/max77693-haptic.c" "$T/src/max77693-haptic-plafond.c" | grep '^[<>]' | paste -sd'|')"
vrai "V1d plafond : refuse un pilote où le calcul a changé" bash -c '
	mkdir -p "$2/y/drivers/input/misc"; sed "s/MAX_MAGNITUDE_SHIFT);/MAX_MAGNITUDE_SHIFT) + 1;/" "$3" > "$2/y/drivers/input/misc/max77693-haptic.c"
	! python3 -I "$1" "$2/y" 2>/dev/null' _ "$PP" "$T" "$T/src/max77693-haptic.c"
cp "$T/src/max77693-haptic-plafond.c" "$T/src/max77693-haptic.c"

# l'arbre matériel : DTB compilés (cpp + dtc) depuis nos fichiers, comme
# build-boot l'assemble pour root (usb, muic, keys ; le reste ne touche ni au
# bus 15d60000 ni à pinctrl@15850000, sauf touch et rtc qui l'activent aussi)
EX=$LINUX/arch/arm64/boot/dts/exynos
DTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-max77705.dtsi
VDTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-vibreur.dtsi
dtb() {	# dtb NOM [dtsi de la MAX77705] [sans-keys] [dtsi du vibreur]
	local w=$T/dt-$1
	rm -rf "${w:?}"; mkdir -p "$w"; cp -r "$EX/." "$w/"
	cp "$SRC/kernel/beyond1lte/exynos9820.dtsi" "$SRC/kernel/beyond1lte/exynos9820-beyond1lte.dts" "$SRC"/kernel/beyond1lte/exynos9820-beyond1lte-*.dtsi "$w/"
	printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
	[ -n "${3:-}" ] || printf '#include "exynos9820-beyond1lte-keys.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
	if [ -n "${2:-}" ]; then cp "$2" "$w/exynos9820-beyond1lte-max77705.dtsi"; printf '#include "exynos9820-beyond1lte-max77705.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"; fi
	if [ -n "${4:-}" ]; then cp "$4" "$w/exynos9820-beyond1lte-vibreur.dtsi"; printf '#include "exynos9820-beyond1lte-vibreur.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"; fi
	rm -f "$T/$1.dtb"
	cpp -nostdinc -undef -x assembler-with-cpp -D__DTS__ -I "$w" -I "$LINUX/scripts/dtc/include-prefixes" \
		"$w/exynos9820-beyond1lte.dts" 2>/dev/null | dtc -q -I dts -O dtb -o "$T/$1.dtb" - 2>/dev/null && [ -s "$T/$1.dtb" ]
}
# gen DTB SORTIE : les nœuds du bus 15d60000 et leurs enfants, relus par
# fdtget et écrits en C pour le banc (struct device_node de kfake.h) ; un
# « status » autre que okay devient la propriété « disabled » du banc
CHAINES=' compatible status pinctrl-names name '
gen() {
	local b=$1 bus=/soc@0/i2c@15d60000 i=0 j n c p v nb ph pp ip
	local -a no pa
	for n in $(fdtget -l "$b" $bus 2>/dev/null); do
		no[i]=$bus/$n; pa[i]=-1; j=$i; i=$((i + 1))
		for c in $(fdtget -l "$b" $bus/$n 2>/dev/null); do no[i]=$bus/$n/$c; pa[i]=$j; i=$((i + 1)); done
	done
	{
	echo "#define GEN_N $i"
	echo "static struct device_node gen_nodes[GEN_N + 1] = {"
	for ((j = 0; j < i; j++)); do
		printf '\t{ .name = "%s", .compatible = "%s", .props = {' "${no[j]##*/}" "$(fdtget -t s "$b" "${no[j]}" compatible 2>/dev/null)"
		nb=0
		for p in $(fdtget -p "$b" "${no[j]}"); do
			case $CHAINES in *" $p "*)
				if [ "$p" = status ] && [ "$(fdtget -t s "$b" "${no[j]}" status)" != okay ]; then
					printf ' { "disabled", 0, { 0 } },'; nb=$((nb + 1))
				fi
				continue ;;
			esac
			v=$(fdtget -t u "$b" "${no[j]}" "$p" 2>/dev/null) || { echo "gen : $p illisible" >&2; return 1; }
			set -- $v
			[ $# -le 4 ] || { echo "gen : $p a plus de 4 cellules" >&2; return 1; }
			printf ' { "%s", %d, { %s } },' "$p" $# "$(printf '%s' "${v:-0}" | tr ' ' ',')"
			nb=$((nb + 1))
		done
		printf ' }, .nprops = %d },\n' $nb
	done
	echo "	{ .name = NULL } };"
	printf 'static const int gen_parent[GEN_N + 1] = {'; for ((j = 0; j < i; j++)); do printf ' %s,' "${pa[j]}"; done; echo ' -1 };'
	printf 'static const int gen_irqpar[GEN_N + 1] = {'
	for ((j = 0; j < i; j++)); do
		ip=-1; pp=$(fdtget -t u "$b" "${no[j]}" interrupt-parent 2>/dev/null)
		if [ -n "$pp" ]; then
			for ((c = 0; c < i; c++)); do ph=$(fdtget -t u "$b" "${no[c]}" phandle 2>/dev/null); [ "$ph" = "$pp" ] && ip=$c; done
		fi
		printf ' %s,' $ip
	done
	echo ' -1 };'
	} > "$2"
}
echo "== arbre matériel : DTB compilés depuis nos fichiers"
mkdir -p "$T/gen-avec" "$T/gen-sans" "$T/gen-vib"
if dtb avec "$DTSI" && dtb sans && dtb vib "$DTSI" "" "$VDTSI"; then OK "A9 DTB compilés (cpp, dtc), avec et sans le dtsi, et marche 3 (vibreur)"
else KO "A9 DTB non compilés (cpp, dtc, $EX)"; echo "BILAN : $ok OK, $ko KO"; exit 1; fi
if gen "$T/avec.dtb" "$T/gen-avec/dt-gen.h" && gen "$T/sans.dtb" "$T/gen-sans/dt-gen.h" &&
	gen "$T/vib.dtb" "$T/gen-vib/dt-gen.h"; then OK "A10 nœuds du bus relus (fdtget) pour le banc"
else KO "A10 relecture du DTB"; echo "BILAN : $ok OK, $ko KO"; exit 1; fi
echo "   ce que le banc reçoit (avec le dtsi) :"; sed 's/^/   | /' "$T/gen-avec/dt-gen.h"
echo "   ce que le banc reçoit (marche 3, vibreur) :"; sed 's/^/   | /' "$T/gen-vib/dt-gen.h"

CF=(-std=gnu11 -DCONFIG_OF -I"$SIM" -I"$I" -include "$SIM/kfake.h")
CW=(-Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Werror)
compile() {	# $1 sortie, $2 cœur, $3 dossier de dt-gen.h
	gcc "${CF[@]}" -w -c "$T/src/$2" -o "$T/mfd-$1.o" &&
		gcc "${CF[@]}" -w -c "$T/src/max77705_charger.c" -o "$T/chg.o" &&
		gcc "${CF[@]}" -w -c "$T/src/max17042_battery.c" -o "$T/fg.o" &&
		gcc "${CF[@]}" -w -c "$T/src/max77693-haptic.c" -o "$T/hap.o" &&
		gcc "${CF[@]}" -w -c "$T/src/leds-max77705.c" -o "$T/led.o" &&
		gcc "${CF[@]}" "${CW[@]}" -c "$SIM/kfake.c" -o "$T/kfake.o" &&
		gcc "${CF[@]}" "${CW[@]}" -I"$3" -c "$SIM/sim.c" -o "$T/sim-$1.o" &&
		gcc -o "$T/$1" "$T/mfd-$1.o" "$T/chg.o" "$T/fg.o" "$T/hap.o" "$T/led.o" "$T/kfake.o" "$T/sim-$1.o"
}
echo "== compilation"
vrai "A7 compilation, cœur tel quel" compile sim-stock max77705.c "$T/gen-avec"
vrai "A8 compilation, cœur corrigé, DTB avec le dtsi" compile sim max77705-rev2.c "$T/gen-avec"
vrai "A8b compilation, cœur corrigé, DTB sans le dtsi" compile sim-sans max77705-rev2.c "$T/gen-sans"
vrai "A8c compilation, cœur corrigé, DTB de la marche 3 (vibreur)" compile sim-vib max77705-rev2.c "$T/gen-vib"
[ -x "$T/sim" ] && [ -x "$T/sim-stock" ] && [ -x "$T/sim-sans" ] && [ -x "$T/sim-vib" ] || { echo "BILAN : compilation impossible"; exit 1; }

lance() {	# $1 binaire, $2 scénario, $3 étiquette
	echo; echo "== $3 : $2"
	"$T/$1" "$2" > "$T/$2.log" 2>&1
	local r=$?
	cat "$T/$2.log"
	egal "$3 $2 : toutes les vérifications du banc" "0" "$r"
}
lance sim-stock rev-stock B1
lance sim marche2 C1
lance sim marche2-sans-noeud C2
lance sim marche2-irq C3
lance sim jauge-sans-rsns C4
lance sim marche3 C5
lance sim chargeur-cable C6
lance sim chargeur-sans-cable C7

# écritures de la marche 2 (cœur + jauge), le résumé qui va dans le document
echo
echo "== écritures de la marche 2 (scénario marche2)"
grep '^ECRIT' "$T/marche2.log"
egal "C8 marche 2 : registres écrits" "0x66:0x02 0x66:0x23 0x36:0x03" \
	"$(grep '^ECRIT' "$T/marche2.log" | awk '{print $2}' | paste -sd' ')"

# M : la marche 2 telle qu'écrite : l'arbre vient du DTB compilé depuis
# exynos9820-beyond1lte-max77705.dtsi, le cœur porte le vrai correctif.
# Tout écart arrête (code de sortie 1 à la fin).
lance sim dtsi M1
lance sim-sans dtsi-sans M2
echo
echo "== écritures de la marche 2, sur le DTB compilé"
grep '^ECRIT' "$T/dtsi.log"
egal "M3 marche 2 (DTB) : exactement les trois écritures annoncées" "0x66:0x02 0x66:0x23 0x36:0x03" \
	"$(grep '^ECRIT' "$T/dtsi.log" | awk '{print $2}' | paste -sd' ')"
egal "M4 marche 2 (DTB) : rien au chargeur (0x69) ni à la prise (0x25)" "" \
	"$(grep '^ECRIT' "$T/dtsi.log" | awk '$2 ~ /^0x(69|25):/')"
egal "M5 sans le dtsi : aucune écriture" "" "$(grep '^ECRIT' "$T/dtsi-sans.log")"

# R : (2026-12-12, relevé avec câble) les mêmes scénarios, la puce partant du
# relevé (sim.c, releve_cable) au lieu de l'état supposé. C'est l'état sous
# ztOS #97 avec zchg en marche, pas l'état brut de S-Boot (docs, section 2).
lancer() {	# $1 binaire, $2 scénario, $3 étiquette : avec l'état relevé
	echo; echo "== $3 : $2, depuis le relevé"
	"$T/$1" "$2" releve > "$T/$2-releve.log" 2>&1
	local r=$?
	cat "$T/$2-releve.log"
	egal "$3 $2 (relevé) : toutes les vérifications du banc" "0" "$r"
}
lancer sim dtsi R1
lancer sim marche2 R2
lancer sim marche3 R3
lancer sim chargeur-cable R4
echo
echo "== les trois écritures, depuis le relevé"
grep '^TROIS' "$T/dtsi-releve.log"
egal "R5 depuis le relevé : 0x66:0x02 n'est pas écrit (déjà 0x81), restent 0x66:0x23 et 0x36:0x03" "0x66:0x23 0x36:0x03" \
	"$(grep '^ECRIT' "$T/dtsi-releve.log" | awk '{print $2}' | paste -sd' ')"
egal "R6 bits changés : aucun à 0x66:0x02, bit 3 à 0x66:0x23, bit 0 à 0x36:0x03" "0x0000 0x0008 0x0001" \
	"$(grep '^TROIS' "$T/dtsi-releve.log" | awk -F'|' '{gsub(/ /, "", $5); print $5}' | paste -sd' ')"
# la table de sim.c et le relevé brut (hors Git), s'il est là
RELEVE=${RELEVE:-$SRC/../ztos-device-samsung-beyond1lte/releves/forme-b-052/C-console.log}
if [ -r "$RELEVE" ]; then
	tr -d '\r' < "$RELEVE" | sed 's/\x1b\[[0-9;]*m//g' |
		sed -n '/^################ 1a-max77705-cable.txt$/,/^==== FIN$/p' |
		grep -E '^0x(66|69|36|25):0x[0-9a-f]{2} 0x[0-9a-f]+$' | sed 's/:/ /' | LC_ALL=C sort > "$T/rel-brut"
	sed -n '/^static const struct { unsigned short addr; unsigned int reg; u16 val; } releve_cable\[\] = {$/,/^};$/p' "$SIM/sim.c" |
		sed -n 's/^\t{ \(0x[0-9a-f]*\), \(0x[0-9a-f]*\), \(0x[0-9a-f]*\) },$/\1 \2 \3/p' | LC_ALL=C sort > "$T/rel-sim"
	egal "R7 table de sim.c = relevé brut (80 registres, mot pour mot)" "80 identiques" \
		"$(wc -l < "$T/rel-brut") $(cmp -s "$T/rel-brut" "$T/rel-sim" && echo identiques || echo différents)"
else
	echo "--  R7 relevé brut absent ($RELEVE) : comparaison sautée"
fi

# RS : (2026-12-12, relevé sans câble, même démarrage que le relevé avec
# câble) les mêmes scénarios depuis releve_sans_cable ; le chargeur, sans câble.
lancer_sc() {	# $1 binaire, $2 scénario, $3 étiquette
	echo; echo "== $3 : $2, depuis le relevé sans câble"
	"$T/$1" "$2" releve-sans-cable > "$T/$2-releve-sc.log" 2>&1
	local r=$?
	cat "$T/$2-releve-sc.log"
	egal "$3 $2 (relevé sans câble) : toutes les vérifications du banc" "0" "$r"
}
lancer_sc sim dtsi RS1
lancer_sc sim marche2 RS2
lancer_sc sim marche3 RS3
lancer_sc sim chargeur-sans-cable RS4
echo
echo "== les trois écritures, depuis le relevé sans câble"
grep '^TROIS' "$T/dtsi-releve-sc.log"
egal "RS5 sans câble : 0x66:0x02 n'est pas écrit (déjà 0x81), restent 0x66:0x23 et 0x36:0x03" "0x66:0x23 0x36:0x03" \
	"$(grep '^ECRIT' "$T/dtsi-releve-sc.log" | awk '{print $2}' | paste -sd' ')"
egal "RS6 sans câble : mêmes bits changés qu'avec câble (aucun, bit 3, bit 0)" "0x0000 0x0008 0x0001" \
	"$(grep '^TROIS' "$T/dtsi-releve-sc.log" | awk -F'|' '{gsub(/ /, "", $5); print $5}' | paste -sd' ')"
egal "RS6b les écritures du dtsi sont les mêmes avec et sans câble" \
	"$(grep '^ECRIT' "$T/dtsi-releve.log" | awk '{print $2, $3, $4, $5}')" \
	"$(grep '^ECRIT' "$T/dtsi-releve-sc.log" | awk '{print $2, $3, $4, $5}')"
egal "RS6c chargeur-sans-cable (marche 4, pour mémoire) : VCHGIN écrit, CNFG_12 0x68 -> 0x60" "0x68 -> 0x60" \
	"$(awk '$1 == "ECRIT" && $2 == "0x69:0xc3" {print $3, $4, $5; exit}' "$T/chargeur-sans-cable-releve-sc.log")"
RELEVE_SC=${RELEVE_SC:-$SRC/../ztos-device-samsung-beyond1lte/releves/052-releves/sortie-telephone/sortie/2a-max77705-sans-cable.txt}
if [ -r "$RELEVE_SC" ]; then
	tr -d '\r' < "$RELEVE_SC" | grep -E '^0x(66|69|36|25):0x[0-9a-f]{2} 0x[0-9a-f]+$' | sed 's/:/ /' | LC_ALL=C sort > "$T/rel-sc-brut"
	sed -n '/^static const struct { unsigned short addr; unsigned int reg; u16 val; } releve_sans_cable\[\] = {$/,/^};$/p' "$SIM/sim.c" |
		sed -n 's/^\t{ \(0x[0-9a-f]*\), \(0x[0-9a-f]*\), \(0x[0-9a-f]*\) },$/\1 \2 \3/p' | LC_ALL=C sort > "$T/rel-sc-sim"
	egal "RS7 table releve_sans_cable = relevé brut (80 registres, mot pour mot)" "80 identiques" \
		"$(wc -l < "$T/rel-sc-brut") $(cmp -s "$T/rel-sc-brut" "$T/rel-sc-sim" && echo identiques || echo différents)"
	# 0x66 en entier et les réglages de 0x36 : identiques avec et sans câble
	egal "RS8 0x66 (22 registres) et réglages de 0x36 identiques avec et sans câble" "" \
		"$(diff <(grep -E '^0x66 |^0x36 0x(00|01|02|03|13|18|1d|1e|23|28|29|2a|2b|2e|2f|3a|b2|bb) ' "$T/rel-sim") \
			<(grep -E '^0x66 |^0x36 0x(00|01|02|03|13|18|1d|1e|23|28|29|2a|2b|2e|2f|3a|b2|bb) ' "$T/rel-sc-sim"))"
else
	echo "--  RS7 relevé sans câble brut absent ($RELEVE_SC) : comparaison sautée"
fi

# RL : (sixième lot) la ligne gpa1-6 relevée BASSE sous #97 (séance 052-2,
# DAT 0x15850024 = 0x11, INTSRC_MASK 0x07). Le #101 rejoué depuis elle, sur
# le DTB réel et le relevé avec câble : ordre masque puis request_irq, ligne
# remontée par l'écriture du masque ; puis l'hypothèse contraire.
lancer sim ligne RL1
lancer sim ligne-toutes RL2
lancer sim ligne-hors-masque RL3
echo
echo "== la ligne, à la sonde du cœur"
grep -h '^LIGNE' "$T/ligne-releve.log" "$T/ligne-hors-masque-releve.log"
egal "RL4 ligne : basse, puis haute dès le masque, haute à request_threaded_irq" "BASSE haute haute" \
	"$(awk '$1 == "LIGNE" && $2 == "gpa1-6" {print $3}' "$T/ligne-releve.log" | paste -sd' ')"
egal "RL5 ligne : les mêmes deux écritures que sans ligne basse" \
	"$(grep '^ECRIT' "$T/dtsi-releve.log" | awk '{print $2, $3, $4, $5}')" \
	"$(grep '^ECRIT' "$T/ligne-releve.log" | awk '{print $2, $3, $4, $5}')"
egal "RL6 hypothèse contraire : basse à request_threaded_irq, IRQ_NONE, et toujours les mêmes deux écritures" \
	"BASSE BASSE BASSE|1|$(grep '^ECRIT' "$T/dtsi-releve.log" | awk '{print $2, $3, $4, $5}')" \
	"$(awk '$1 == "LIGNE" && $2 == "gpa1-6" {print $3}' "$T/ligne-hors-masque-releve.log" | paste -sd' ')|$(grep -c '^LIGNE  regmap_irq_thread .*IRQ_NONE' "$T/ligne-hors-masque-releve.log")|$(grep '^ECRIT' "$T/ligne-hors-masque-releve.log" | awk '{print $2, $3, $4, $5}')"

# V : la marche 3 TELLE QU'ÉCRITE (DTB avec le dtsi du vibreur, pilote
# plafonné), depuis l'état supposé et les deux relevés
lance sim-vib vibreur V2
lancer sim-vib vibreur V3
lancer_sc sim-vib vibreur V4
echo
echo "== écritures de la marche 3 (relevé avec câble)"
grep -E '^(ECRIT|PWM)' "$T/vibreur-releve.log"
egal "V5 marche 3 (relevé) : les deux écritures de la marche 2, puis MCONFIG 0x82 -> 0xc2 -> 0x82, rien d'autre" \
	"$(grep '^ECRIT' "$T/dtsi-releve.log" | awk '{print $2, $3, $4, $5}' | paste -sd'|')|0x66:0x10 0x82 -> 0xc2|0x66:0x10 0xc2 -> 0x82" \
	"$(grep '^ECRIT' "$T/vibreur-releve.log" | awk '{print $2, $3, $4, $5}' | paste -sd'|')"
egal "V6 marche 3 (relevé sans câble) : mêmes écritures du vibreur" \
	"0x66:0x10 0x82 -> 0xc2|0x66:0x10 0xc2 -> 0x82" \
	"$(grep '^ECRIT' "$T/vibreur-releve-sc.log" | awk '$2 == "0x66:0x10" {print $2, $3, $4, $5}' | paste -sd'|')"
egal "V7 états du PWM (canal période rapport polarité marche) : 0xffff, 0x8000, 0" \
	"PWM 1 48828 36620 0 1|PWM 1 48828 30517 0 1|PWM 1 48828 30517 0 0" \
	"$(grep '^PWM' "$T/vibreur-releve.log" | paste -sd'|')"
egal "V8 états du PWM : les mêmes depuis l'état supposé et sans câble" \
	"$(grep '^PWM' "$T/vibreur-releve.log")|$(grep '^PWM' "$T/vibreur-releve.log")" \
	"$(grep '^PWM' "$T/vibreur.log")|$(grep '^PWM' "$T/vibreur-releve-sc.log")"
[ -z "${VIB_PWM:-}" ] || grep '^PWM' "$T/vibreur-releve.log" > "$VIB_PWM"

# E : choix_max77705 et controle_dtb_max77705, extraits tels quels de build-boot
BB=$SRC/scripts/build-boot-b1lte.sh
echo
echo "== E : build-boot, MAX77705=1"
sed -n '/^# >>> max77705$/,/^# <<< max77705$/p' "$BB" > "$T/mo-fn.sh"
if grep -q '^controle_dtb_max77705()' "$T/mo-fn.sh" && grep -q '^choix_max77705()' "$T/mo-fn.sh"; then
	# shellcheck disable=SC1091
	. "$T/mo-fn.sh"
	egal "E1 choix_max77705 : vide, 0 recovery, 0 root, 1 root" "0 0 0 1" \
		"$(choix_max77705 '' root) $(choix_max77705 0 rescue2c) $(choix_max77705 0 root) $(choix_max77705 1 root)"
	vrai "E2 choix_max77705 : 1 hors root (rescue2c, recovery) et 2 refusés" bash -c '. "$1"
		! choix_max77705 1 rescue2c 2>/dev/null && ! choix_max77705 1 recovery 2>/dev/null && ! choix_max77705 2 root 2>/dev/null' _ "$T/mo-fn.sh"
	vrai "E2b build-boot : MO choisi après « sysdata devient root » (le BOOT forme B y a droit)" bash -c '
		a=$(grep -n "^\[ -z \"\$SYSDATA\" \] || PROFILE=root$" "$1" | cut -d: -f1); b=$(grep -n "^MO=" "$1" | cut -d: -f1)
		[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$BB"
	vrai "E3 DTB sans le dtsi : controle 0 accepte" controle_dtb_max77705 "$T/sans.dtb" 0
	vrai "E4 DTB sans le dtsi : controle 1 refuse" bash -c '. "$1"; ! controle_dtb_max77705 "$2" 1 2>/dev/null' _ "$T/mo-fn.sh" "$T/sans.dtb"
	vrai "E5 DTB avec le dtsi : controle 1 accepte" controle_dtb_max77705 "$T/avec.dtb" 1
	vrai "E6 DTB avec le dtsi : controle 0 refuse" bash -c '. "$1"; ! controle_dtb_max77705 "$2" 0 2>/dev/null' _ "$T/mo-fn.sh" "$T/avec.dtb"
	if dtb sans-keys "$DTSI" 1; then
		vrai "E7 DTB sans KEYS (pinctrl@15850000 éteint) : controle 1 refuse" bash -c '. "$1"; ! controle_dtb_max77705 "$2" 1 2>/dev/null' _ "$T/mo-fn.sh" "$T/sans-keys.dtb"
	else KO "E7 DTB sans KEYS non compilé"; fi
	vrai "E7b DTB de la marche 3 : controle 1 avec VO=1 accepte" controle_dtb_max77705 "$T/vib.dtb" 1 1
	vrai "E7c DTB de la marche 3 : controle 1 sans VO refuse (un enfant sous le cœur)" bash -c '. "$1"; ! controle_dtb_max77705 "$2" 1 2>/dev/null' _ "$T/mo-fn.sh" "$T/vib.dtb"
	vrai "E7d DTB de la marche 2 : controle 1 avec VO=1 refuse (pas d'enfant haptic)" bash -c '. "$1"; ! controle_dtb_max77705 "$2" 1 1 2>/dev/null' _ "$T/mo-fn.sh" "$T/avec.dtb"
	# pièges : chaque altération du dtsi doit être refusée par le contrôle
	n=0; np=0
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		np=$((np + 1))
		sed "$p" "$DTSI" > "$T/piege.dtsi"
		cmp -s "$T/piege.dtsi" "$DTSI" && { KO "E8 piège sans effet : $p"; continue; }
		if dtb piege "$T/piege.dtsi" && ! controle_dtb_max77705 "$T/piege.dtb" 1 2>/dev/null; then n=$((n + 1))
		else KO "E8 piège accepté (ou non compilé) : $p"; fi
	done <<'PIEGES'
s/maxim,rsns-microohm = <5000>;/maxim,rsns-microohm = <10000>;/
s/maxim,rsns-microohm = <5000>;//
s/^\tpmic@66 {/\tpmic: pmic@66 {/;s/reg = <0x36>;/reg = <0x36>;\n\t\tinterrupt-parent = <\&pmic>;\n\t\tinterrupts = <2>;/
s/^};$/};\n\&hsi2c_cmgp3 { charger@69 { compatible = "maxim,max77705-charger"; reg = <0x69>; }; };/
s/^};$/};\n\&hsi2c_cmgp3 { typec@25 { compatible = "maxim,max77705-typec"; reg = <0x25>; }; };/
s/#interrupt-cells = <1>;/#interrupt-cells = <1>;\n\t\thaptic { compatible = "maxim,max77705-haptic"; status = "disabled"; };/
s/"gpa1-6"/"gpa1-5"/
s/samsung,pin-pud = <0>;/samsung,pin-pud = <3>;/
s/interrupts = <6 IRQ_TYPE_LEVEL_LOW>;/interrupts = <6 IRQ_TYPE_EDGE_FALLING>;/
s/interrupts = <6 IRQ_TYPE_LEVEL_LOW>;/interrupts = <5 IRQ_TYPE_LEVEL_LOW>;/
s/interrupt-parent = <\&gpa1>;/interrupt-parent = <\&gpa0>;/
s/compatible = "maxim,max77705";/compatible = "maxim,max77705"; wakeup-source;/
s/maxim,max77705-battery/maxim,max17047/
PIEGES
	egal "E8 pièges refusés (rsns, sans rsns, alerte de la jauge, chargeur, prise, vibreur, broche, tirage, front, ligne, banc, propriété de plus, compatible)" "$np" "$n"
else KO "E extraction de choix_max77705 et controle_dtb_max77705 ratée"; fi
vrai "E9 build-boot : syntaxe (bash -n)" bash -n "$BB"
vrai "E10 build-boot : MO choisi, dtsi inclus, correctif appliqué, contrôle du DTB" bash -c '
	grep -qx "MO=\$(choix_max77705 \"\${MAX77705:-0}\" \"\$PROFILE\") || exit 1" "$1" &&
	grep -qx "\[ \"\$MO\" = 0 \] || printf '"'"'#include \"exynos9820-beyond1lte-max77705.dtsi\"\\\\n'"'"' >> \"\$E/\$DTS\"" "$1" &&
	grep -qx "python3 -I \"\$ROOT/scripts/patch-max77705-rev2.py\" \"\$SRC\"" "$1" &&
	grep -qx "DTC=\$SRC/\$KOUT/scripts/dtc/dtc controle_dtb_max77705 \"\$DTB\" \"\$MO\" \"\$VO\" || exit 1" "$1"' _ "$BB"
vrai "E11 build-boot : le correctif est appliqué avant l'assemblage du DT et la compilation" bash -c '
	a=$(grep -n "patch-max77705-rev2.py\" \"\$SRC\"" "$1" | cut -d: -f1); b=$(grep -n "^cp \"\$B1LTE/exynos9820.dtsi\"" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]' _ "$BB"

# Z : un seul propriétaire. Les scripts qui parlent à la puce, avec et sans
# la marche 2 : vcell de zchg (la jauge par le noyau, sinon par i2cget) et ic
# de pre-usb (une adresse tenue par le noyau n'est pas lue). Extraits tels
# quels, sous dash (le sh le plus strict), faux i2cget et faux sysfs.
echo
echo "== Z : scripts, avec et sans la jauge tenue par le noyau"
ZC=$SRC/kernel/beyond1lte/zchg-b1lte.sh
PU=$SRC/kernel/beyond1lte/pre-usb.sh
Z=$T/z; mkdir -p "$Z/bin" "$Z/psy"
cat > "$Z/bin/i2cget" <<'EOF'
#!/bin/sh
echo "i2cget $*" >> "$ZLOG"
[ -e "$ZOCC" ] && { echo "Error: Could not set address to $3: Device or resource busy" >&2; exit 1; }
case "$3 $4 ${5:-}" in
"0x36 0x09 w") echo 0xd89a ;;
"0x66 0x00 ") echo 0x15 ;;
*) exit 1 ;;
esac
EOF
chmod 755 "$Z/bin/i2cget"
export ZLOG=$Z/log ZOCC=$Z/occupe
sed -n '/^# >>> vcell$/,/^# <<< vcell$/p' "$ZC" | sed "s#^FG_PSY=/sys/class/power_supply/max170xx_battery\$#FG_PSY=$Z/psy/max170xx_battery#" > "$Z/vcell.sh"
egal "Z1 zchg : vcell extrait, chemin du noyau remplacé pour l'essai" "1" "$(grep -c "^FG_PSY=$Z/psy/max170xx_battery\$" "$Z/vcell.sh")"
vc() { PATH=$Z/bin:$PATH dash -c '. "$1"; BUS=7; vcell' _ "$Z/vcell.sh"; }
: > "$ZLOG"; rm -f "$ZOCC"
egal "Z2 sans la marche 2 : VCELL 0xd89a par i2cget = 4332 mV" "4332" "$(vc)"
egal "Z3 sans la marche 2 : une lecture i2cget de 0x36:0x09" "i2cget -y 7 0x36 0x09 w" "$(cat "$ZLOG")"
touch "$ZOCC"; egal "Z4 sans la marche 2, i2cget refusé : -1" "-1" "$(vc)"
mkdir -p "$Z/psy/max170xx_battery"; echo 4332031 > "$Z/psy/max170xx_battery/voltage_now"
: > "$ZLOG"
egal "Z5 marche 2 : voltage_now 4332031 µV = 4332 mV, la même valeur que par i2cget" "4332" "$(vc)"
egal "Z6 marche 2 : aucun i2cget (i2cget serait refusé, EBUSY)" "" "$(cat "$ZLOG")"
n=0
for v in '' abc -1 04332031 '4332031 1'; do
	printf '%s\n' "$v" > "$Z/psy/max170xx_battery/voltage_now"
	[ "$(vc)" = -1 ] && n=$((n + 1)) || KO "Z7 voltage_now « $v » accepté : $(vc)"
done
rm "$Z/psy/max170xx_battery/voltage_now"; [ "$(vc)" = -1 ] && n=$((n + 1)) || KO "Z7 voltage_now absent accepté"
egal "Z7 marche 2 : voltage_now vide, non numérique, négatif, zéro de tête, deux mots, absent : -1, sans i2cget" "6 " "$n $(cat "$ZLOG")"
vrai "Z8 zchg : un seul appel de la tension (lire_vcell, sans sous-shell depuis le 2026-12-12) ; tour de charge et recharge du gonflement" bash -c '
	[ "$(grep -c "lire_vcell; vb=\$VB" "$1")" = 1 ] && grep -q "\[ \"\$vb\" -ge 0 \] && \[ \"\$vb\" -lt \$SW_RECHG \]" "$1"' _ "$ZC"
vrai "Z9 zchg : plus aucune lecture de la jauge hors de vcell" bash -c '
	! sed "/^# >>> vcell$/,/^# <<< vcell$/d" "$1" | grep -v "^[[:space:]]*#" | grep -qE "0x36|max170xx"' _ "$ZC"

# ic de pre-usb
sed -n '/^# >>> ic$/,/^# <<< ic$/p' "$PU" | sed "s#/sys/bus/i2c/devices/#$Z/i2c/#" > "$Z/ic.sh"
ic_() { PATH=$Z/bin:$PATH dash -c 'log() { echo "LOG $*"; }; pm() { :; }; . "$1"; IBUS=7; ic 0x66 0x00' _ "$Z/ic.sh"; }
: > "$ZLOG"; rm -f "$ZOCC"
egal "Z10 pre-usb sans la marche 2 : 0x66 lu par i2cget" "LOG muic: i2c 0x66 [0x00] = 0x15|i2cget -y 7 0x66 0x00" "$(ic_)|$(cat "$ZLOG")"
mkdir -p "$Z/i2c/7-0066" "$Z/drv/max77705"; ln -s "$Z/drv/max77705" "$Z/i2c/7-0066/driver"
: > "$ZLOG"; touch "$ZOCC"
egal "Z11 pre-usb avec la marche 2 : 0x66 tenu par le noyau, pas lu" "LOG muic: i2c 0x66 held by the kernel (max77705), not read|" "$(ic_)|$(cat "$ZLOG")"
vrai "Z12 pre-usb : ic extrait (marqueurs), sh -n" sh -n "$PU"

# D : le script de relevé du téléphone (marche 0) est en lecture seule
R=$SRC/scripts/telephone/releve-max77705.sh
code=$(grep -v '^[[:space:]]*#' "$R" | sed 's/[[:space:]]#.*//')
echo
echo "== D : $R"
vrai "D1 syntaxe sh" sh -n "$R"
egal "D2 aucune commande d'écriture (i2cset, i2cget -f, devmem, modprobe, insmod, rmmod, bind, > /sys)" "" \
	"$(printf '%s\n' "$code" | grep -nE 'i2cset|devmem|modprobe|insmod|rmmod|/bind|i2cget|i2c[a-z]* [^|]*-f|>[[:space:]]*/(sys|proc)/|>[[:space:]]*/dev/[^n]' )"
egal "D3 accès à la puce : i2ctransfer w1@ADR REG r1|r2 seulement" "2" \
	"$(printf '%s\n' "$code" | grep -c 'i2ctransfer -y "\$BUS" \(w1@0x36 "\$1" r2\|"w1@\$1" "\$2" r1\)')"
egal "D4 i2ctransfer n'apparaît nulle part ailleurs" "2" "$(printf '%s\n' "$code" | grep -c 'i2ctransfer -y')"
egal "D5 registres effacés à la lecture absents (0x66:0x22 0x24, 0x69:0xb0, 0x25:0x02-0x05)" "" \
	"$(printf '%s\n' "$code" | grep -E '^for g in' | awk '/r8 0x66/ && / 0x2[24] /; /r8 0x69/ && / 0xb0 /; /r8 0x25/ && / 0x0[2-5] /')"
vrai "D6 bus cherché par 15d60000, jamais par un numéro" grep -q '\*/15d60000.i2c/\*' "$R"
egal "D7 la ligne de commande du noyau n'est pas copiée (numéro de série)" "1" \
	"$(printf '%s\n' "$code" | grep -c '/proc/cmdline')"
vrai "D8 seul zboot.chg= en est extrait" grep -q "grep -o 'zboot\\\\.chg=\[^ \]\*' /proc/cmdline" "$R"

echo
echo "BILAN : $ok OK, $ko KO"
[ "$ko" -eq 0 ]
