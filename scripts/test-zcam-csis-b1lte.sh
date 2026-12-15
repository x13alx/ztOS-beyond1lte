#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12
#
# test-zcam-csis-b1lte : essai à vide (< 1 min) du récepteur de l'appareil
# photo (kernel/beyond1lte/camera/zcam-csis-b1lte.c) et de son nœud
# (exynos9820-beyond1lte-cam-ugA.dtsi). 0.6 ligne 12, branche 06-camera. Sans
# root, rien sur le téléphone, ni BOOT ni image.
#
#   scripts/test-zcam-csis-b1lte.sh
#
# A : source : dry=1 par défaut ; writel/readl seulement dans zw, zr, zm et les
#     deux gestionnaires d'interruption ; zw, zm et la porte du PMU sortent
#     avant d'écrire en dry ; les interruptions ne sont activées qu'après le
#     retour du mode dry ; aucun registre de CMU (0x1a24…, 0x1700…) ; aucune
#     horloge réglée (clk_set_rate) ; jamais pm_runtime en dry.
# B : valeurs : nœud du dtsi contre le DT relevé ; débit par voie = 2 x la
#     fréquence de liaison du capteur ; settle 10 = table de Samsung (OM) à
#     cet indice = seuil de B0 ; valeurs de la D-PHY présentes à l'identique
#     chez B0 et OM (si leurs copies sont dans WSL).
# C : objet compilé sur 7.3.7 (W=1, sans avertissement), comme le capteur.
# Variables : DTS, OM, B0, LINUX, OUT_CAM06.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/camera/zcam-csis-b1lte.c
D=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-ugA.dtsi
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
OM=${OM:-$HOME/src/cam06-ref/om/drivers/media/platform/samsung/exynos9820-camera}
B0=${B0:-$HOME/src/cam06-ref/b0src/drivers/media/platform/samsung/exynos9820-csis/exynos9820-csis.c}
LINUX=${LINUX:-$HOME/src/b1-build/linux-7.3.7}
OUT_CAM06=${OUT_CAM06:-$LINUX/out-b1}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
corps() { sed -n "/^static [a-z0-9_ *]*$1(/,/^}/p" "$C"; }
qui() { awk -v m="$1" '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.*[ *]/, "", f) } $0 ~ m { print f }' "$C" | sort -u | paste -sd' '; }
noeud() { sed -n '/csis1: csis@17040000/,/^	};/p' "$D"; }

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
egal "A2 writel/readl seulement dans zw, zr, zm et les deux interruptions" \
	"zcs_csis_irq zcs_dma_irq zm zr zw" "$(qui '(writel|readl)[(]')"
vrai "A3 zw : « if (dry) » et son return avant writel" \
	test "$(corps zw | grep -n 'if (dry)\|return;\|writel' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2 && $2 < $3)}')" = 1
vrai "A4 zm : « if (dry) » et son return avant writel" \
	test "$(corps zm | grep -n 'if (dry)\|return;\|writel' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2 && $2 < $3)}')" = 1
vrai "A5 zr : rien lu en dry" bash -c 'grep -q "return dry ? 0 : readl" <<< "$1"' _ "$(corps zr)"
egal "A6 PMU seulement dans zpmu_iso, derrière « if (dry) »" "zpmu_iso" "$(qui 'regmap_update_bits')"
vrai "A7 interruptions : IRQF_NO_AUTOEN, enable_irq après le retour du mode dry" bash -c '
	[ "$(grep -c IRQF_NO_AUTOEN "$1")" = 2 ] &&
	s=$(sed -n "/^static int zcs_start_streaming/,/^}/p" "$1") &&
	a=$(grep -n "if (dry) {" <<< "$s" | tail -1 | cut -d: -f1) && b=$(grep -n "enable_irq" <<< "$s" | head -1 | cut -d: -f1) &&
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && grep -q "ret = -EPERM;" <<< "$s"' _ "$C"
vrai "A8 aucun registre de CMU, aucune horloge réglée" \
	test "$(grep -ciE '0x1a24[0-9a-f]{4}|0x1700[0-9a-f]{4}|clk_set_rate|clk_set_parent' "$C")" = 0
vrai "A9 pm_runtime_resume_and_get derrière « if (!dry) »" \
	bash -c 'corps() { sed -n "/^static int zcs_start_streaming/,/^}/p" "$1"; }; corps "$1" | grep -B1 pm_runtime_resume_and_get | grep -q "if (!dry)"' _ "$C"
vrai "A11 nom vu par libcamera posé (driver_name), le même que le nom du pilote" bash -c '
	grep -qx "#define ZCS_NOM_LIBCAMERA	\"zcam-csis-b1lte\"" "$1" &&
	grep -qF "strscpy(c->mdev.driver_name, ZCS_NOM_LIBCAMERA, sizeof(c->mdev.driver_name));" "$1" &&
	grep -qF ".name = \"zcam-csis-b1lte\"," "$1"' _ "$C"
vrai "A10 nœud coupé sans CAM06_CSIS, et CAM06_CSIS exige le socle (#error)" \
	bash -c 'n=$(sed -n "/csis1: csis@17040000/,/^	};/p" "$1"); grep -q "^#ifdef CAM06_CSIS" <<< "$n" && grep -q "^#error" <<< "$n" && grep -q "status = \"disabled\";" <<< "$n"' _ "$D"

