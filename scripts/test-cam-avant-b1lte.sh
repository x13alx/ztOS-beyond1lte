#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-06
#
# test-cam-avant-b1lte : essai à vide (< 1 min) de la séquence de mise sous
# tension de la caméra avant (kernel/beyond1lte/camera/cam-avant-b1lte.c,
# marche K4, docs/procedures/procedure-camera.md section 4). Sans root, rien sur le
# téléphone, pas de noyau construit.
#
#   scripts/test-cam-avant-b1lte.sh
#
# A : source : dry=1 par défaut ; une seule fonction demande les
#     alimentations (cam_alim, régulateurs du pilote du S2MPB02 depuis la
#     0.6), une seule demande la MCLK (cam_mclk, CIS_CLK1 du fournisseur
#     d'horloges du socle depuis la 0.6), une seule sur les broches
#     (cam_gpio), chacune après « if (dry) » ; aucun accès au S2MPB02 (ni
#     regmap, ni client I2C) ni au CMU (ni registre, ni ioremap, ni réglage
#     de fréquence) ; les cinq « -supply » et l'horloge exigés dans l'arbre.
# B : valeurs : tensions = DT relevé (s2mpb02_pmic@59), et chaque
#     alimentation du dtsi vise le rail qui porte ce nom et cette tension
#     (registres et pas : essai test-s2mpb02-alims-b1lte.sh) ; ordre et
#     attentes = SAM fimc-is-device-module-3j1.c ; Q-channel de CIS_CLK1 du
#     contrat (06-camera.md 3.1) = SAM cmucal-sfr.c.
# C : simulation : le vrai code, compilé par le gcc du PC avec de faux
#     en-têtes noyau, contre un faux cœur des régulateurs (compte des
#     utilisateurs, comme le vrai) sur un faux S2MPB02, de fausses broches, une
#     fausse horloge du socle, un faux bus I2C_CAM2 et un faux S5K3J1 : sonde
#     sans écriture ;
#     dry=1 : marche puis arrêt sans écriture, journal complet ; dry=0 :
#     CIS_CLK1 ailleurs qu'à 26 MHz → arrêt sans écriture ; à 26 MHz :
#     écritures exactes, dans l'ordre de Samsung (broches I2C comprises) ;
#     alimentation déjà allumée → arrêt sans écriture ; échec d'écriture →
#     retour en arrière ; arrêt au retrait, à l'arrêt, au délai ; identité
#     (camera-051) : deux lectures, seulement caméra en marche et dry=0 ;
#     BUCK2 déjà tenu par l'ultra grand-angle : marche, BUCK2 jamais écrit ;
#     une alimentation absente de l'arbre : sonde refusée ; horloge absente :
#     sonde refusée ; horloge refusée par le fournisseur : retour en arrière.
# D : objet compilé sur 7.3.7 (W=1, sans avertissement), si une sortie
#     préparée existe (OUT_CAM, défaut ~/src/capteurs-05/out-hub, lue
#     seulement ; jamais out-b1, l'arbre des BOOT).
# Variables : DTS, SAM, LINUX, OUT_CAM.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/camera/cam-avant-b1lte.c
CD=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam.dtsi
CA1=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-alims.dtsi
CA2=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-avant-alims.dtsi
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
OUT_CAM=${OUT_CAM:-$HOME/src/capteurs-05/out-hub}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
# corps FONCTION : le corps d'une fonction du pilote
corps() { sed -n "/^static [a-z0-9_ *]*$1(/,/^}/p" "$C"; }

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
egal "A2 écritures : alimentations dans cam_alim, horloge dans cam_mclk, broches dans cam_gpio, pinctrl dans cam_pins ; bus du capteur dans cam_lit16" \
	"cam_alim:regulator_disable cam_alim:regulator_enable cam_gpio:gpiod_direction_output_raw cam_lit16:i2c_transfer cam_mclk:clk_disable_unprepare cam_mclk:clk_prepare_enable cam_pins:pinctrl_select_state" \
	"$(awk '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.*[ *]/, "", f) }
		match($0, /regulator_enable|regulator_disable|regmap_write|regmap_update_bits|regmap_bulk_write|i2c_smbus_write[a-z_]*|i2c_transfer|writel|iowrite32|clk_prepare_enable|clk_disable_unprepare|clk_enable|clk_set_[a-z_]*|gpiod_set[a-z_]*|gpiod_direction_output[a-z_]*|pinctrl_select_state/) {
			print f ":" substr($0, RSTART, RLENGTH) }' "$C" | sort -u | paste -sd' ')"
for f in cam_alim cam_mclk cam_gpio cam_pins cam_lit16; do
	b=$(corps "$f")
	pd=$(printf '%s\n' "$b" | grep -n 'if (dry)' | head -1 | cut -d: -f1)
	pe=$(printf '%s\n' "$b" | grep -n -E 'regulator_(en|dis)able|clk_prepare_enable|gpiod_direction|pinctrl_select|i2c_transfer' | head -1 | cut -d: -f1)
	vrai "A3 $f : « if (dry) » avant l'écriture ou l'accès au bus" test -n "$pd" -a -n "$pe" -a "${pd:-0}" -lt "${pe:-0}"
