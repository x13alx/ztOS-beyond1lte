#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-14
#
# test-cam-principal-b1lte : essai à vide (< 1 min) du grand-angle principal
# S5K2L4 côté arbre et PMIC (0.6, shell 12, lot 3 de
# docs/versions/06-journal-s12-camera.md) : le pilote du S2MPB03
# (kernel/beyond1lte/camera/zcam-pb03-b1lte.c), le dtsi
# (exynos9820-beyond1lte-cam-principal.dtsi) et la seconde instance du
# récepteur (CSIS0). Le capteur lui-même est essayé par test-zcam-s5k-b1lte.sh.
# Sans root, rien sur le téléphone, ni BOOT ni image.
#
#   scripts/test-cam-principal-b1lte.sh
#
# A : pilote du S2MPB03 : dry=1 par défaut et rien d'enregistré en dry ;
#     une seule voie d'écriture (pb03_ecrire), refus en dry ; écritures
#     permises : LDO1 à LDO6 seulement (0x03-0x08), jamais LDO7 ni BUCK1 ;
#     BUCK1 lu par « vin » et exigé à 1,3 V ; un LDO déjà allumé : refus,
#     sauf LDO3 à 1,8 V (0xac) gardé sans commutation ; état de départ rendu.
# B : valeurs : registres et pas contre B0 et OM (si leurs copies sont dans
#     WSL) ; tensions du dtsi = DT relevé ; codes de tension calculés.
# C : arbre : DTB compilé par cpp et dtc (horloges d'essai à la place du
#     socle et des deux horloges de bus) ; nœuds relus par fdtget ; refus de
#     cpp sans CAM_I2C0_HZ, CAM_I2C_CMGP1_HZ ou SOCLE_CIS_CLK0 ; CSIS0 coupé
#     sans CAM06_CSIS0, et CAM06_CSIS0 exige le socle.
# D : récepteur : PHY combinée (SD_ANA_CON7 sur les voies 0 à 2) et bit
#     d'isolation partagé jamais remis à 0, seulement avec les deux
#     propriétés ; valeurs de CSIS0 contre B0.
# E : objet compilé sur 7.3.7 (W=1, sans avertissement), dossier temporaire.
# Variables : DTS, KSRC, LINUX, OUT_CAM06, B0SRC, OMSRC.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
B1=$SRC/kernel/beyond1lte
C=$B1/camera/zcam-pb03-b1lte.c
R=$B1/camera/zcam-csis-b1lte.c
D=$B1/exynos9820-beyond1lte-cam-principal.dtsi
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
LINUX=${LINUX:-$HOME/src/b1-build/linux-7.3.7}
KSRC=${KSRC:-$LINUX}
OUT_CAM06=${OUT_CAM06:-$LINUX/out-b1}
B0SRC=${B0SRC:-$HOME/src/cam06-ref/b0src/drivers/regulator/s2mpb03-regulator.c}
OMSRC=${OMSRC:-$HOME/src/cam06-ref/om/drivers/media/platform/samsung/exynos9820-camera/s10-s2mpb03.c}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
faux() { local n=$1; shift; if "$@"; then KO "$n"; else OK "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
corps() { sed -n "/^static [a-z0-9_ *]*$1(/,/^}/p" "$C"; }
qui() { awk -v m="$1" '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.*[ *]/, "", f) } $0 ~ m { print f }' "$C" | sort -u | paste -sd' '; }

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
egal "A2 regmap_write : seulement dans pb03_ecrire" "pb03_ecrire" "$(qui 'regmap_write|regmap_update_bits|regmap_bulk_write|i2c_smbus_write|i2c_transfer|i2c_master_send')"
vrai "A3 pb03_ecrire : refus en dry, avant toute lecture ou écriture" \
	test "$(corps pb03_ecrire | grep -n 'if (dry)\|regmap_' | head -1 | grep -c 'if (dry)')" = 1
vrai "A4 sonde : « if (dry) … return 0; » avant la lecture de BUCK1 et tout devm_regulator_register" \
	test "$(corps pb03_probe | grep -n 'dev_info(dev, "dry: read only\|pb03_buck1(p)\|devm_regulator_register\|devm_add_action' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2 && $2 < $3 && $3 < $4)}')" = 1