# B
if [ -f "$DTS" ]; then
	egal "B1 liaison CSIS1 et interruptions du DT relevé (0x17040000, 0x136, 0x13c)" "0x17040000 0x136 0x13c" \
		"$(sed -n '/fimc_is_sensor@17040000 {/,/};/p' "$DTS" | awk '/reg = </ && !r { sub(/.*</, ""); r = $2 } /interrupts = </ && !i { sub(/.*</, ""); i = $2 " " $5 } END { print r, i }')"
	egal "B2 DMA VC0 du DT relevé (sensor4-ch-mode0 : 0x170b0000)" "0x170b0000" \
		"$(sed -n '/fimc_is_sensor@17040000 {/,/^	};/p' "$DTS" | awk '/sensor4-ch-mode0/ { m = 1 } m && /reg = </ { sub(/.*</, ""); print $1; exit }')"
	egal "B3 D-PHY du CSIS1 : 0x19162b00, isolation 0x730, remise à zéro bit 2" "0x19162b00 0x730 0x02" \
		"$(sed -n '/dphy_m0s4s4s4_csis1@17020500 {/,/};/p' "$DTS" | awk '/reg = </ { sub(/.*</, ""); r = $2 } /isolation = </ { sub(/.*</, ""); sub(/>.*/, ""); s = $1 } /^[[:space:]]*reset = </ { sub(/.*</, ""); sub(/>.*/, ""); b = $1 } END { print r, s, b }')"
	vrai "B4 DMA top 0x170e0000 dans le DT relevé" grep -q 'reg = <0x00 0x170e0000 0x100>;' "$DTS"
	vrai "B5 dtsi : mêmes adresses (0x17040000, 0x170b0000, 0x19162b00, 0x170e0000, 0x17020000, PMU 0x730, bit 2)" bash -c '
		n=$(sed -n "/csis1: csis@17040000/,/^	};/p" "$1")
		for m in "<0x17040000 0x1000>" "<0x170b0000 0x1000>" "<0x19162b00 0x500>" "<0x170e0000 0x100>" "<0x17020000 0x1000>" \
			"<&pmu_system_controller 0x730>" "ztos,phy-reset-bit = <2>" "GIC_SPI 310" "GIC_SPI 316"; do grep -qF "$m" <<< "$n" || exit 1; done' _ "$D"
else SAUTE "B1-B5 DT relevé absent"; fi
lf=$(grep -o 'link-frequencies = /bits/ 64 <[0-9]*>' "$D" | grep -o '[0-9]*>' | tr -d '>')
egal "B6 débit par voie du nœud = 2 x fréquence de liaison du capteur" "$(( lf * 2 / 1000000 ))" \
	"$(noeud | grep -o 'ztos,lane-mbps = <[0-9]*>' | grep -o '[0-9]*')"
s=$(noeud | grep -o 'ztos,hs-settle = <[0-9]*>' | grep -o '[0-9]*')
if [ -f "$OM/exynos9820-csis-settle.h" ]; then
	# Samsung : débit arrondi à 10 au-dessus, indice (6500 - débit) / 10
	r=$(( (lf * 2 / 1000000 + 9) / 10 * 10 ))
	egal "B7 settle du nœud = table de Samsung (OM) à $r Mbit/s" "$s" \
		"$(sed -n '/csis_settle_table\[\] = {/,/};/p' "$OM/exynos9820-csis-settle.h" | grep -o '[0-9]\+' | tail -n +2 | sed -n "$(( (6500 - r) / 10 + 1 ))p")"
else SAUTE "B7 copie d'OM absente ($OM)"; fi
if [ -f "$B0" ]; then
	egal "B8 settle du nœud = seuil de B0 (≤ 2 060 : 10)" "$s" \
		"$(awk -v m=$(( lf * 2 / 1000000 )) '/^static u32 csis_settle/,/^}/ { if (match($0, /mbps <= [0-9]+/)) { t = substr($0, RSTART + 8, RLENGTH - 8) + 0; getline; if (!d && m <= t) { gsub(/[^0-9]/, "", $0); d = $0 } } } END { print d }' "$B0")"
	vrai "B9 D-PHY : les quatorze écritures fixes de B0 sont dans notre pilote" bash -c '
		for v in "0x000, 0x00000001" "0x004, 0x00001450" "0x008, 0x00000004" "0x00c, 0x00009000" "0x010, 0x00000005" "0x014, 0x00000600" "0x030, 0x00000301" \
			"0x00, 0x00000001" "0x04, 0x00001450" "0x08, 0x00000004" "0x0c, 0x00009000" "0x14, 0x00000600" "0x34, 0x00000003" "0x50, 0x0000081a"; do
			w=${v#*, }; grep -q "$w" "$2" || exit 1; grep -q "$w" "$1" || exit 1; done' _ "$C" "$B0"
	vrai "B10 B0 et OM : skew_delay_sel 2 entre 2 000 et 2 999, settle_clk_sel 0 au-dessus de 1 500" bash -c '
		grep -q "mbps >= 2000 ? 2 : 3" "$1" && grep -q "speed >= 3000 ? 1 : speed >= 2000 ? 2 : 3" "$2/exynos9820-csis.c" &&
		grep -q "settle_clk_sel = 0;" "$2/exynos9820-csis.c" && grep -q "0x00000005 | (2 << 8)" "$3"' _ "$B0" "$OM" "$C"
else SAUTE "B8-B10 copie de B0 absente ($B0)"; fi

# C
if [ -f "$OUT_CAM06/include/generated/autoconf.h" ] && grep -q '^CONFIG_VIDEO_DEV=[ym]' "$OUT_CAM06/.config"; then
	mkdir -p "$T/m"; cp "$C" "$T/m/"; echo 'obj-m += zcam-csis-b1lte.o' > "$T/m/Kbuild"
	if make -s -C "$LINUX" O="$OUT_CAM06" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		zcam-csis-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/zcam-csis-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "C objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "C compilation"; head -30 "$T/cc.txt"; fi
else SAUTE "C sortie préparée avec V4L2 absente ($OUT_CAM06)"; fi

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]