done
egal "A4 cinq alimentations, dans l'ordre de Samsung ; BUCK2 seul partagé" \
	"vddext true|vddaf false|avdd false|dovdd false|dvdd false" \
	"$(sed -n '/^static const struct supply supplies\[\] = {/,/^};/p' "$C" | grep -oE '\{ "[a-z]+", "[^"]*", (true|false)' | sed -E 's/\{ "([a-z]+)", "[^"]*", /\1 /' | paste -sd'|')"
vrai "A5 jamais un registre du S2MPB02 dans le pilote (0x0b-0x2e)" \
	test "$(grep -cE '0x0[bcde]\b|0x2[2ade]\b|0x1[2-5]\b' "$C")" = 0
vrai "A6 aucun accès au S2MPB02 : ni regmap, ni client I2C du PMIC, ni lien au pilote du flash" \
	test "$(grep -cE 'regmap|i2c_new|of_find_i2c_device|device_link_add|i2c_driver' "$C")" = 0
vrai "A7 consommateur : « -supply » exigé avant devm_regulator_get (jamais le régulateur factice)" \
	test "$(corps cam_probe | grep -n 'of_property_present(dev->of_node, prop)\|devm_regulator_get(dev, supplies\[i\].id)' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2)}')" = 1
vrai "A8 broches demandées sans être pilotées (GPIOD_ASIS)" \
	test "$(grep -c 'devm_gpiod_get(dev, "[a-z-]*", GPIOD_ASIS)' "$C")" = 2 -a "$(grep -c 'GPIOD_OUT' "$C")" = 0
vrai "A9 arrêt au retrait (devm), à l'arrêt (shutdown), au délai (duree_max)" \
	test "$(grep -c 'devm_add_action_or_reset(dev, cam_release' "$C")" = 1 -a "$(grep -c '\.shutdown = cam_shutdown' "$C")" = 1 -a "$(grep -c 'schedule_delayed_work(&c->coupe' "$C")" = 1
vrai "A10 MCLK : CIS_CLK1 du socle (devm_clk_get « mclk »), 26 MHz lus par clk_get_rate ; aucun registre du CMU, aucun réglage de fréquence" \
	test "$(grep -cE '^#define MCLK_HZ[[:space:]]+26000000$' "$C")" = 1 -a "$(grep -c 'devm_clk_get(dev, "mclk")' "$C")" = 1 \
		-a "$(corps cam_on | grep -c 'if (rate != MCLK_HZ)')" = 1 \
		-a "$(grep -v '^ \*' "$C" | grep -cE 'readl|writel|ioremap|platform_get_resource|0x1a24|clk_set_(rate|parent)|linux/io\.h')" = 0
vrai "A11 identité : une lecture seulement, à 0x10, refusée caméra éteinte ; jamais d'i2c_transfer hors de cam_lit16" \
	test "$(grep -c 'i2c_transfer(' "$C")" = 1 -a "$(grep -c '\.flags = I2C_M_RD' "$C")" = 1 -a "$(grep -cE '^#define S5K3J1_ADDR[[:space:]]+0x10$' "$C")" = 1 \
		-a "$(corps identite_store | grep -c 'if (!c->on)')" = 1
vrai "A12 broches de I2C_CAM2 : états on_i2c et off_i2c du nœud du bus (pinctrl de son contrôleur)" \
	test "$(grep -c 'pinctrl_get(c->bus->dev.parent)' "$C")" = 1 -a "$(grep -cE 'pinctrl_lookup_state\(c->bus_pins, "(on|off)_i2c"\)' "$C")" = 2

# B
dtuv() { # dtuv NOM : regulator-min et -max du régulateur NOM du DT relevé, en µV
	awk -v n="\"$1\";" '$1 == "regulator-name" && $3 == n { f = 1; next }
		f && $1 == "regulator-min-microvolt" { gsub(/[<>;]/, "", $3); mi = $3 }
		f && $1 == "regulator-max-microvolt" { gsub(/[<>;]/, "", $3); print strtonum(mi), strtonum($3); exit }' "$DTS"
}
if [ -f "$DTS" ]; then
	for x in "VDD_EXT_1P3_PB02 1300000" "VDDAF_2.8V_VT 2800000" "VDDA_2.95V_VT 2950000" "VDDIO_1.8V_VT 1800000" "VDDD_1.05V_VT 1050000"; do
		set -- $x
		egal "B1 $1 : min = max = $2 µV dans le DT" "$2 $2" "$(dtuv "$1")"
		vrai "B1 $1 : l'alimentation du dtsi vise le rail de ce nom, à $2 µV" bash -c '
			id=$(grep -oE "\{ \"[a-z]+\", \"$1 " "$3" | cut -d\" -f2)
			lab=$(grep -oE "^[[:space:]]*$id-supply = <&pb02_[a-z0-9]+>;" "$4" | grep -oE "pb02_[a-z0-9]+")
			[ -n "$lab" ] && cat "$5" "$6" | sed -n "/^[[:space:]]*$lab: /,/};/p" | tr -d "\t" |
				grep -qzE "regulator-name = \"$1\";.regulator-min-microvolt = <$2>;.regulator-max-microvolt = <$2>;"' _ "$1" "$2" "$C" "$CD" "$CA1" "$CA2"
	done
	egal "B2 parent des cinq : s2mpb02-buck2, ldo16, ldo13, ldo6, ldo5" "buck2 ldo16 ldo13 ldo6 ldo5" \
		"$(for r in VDD_EXT_1P3_PB02 VDDAF_2.8V_VT VDDA_2.95V_VT VDDIO_1.8V_VT VDDD_1.05V_VT; do
			grep -B1 "regulator-name = \"$r\";" "$DTS" | head -1 | sed 's/.*s2mpb02-//; s/ {.*//'; done | paste -sd' ')"
	egal "B3 broches du module 3j1, dans l'ordre du DT (MCLK gpc1-5, reset gpg2-5, sélecteur gpg4-3)" \
		"<0x1a3 0x05 0x01>;|<0x96 0x05 0x01>;|<0x17b 0x03 0x01>;" \
		"$(sed -n '/fimc-is_sensor_3j1@10 {/,/^\t};/p' "$DTS" | awk '$1 == "gpio_reset" || $1 == "gpio_subcam_sel" || $1 == "gpio_mclk" { $1 = $2 = ""; sub(/^ +/, ""); print }' | paste -sd'|')"
else SAUTE "B1-B3 DT relevé absent ($DTS)"; fi
if h=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/mfd/samsung/s2mpb02-regulator.h 2>/dev/null) &&
   rc=$(timeout 60 git -C "$SAM" show a412cfa:drivers/regulator/s2mpb02-regulator.c 2>/dev/null) &&
   mo=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/modules/fimc-is-device-module-3j1.c 2>/dev/null) &&
   sf=$(timeout 60 git -C "$SAM" show a412cfa:drivers/soc/samsung/cal-if/exynos9820/cmucal-sfr.c 2>/dev/null); then
	# registres, masques, pas et codes de tension : test-s2mpb02-alims-b1lte.sh
	# (le pilote du S2MPB02 en est le seul propriétaire depuis la 0.6)
	# ordre de Samsung : les noms des régulateurs du bloc « POWER ON » de 3j1
	on=$(printf '%s\n' "$mo" | sed -n '/FRONT CAMERA  - POWER ON/,/FRONT CAMERA  - POWER OFF/p')
	off=$(printf '%s\n' "$mo" | sed -n '/FRONT CAMERA  - POWER OFF/,/X v4/p')
	sam_on=$(printf '%s\n' "$on" | grep -v 'TOF' | grep -oE '"(VDD[A-Z_0-9.]*|gpio_subcam_sel high|on_i2c|rst_high|MCLK)"' | tr -d '"' | paste -sd' ')
	egal "B7 ordre de marche = SAM (BUCK2, sélecteur, LDO16, 13, 6, 5, broches I2C, reset, MCLK)" \
		"VDD_EXT_1P3_PB02 gpio_subcam_sel high VDDAF_2.8V_VT VDDA_2.95V_VT VDDIO_1.8V_VT VDDD_1.05V_VT on_i2c rst_high MCLK" "$sam_on"
	sam_off=$(printf '%s\n' "$off" | grep -v 'TOF' | grep -oE '"VDD[A-Z_0-9.]*"' | tr -d '"' | paste -sd' ')
	egal "B8 ordre d'arrêt des alimentations = SAM" "VDDAF_2.8V_VT VDDD_1.05V_VT VDDA_2.95V_VT VDDIO_1.8V_VT VDD_EXT_1P3_PB02" "$sam_off"
	egal "B8 arrêt de SAM : sélecteur, MCLK, reset, puis broches I2C (off_i2c), avant les alimentations ; on_i2c suivi de 10 µs" \
		"gpio_subcam_sel low MCLK rst_low off_i2c VDDAF_2.8V_VT|on_i2c\", PIN_I2C, 1, 10" \
		"$(printf '%s\n' "$off" | grep -oE '"(gpio_subcam_sel low|MCLK|rst_low|off_i2c|VDDAF_2.8V_VT)"' | tr -d '"' | paste -sd' ')|$(printf '%s\n' "$on" | grep -oE 'on_i2c", PIN_I2C, [0-9], [0-9]+')"
	egal "B9 attentes de SAM : sélecteur 2000 µs, LDO5 1000, MCLK 9000 ; sélecteur à la valeur 0" \
		"gpio_subcam_sel high\", PIN_OUTPUT, 0, 2000|VDDD_1.05V_VT\", PIN_REGULATOR, 1, 1000|MCLK\", PIN_MCLK, 1, 9000" \
		"$(printf '%s\n' "$on" | grep -oE '(gpio_subcam_sel high|VDDD_1.05V_VT|MCLK)", PIN_[A-Z]+, [0-9], [0-9]+' | paste -sd'|')"
	vrai "B9 attentes du pilote : 2000, 1000, 9000 µs" \
		test "$(grep -cE 'usleep_range\(2000, |"VDDD_1.05V_VT \(LDO5\)", false, 1000 \}|usleep_range\(9000, ' "$C")" = 3
	sfr() { printf '%s\n' "$sf" | grep -E "SFR\($1, " | grep -oE '0x[0-9a-f]+' | head -1; }
	egal "B10 contrat 3.1 : sélecteur, diviseur et Q-channel de CIS_CLK1 = SAM (le Q-channel de CIS_CLK0 est 0x1a243008)" \
		"$(printf '`%#x` `%#x` `%#x`' $((0x1a240000 + $(sfr CLK_CON_MUX_MUX_CLKCMU_CIS_CLK1))) $((0x1a240000 + $(sfr CLK_CON_DIV_CLKCMU_CIS_CLK1))) $((0x1a240000 + $(sfr DMYQCH_CON_DFTMUX_TOP_QCH_CIS_CLK1))))|$(printf '%#x' $((0x1a240000 + $(sfr DMYQCH_CON_DFTMUX_TOP_QCH_CIS_CLK0))))" \
		"$(grep -E '^\| CIS_CLK1 \|' "$SRC/docs/versions/06-camera.md" | awk -F' *\\| *' '{print $4, $5, $7}')|$(grep -E '^\| CIS_CLK0 \|' "$SRC/docs/versions/06-camera.md" | awk -F' *\\| *' '{print $7}' | tr -d '`')"
	if nd=$(timeout 60 git -C "$SAM" show a412cfa:drivers/soc/samsung/cal-if/exynos9820/cmucal-node.c 2>/dev/null) &&
	   ms=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/ischain/fimc-is-v7_0_0/setup-fimc-is-sensor.c 2>/dev/null) &&
	   cs=$(timeout 60 git -C "$SAM" show a412cfa:drivers/media/platform/exynos/fimc-is2/sensor/module_framework/cis/fimc-is-cis-3j1.c 2>/dev/null); then
		egal "B11 CIS_CLK1 : parents du mux = OSCCLK_CMU (0), PLL_SHARED2_DIV2 (1) ; sélection bit 0 ; DIVRATIO bits 4:0 (SAM)" \
			"OSCCLK_CMU PLL_SHARED2_DIV2|0, 1|0, 5" \
			"$(printf '%s\n' "$nd" | sed -n '/cmucal_mux_clkcmu_cis_clk1_parents\[\] = {/,/};/p' | grep -oE '[A-Z][A-Z0-9_]+,' | tr -d , | paste -sd' ')|$(printf '%s\n' "$sf" | grep -oE 'SFR_ACCESS\(CLK_CON_MUX_MUX_CLKCMU_CIS_CLK1_SELECT, [0-9]+, [0-9]+' | grep -oE '[0-9]+, [0-9]+$')|$(printf '%s\n' "$sf" | grep -oE 'SFR_ACCESS\(CLK_CON_DIV_CLKCMU_CIS_CLK1_DIVRATIO, [0-9]+, [0-9]+' | grep -oE '[0-9]+, [0-9]+$')"
		egal "B12 SAM (9820, fimc-is v7.0.0) règle CIS_CLKn à 26 MHz" 1 "$(printf '%s\n' "$ms" | grep -c 'fimc_is_set_rate(dev, clk_name, 26 \* 1000000);')"
		egal "B13 identité : SAM lit model_id à 0x0000 ; rev_reg du DT 0x0002, 2 octets, 0xa101 ; adresse 0x10" \
			"1|<0x02 0x02 0xa101>;|<0x10>;" \
			"$(printf '%s\n' "$cs" | grep -c 'fimc_is_sensor_read16(client, 0x0000, &data16);')|$([ -f "$DTS" ] && sed -n '/fimc-is-3j1@10 {/,/};/p' "$DTS" | awk '$1 == "rev_reg" { $1 = $2 = ""; sub(/^ +/, ""); print }')|$([ -f "$DTS" ] && sed -n '/fimc-is-3j1@10 {/,/};/p' "$DTS" | awk '$1 == "reg" { print $3 }')"
		egal "B13 identité dans le pilote : 0x0000, 0x0002, attendu 0x30a1 (BT) et 0xa101 (DT)" "0x0000 0x0002 0x30a1 0xa101" \
			"$(for n in REG_MODEL REG_REV MODEL REV; do grep -E "^#define S5K3J1_$n[[:space:]]" "$C" | awk '{print $3}'; done | paste -sd' ')"
	else SAUTE "B11-B13 SAM illisible ($SAM)"; fi