egal "A5 registres écrivables : 0x03 à 0x08 (LDO1 à LDO6), rien d'autre" \
	"reg >= PB03_LCTRL(1) && reg <= PB03_LCTRL(PB03_NLDO);|#define PB03_NLDO		6" \
	"$(corps pb03_ecrivable | grep -o 'reg >= .*;')|$(grep -oE '^#define PB03_NLDO[[:space:]]+6' "$C")"
vrai "A6 jamais LDO7 (OIS) ni BUCK1 : ni table, ni registre 0x09, 0x0b, 0x0c écrit" \
	bash -c '! sed -n "/^static const struct regulator_desc pb03_ldos/,/^};/p" "$1" | grep -q "PB03_LDO(7" && ! grep -qE "0x0[9bc]\b" <(grep -v "max_register" "$1")' _ "$C"
vrai "A7 BUCK1 par « vin », exigé allumé à 1 300 000 µV" \
	bash -c 'grep -q "devm_regulator_get_optional(p->dev, \"vin\")" "$1" && grep -q "#define PB03_BUCK1_UV		1300000" "$1" &&
		grep -q "if (on <= 0 || uv != PB03_BUCK1_UV)" "$1"' _ "$C"
vrai "A8 LDO déjà allumé : refus (-EBUSY), sauf LDO3 à 0xac, gardé par pb03_garde_ops" \
	bash -c 'grep -q "#define PB03_LDO3_18V		(PB03_ON | 0x2c)" "$1" && grep -q "if (i == 2 && v\[i\] == PB03_LDO3_18V) {" "$1" &&
		grep -q "p->desc\[i\].ops = &pb03_garde_ops;" "$1" && grep -q "return dev_err_probe(dev, -EBUSY, \"LDO%d already on" "$1"' _ "$C"
egal "A9 LDO3 gardé : marche et arrêt sans effet, tension seulement confirmée" \
	"pb03_garde_set_sel|pb03_garde_switch|pb03_garde_switch" \
	"$(sed -n '/^static const struct regulator_ops pb03_garde_ops = {/,/^};/p' "$C" | grep -oE '\.(enable|disable|set_voltage_sel) = [a-z0-9_]*' | sed 's/.* = //' | paste -sd'|')"
vrai "A10 état de départ rendu au retrait et à l'arrêt (LDO3 gardé excepté)" \
	bash -c 'grep -q "devm_add_action_or_reset(dev, pb03_rendre, p);" "$1" && grep -q "if (!(i == 2 && p->garde_ldo3))" "$1" && grep -q "pb03_rendre(p);" "$1"' _ "$C"
vrai "A12 variante d'OM pour LDO4 (allumé à 700 mV) derrière ldo4_froid, à 0 ; tension seulement" \
	bash -c 'grep -qx "static bool ldo4_froid;" "$1" && grep -qF "if (i == 3 && v[i] == PB03_LDO4_FROID && ldo4_froid) {" "$1" &&
		sed -n "/^static const struct regulator_ops pb03_froid_ops = {/,/^};/p" "$1" | grep -qF ".enable = pb03_garde_switch,"' _ "$C"
vrai "A11 seulement les rails décrits sous « regulators » (règle de B0)" \
	bash -c 'grep -q "of_get_child_by_name(np, p->desc\[i\].of_match)" "$1" && grep -q "if (!r)" "$1"' _ "$C"

# B
egal "B1 registres et pas : LDOn à 0x02 + n, LDO1/2/4 700 mV + 12,5, LDO3 700 + 25, LDO5/6 1 800 + 25" \
	"PB03_LDO(1, 700000, 12500)|PB03_LDO(2, 700000, 12500)|PB03_LDO(3, 700000, 25000)|PB03_LDO(4, 700000, 12500)|PB03_LDO(5, 1800000, 25000)|PB03_LDO(6, 1800000, 25000)" \
	"$(grep -oE '^	PB03_LDO\([0-9], [0-9]+, [0-9]+\)' "$C" | tr -d '\t' | paste -sd'|')"
