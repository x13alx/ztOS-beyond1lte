#!/bin/bash
# test-tmu-b1lte : lot « BOOT de sécurité » du 2026-12-13
# (docs/etudes/etude-surchauffe.md points 3 et 4 ; etude-bt-adresse.md 6.B).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-13.
# Sans root, rien sur le téléphone, sans compiler le noyau ; < 1 min.
# Tout écart : KO, code 1.
#
#   scripts/test-tmu-b1lte.sh            (dans WSL)
#
# C : les trois correctifs (btbcm, jauge, TMU), VRAIS scripts appliqués à
#     une copie des fichiers de Linux 7.3.7 : diff attendu, idempotents,
#     refus d'un arbre où l'ancre a changé.
# L : lecture seule. Le pilote du TMU n'a aucune écriture (writel, iowrite,
#     regmap, clk_, enable) ; le correctif de la jauge n'en ajoute aucune.
# V : les valeurs du pilote (registres, masques, calibration) contre le
#     pilote de Samsung (a412cfaf8, cité dans l'en-tête) et l'arbre
#     d'origine.
# E : choix_tmu et controle_dtb_tmu, extraits tels quels de build-boot ; DTB
#     compilés (cpp + dtc) depuis nos fichiers avec et sans le dtsi du TMU,
#     et avec la MAX77705 (zone batterie-thermal, controle_dtb_max77705) ;
#     pièges : chaque altération des seuils, capteurs, relevés, blocs est
#     refusée.
# B : build-boot : choix, correctifs, dtsi, configuration et contrôles en
#     place, syntaxe.
#
# Variables : LINUX (défaut ~/src/linux-7.3.7), et dtc, fdtget, cpp.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LINUX=${LINUX:-$HOME/src/linux-7.3.7}
BB=$SRC/scripts/build-boot-b1lte.sh
DRV=$SRC/kernel/beyond1lte/tmu/zt_tmu_exynos9820.c
TDTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-tmu.dtsi
MDTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-max77705.dtsi
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }

[ -f "$LINUX/drivers/bluetooth/btbcm.c" ] || { echo "KO  Linux 7.3.7 absent : $LINUX"; exit 1; }
grep -q '^SUBLEVEL = 7$' "$LINUX/Makefile" && grep -q '^PATCHLEVEL = 3$' "$LINUX/Makefile" &&
	grep -q '^VERSION = 7$' "$LINUX/Makefile" || { echo "KO  $LINUX n'est pas 7.3.7"; exit 1; }

# C : les correctifs, sur une copie
echo "== C : correctifs"
BT=drivers/bluetooth/btbcm.c FG=drivers/power/supply/max17042_battery.c TS=drivers/thermal/samsung
mkdir -p "$T/k/drivers/bluetooth" "$T/k/drivers/power/supply" "$T/k/$TS"
cp "$LINUX/$BT" "$T/k/$BT"; cp "$LINUX/$FG" "$T/k/$FG"
cp "$LINUX/$TS/Kconfig" "$LINUX/$TS/Makefile" "$T/k/$TS/"
for p in btbcm-bcm4375 max17042-thermal tmu-exynos9820; do
	vrai "C1 $p : s'applique" python3 -I "$SRC/scripts/patch-$p.py" "$T/k"
done
cp -r "$T/k" "$T/k1"
for p in btbcm-bcm4375 max17042-thermal tmu-exynos9820; do
	python3 -I "$SRC/scripts/patch-$p.py" "$T/k" > /dev/null
done
vrai "C2 les trois : idempotents (2e passage sans effet)" diff -r "$T/k" "$T/k1"
egal "C3 btbcm : une adresse ajoutée (AC 1F 00 C0 45 43 = 43:45:C0:00:1F:AC), dans la condition" \
	"> /* ztOS beyond1lte: Galaxy S10 (scripts/patch-btbcm-bcm4375.py) */|> #define BDADDR_BCM4375B1 (&(bdaddr_t) {{0xac, 0x1f, 0x00, 0xc0, 0x45, 0x43}})|< 	    !bacmp(&bda->bdaddr, BDADDR_BCM43341B)) {|> 	    !bacmp(&bda->bdaddr, BDADDR_BCM43341B) |||> 	    !bacmp(&bda->bdaddr, BDADDR_BCM4375B1)) {" \
	"$(diff "$LINUX/$BT" "$T/k/$BT" | grep '^[<>]' | paste -sd'|')"