else SAUTE "B4-B13 SAM illisible ($SAM)"; fi

# C : simulation
mkdir -p "$T/inc/linux/gpio" "$T/inc/linux/pinctrl" "$T/inc/linux/regulator"
cat > "$T/inc/linux/kernel_faux.h" <<'EOF'
#pragma once
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64; typedef unsigned long long resource_size_t;
#define BIT(n) (1UL << (n))
#define BIT_ULL(n) (1ULL << (n))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define IS_ERR(p) ((uintptr_t)(p) >= (uintptr_t)-4095)
#define PTR_ERR(p) ((long)(intptr_t)(p))
#define IOMEM_ERR_PTR(e) ((void *)(intptr_t)(e))
#define __iomem
#define module_param(n, t, p)
#define MODULE_PARM_DESC(n, d)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(d)
#define MODULE_LICENSE(l)
#define MODULE_SOFTDEP(s)
#define module_platform_driver(d)
#define GFP_KERNEL 0
#define DL_FLAG_AUTOREMOVE_CONSUMER 1
#define IORESOURCE_MEM 1
#define EPROBE_DEFER 517
struct device_driver { const char *name; const void *of_match_table; const void *dev_groups; bool suppress_bind_attrs; };
struct device_node { int x; };
struct device { struct device_driver *driver; struct device_node *of_node; void *drvdata; struct device *parent; };
struct resource { resource_size_t start, end; };
static inline resource_size_t resource_size(const struct resource *r) { return r->end - r->start + 1; }
struct platform_device { struct device dev; struct resource res[3]; };
struct i2c_client { unsigned short addr; struct device dev; };
struct i2c_adapter { struct device dev; };
struct i2c_msg { u16 addr, flags, len; u8 *buf; };
#define I2C_M_RD 1
struct of_device_id { const char *compatible; };
struct platform_driver { int (*probe)(struct platform_device *); void (*shutdown)(struct platform_device *); struct device_driver driver; };
struct mutex { int held; };
#define mutex_init(m) ((m)->held = 0)
#define mutex_lock(m) ((m)->held++)
#define mutex_unlock(m) ((m)->held--)
struct regmap { int x; };
struct regulator { const char *id; unsigned int en_reg; u8 mask; int uv, use; };
struct gpio_desc { const char *nom; int val; };
struct pinctrl { int x; };
struct pinctrl_state { const char *nom; };
struct work_struct { int x; };
struct clk { int en; unsigned long rate; };
struct delayed_work { struct work_struct work; void (*fn)(struct work_struct *); int prevu; };
#define INIT_DELAYED_WORK(w, f) ((w)->fn = (f), (w)->prevu = 0)
#define to_delayed_work(w) container_of(w, struct delayed_work, work)
#define secs_to_jiffies(s) (s)
enum gpiod_flags { GPIOD_ASIS = 0 };
struct attribute { int x; };
struct device_attribute { struct attribute attr; };
#define DEVICE_ATTR_RW(n) struct device_attribute dev_attr_##n = { { 0 } }
#define ATTRIBUTE_GROUPS(n) static const void *const n##_groups = n##_attrs
/* les appels, faits dans sim.c */
extern u8 sim_reg[256]; extern u32 sim_mmio[3]; extern int sim_ecritures, sim_echec_reg;
extern char sim_journal[16384];
struct regulator *devm_regulator_get(struct device *d, const char *id);
int regulator_enable(struct regulator *r);
int regulator_disable(struct regulator *r);
int regulator_is_enabled(struct regulator *r);
int regulator_get_voltage(struct regulator *r);
bool of_property_present(const struct device_node *n, const char *p);
int regmap_read(struct regmap *m, unsigned int r, unsigned int *v);
int regmap_write(struct regmap *m, unsigned int r, unsigned int v);
struct regmap *dev_get_regmap(struct device *d, const char *n);
void *devm_kzalloc(struct device *d, size_t n, int f);
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data);
bool of_machine_is_compatible(const char *c);
struct device_node *of_parse_phandle(struct device_node *n, const char *p, int i);
void of_node_put(struct device_node *n);
struct i2c_client *of_find_i2c_device_by_node(struct device_node *n);
void put_device(void *d);
void *device_link_add(struct device *c, struct device *s, int f);
struct i2c_adapter *of_get_i2c_adapter_by_node(struct device_node *n);
void i2c_put_adapter(struct i2c_adapter *a);
int i2c_transfer(struct i2c_adapter *a, struct i2c_msg *m, int n);
struct pinctrl *pinctrl_get(struct device *d);
void pinctrl_put(struct pinctrl *p);
struct gpio_desc *devm_gpiod_get(struct device *d, const char *n, enum gpiod_flags f);
int gpiod_get_raw_value(struct gpio_desc *g);
int gpiod_direction_output_raw(struct gpio_desc *g, int v);
struct pinctrl *devm_pinctrl_get(struct device *d);
struct pinctrl_state *pinctrl_lookup_state(struct pinctrl *p, const char *n);
int pinctrl_select_state(struct pinctrl *p, struct pinctrl_state *s);
struct resource *platform_get_resource(struct platform_device *p, int t, int i);
void __iomem *devm_ioremap_resource(struct device *d, struct resource *r);
u32 readl(const void __iomem *a);
void writel(u32 v, void __iomem *a);
struct clk *devm_clk_get(struct device *d, const char *id);
int clk_prepare_enable(struct clk *c);
void clk_disable_unprepare(struct clk *c);
unsigned long clk_get_rate(struct clk *c);
void usleep_range(unsigned long a, unsigned long b);
void udelay(unsigned long a);
bool schedule_delayed_work(struct delayed_work *w, unsigned long d);
bool cancel_delayed_work_sync(struct delayed_work *w);
int kstrtobool(const char *s, bool *r);
#define sysfs_emit(b, ...) sprintf(b, __VA_ARGS__)
#define platform_set_drvdata(p, d) ((p)->dev.drvdata = (d))
#define platform_get_drvdata(p) ((p)->dev.drvdata)
#define dev_get_drvdata(d) ((d)->drvdata)
void sim_log(const char *k, const char *f, ...) __attribute__((format(printf, 2, 3)));
#define dev_info(d, ...) sim_log("info", __VA_ARGS__)
#define dev_err(d, ...) sim_log("err", __VA_ARGS__)
#define dev_err_probe(d, e, ...) (sim_log("err", __VA_ARGS__), (e))
typedef long ssize_t;
EOF
for h in clk delay device i2c io module mutex of platform_device regulator/consumer workqueue gpio/consumer pinctrl/consumer; do
	echo '#include <linux/kernel_faux.h>' > "$T/inc/linux/$h.h"