if [ -f "$B0SRC" ] && [ -f "$OMSRC" ]; then
	egal "B2 B0 : mêmes pas (S2MPB03_LDO(n, min, pas))" \
		"S2MPB03_LDO(1, 700000, 12500)|S2MPB03_LDO(2, 700000, 12500)|S2MPB03_LDO(3, 700000, 25000)|S2MPB03_LDO(4, 700000, 12500)|S2MPB03_LDO(5, 1800000, 25000)|S2MPB03_LDO(6, 1800000, 25000)" \
		"$(grep -oE 'S2MPB03_LDO\([0-9], [0-9]+, [0-9]+\)' "$B0SRC" | head -6 | paste -sd'|')"
	egal "B3 OM : mêmes pas (PB03_LDO(n, min, pas))" \
		"PB03_LDO(1, 700000, 12500)|PB03_LDO(2, 700000, 12500)|PB03_LDO(3, 700000, 25000)|PB03_LDO(4, 700000, 12500)|PB03_LDO(5, 1800000, 25000)|PB03_LDO(6, 1800000, 25000)" \
		"$(grep -oE '^	PB03_LDO\([0-9], [0-9]+, [0-9]+\)' "$OMSRC" | tr -d '\t' | head -6 | paste -sd'|')"
	vrai "B4 B0 et OM : contrôle de LDOn à 0x03 + n - 1 = 0x02 + n, marche bit 7, code 5:0" \
		bash -c 'grep -q "#define S2MPB03_REG_L1CTRL	0x03" "$1" && grep -q "S2MPB03_REG_L1CTRL + (_n) - 1" "$1" && grep -q "S2MPB03_LDO_VSEL_MASK	0x3f" "$1" &&
			grep -q "#define PB03_LCTRL(n)	(0x02 + (n))" "$2"' _ "$B0SRC" "$OMSRC"
else SAUTE "B2-B4 copies de B0 et d'OM absentes"; fi
if [ -f "$DTS" ]; then
	egal "B5 tensions du dtsi = DT relevé (s2mpb03_pmic@56, LDO1 à LDO6)" \
		"$(sed -n '/s2mpb03_pmic@56 {/,/s2mpb03-ldo7/p' "$DTS" | grep -oE 'regulator-(name|min-microvolt|max-microvolt) = [^;]*' | sed 's/.*= //; s/[<>"]//g' | while read -r x; do case $x in 0x*) printf '%d ' "$x" ;; *) printf '%s ' "$x" ;; esac; done)" \
		"$(sed -n '/pmic@56 {/,/^		};/p' "$D" | grep -oE 'regulator-(name|min-microvolt|max-microvolt) = [^;]*' | sed 's/.*= //; s/[<>"]//g' | tr '\n' ' ')"
	egal "B6 LDO14 du S2MPB02 = DT relevé (VDDAF_COMMON_CAM, 3,3 V)" "VDDAF_COMMON_CAM 3300000" \
		"$(sed -n '/s2mpb02-ldo14 {/,/};/p' "$DTS" | grep -oE 'regulator-(name|min-microvolt) = [^;]*' | sed 's/.*= //; s/[<>"]//g' | while read -r x; do case $x in 0x*) printf '%d ' "$x" ;; *) printf '%s ' "$x" ;; esac; done | sed 's/ $//')"
	egal "B7 capteur : adresse 0x10, bus hsi2c@10860000 (SPI 0x19a = 410)" "0x10 410" \
		"$(sed -n '/fimc-is-2l4@10 {/,/};/p' "$DTS" | awk '/reg = </ { sub(/.*</, ""); sub(/>.*/, ""); print; exit }') $(sed -n '/hsi2c@10860000 {/,/};/p' "$DTS" | awk '/interrupts = </ { sub(/.*</, ""); print $2; exit }' | xargs printf '%d')"
	egal "B8 module : reset gpg2-6 (0x96 = gpg2), MCLK gpc1-4, partage de MCLK" "0x96 0x06|gpc1-4|use_mclk_share" \
		"$(sed -n '/fimc-is_sensor_2l4@20 {/,/af {/p' "$DTS" | awk '/gpio_reset = </ { sub(/.*</, ""); print $1, $2 }')|$(sed -n '/sensor-mclk0-fn {/,/};/p' "$DTS" | grep -o 'gpc[0-9]-[0-9]')|$(sed -n '/fimc-is_sensor_2l4@20 {/,/af {/p' "$DTS" | grep -o 'use_mclk_share')"
	egal "B9 CSIS0 : interruptions 309 et 315 ; D-PHY 0x19160b00, isolation 0x70c, reset 0" "0x135 0x13b|0x19160b00 0x70c 0x00" \
		"$(sed -n '/fimc_is_sensor@17030000 {/,/};/p' "$DTS" | awk '/interrupts = </ { sub(/.*</, ""); print $2, $5; exit }')|$(sed -n '/dphy_m4s4_csis0@17020500 {/,/};/p' "$DTS" | awk '/^[[:space:]]*reg = </ { sub(/.*</, ""); print $2 }') $(sed -n '/dphy_m4s4_csis0@17020500 {/,/};/p' "$DTS" | grep -oE '(isolation|reset) = <0x[0-9a-f]*>' | grep -o '0x[0-9a-f]*' | paste -sd' ')"
	egal "B10 bus du S2MPB03 : hsi2c@15D30000, SPI 0x4f = 79" "79" \
		"$(sed -n '/hsi2c@15D30000 {/,/};/p' "$DTS" | awk '/interrupts = </ { sub(/.*</, ""); print $2; exit }' | xargs printf '%d')"