egal "C4 jauge : rien de retiré, une seule inclusion ajoutée" "0|1" \
	"$(diff "$LINUX/$FG" "$T/k/$FG" | grep -c '^<')|$(diff "$LINUX/$FG" "$T/k/$FG" | grep -c '^> #include')"
vrai "C5 jauge : la zone seulement avec #thermal-sensor-cells, après l'enregistrement de power_supply" bash -c '
	a=$(grep -n "chip->battery = devm_power_supply_register" "$1" | cut -d: -f1)
	b=$(grep -n "of_property_present(dev->of_node, \"#thermal-sensor-cells\")" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && grep -q "devm_thermal_of_zone_register(dev, 0, chip, &max17042_tz_ops)" "$1"' _ "$T/k/$FG"
vrai "C6 TMU : pilote copié tel quel, symbole et ligne du Makefile une fois" bash -c '
	cmp -s "$1" "$2/drivers/thermal/samsung/zt_tmu_exynos9820.c" &&
	[ "$(grep -c "^config ZTOS_EXYNOS9820_TMU$" "$2/drivers/thermal/samsung/Kconfig")" = 1 ] &&
	[ "$(grep -c "zt_tmu_exynos9820.o" "$2/drivers/thermal/samsung/Makefile")" = 1 ]' _ "$DRV" "$T/k"
vrai "C7 btbcm : refuse un arbre où l'ancre a changé" bash -c '
	mkdir -p "$2/x/drivers/bluetooth"; sed "s/BDADDR_BCM43341B)) {/BDADDR_BCM43341B)){/" "$3" > "$2/x/drivers/bluetooth/btbcm.c"
	! python3 -I "$1" "$2/x" 2>/dev/null' _ "$SRC/scripts/patch-btbcm-bcm4375.py" "$T" "$LINUX/$BT"
vrai "C8 jauge : refuse un arbre où l'ancre a changé" bash -c '
	mkdir -p "$2/y/drivers/power/supply"; sed "s/failed: power supply register/failed: psy register/" "$3" > "$2/y/drivers/power/supply/max17042_battery.c"
	! python3 -I "$1" "$2/y" 2>/dev/null' _ "$SRC/scripts/patch-max17042-thermal.py" "$T" "$LINUX/$FG"

# L : lecture seule
echo "== L : aucune écriture"
egal "L1 TMU : aucune écriture (writel, iowrite, regmap, clk_, _enable, set_emul, mbox)" 0 \
	"$(grep -cE 'writel|iowrite|regmap|clk_|_enable\(|set_emul|mbox' "$DRV")"
egal "L2 jauge : le correctif n'ajoute aucune écriture" 0 \
	"$(diff "$LINUX/$FG" "$T/k/$FG" | grep '^>' | grep -cE 'regmap_(write|update|set|clear)|_write\(')"
egal "L3 TMU : lectures par readl seulement (calibration : 2, deux portes, températures)" 5 "$(grep -c 'readl(' "$DRV")"
vrai "L4 TMU : pas de région réservée (devm_ioremap, /dev/mem reste à zthermal)" bash -c '
	! grep -vE "^[[:space:]]*(\*|/\*)" "$1" | grep -qE "devm_ioremap_resource|devm_platform_ioremap|request_mem_region" && grep -q "devm_ioremap(dev, res->start" "$1"' _ "$DRV"

# V : valeurs du pilote
echo "== V : valeurs"
egal "V1 registres du 9820 (Samsung l.131-153) : TRIMINFO s*4, CURRENT_TEMP 0x84 + (s/2)*4, décalage 16" \
	"#define ZT_TMU_TRIMINFO(s)	((s) * 4)|#define ZT_TMU_CURRENT_TEMP(s)	(0x84 + ((s) / 2) * 4)|#define ZT_TMU_TEMP_SHIFT(s)	(((s) % 2) * 16)" \
	"$(grep -E '^#define ZT_TMU_(TRIMINFO|CURRENT_TEMP|TEMP_SHIFT)\(' "$DRV" | paste -sd'|')"
egal "V2 calibration (Samsung l.196-199, 06-live.dts) : bit 23, 0x1ff, 9, 25, 85, 0x37, 10..125" \
	"BIT(23) 0x1ff 9 25 85 0x37 10 125" \
	"$(for m in CALIB_TWO_POINT CODE_MASK TRIM85_SHIFT FIRST_TRIM SECOND_TRIM EFUSE MIN_TEMP MAX_TEMP; do
		grep -E "^#define ZT_TMU_$m\s" "$DRV" | awk '{print $3}'; done | paste -sd' ')"