done
cat > "$T/sim.c" <<'EOF'
#include <stdarg.h>
#include "linux/kernel_faux.h"
u8 sim_reg[256]; u32 sim_mmio[3]; int sim_ecritures, sim_echec_reg = -1;
char sim_journal[16384];
static struct regmap la_carte;
static struct device_driver pilote_flash = { .name = "s2mpb02-flash-b1lte" };
static struct i2c_client pmic = { .addr = 0x59, .dev = { .driver = &pilote_flash } };
static struct device_node noeud;
static struct gpio_desc g_reset = { "reset" }, g_sel = { "sel" };
static struct pinctrl pins;
static struct pinctrl_state s_repos = { "repos" }, s_mclk = { "mclk" };
/* I2C_CAM2 : le contrôleur, son adaptateur, ses états ; le capteur ne répond
 * que s'il est alimenté (BUCK2, LDO5, LDO6, LDO13), reset relâché, broches en
 * fonction et MCLK demandée */
static struct device_node noeud_bus;
static struct device ctrl_bus;
static struct i2c_adapter bus = { .dev = { .parent = &ctrl_bus } };
static struct pinctrl pins_bus;
static struct pinctrl_state s_on = { "on_i2c" }, s_off = { "off_i2c" };
static int bus_on, sim_modele = 0x30a1, sim_lectures;
static void ecrit(const char *f, ...);
/* CIS_CLK1 du fournisseur du socle : 26 MHz, sauf mclk100 ; refusée (clkechec), absente (sanshorloge) */
static struct clk mclk = { 0, 26000000 };
static int sim_echec_clk, sans_horloge;
struct clk *devm_clk_get(struct device *d, const char *id)
{ return sans_horloge || strcmp(id, "mclk") ? IOMEM_ERR_PTR(-ENOENT) : &mclk; }
int clk_prepare_enable(struct clk *c) { if (sim_echec_clk) return -EIO; c->en++; ecrit("clk CIS_CLK1 on"); return 0; }
void clk_disable_unprepare(struct clk *c) { c->en--; ecrit("clk CIS_CLK1 off"); }
unsigned long clk_get_rate(struct clk *c) { return c->rate; }
static void (*actions[8])(void *); static void *donnees[8]; static int nactions;
void sim_log(const char *k, const char *f, ...)
{
	char l[256]; va_list a; va_start(a, f); vsnprintf(l, sizeof(l), f, a); va_end(a);
	printf("%s: %s", k, l); strncat(sim_journal, l, sizeof(sim_journal) - strlen(sim_journal) - 1);
}
static void ecrit(const char *f, ...)
{
	char l[128]; va_list a; va_start(a, f); vsnprintf(l, sizeof(l), f, a); va_end(a);
	sim_ecritures++; printf("ECRIT %s\n", l);
}
/* le cœur des régulateurs, sur le faux S2MPB02 : compte des utilisateurs ;
 * le pilote du S2MPB02 écrit au premier allumage, au dernier arrêt */