else SAUTE "B5-B10 DT relevé absent"; fi
# codes : (tension - minimum) / pas, pour la table du journal
egal "B11 codes de tension (journal, lot 1) : 0x1c 0x20 0x2c 0x1a 0x18 0x28" "0x1c 0x20 0x2c 0x1a 0x18 0x28" \
	"$(printf '0x%02x 0x%02x 0x%02x 0x%02x 0x%02x 0x%02x' $(( (1050000-700000)/12500 )) $(( (1100000-700000)/12500 )) $(( (1800000-700000)/25000 )) $(( (1025000-700000)/12500 )) $(( (2400000-1800000)/25000 )) $(( (2800000-1800000)/25000 )))"

# C : arbre
if command -v dtc >/dev/null && command -v fdtget >/dev/null && command -v cpp >/dev/null && [ -d "$KSRC/include/dt-bindings" ]; then
	PB=exynos9820-beyond1lte-flash.dtsi
	cat > "$T/pb02.dtsi" <<'EOF'
&soc {
	i2c@10920000 {
		compatible = "samsung,exynos9820-hsi2c", "samsung,exynosautov9-hsi2c";
		reg = <0x10920000 0x1000>;
		#address-cells = <1>;
		#size-cells = <0>;
		status = "disabled";

		s2mpb02: pmic@59 {
			reg = <0x59>;
		};
	};
};
EOF
	dtb() {	# dtb SORTIE [AJOUT...] : le DTS du dépôt, USB, MUIC, PERIC, puis les lignes AJOUT
		local o=$1 d; shift
		d=$(mktemp -d "$T/dt.XXXXXX")
		cp "$B1"/exynos9820*.dts* "$d/"
		cp "$T/pb02.dtsi" "$d/$PB"
		printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n#include "exynos9820-beyond1lte-peric.dtsi"\n' >> "$d/exynos9820-beyond1lte.dts"
		printf '%s\n' "$@" >> "$d/exynos9820-beyond1lte.dts"
		cpp -nostdinc -I"$d" -I"$KSRC/include" -I"$KSRC/scripts/dtc/include-prefixes" -undef -D__DTS__ \
			-x assembler-with-cpp "$d/exynos9820-beyond1lte.dts" > "$d/pp" 2> "$d/err" &&
			dtc -q -I dts -O dtb -o "$o" "$d/pp" 2>> "$d/err"
	}
	P="#include \"$PB\""
	E=$'/ { essai_cis: clock-essai-cis { compatible = "fixed-clock"; #clock-cells = <1>; clock-frequency = <26000000>; }; };