egal "V3 zones (06-live.dts l.13505-13621) : id, bloc, masque" \
	'{ "BIG",    ZT_TOP, 0x7c0 },|{ "MID",    ZT_TOP, 0x020 },|{ "LITTLE", ZT_TOP, 0x010 },|{ "G3D",    ZT_SUB, 0x21e },|{ "ISP",    ZT_SUB, 0x100 },' \
	"$(sed -n '/^static const struct zt_tmu_zone_desc zt_tmu_zones\[\] = {$/,/^};$/p' "$DRV" | grep -oE '\{ "[A-Z0-9]+", +ZT_(TOP|SUB), 0x[0-9a-f]+ \},' | paste -sd'|')"

# E : DTB et contrôles de build-boot
echo "== E : arbre"
EX=$LINUX/arch/arm64/boot/dts/exynos
dtb() {	# dtb NOM TMU(0|1) MAX77705(0|1) [dtsi du TMU] [dtsi de la MAX77705]
	local w=$T/dt-$1
	rm -rf "${w:?}"; mkdir -p "$w"; cp -r "$EX/." "$w/"
	cp "$SRC/kernel/beyond1lte/exynos9820.dtsi" "$SRC/kernel/beyond1lte/exynos9820-beyond1lte.dts" "$SRC"/kernel/beyond1lte/exynos9820-beyond1lte-*.dtsi "$w/"
	printf '\n#include "exynos9820-beyond1lte-usb.dtsi"\n#include "exynos9820-beyond1lte-muic.dtsi"\n#include "exynos9820-beyond1lte-keys.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
	[ -z "${4:-}" ] || cp "$4" "$w/exynos9820-beyond1lte-tmu.dtsi"
	[ -z "${5:-}" ] || cp "$5" "$w/exynos9820-beyond1lte-max77705.dtsi"
	[ "$3" = 0 ] || printf '#include "exynos9820-beyond1lte-max77705.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
	[ "$2" = 0 ] || printf '#include "exynos9820-beyond1lte-tmu.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
	rm -f "$T/$1.dtb"
	cpp -nostdinc -undef -x assembler-with-cpp -D__DTS__ -I "$w" -I "$LINUX/scripts/dtc/include-prefixes" \
		"$w/exynos9820-beyond1lte.dts" 2>/dev/null | dtc -q -I dts -O dtb -o "$T/$1.dtb" - 2>/dev/null && [ -s "$T/$1.dtb" ]
}
sed -n '/^# >>> tmu$/,/^# <<< tmu$/p' "$BB" > "$T/tm-fn.sh"
sed -n '/^# >>> max77705$/,/^# <<< max77705$/p' "$BB" > "$T/mo-fn.sh"
if grep -q '^controle_dtb_tmu()' "$T/tm-fn.sh" && grep -q '^choix_tmu()' "$T/tm-fn.sh" &&
	grep -q '^controle_dtb_max77705()' "$T/mo-fn.sh"; then
	# shellcheck disable=SC1091
	. "$T/tm-fn.sh"; . "$T/mo-fn.sh"
	egal "E1 choix_tmu : vide, 0 recovery, 0 root, 1 root" "0 0 0 1" \
		"$(choix_tmu '' root) $(choix_tmu 0 recovery) $(choix_tmu 0 root) $(choix_tmu 1 root)"
	vrai "E2 choix_tmu : 1 hors root (rescue2c, recovery) et 2 refusés" bash -c '. "$1"
		! choix_tmu 1 rescue2c 2>/dev/null && ! choix_tmu 1 recovery 2>/dev/null && ! choix_tmu 2 root 2>/dev/null' _ "$T/tm-fn.sh"
	if dtb secours 0 0 && dtb paire 1 1 && dtb tmu 1 0 && dtb jauge 0 1; then
		OK "E3 DTB compilés : secours (0 0), paire (1 1), TMU seul (1 0), jauge seule (0 1)"
	else KO "E3 compilation des quatre DTB"; fi
	vrai "E4 secours : controle_dtb_tmu 0 et controle_dtb_max77705 0 acceptent" bash -c '. "$1"; . "$2"; controle_dtb_tmu "$3" 0 && controle_dtb_max77705 "$3" 0' _ "$T/tm-fn.sh" "$T/mo-fn.sh" "$T/secours.dtb"
	vrai "E5 paire : controle_dtb_tmu 1 et controle_dtb_max77705 1 acceptent" bash -c '. "$1"; . "$2"; controle_dtb_tmu "$3" 1 && controle_dtb_max77705 "$3" 1' _ "$T/tm-fn.sh" "$T/mo-fn.sh" "$T/paire.dtb"
	vrai "E6 TMU seul : controle 1 accepte, controle 0 refuse ; jauge 0 accepte" bash -c '. "$1"; . "$2"; controle_dtb_tmu "$3" 1 && ! controle_dtb_tmu "$3" 0 2>/dev/null && controle_dtb_max77705 "$3" 0' _ "$T/tm-fn.sh" "$T/mo-fn.sh" "$T/tmu.dtb"
	vrai "E7 jauge seule : controle_dtb_tmu 1 refuse, 0 accepte ; max77705 1 accepte, 0 refuse" bash -c '. "$1"; . "$2"; ! controle_dtb_tmu "$3" 1 2>/dev/null && controle_dtb_tmu "$3" 0 && controle_dtb_max77705 "$3" 1 && ! controle_dtb_max77705 "$3" 0 2>/dev/null' _ "$T/tm-fn.sh" "$T/mo-fn.sh" "$T/jauge.dtb"
	egal "E8 paire : six zones, dont la batterie" "batterie-thermal big-thermal g3d-thermal isp-thermal little-thermal mid-thermal" \
		"$(fdtget -l "$T/paire.dtb" /thermal-zones | LC_ALL=C sort | paste -sd' ')"
	# pièges du TMU
	n=0; np=0
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		np=$((np + 1))
		sed "$p" "$TDTSI" > "$T/piege.dtsi"
		cmp -s "$T/piege.dtsi" "$TDTSI" && { KO "E9 piège sans effet : $p"; continue; }
		if dtb piege 1 1 "$T/piege.dtsi" && ! controle_dtb_tmu "$T/piege.dtb" 1 2>/dev/null; then n=$((n + 1))
		else KO "E9 piège accepté (ou non compilé) : $p"; fi
	done <<'PIEGES'