static struct regulator alims[] = {
	{ "vddext", 0x0d, 0xc0, 1300000 }, { "vddaf", 0x2d, 0x80, 2800000 }, { "avdd", 0x2a, 0x80, 2950000 },
	{ "dovdd", 0x23, 0x80, 1800000 }, { "dvdd", 0x22, 0x80, 1050000 },
};
static const char *sans_alim;
bool of_property_present(const struct device_node *n, const char *p) { return !sans_alim || strcmp(p, sans_alim); }
struct regulator *devm_regulator_get(struct device *d, const char *id)
{ int i; for (i = 0; i < 5; i++) if (!strcmp(alims[i].id, id)) return &alims[i]; return IOMEM_ERR_PTR(-ENODEV); }
int regulator_enable(struct regulator *r)
{
	if (r->use++) return 0;
	if ((int)r->en_reg == sim_echec_reg) { r->use--; return -EIO; }
	sim_reg[r->en_reg] |= r->mask; ecrit("pmic 0x%02x 0x%02x", r->en_reg, sim_reg[r->en_reg]); return 0;
}
int regulator_disable(struct regulator *r)
{
	if (!r->use || --r->use) return 0;
	sim_reg[r->en_reg] &= ~r->mask; ecrit("pmic 0x%02x 0x%02x", r->en_reg, sim_reg[r->en_reg]); return 0;
}
int regulator_is_enabled(struct regulator *r) { return !!(sim_reg[r->en_reg] & r->mask); }
int regulator_get_voltage(struct regulator *r) { return r->uv; }
int regmap_read(struct regmap *m, unsigned int r, unsigned int *v) { *v = sim_reg[r]; return 0; }
int regmap_write(struct regmap *m, unsigned int r, unsigned int v)
{ if ((int)r == sim_echec_reg) return -EIO; ecrit("pmic 0x%02x 0x%02x", r, v); sim_reg[r] = v; return 0; }
struct regmap *dev_get_regmap(struct device *d, const char *n) { return d == &pmic.dev ? &la_carte : NULL; }
void *devm_kzalloc(struct device *d, size_t n, int f) { return calloc(1, n); }
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data)
{ actions[nactions] = fn; donnees[nactions++] = data; return 0; }
bool of_machine_is_compatible(const char *c) { return !strcmp(c, "samsung,beyond1lte"); }
struct device_node *of_parse_phandle(struct device_node *n, const char *p, int i)
{ return !strcmp(p, "ztos,s2mpb02") ? &noeud : !strcmp(p, "ztos,i2c") ? &noeud_bus : NULL; }
struct i2c_adapter *of_get_i2c_adapter_by_node(struct device_node *n) { return n == &noeud_bus ? &bus : NULL; }
void i2c_put_adapter(struct i2c_adapter *a) { }
struct pinctrl *pinctrl_get(struct device *d) { return d == &ctrl_bus ? &pins_bus : IOMEM_ERR_PTR(-ENODEV); }
void pinctrl_put(struct pinctrl *p) { }
int i2c_transfer(struct i2c_adapter *a, struct i2c_msg *m, int n)
{
	int reg = m[0].buf[0] << 8 | m[0].buf[1], v;
	sim_lectures++;
	printf("I2C 0x%02x lit 0x%04x\n", m[0].addr, reg);
	if (a != &bus || n != 2 || m[0].addr != 0x10 || m[0].flags || m[0].len != 2 || m[1].addr != 0x10 || m[1].flags != I2C_M_RD || m[1].len != 2)
		return -EINVAL;
	if ((sim_reg[0x0d] & 0xc0) != 0xc0 || !(sim_reg[0x22] & 0x80) || !(sim_reg[0x23] & 0x80) || !(sim_reg[0x2a] & 0x80) ||
	    !g_reset.val || !bus_on || !mclk.en)
		return -ENXIO;	/* pas d'acquittement */
	v = reg == 0 ? sim_modele : reg == 2 ? 0xa101 : 0;
	m[1].buf[0] = v >> 8; m[1].buf[1] = v & 0xff;
	return 2;
}
void of_node_put(struct device_node *n) { }
struct i2c_client *of_find_i2c_device_by_node(struct device_node *n) { return &pmic; }
void put_device(void *d) { }
void *device_link_add(struct device *c, struct device *s, int f) { return s == &pmic.dev ? (void *)1 : NULL; }
struct gpio_desc *devm_gpiod_get(struct device *d, const char *n, enum gpiod_flags f)
{ return !strcmp(n, "reset") ? &g_reset : !strcmp(n, "subcam-sel") ? &g_sel : IOMEM_ERR_PTR(-ENOENT); }
int gpiod_get_raw_value(struct gpio_desc *g) { return g->val; }
int gpiod_direction_output_raw(struct gpio_desc *g, int v) { ecrit("gpio %s %d", g->nom, v); g->val = v; return 0; }
struct pinctrl *devm_pinctrl_get(struct device *d) { return &pins; }
struct pinctrl_state *pinctrl_lookup_state(struct pinctrl *p, const char *n)
{
	if (p == &pins_bus) return !strcmp(n, "on_i2c") ? &s_on : !strcmp(n, "off_i2c") ? &s_off : IOMEM_ERR_PTR(-ENODEV);
	return !strcmp(n, "repos") ? &s_repos : !strcmp(n, "mclk") ? &s_mclk : IOMEM_ERR_PTR(-ENODEV);
}
int pinctrl_select_state(struct pinctrl *p, struct pinctrl_state *s)
{
	if ((p == &pins_bus) != (s == &s_on || s == &s_off)) return -EINVAL;	/* état d'un autre périphérique */
	if (s == &s_on) bus_on = 1;
	if (s == &s_off) bus_on = 0;
	ecrit("pins %s", s->nom); return 0;
}
static struct platform_device pdev = { .res = { { 0x1a24300c, 0x1a24300f }, { 0x1a241014, 0x1a241017 }, { 0x1a241810, 0x1a241813 } } };
struct resource *platform_get_resource(struct platform_device *p, int t, int i) { return i < 3 ? &p->res[i] : NULL; }
void __iomem *devm_ioremap_resource(struct device *d, struct resource *r) { return &sim_mmio[r - pdev.res]; }
u32 readl(const void __iomem *a) { return *(const u32 *)a; }
void writel(u32 v, void __iomem *a) { ecrit("mmio %d 0x%x", (int)((u32 *)a - sim_mmio), v); *(u32 *)a = v; }
void usleep_range(unsigned long a, unsigned long b) { printf("ATTEND %lu\n", a); }
void udelay(unsigned long a) { printf("ATTEND %lu\n", a); }
bool schedule_delayed_work(struct delayed_work *w, unsigned long d) { w->prevu = 1; printf("DELAI %lu\n", d); return true; }
bool cancel_delayed_work_sync(struct delayed_work *w) { w->prevu = 0; return true; }
int kstrtobool(const char *s, bool *r) { if (*s == '1') *r = true; else if (*s == '0') *r = false; else return -EINVAL; return 0; }
#include "pilote.c"
static struct cam *cam_de(void) { return pdev.dev.drvdata; }
int main(int argc, char **argv)
{
	const char *cas = argv[2];
	struct device_attribute at;
	char texte[64];
	int ret, i;
	dry = argv[1][0] == '1';
	/* état après l'enregistrement des rails : tout éteint, tensions du DT
	 * posées par le cœur (BUCK2 0x90, LDO5 0x24, LDO6 0x30, LDO13 0x5e,
	 * LDO16 0x58) ; BUCK1 et LDO17 remplis pour voir qu'on n'y touche pas */
	sim_reg[0x0d] = 0x00; sim_reg[0x0e] = 0x90; sim_reg[0x22] = 0x24; sim_reg[0x23] = 0x30;
	sim_reg[0x2a] = 0x5e; sim_reg[0x2d] = 0x58; sim_reg[0x2e] = 0xa8; sim_reg[0x0c] = 0x40;
	if (!strcmp(cas, "partage")) { sim_reg[0x0d] = 0xc0; alims[0].use = 1; }	/* BUCK2 tenu par l'ultra grand-angle */
	if (!strcmp(cas, "sansalim")) sans_alim = "dvdd-supply";
	if (!strcmp(cas, "clkechec")) sim_echec_clk = 1;	/* le fournisseur refuse CIS_CLK1 */
	if (!strcmp(cas, "sanshorloge")) sans_horloge = 1;	/* pas de clocks dans l'arbre */
	g_reset.val = 0; g_sel.val = 1;
	if (!strcmp(cas, "deja")) sim_reg[0x2a] = 0xde;	/* LDO13 déjà allumé */
	if (!strcmp(cas, "echec")) sim_echec_reg = 0x2a;	/* écriture de LDO13 refusée */
	/* CIS_CLK1 laissé à 100 MHz (la table « uud » de SAM : PLL_SHARED2_DIV2 / 4) */
	if (!strcmp(cas, "mclk100")) mclk.rate = 100000000;
	if (!strcmp(cas, "idfaux")) sim_modele = 0x3109;	/* un 3P9 répondrait */
	ret = cam_probe(&pdev);
	printf("SONDE %d ecritures=%d\n", ret, sim_ecritures);
	if (ret) return 0;
	identite_show(&pdev.dev, &at, texte);
	printf("IDENTITE_AVANT %s", texte);
	if (!strcmp(cas, "idcoupe")) {
		ret = (int)identite_store(&pdev.dev, &at, "1", 1);
		printf("IDCOUPE %d lectures=%d\n", ret, sim_lectures);
	}
	ret = (int)marche_store(&pdev.dev, &at, "1", 1);
	printf("MARCHE %d on=%d ecritures=%d\n", ret, cam_de()->on, sim_ecritures);
	printf("REGM 0d=%02x 0e=%02x 22=%02x 23=%02x 2a=%02x 2d=%02x\n", sim_reg[0x0d], sim_reg[0x0e],
	       sim_reg[0x22], sim_reg[0x23], sim_reg[0x2a], sim_reg[0x2d]);
	if (!strcmp(cas, "id") || !strcmp(cas, "idfaux")) {
		i = sim_ecritures;
		ret = (int)identite_store(&pdev.dev, &at, "1", 1);
		identite_show(&pdev.dev, &at, texte);
		printf("IDENT %d lectures=%d ecritures=%d %s", ret, sim_lectures, sim_ecritures - i, texte);
	}
	if (!strcmp(cas, "delai")) { cam_de()->coupe.fn(&cam_de()->coupe.work); printf("DELAI_ECOULE on=%d\n", cam_de()->on); }
	else if (!strcmp(cas, "arret")) { cam_shutdown(&pdev); printf("ARRETE on=%d\n", cam_de()->on); }
	else if (!strcmp(cas, "retrait")) { for (i = nactions - 1; i >= 0; i--) actions[i](donnees[i]); printf("RETIRE\n"); }
	else { ret = (int)marche_store(&pdev.dev, &at, "0", 1); printf("COUPE %d on=%d\n", ret, cam_de()->on); }
	printf("FIN ecritures=%d 0x0b=%02x 0x0c=%02x 0x2e=%02x 0x12=%02x 0x14=%02x\n", sim_ecritures,
	       sim_reg[0x0b], sim_reg[0x0c], sim_reg[0x2e], sim_reg[0x12], sim_reg[0x14]);
	printf("REG 0d=%02x 0e=%02x 22=%02x 23=%02x 2a=%02x 2d=%02x clk=%d\n", sim_reg[0x0d], sim_reg[0x0e],
	       sim_reg[0x22], sim_reg[0x23], sim_reg[0x2a], sim_reg[0x2d], mclk.en);
	return 0;
}
EOF
cp "$C" "$T/pilote.c"
cc() { gcc -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -I"$T/inc" -o "$2" "$T/sim.c" -include /dev/null "${@:3}" 2> "$T/gcc.txt" && return 0; head -20 "$T/gcc.txt"; return 1; }
if cc x "$T/sim"; then
	OK "C0 pilote compilé pour la simulation"
	# fausse horloge du socle : CIS_CLK1 à 26 MHz, sauf mclk100
	for d in 1 0; do for k in normal deja echec delai arret retrait mclk100 id idfaux idcoupe partage sansalim clkechec sanshorloge; do
		"$T/sim" $d $k > "$T/s-$d-$k.txt"
	done; done
	egal "C1 sonde : aucune écriture (dry=1, dry=0) ; identité « aucune »" "SONDE 0 ecritures=0|SONDE 0 ecritures=0|aucune|aucune" \
		"$(grep -h '^SONDE' "$T/s-1-normal.txt" "$T/s-0-normal.txt" | paste -sd'|')|$(grep -h '^IDENTITE_AVANT' "$T/s-1-normal.txt" "$T/s-0-normal.txt" | cut -d' ' -f2 | paste -sd'|')"
	egal "C2 dry=1 : marche puis arrêt, aucune écriture (MCLK à 26 MHz, et à 100 MHz)" \
		"FIN ecritures=0|FIN ecritures=0" "$(grep -h '^FIN' "$T/s-1-normal.txt" "$T/s-1-mclk100.txt" | cut -d' ' -f1-2 | paste -sd'|')"
	# journal de dry=1 : la séquence exacte annoncée
	att=$(cat <<'EOF'
dry: would enable VDD_EXT_1P3_PB02 (BUCK2)
dry: would set subcam_sel gpg4-3 to 0
dry: would enable VDDAF_2.8V_VT (LDO16)
dry: would enable VDDA_2.95V_VT (LDO13)
dry: would enable VDDIO_1.8V_VT (LDO6)
dry: would enable VDDD_1.05V_VT (LDO5)
dry: would select pin state on_i2c (gpc0-4/5, fonction 2)
dry: would set reset gpg2-5 to 1
dry: would select pin state mclk (gpc1-5, fonction 2)
dry: would enable CIS_CLK1
dry: would set subcam_sel gpg4-3 to 0
dry: would disable CIS_CLK1
dry: would select pin state repos (gpc1-5)
dry: would set reset gpg2-5 to 0
dry: would select pin state off_i2c (gpc0-4/5, fonction 0)
dry: would disable VDDAF_2.8V_VT (LDO16)
dry: would disable VDDD_1.05V_VT (LDO5)
dry: would disable VDDA_2.95V_VT (LDO13)
dry: would disable VDDIO_1.8V_VT (LDO6)
dry: would disable VDD_EXT_1P3_PB02 (BUCK2)
EOF
)
	egal "C3 dry=1 : journal complet, marche dans l'ordre de Samsung (broches I2C comprises) puis arrêt" "$att" "$(grep '^info: dry:' "$T/s-1-normal.txt" | sed 's/^info: //')"
	egal "C4 dry=1, CIS_CLK1 à 100 MHz : même journal, MCLK non établie signalée" \
		"$att|1" "$(grep '^info: dry:' "$T/s-1-mclk100.txt" | sed 's/^info: //')|$(grep -c '26 MHz not established' "$T/s-1-mclk100.txt")"
	egal "C5 dry=0, CIS_CLK1 à 100 MHz : ARRET, aucune écriture" \
		"MARCHE -1 on=0 ecritures=0|1" "$(grep '^MARCHE' "$T/s-0-mclk100.txt")|$(grep -c 'ARRET: MCLK not established' "$T/s-0-mclk100.txt")"
	ecr=$(cat <<'EOF'
ECRIT pmic 0x0d 0xc0
ECRIT gpio sel 0
ATTEND 2000
ECRIT pmic 0x2d 0xd8
ECRIT pmic 0x2a 0xde
ECRIT pmic 0x23 0xb0
ECRIT pmic 0x22 0xa4
ATTEND 1000
ECRIT pins on_i2c
ATTEND 10
ECRIT gpio reset 1
ECRIT pins mclk
ECRIT clk CIS_CLK1 on
ATTEND 9000
DELAI 30
EOF
)
	egal "C6 dry=0, MCLK à 26 MHz : écritures et attentes exactes, dans l'ordre de Samsung" "$ecr" \
		"$(sed -n '/^SONDE/,/^MARCHE/p' "$T/s-0-normal.txt" | grep -E '^(ECRIT|ATTEND|DELAI)')"
	egal "C7 dry=0 : tensions et marche relues (BUCK2 1,3 V ; LDO16 2,8 ; LDO13 2,95 ; LDO6 1,8 ; LDO5 1,05)" \
		"REGM 0d=c0 0e=90 22=a4 23=b0 2a=de 2d=d8" "$(grep '^REGM' "$T/s-0-normal.txt")"
	arr=$(cat <<'EOF'
ECRIT gpio sel 0
ECRIT clk CIS_CLK1 off
ECRIT pins repos
ECRIT gpio reset 0
ECRIT pins off_i2c
ECRIT pmic 0x2d 0x58
ECRIT pmic 0x22 0x24
ECRIT pmic 0x2a 0x5e
ECRIT pmic 0x23 0x30
ECRIT pmic 0x0d 0x00
EOF
)
	for k in normal delai arret retrait id; do
		egal "C8 dry=0, arrêt ($k) : ordre de Samsung, CIS_CLK1 rendue, broches I2C en entrée, tout éteint" "$arr|REG 0d=00 0e=90 22=24 23=30 2a=5e 2d=58 clk=0" \
			"$(sed -n '/^MARCHE/,/^FIN/p' "$T/s-0-$k.txt" | grep '^ECRIT')|$(grep "^REG " "$T/s-0-$k.txt")"
	done
	egal "C9 alimentation déjà allumée (LDO13) : ARRET avant toute écriture (dry=1 et 0)" \
		"MARCHE -16 on=0 ecritures=0|MARCHE -16 on=0 ecritures=0|1" \
		"$(grep -h '^MARCHE' "$T/s-1-deja.txt" "$T/s-0-deja.txt" | paste -sd'|')|$(grep -c 'ARRET: VDDA_2.95V_VT (LDO13) already on' "$T/s-0-deja.txt")"
	egal "C9 déjà allumée : rien n'est annoncé en dry=1" 0 "$(grep -c 'would' "$T/s-1-deja.txt")"
	egal "C10 écriture de LDO13 refusée : retour en arrière (sélecteur, LDO16, BUCK2), broches I2C non touchées" \
		"ECRIT gpio sel 0|ECRIT pmic 0x2d 0x58|ECRIT pmic 0x0d 0x00|MARCHE -5 on=0" \
		"$(sed -n '/ECRIT pmic 0x2d 0xd8/,/^MARCHE/p' "$T/s-0-echec.txt" | grep -E '^(ECRIT|MARCHE)' | sed 1d | sed -E 's/( ecritures=[0-9]+)$//' | paste -sd'|')"
	egal "C11 jamais BUCK1 (0x0b, 0x0c), LDO17 (0x2e), FLED_CTRL1 (0x12), FLED_CUR1 (0x14), dans aucun cas" \
		"" "$(grep -h '^ECRIT pmic' "$T"/s-*.txt | awk '$3 !~ /^0x(0d|0e|22|23|2a|2d)$/')"
	egal "C12 délai de coupure annoncé : 30 s" "DELAI 30" "$(grep '^DELAI' "$T/s-0-normal.txt")"
	egal "C13 identité, dry=0, caméra en marche : deux lectures à 0x10 (0x0000, 0x0002), aucune écriture, CONFORME" \
		"I2C 0x10 lit 0x0000|I2C 0x10 lit 0x0002|IDENT 1 lectures=2 ecritures=0 model 0x30a1 revision 0xa101 CONFORME" \
		"$(grep -E '^(I2C|IDENT) ' "$T/s-0-id.txt" | paste -sd'|')"
	egal "C14 identité d'un autre capteur : ECART" "IDENT 1 lectures=2 ecritures=0 model 0x3109 revision 0xa101 ECART" \
		"$(grep '^IDENT ' "$T/s-0-idfaux.txt")"
	egal "C15 identité, dry=1 : aucune lecture sur le bus, annoncée seulement ; « dry »" \
		"IDENT 1 lectures=0 ecritures=0 dry|2" \
		"$(grep '^IDENT ' "$T/s-1-id.txt")|$(grep -c 'dry: would read 0x000[02] of the S5K3J1 at 0x10' "$T/s-1-id.txt")"
	egal "C16 identité caméra éteinte : ARRET, aucune lecture (dry=0 et dry=1)" \
		"IDCOUPE -1 lectures=0|IDCOUPE -1 lectures=0|1" \
		"$(grep -h '^IDCOUPE' "$T/s-0-idcoupe.txt" "$T/s-1-idcoupe.txt" | paste -sd'|')|$(grep -c 'ARRET: identity read with the camera off' "$T/s-0-idcoupe.txt")"
	egal "C17 aucune lecture du capteur hors de « identite » (tous les autres cas)" "" \
		"$(grep -l '^I2C ' "$T"/s-*.txt | grep -vE 's-0-(id|idfaux)\.txt$')"
	egal "C18 BUCK2 déjà tenu par l'ultra grand-angle : marche, BUCK2 jamais écrit, laissé allumé à l'arrêt" \
		"MARCHE 1 on=1|0|REG 0d=c0 0e=90 22=24 23=30 2a=5e 2d=58 clk=0" \
		"$(grep '^MARCHE' "$T/s-0-partage.txt" | cut -d' ' -f1-3)|$(grep -c '^ECRIT pmic 0x0d' "$T/s-0-partage.txt")|$(grep '^REG ' "$T/s-0-partage.txt")"
	egal "C19 alimentation absente de l'arbre (dvdd-supply) : sonde refusée, rien écrit" \
		"SONDE -22 ecritures=0|1" "$(grep '^SONDE' "$T/s-0-sansalim.txt")|$(grep -c 'no dvdd-supply' "$T/s-0-sansalim.txt")"
	egal "C20 horloge absente de l'arbre (clocks, « mclk ») : sonde refusée, rien écrit" \
		"SONDE -2 ecritures=0|1" "$(grep '^SONDE' "$T/s-0-sanshorloge.txt")|$(grep -c 'CIS_CLK1 (clocks, clock-names "mclk")' "$T/s-0-sanshorloge.txt")"
	egal "C21 CIS_CLK1 refusée par le fournisseur : broche MCLK au repos, reset, broches I2C, alimentations défaites, horloge jamais rendue" \
		"ECRIT pins repos|ECRIT gpio reset 0|ECRIT pins off_i2c|0|MARCHE -5 on=0|REG 0d=00 0e=90 22=24 23=30 2a=5e 2d=58 clk=0" \
		"$(sed -n '/^ECRIT pins mclk/,/^MARCHE/p' "$T/s-0-clkechec.txt" | grep -E '^ECRIT (pins|gpio reset)' | sed 1d | paste -sd'|')|$(grep -c 'clk CIS_CLK1 off' "$T/s-0-clkechec.txt")|$(grep '^MARCHE' "$T/s-0-clkechec.txt" | cut -d' ' -f1-3)|$(grep '^REG ' "$T/s-0-clkechec.txt")"
else KO "C0 compilation de la simulation"; fi

# D : objet noyau
if [ -f "$OUT_CAM/include/generated/autoconf.h" ] && grep -q '^CONFIG_REGULATOR=y' "$OUT_CAM/.config"; then
	mkdir -p "$T/m"; cp "$C" "$SRC/kernel/beyond1lte/camera/Kbuild" "$T/m/"
	if make -s -C "$LINUX" O="$OUT_CAM" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		cam-avant-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/cam-avant-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "D compilation"; head -20 "$T/cc.txt"; fi
else SAUTE "D sortie préparée absente ($OUT_CAM)"; fi

echo "== $ok OK, $ko KO (test-cam-avant-b1lte, $saute sautés)"
[ "$ko" = 0 ]