#include "exynos9820-beyond1lte-cam-alims.dtsi"'
	H=$'#define CAM_I2C0_HZ 100000000\n#define CAM_I2C_CMGP1_HZ 100000000\n#define SOCLE_CIS_CLK0 &essai_cis 0'
	if dtb "$T/p.dtb" "$P" "$E" "$H" '#include "exynos9820-beyond1lte-cam-principal.dtsi"'; then
		OK "C1 DTB du principal compilé (cpp, dtc), horloges d'essai"
		g() { fdtget "$T/p.dtb" "$@" 2>/dev/null; }
		egal "C2 capteur : compatible, adresse, voies, fréquence de liaison" "samsung,s5k2l4|16|1 2 3 4|0 1027000000" \
			"$(g /soc@0/i2c@10860000/camera@10 compatible)|$(g -t u /soc@0/i2c@10860000/camera@10 reg)|$(g /soc@0/i2c@10860000/camera@10/port/endpoint data-lanes)|$(g -t u /soc@0/i2c@10860000/camera@10/port/endpoint link-frequencies)"
		egal "C3 S2MPB03 : compatible, adresse, six rails" "ztos,s2mpb03-b1lte|86|ldo1 ldo2 ldo3 ldo4 ldo5 ldo6" \
			"$(g /soc@0/i2c@15d30000/pmic@56 compatible)|$(g -t u /soc@0/i2c@15d30000/pmic@56 reg)|$(fdtget -l "$T/p.dtb" /soc@0/i2c@15d30000/pmic@56/regulators | paste -sd' ')"
		egal "C4 S2MPB02 : ldo14 à 3,3 V, buck1 sans contrainte" "3300000 3300000|" \
			"$(g -t u /soc@0/i2c@10920000/pmic@59/regulators/ldo14 regulator-min-microvolt) $(g -t u /soc@0/i2c@10920000/pmic@59/regulators/ldo14 regulator-max-microvolt)|$(g /soc@0/i2c@10920000/pmic@59/regulators/buck1 regulator-min-microvolt)"
		egal "C5 CSIS0 coupé sans CAM06_CSIS0 ; id 0, reset 0, settle 10, 2 054 Mbit/s" "disabled|0|0|10|2054" \
			"$(g /soc@0/csis@17030000 status)|$(g -t u /soc@0/csis@17030000 ztos,csis-id)|$(g -t u /soc@0/csis@17030000 ztos,phy-reset-bit)|$(g -t u /soc@0/csis@17030000 ztos,hs-settle)|$(g -t u /soc@0/csis@17030000 ztos,lane-mbps)"
		vrai "C6 CSIS0 : PHY combinée, isolation partagée, PMU + 0x70c" \
			bash -c 'fdtget "$1" /soc@0/csis@17030000 ztos,dc-combo-phy >/dev/null 2>&1 && fdtget "$1" /soc@0/csis@17030000 ztos,iso-shared >/dev/null 2>&1 &&
				[ "$(fdtget -t x "$1" /soc@0/csis@17030000 samsung,pmu-syscon | cut -d" " -f2)" = 70c ]' _ "$T/p.dtb"
		egal "C7 adresses de CSIS0 (comme B0 : 0x17030000, 0x170a0000, 0x19160b00, 0x170e0000, 0x17020000)" \
			"17030000 1000 170a0000 1000 19160b00 500 170e0000 100 17020000 1000" "$(g -t x /soc@0/csis@17030000 reg)"
		egal "C8 rails du capteur : LDO4 LDO6 LDO5 LDO1 (S2MPB03), LDO14 (S2MPB02), LDO3 LDO2 (S2MPB03)" \
			"VDDD_RET_1.0V_CAM|VDDA_2.8V_CAM|VDDA_2.4V_CAM|VDDD_1.0V_CAM|VDDAF_COMMON_CAM|VDDIO_1.8V_CAM|VDDQ_1.1V_CAM" \
			"$(for s in vddret avdd avdd2 dvdd afvdd dovdd vddq; do ph=$(g -t u /soc@0/i2c@10860000/camera@10 $s-supply); dtc -q -I dtb -O dts "$T/p.dtb" | awk -v ph="$(printf '0x%x' "$ph")" '/regulator-name/ { n = $3 } $0 ~ "phandle = <"ph">;" { gsub(/[";]/, "", n); print n; exit }'; done | paste -sd'|')"
	else KO "C1 DTB du principal"; tail -5 "$T"/dt.*/err; fi
	faux "C9 sans SOCLE_CIS_CLK0 : refus de cpp" dtb "$T/x.dtb" "$P" "$E" '#define CAM_I2C0_HZ 100000000' '#define CAM_I2C_CMGP1_HZ 100000000' '#include "exynos9820-beyond1lte-cam-principal.dtsi"'
	faux "C9 sans CAM_I2C0_HZ : refus de cpp" dtb "$T/x.dtb" "$P" "$E" '#define CAM_I2C_CMGP1_HZ 100000000' '#define SOCLE_CIS_CLK0 &essai_cis 0' '#include "exynos9820-beyond1lte-cam-principal.dtsi"'
	if dtb "$T/c.dtb" "$P" "$E" '#define CAM_I2C0_HZ 100000000' '#define SOCLE_CIS_CLK0 &essai_cis 0' '#include "exynos9820-beyond1lte-cam-principal.dtsi"'; then
		egal "C9 sans CAM_I2C_CMGP1_HZ : 400 MHz, borne haute (règle de hsi2c_cmgp3)" 400000000 \
			"$(fdtget -t u "$T/c.dtb" /clock-i2c-cmgp1-ipclk clock-frequency 2>/dev/null)"
		egal "C9b broches du bus du S2MPB03 : gpm6-0, gpm7-0 en fonction 3 (relevé R-P5 : 1 laissé par S-Boot) ; CMGP allumé" \
			"gpm6-0 gpm7-0|3|okay" \
			"$(fdtget "$T/c.dtb" /soc@0/pinctrl@15c30000/cmgp1-i2c-fn samsung,pins)|$(fdtget -t u "$T/c.dtb" /soc@0/pinctrl@15c30000/cmgp1-i2c-fn samsung,pin-function)|$(fdtget "$T/c.dtb" /soc@0/pinctrl@15c30000 status)"
	else KO "C9 sans CAM_I2C_CMGP1_HZ"; fi
	H3=$'#define CAM_I2C3_HZ 100000000'
	if dtb "$T/af.dtb" "$P" "$E" "$H" '#include "exynos9820-beyond1lte-cam-principal.dtsi"' "$H3" '#include "exynos9820-beyond1lte-cam-af.dtsi"'; then
		egal "C12 moteur : compatible, adresse 0x0c, bus SPI 413, broches gpc0-6/7 en fonction 2" \
			"ztos,ak7374-b1lte|12|413|gpc0-6 gpc0-7|2" \
			"$(fdtget "$T/af.dtb" /soc@0/i2c@10890000/lens@c compatible)|$(fdtget -t u "$T/af.dtb" /soc@0/i2c@10890000/lens@c reg)|$(fdtget -t u "$T/af.dtb" /soc@0/i2c@10890000 interrupts | cut -d' ' -f2)|$(fdtget "$T/af.dtb" /soc@0/pinctrl@10830000/cam3-i2c-fn samsung,pins)|$(fdtget -t u "$T/af.dtb" /soc@0/pinctrl@10830000/cam3-i2c-fn samsung,pin-function)"
		vrai "C13 lens-focus du capteur = le moteur ; rails vdd = VDDAF_COMMON_CAM, vio = VDDIO_1.8V_CAM" \
			bash -c 'd=$(dtc -q -I dtb -O dts "$1"); l=$(fdtget -t x "$1" /soc@0/i2c@10860000/camera@10 lens-focus); p=$(fdtget -t x "$1" /soc@0/i2c@10890000/lens@c phandle); [ "$l" = "$p" ] &&
				v=$(fdtget -t x "$1" /soc@0/i2c@10890000/lens@c vdd-supply) && grep -B4 "phandle = <0x$v>;" <<< "$d" | grep -q VDDAF_COMMON_CAM &&
				v=$(fdtget -t x "$1" /soc@0/i2c@10890000/lens@c vio-supply) && grep -B4 "phandle = <0x$v>;" <<< "$d" | grep -q VDDIO_1.8V_CAM' _ "$T/af.dtb"
	else KO "C12 DTB avec le moteur"; tail -5 "$T"/dt.*/err; fi
	faux "C14 moteur sans CAM_I2C3_HZ : refus de cpp" dtb "$T/x.dtb" "$P" "$E" "$H" '#include "exynos9820-beyond1lte-cam-principal.dtsi"' '#include "exynos9820-beyond1lte-cam-af.dtsi"'
	faux "C10 CAM06_CSIS0 sans le socle : refus de cpp" dtb "$T/x.dtb" "$P" "$E" "$H" '#define CAM06_CSIS0' '#include "exynos9820-beyond1lte-cam-principal.dtsi"'
	faux "C11 sans le nœud du S2MPB02 (dtsi du flash) : erreur de dtc" dtb "$T/x.dtb" \
		'/ { essai_cis: clock-essai-cis { compatible = "fixed-clock"; #clock-cells = <1>; clock-frequency = <26000000>; }; };' "$H" '#include "exynos9820-beyond1lte-cam-principal.dtsi"'