0,/<115000>/s//<110000>/
0,/<83000>/s//<85000>/
s/<88000>/<83000>/
s/thermal-sensors = <&zt_tmu 3>;/thermal-sensors = <\&zt_tmu 4>;/
s/<0x100a0000 0x800>/<0x100b0000 0x800>/
s/<0x10022048 0x8>/<0x1002204c 0x8>/
s/#thermal-sensor-cells = <1>;/#thermal-sensor-cells = <1>;\n\t\tinterrupts = <0 478 0>;/
0,/polling-delay = <1000>;/s//polling-delay = <0>;/
s/type = "critical";/type = "hot";/
s/^\t\t\t\tlittle_critique: little-critique {/\t\t\t\tlittle-passif { temperature = <83000>; hysteresis = <5000>; type = "passive"; };\n\t\t\t\tlittle_critique: little-critique {/
s/^\t\tisp-thermal {/\t\tsoc-thermal { polling-delay = <1000>; polling-delay-passive = <0>; thermal-sensors = <\&zt_tmu 0>; trips { soc-critique { temperature = <115000>; hysteresis = <5000>; type = "critical"; }; }; };\n\t\tisp-thermal {/
PIEGES
	egal "E9 pièges du TMU refusés (critique, passif, passif G3D, capteur, bloc, porte, interruption, relevé, type, point en plus, zone en plus)" "$np" "$n"
	# pièges de la zone batterie
	n=0; np=0
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		np=$((np + 1))
		sed "$p" "$MDTSI" > "$T/piege-m.dtsi"
		cmp -s "$T/piege-m.dtsi" "$MDTSI" && { KO "E10 piège sans effet : $p"; continue; }
		if dtb piege-m 0 1 "" "$T/piege-m.dtsi" && ! controle_dtb_max77705 "$T/piege-m.dtb" 1 2>/dev/null; then n=$((n + 1))
		else KO "E10 piège accepté (ou non compilé) : $p"; fi
	done <<'PIEGES'
s/<60000>/<65000>/
s/polling-delay = <5000>;/polling-delay = <0>;/
s/type = "critical";/type = "hot";/
s/#thermal-sensor-cells = <0>;//
PIEGES
	egal "E10 pièges de la zone batterie refusés (seuil, relevé, type, capteur)" "$np" "$n"
else KO "E extraction des fonctions de build-boot ratée"; fi

# B : build-boot
echo "== B : build-boot"
vrai "B1 build-boot : syntaxe (bash -n)" bash -n "$BB"
vrai "B2 build-boot : TM choisi, correctifs, dtsi, configuration, contrôle du DTB" bash -c '
	grep -qx "TM=\$(choix_tmu \"\${TMU:-0}\" \"\$PROFILE\") || exit 1" "$1" &&
	grep -qx "python3 -I \"\$ROOT/scripts/patch-btbcm-bcm4375.py\" \"\$SRC\"" "$1" &&
	grep -qx "python3 -I \"\$ROOT/scripts/patch-max17042-thermal.py\" \"\$SRC\"" "$1" &&
	grep -qx "python3 -I \"\$ROOT/scripts/patch-tmu-exynos9820.py\" \"\$SRC\"" "$1" &&
	grep -qx "\[ \"\$TM\" = 0 \] || printf '"'"'#include \"exynos9820-beyond1lte-tmu.dtsi\"\\\\n'"'"' >> \"\$E/\$DTS\"" "$1" &&
	grep -qx "if \[ \"\$TM\" = 1 \]; then cfg --enable ZTOS_EXYNOS9820_TMU; else cfg --disable ZTOS_EXYNOS9820_TMU; fi" "$1" &&
	grep -qx "cfg --set-val THERMAL_EMERGENCY_POWEROFF_DELAY_MS 30000" "$1" &&
	grep -qx "DTC=\$SRC/\$KOUT/scripts/dtc/dtc controle_dtb_tmu \"\$DTB\" \"\$TM\" || exit 1" "$1"' _ "$BB"
vrai "B3 build-boot : TM choisi après « sysdata devient root », correctifs avant l'assemblage du DT" bash -c '
	a=$(grep -n "^\[ -z \"\$SYSDATA\" \] || PROFILE=root$" "$1" | cut -d: -f1); b=$(grep -n "^TM=" "$1" | cut -d: -f1)
	c=$(grep -n "patch-tmu-exynos9820.py\" \"\$SRC\"" "$1" | cut -d: -f1); d=$(grep -n "^cp \"\$B1LTE/exynos9820.dtsi\"" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && [ -n "$c" ] && [ -n "$d" ] && [ "$c" -lt "$d" ]' _ "$BB"

echo
echo "test-tmu-b1lte : $ok OK, $ko KO"
[ "$ko" = 0 ]