else SAUTE "C arbre non compilé (dtc, fdtget, cpp ou $KSRC/include absents)"; fi

# D : récepteur, deuxième instance
vrai "D1 SD_ANA_CON7 = 0x40 sur les voies 0 à 2, seulement avec ztos,dc-combo-phy" \
	bash -c 'grep -q "if (c->dc_combo && i < 3)" "$1" && grep -q "zw(c, ZR_PHY, l + 0x24, 0x00000040);" "$1" &&
		grep -q "c->dc_combo = of_property_read_bool(np, \"ztos,dc-combo-phy\");" "$1"' _ "$R"
vrai "D2 isolation partagée : jamais remise à 0 avec ztos,iso-shared" \
	bash -c 'sed -n "/^static void zcs_phy_off(/,/^}/p" "$1" | grep -A3 "if (c->iso_shared)" | grep -q "else" &&
		grep -q "c->iso_shared = of_property_read_bool(np, \"ztos,iso-shared\");" "$1"' _ "$R"
B0CSIS=$(timeout 60 git -C "$HOME/src/linux-beyond0lte" show origin/main:drivers/media/platform/samsung/exynos9820-csis/exynos9820-csis.c 2>/dev/null)
if [ -n "$B0CSIS" ]; then
	vrai "D3 B0 : la même écriture (D/C combo : +0x24 = 0x40 sur les voies 0 à 2) et l'isolation jamais remise à 0" \
		bash -c 'grep -q "if (c->dc_combo && i < 3)" <<< "$1" && grep -q "writel(0x00000040, l + 0x24);" <<< "$1" &&
			! sed -n "/^static void csis_hw_stop(/,/^}/p" <<< "$1" | grep -q "pmu_iso"' _ "$B0CSIS"
else SAUTE "D3 B0 illisible"; fi

# E : objets
if [ -f "$OUT_CAM06/include/generated/autoconf.h" ] && grep -q '^CONFIG_VIDEO_DEV=[ym]' "$OUT_CAM06/.config"; then
	mkdir -p "$T/m"; cp "$C" "$R" "$T/m/"; echo 'obj-m += zcam-pb03-b1lte.o zcam-csis-b1lte.o' > "$T/m/Kbuild"
	if make -s -C "$LINUX" O="$OUT_CAM06" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		zcam-pb03-b1lte.o zcam-csis-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/zcam-pb03-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "E objets compilés sur 7.3.7, W=1, sans avertissement"
	else KO "E compilation"; head -30 "$T/cc.txt"; fi
else SAUTE "E sortie préparée absente ($OUT_CAM06)"; fi

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]
