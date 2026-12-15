#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-12
#
# test-s2mpb02-alims-b1lte : essai à vide (< 1 min) des alimentations de
# l'ultra grand-angle (S5K3P9) tenues par le pilote du S2MPB02
# (kernel/beyond1lte/flash/s2mpb02-flash-b1lte.c, 0.6 ligne 12, branche
# 06-camera). Sans root, rien sur le téléphone, pas de noyau construit.
#
#   scripts/test-s2mpb02-alims-b1lte.sh
#
# A : source : alims=1 par défaut et coupable (module_param) ; dry=1 par
#     défaut ; huit rails seulement (ultra grand-angle : BUCK2, LDO4, LDO8,
#     LDO15 ; avant : LDO5, LDO6, LDO13, LDO16, BUCK2 partagé) ; jamais
#     BUCK1 (0x0b, 0x0c), LDO17 (0x2e) ni le flash (0x12 à 0x15) ; toutes
#     les opérations passent par pb02_lit et pb02_update ; un rail allumé
#     à la sonde n'est pas enregistré.
# B : valeurs : registres, masques, minimum et pas = SAM
#     (s2mpb02-regulator.h et .c) ; noms et tensions du dtsi = DT relevé ;
#     codes de tension recalculés.
# C : simulation : le vrai code, compilé par le gcc du PC avec de faux
#     en-têtes, un faux S2MPB02 et un faux cœur des régulateurs (qui pose la
#     tension unique comme le vrai : apply_uV) : dry=1 sans écriture, avec
#     journal cohérent (ombre) ; dry=0 : écritures exactes, dans l'ordre de
#     Samsung ; rail allumé laissé ; alims=0 ; jamais un registre interdit.
# D : objet compilé sur 7.3.7 (W=1, sans avertissement), si une sortie
#     préparée existe (OUT_FLASH, défaut ~/src/capteurs-05/out-hub, lue
#     seulement ; jamais out-b1).
# Variables : DTS, SAM, LINUX, OUT_FLASH.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/flash/s2mpb02-flash-b1lte.c
D=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-alims.dtsi
DA=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-cam-avant-alims.dtsi
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
OUT_FLASH=${OUT_FLASH:-$HOME/src/capteurs-05/out-hub}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
corps() { sed -n "/^static [a-z0-9_ *]*$1(/,/^}/p" "$C"; }

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
vrai "A2 alims=1 par défaut, paramètre du module (coupure au démarrage)" \
	test "$(grep -cx 'static bool alims = true;' "$C")$(grep -c '^module_param(alims, bool, 0444);' "$C")" = 11
egal "A3 rails possibles : buck2 ldo4 ldo8 ldo15 ldo5 ldo6 ldo13 ldo16 ldo14 (principal, 0.6 shell 12)" "buck2 ldo4 ldo8 ldo15 ldo5 ldo6 ldo13 ldo16 ldo14" \
	"$(sed -n '/^static const struct regulator_desc pb02_alims/,/^};/p' "$C" | grep -o 'PB02_ALIM([A-Z0-9_]*, "[a-z0-9]*"' | sed 's/.*"\(.*\)"/\1/' | paste -sd' ')"
egal "A4 regmap_write : une seule fois, dans pb02_update" "pb02_update" \
	"$(awk '/^static .*\(/ { f = $0 } /regmap_write|regmap_update_bits|regmap_bulk_write|i2c_smbus_write|i2c_transfer/ { sub(/\(.*/, "", f); sub(/.*[ *]/, "", f); print f }' "$C" | sort -u | paste -sd' ')"
egal "A5 opérations des rails : aucune aide regmap (tout par pb02_lit, pb02_update)" "" \
	"$(sed -n '/^static const struct regulator_ops pb02_alim_ops = {/,/^};/p' "$C" | grep -o 'regulator_[a-z_]*regmap')"
for f in pb02_alim_is_enabled pb02_alim_get_sel; do
	vrai "A6 $f lit par pb02_lit" test "$(corps "$f" | grep -c 'pb02_lit(')" = 1
done
for f in pb02_alim_switch pb02_alim_set_sel; do
	vrai "A7 $f écrit par pb02_update" test "$(corps "$f" | grep -c 'pb02_update(')" = 1
done
b=$(corps pb02_alims_register)
vrai "A8 rail allumé à la sonde : « continue » avant devm_regulator_register" \
	test "$(printf '%s\n' "$b" | grep -n 'already on\|devm_regulator_register' | cut -d: -f1 | paste -sd' ' | awk '{print ($1 < $2)}')" = 1
egal "A12 BUCK1 : lecture seule (aucune opération d'écriture ; lu en direct, 0x0b et 0x0c)" \
	"list_voltage get_voltage_sel is_enabled" \
	"$(sed -n '/^static const struct regulator_ops pb02_buck1_ops = {/,/^};/p' "$C" | grep -o '^[[:space:]]*\.[a-z_]*' | tr -d '\t .' | paste -sd' ')"
vrai "A9 dtsi : ni always-on ni boot-on" test "$(cat "$D" "$DA" | grep -cE '^[[:space:]]*regulator-(always|boot)-on;')" = 0
egal "A10 dtsi : quatre nœuds, ceux de la table" "buck2 ldo4 ldo8 ldo15" \
	"$(grep -oE '^[[:space:]]*pb02_[a-z0-9]+: [a-z0-9]+ \{' "$D" | awk '{print $2}' | paste -sd' ')"
egal "A11 dtsi de la caméra avant : ldo5 ldo6 ldo13 ldo16, sans buck2 (celui de cam-alims)" "ldo5 ldo6 ldo13 ldo16" \
	"$(grep -oE '^[[:space:]]*pb02_[a-z0-9]+: [a-z0-9]+ \{' "$DA" | awk '{print $2}' | paste -sd' ')"

# B
v_dt() { # nom DT relevé -> microvolts
	awk -v n="$1" '$0 ~ "regulator-name = \""n"\"" { getline; sub(/.*</, ""); sub(/>.*/, ""); print $0; exit }' "$DTS"
}
v_nous() { awk -v n="$1" '$0 ~ "regulator-name = \""n"\"" { getline; sub(/.*</, ""); sub(/>.*/, ""); print $0; exit }' "$D"; }
if [ -f "$DTS" ]; then
	for n in VDD_EXT_1P3_PB02 VDDD_1.05V_WIDESUB VDDIO_1.8V_WIDESUB VDDA_2.8V_WIDESUB; do
		egal "B1 $n = DT relevé" "$(( $(v_dt "$n") ))" "$(v_nous "$n")"
	done
	egal "B2 nœuds du DT relevé (buck2, ldo4, ldo8, ldo15)" \
		"s2mpb02-buck2 VDD_EXT_1P3_PB02|s2mpb02-ldo4 VDDD_1.05V_WIDESUB|s2mpb02-ldo8 VDDIO_1.8V_WIDESUB|s2mpb02-ldo15 VDDA_2.8V_WIDESUB" \
		"$(for n in VDD_EXT_1P3_PB02 VDDD_1.05V_WIDESUB VDDIO_1.8V_WIDESUB VDDA_2.8V_WIDESUB; do
			l=$(grep -n "regulator-name = \"$n\"" "$DTS" | head -1 | cut -d: -f1)
			echo "$(sed -n "$((l-1))p" "$DTS" | tr -d '\t {') $n"; done | paste -sd'|')"
	for n in VDDD_1.05V_VT VDDIO_1.8V_VT VDDA_2.95V_VT VDDAF_2.8V_VT; do
		egal "B1 $n (avant) = DT relevé" "$(( $(v_dt "$n") ))" "$(D=$DA v_nous "$n")"
	done
	egal "B2 nœuds du DT relevé (avant : ldo5, ldo6, ldo13, ldo16)" \
		"s2mpb02-ldo5 VDDD_1.05V_VT|s2mpb02-ldo6 VDDIO_1.8V_VT|s2mpb02-ldo13 VDDA_2.95V_VT|s2mpb02-ldo16 VDDAF_2.8V_VT" \
		"$(for n in VDDD_1.05V_VT VDDIO_1.8V_VT VDDA_2.95V_VT VDDAF_2.8V_VT; do
			l=$(grep -n "regulator-name = \"$n\"" "$DTS" | head -1 | cut -d: -f1)
			echo "$(sed -n "$((l-1))p" "$DTS" | tr -d '\t {') $n"; done | paste -sd'|')"
else SAUTE "B1-B2 DT relevé absent"; fi
if h=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/mfd/samsung/s2mpb02-regulator.h 2>/dev/null) &&
   rc=$(timeout 60 git -C "$SAM" show a412cfa:drivers/regulator/s2mpb02-regulator.c 2>/dev/null); then
	idx() { printf '%s\n' "$h" | sed -n '/^enum s2mpb02_reg {/,/};/p' | grep -o 'S2MPB02_REG_[A-Z0-9_]*' | grep -nx "$1" | cut -d: -f1; }
	egal "B3 adresses = enum s2mpb02_reg de SAM (B2CTRL1, B2CTRL2, L4CTRL, L8CTRL, L15CTRL)" \
		"$(for r in B2CTRL1 B2CTRL2 L4CTRL L8CTRL L15CTRL; do printf '0x%02x ' $(( $(idx S2MPB02_REG_$r) - 1 )); done)" \
		"$(printf '0x%02x 0x%02x 0x%02x 0x%02x 0x%02x ' 0x0d 0x0e $((0x1e + 3)) $((0x1e + 7)) $((0x1e + 14)))"
	v() { printf '%s\n' "$h" | awk -v n="$1" '$1 == "#define" && $2 == n { print $3 }'; }
	pas() { printf '%s\n' "$rc" | grep -A1 "\"s2mpb02-$1\"" | grep -o '_STEP[12]' | head -1; }
	st() { case $(pas "$1") in _STEP1) v S2MPB02_LDO_STEP1 ;; _STEP2) v S2MPB02_LDO_STEP2 ;; esac; }
	egal "B4 minimum et pas = SAM (BUCK, LDO4, LDO8, LDO15)" \
		"$(v S2MPB02_BUCK_MIN1) $(v S2MPB02_BUCK_STEP1)|$(v S2MPB02_LDO_MIN1) $(st ldo4)|$(v S2MPB02_LDO_MIN1) $(st ldo8)|$(v S2MPB02_LDO_MIN1) $(st ldo15)" \
		"$(sed -n '/^static const struct regulator_desc pb02_alims/,/^};/p' "$C" | grep 'PB02_ALIM(' | awk -F', ' 'NR <= 4 {print $7" "$8}' | paste -sd'|')"
	egal "B5 masques = SAM (BUCK 0xc0/0xff, LDO 0x80/0x7f)" \
		"$(( $(v S2MPB02_BUCK_ENABLE_MASK) )) $(( $(v S2MPB02_BUCK_VSEL_MASK) )) $(( $(v S2MPB02_LDO_ENABLE_MASK) )) $(( $(v S2MPB02_LDO_VSEL_MASK) ))" \
		"$(sed -n '/^static const struct regulator_desc pb02_alims/,/^};/p' "$C" | grep 'PB02_ALIM(' | awk -F', ' 'NR==1 || NR==2 {print $5, $6}' | while read -r e m; do printf '%d %d ' "$e" "$m"; done | sed 's/ $//')"
	egal "B4 minimum et pas = SAM (avant : LDO5, LDO6, LDO13, LDO16)" \
		"$(v S2MPB02_LDO_MIN1) $(st ldo5)|$(v S2MPB02_LDO_MIN1) $(st ldo6)|$(v S2MPB02_LDO_MIN1) $(st ldo13)|$(v S2MPB02_LDO_MIN1) $(st ldo16)" \
		"$(sed -n '/^static const struct regulator_desc pb02_alims/,/^};/p' "$C" | grep 'PB02_ALIM(' | awk -F', ' 'NR > 4 && NR <= 8 {print $7" "$8}' | paste -sd'|')"
	egal "B4 minimum et pas = SAM (principal : LDO14)" "$(v S2MPB02_LDO_MIN1) $(st ldo14)" \
		"$(sed -n '/^static const struct regulator_desc pb02_alims/,/^};/p' "$C" | grep 'PB02_ALIM(' | awk -F', ' 'NR == 9 {print $7" "$8}')"
	egal "B3 adresses = SAM (avant : L5CTRL, L6CTRL, L13CTRL, L16CTRL)" \
		"$(for r in L5CTRL L6CTRL L13CTRL L16CTRL; do printf '0x%02x ' $(( $(idx S2MPB02_REG_$r) - 1 )); done)" \
		"$(printf '0x%02x 0x%02x 0x%02x 0x%02x ' $((0x1e + 4)) $((0x1e + 5)) $((0x1e + 12)) $((0x1e + 15)))"
else SAUTE "B3-B5 SAM illisible ($SAM)"; fi

# C : simulation
mkdir -p "$T/inc/linux/regulator"
cat > "$T/inc/linux/kernel_faux.h" <<'EOF'
#pragma once
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
typedef unsigned char u8;
typedef unsigned long long u64;
#define BIT_ULL(n) (1ULL << (n))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define IS_ERR(p) ((p) == NULL)
#define PTR_ERR(p) (-ENOMEM)
#define module_param(n, t, p)
#define MODULE_PARM_DESC(n, d)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(d)
#define MODULE_LICENSE(l)
#define module_i2c_driver(d)
#define GFP_KERNEL 0
#define THIS_MODULE NULL
struct device_node { const char *name; };
struct device { int x; struct device_node *of_node; };
struct device_node *of_get_child_by_name(const struct device_node *n, const char *s);
void of_node_put(struct device_node *n);
enum regulator_type { REGULATOR_VOLTAGE };
struct regulator_dev;
struct regulator_ops { int (*list_voltage)(struct regulator_dev *, unsigned int);
	int (*map_voltage)(struct regulator_dev *, int, int); int (*get_voltage_sel)(struct regulator_dev *);
	int (*set_voltage_sel)(struct regulator_dev *, unsigned int); int (*enable)(struct regulator_dev *);
	int (*disable)(struct regulator_dev *); int (*is_enabled)(struct regulator_dev *); };
struct regulator_desc { const char *name, *of_match, *regulators_node; int id; const struct regulator_ops *ops;
	enum regulator_type type; void *owner; unsigned int min_uV, uV_step, n_voltages, vsel_reg, vsel_mask,
	enable_reg, enable_mask, enable_time; };
struct regulator_config { struct device *dev; void *driver_data; };
struct regulator_dev { const struct regulator_desc *desc; void *data; };
static inline void *rdev_get_drvdata(struct regulator_dev *r) { return r->data; }
int regulator_list_voltage_linear(struct regulator_dev *r, unsigned int s);
int regulator_map_voltage_linear(struct regulator_dev *r, int a, int b);
struct regulator_dev *devm_regulator_register(struct device *d, const struct regulator_desc *x,
	const struct regulator_config *c);
struct mutex { int held; };
#define mutex_init(m) ((m)->held = 0)
#define mutex_lock(m) ((m)->held++)
#define mutex_unlock(m) ((m)->held--)
struct regmap { int x; };
struct regmap_config { int reg_bits, val_bits, max_register; };
struct i2c_client { unsigned short addr; struct device dev; void *data; };
struct of_device_id { const char *compatible; };
struct i2c_driver { struct { const char *name; const struct of_device_id *of_match_table; } driver;
	int (*probe)(struct i2c_client *); void (*shutdown)(struct i2c_client *); };
enum led_brightness { LED_OFF = 0 };
#define LED_CORE_SUSPENDRESUME 1
struct led_classdev { const char *name; unsigned int max_brightness, flags;
	int (*brightness_set_blocking)(struct led_classdev *, enum led_brightness); };
int regmap_read(struct regmap *m, unsigned int r, unsigned int *v);
int regmap_write(struct regmap *m, unsigned int r, unsigned int v);
struct regmap *devm_regmap_init_i2c(struct i2c_client *c, const struct regmap_config *cfg);
void *devm_kzalloc(struct device *d, size_t n, int f);
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data);
int devm_led_classdev_register(struct device *d, struct led_classdev *l);
bool of_machine_is_compatible(const char *c);
#define i2c_set_clientdata(c, d) ((c)->data = (d))
#define i2c_get_clientdata(c) ((c)->data)
#define dev_info(d, ...) printf("info: " __VA_ARGS__)
#define dev_warn(d, ...) printf("warn: " __VA_ARGS__)
#define dev_dbg(d, ...) do { } while (0)
#define usleep_range(a, b) do { } while (0)
#define dev_err_probe(d, e, ...) (printf("err: " __VA_ARGS__), (e))
EOF
for h in i2c leds module mutex of regmap delay; do echo '#include "kernel_faux.h"' > "$T/inc/linux/$h.h"; done
echo '#include "../kernel_faux.h"' > "$T/inc/linux/regulator/driver.h"
cat > "$T/sim.c" <<'EOF'
#include "linux/kernel_faux.h"
u8 sim_reg[256]; int sim_writes;
static struct regmap la_carte;
static struct device_node pmic = { "pmic@59" }, regs = { "regulators" };
static struct device_node nds[8]; static int nnds;
/* le dtsi : nom du nœud et tension unique (relus par le script) */
static const char *dt_nom[8]; static unsigned int dt_uv[8]; static int ndt;
static struct regulator_dev rd[8]; static int nrd;
int regmap_read(struct regmap *m, unsigned int r, unsigned int *v) { *v = sim_reg[r]; return 0; }
int regmap_write(struct regmap *m, unsigned int r, unsigned int v)
{ sim_writes++; printf("ECRIT 0x%02x 0x%02x\n", r, v); sim_reg[r] = v; return 0; }
struct regmap *devm_regmap_init_i2c(struct i2c_client *c, const struct regmap_config *cfg) { return &la_carte; }
void *devm_kzalloc(struct device *d, size_t n, int f) { return calloc(1, n); }
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data) { return 0; }
int devm_led_classdev_register(struct device *d, struct led_classdev *l) { return 0; }
bool of_machine_is_compatible(const char *c) { return !strcmp(c, "samsung,beyond1lte"); }
struct device_node *of_get_child_by_name(const struct device_node *n, const char *s)
{
	int i;
	if (n == &pmic && !strcmp(s, "regulators")) return &regs;
	if (n == &regs) for (i = 0; i < ndt; i++) if (!strcmp(dt_nom[i], s)) { nds[nnds].name = dt_nom[i]; return &nds[nnds++]; }
	return NULL;
}
void of_node_put(struct device_node *n) { }
int regulator_list_voltage_linear(struct regulator_dev *r, unsigned int s) { return r->desc->min_uV + s * r->desc->uV_step; }
int regulator_map_voltage_linear(struct regulator_dev *r, int a, int b) { return (a - (int)r->desc->min_uV) / (int)r->desc->uV_step; }
/* le cœur : une tension unique est posée à l'enregistrement (apply_uV) */
struct regulator_dev *devm_regulator_register(struct device *d, const struct regulator_desc *x, const struct regulator_config *c)
{
	struct regulator_dev *r = &rd[nrd++];
	int i, sel;
	r->desc = x; r->data = c->driver_data;
	for (i = 0; i < ndt; i++)
		if (!strcmp(dt_nom[i], x->of_match) && dt_uv[i] && x->ops->map_voltage) {
			sel = x->ops->map_voltage(r, dt_uv[i], dt_uv[i]);
			if (x->ops->get_voltage_sel(r) != sel) x->ops->set_voltage_sel(r, sel);
		}
	printf("ENREGISTRE %s\n", x->name);
	return r;
}
static struct regulator_dev *rail(const char *n)
{ int i; for (i = 0; i < nrd; i++) if (!strcmp(rd[i].desc->name, n)) return &rd[i]; return NULL; }
#include "pilote.c"
int main(int argc, char **argv)
{
	struct i2c_client cl = { .addr = 0x59 };
	static const char *on[] = { "buck2", "ldo15", "ldo4", "ldo8" }; /* SAM l.216-227 */
	int i, ret;
	dry = argv[1][0] == '1';
	alims = argv[2][0] == '1';
	for (i = 3; i + 1 < argc; i += 2) { dt_nom[ndt] = argv[i]; dt_uv[ndt++] = atoi(argv[i + 1]); }
	cl.dev.of_node = &pmic;
	/* état supposé laissé par S-Boot (à relever) : rails éteints ; LDO8
	 * à une autre tension, pour voir apply_uV ; BUCK1, LDO17 et flash
	 * remplis pour voir qu'on n'y touche pas */
	sim_reg[0x0b] = 0x58; sim_reg[0x0c] = 0xc0; sim_reg[0x0d] = 0x00; sim_reg[0x0e] = 0x90;
	sim_reg[0x21] = 0x24; sim_reg[0x25] = 0x10; sim_reg[0x2c] = 0x58; sim_reg[0x2e] = 0xe8;
	sim_reg[0x12] = 0x08; sim_reg[0x14] = 0xc5; sim_reg[0x1d] = 0x90;
	if (getenv("SIM_LDO15_ALLUME")) sim_reg[0x2c] = 0xd8;
	/* 0.6, vague 2 : BUCK1 décrit (lecture seule) ; SIM_BUCK1=1 : option buck1_ecrire */
	if (getenv("SIM_BUCK1")) { dt_nom[ndt] = "buck1"; dt_uv[ndt++] = 0; buck1_ecrire = getenv("SIM_BUCK1")[0] == '1'; }
	if (getenv("SIM_B1CTRL2")) sim_reg[0x0c] = strtol(getenv("SIM_B1CTRL2"), NULL, 0);
	ret = pb02_probe(&cl);
	printf("SONDE %d rails=%d ecritures=%d\n", ret, nrd, sim_writes);
	for (i = 0; i < 4; i++) {
		struct regulator_dev *r = rail(on[i]);
		if (!r) { printf("ABSENT %s\n", on[i]); continue; }
		r->desc->ops->enable(r);
		printf("ALLUME %s %d\n", on[i], r->desc->ops->is_enabled(r));
	}
	for (i = 3; i >= 0; i--) {
		struct regulator_dev *r = rail(on[i]);
		if (!r) continue;
		r->desc->ops->disable(r);
		printf("ETEINT %s %d\n", on[i], r->desc->ops->is_enabled(r));
	}
	printf("TOTAL ecritures=%d 0x0b=0x%02x 0x0c=0x%02x 0x2e=0x%02x 0x12=0x%02x 0x14=0x%02x\n", sim_writes,
	       sim_reg[0x0b], sim_reg[0x0c], sim_reg[0x2e], sim_reg[0x12], sim_reg[0x14]);
	printf("FIN 0x0d=0x%02x 0x21=0x%02x 0x25=0x%02x 0x2c=0x%02x\n", sim_reg[0x0d], sim_reg[0x21], sim_reg[0x25], sim_reg[0x2c]);
	return 0;
}
EOF
cp "$C" "$T/pilote.c"
# les rails du dtsi : nom du nœud et tension unique
DT_ARGS=$(awk '/^[[:space:]]*pb02_[a-z0-9]+: [a-z0-9]+ \{/ { n = $2 } /regulator-min-microvolt/ && n { v = $0; sub(/.*</, "", v); sub(/>.*/, "", v); print n, v; n = "" }' "$D")
if gcc -std=gnu11 -Wall -Wno-unused-function -I"$T/inc" -o "$T/sim" "$T/sim.c" 2> "$T/gcc.txt"; then
	OK "C0 pilote compilé pour la simulation"
	# shellcheck disable=SC2086
	"$T/sim" 1 1 $DT_ARGS > "$T/dry.txt"; "$T/sim" 0 1 $DT_ARGS > "$T/reel.txt"
	"$T/sim" 0 0 $DT_ARGS > "$T/coupe.txt"; SIM_LDO15_ALLUME=1 "$T/sim" 0 1 $DT_ARGS > "$T/allume.txt"
	egal "C1 dry=1 : quatre rails, aucune écriture" "SONDE 0 rails=4 ecritures=0" "$(grep '^SONDE' "$T/dry.txt")"
	egal "C2 dry=1 : rien d'écrit de toute la séance" "0" "$(grep -c '^ECRIT' "$T/dry.txt")"
	egal "C3 dry=1 : états S-Boot au journal" \
		"info: sboot: buck2 off, 1300000 uV|info: sboot: ldo4 off, 1050000 uV|info: sboot: ldo8 off, 1000000 uV|info: sboot: ldo15 off, 2800000 uV" \
		"$(grep 'sboot: [bl]' "$T/dry.txt" | paste -sd'|')"
	egal "C4 dry=1 : journal cohérent (tension LDO8, puis allumage et extinction suivis dans l'ombre)" \
		"0x25: 0x10 -> 0x30|0x0d: 0x00 -> 0xc0|0x2c: 0x58 -> 0xd8|0x21: 0x24 -> 0xa4|0x25: 0x30 -> 0xb0|0x25: 0xb0 -> 0x30|0x21: 0xa4 -> 0x24|0x2c: 0xd8 -> 0x58|0x0d: 0xc0 -> 0x00" \
		"$(grep -o 'would write .*' "$T/dry.txt" | sed 's/would write //' | paste -sd'|')"
	egal "C5 dry=1 : états vus par le cœur (ombre)" "ALLUME buck2 1|ALLUME ldo15 1|ALLUME ldo4 1|ALLUME ldo8 1|ETEINT ldo8 0|ETEINT ldo4 0|ETEINT ldo15 0|ETEINT buck2 0" \
		"$(grep -E '^(ALLUME|ETEINT)' "$T/dry.txt" | paste -sd'|')"
	egal "C6 dry=0 : sonde, une écriture (tension de LDO8, 1,8 V)" "ECRIT 0x25 0x30|SONDE 0 rails=4 ecritures=1" \
		"$(sed -n '1,/^SONDE/p' "$T/reel.txt" | grep -E '^(ECRIT|SONDE)' | paste -sd'|')"
	egal "C7 dry=0 : allumage dans l'ordre de Samsung, extinction à l'inverse" \
		"ECRIT 0x0d 0xc0|ECRIT 0x2c 0xd8|ECRIT 0x21 0xa4|ECRIT 0x25 0xb0|ECRIT 0x25 0x30|ECRIT 0x21 0x24|ECRIT 0x2c 0x58|ECRIT 0x0d 0x00" \
		"$(sed -n '/^SONDE/,$p' "$T/reel.txt" | grep '^ECRIT' | paste -sd'|')"
	egal "C8 jamais BUCK1, LDO17 ni le flash" "TOTAL ecritures=9 0x0b=0x58 0x0c=0xc0 0x2e=0xe8 0x12=0x08 0x14=0xc5" \
		"$(grep '^TOTAL' "$T/reel.txt")"
	egal "C9 tout éteint à la fin, tensions gardées" "FIN 0x0d=0x00 0x21=0x24 0x25=0x30 0x2c=0x58" "$(grep '^FIN' "$T/reel.txt")"
	egal "C10 alims=0 : aucun rail, aucune écriture" "SONDE 0 rails=0 ecritures=0|0" \
		"$(grep '^SONDE' "$T/coupe.txt")|$(grep -c '^ECRIT' "$T/coupe.txt")"
	egal "C11 LDO15 allumé par S-Boot : laissé, non enregistré, jamais écrit" \
		"warn: ldo15 already on: left as S-Boot leaves it, not registered|SONDE 0 rails=3 ecritures=1|ABSENT ldo15|0" \
		"$(grep -E '^(warn: ldo15|SONDE|ABSENT)' "$T/allume.txt" | paste -sd'|')|$(grep -c '^ECRIT 0x2c' "$T/allume.txt")"
	# avec le dtsi de la caméra avant : huit rails, codes de tension de la K4
	# (cam-avant-b1lte : 0x24, 0x30, 0x5e, 0x58 ; SAM s2mpb02-regulator.h)
	DT_ARGS2=$(cat "$D" "$DA" | awk '/^[[:space:]]*pb02_[a-z0-9]+: [a-z0-9]+ \{/ { n = $2 } /regulator-min-microvolt/ && n { v = $0; sub(/.*</, "", v); sub(/>.*/, "", v); print n, v; n = "" }')
	# shellcheck disable=SC2086
	"$T/sim" 0 1 $DT_ARGS2 > "$T/avant.txt"
	egal "C12 avec la caméra avant : huit rails, tensions LDO8, LDO5, LDO6, LDO13, LDO16 posées" \
		"ECRIT 0x25 0x30|ECRIT 0x22 0x24|ECRIT 0x23 0x30|ECRIT 0x2a 0x5e|ECRIT 0x2d 0x58|SONDE 0 rails=8 ecritures=5" \
		"$(sed -n '1,/^SONDE/p' "$T/avant.txt" | grep -E '^(ECRIT|SONDE)' | paste -sd'|')"
	egal "C13 avec la caméra avant : jamais BUCK1, LDO17 ni le flash" "TOTAL ecritures=13 0x0b=0x58 0x0c=0xc0 0x2e=0xe8 0x12=0x08 0x14=0xc5" \
		"$(grep '^TOTAL' "$T/avant.txt")"
	# 0.6, vague 2, lot 4 : BUCK1 (réponse de x13alx : jamais écrit par défaut)
	# shellcheck disable=SC2086
	SIM_BUCK1=0 "$T/sim" 0 1 $DT_ARGS > "$T/b0.txt"; SIM_BUCK1=1 "$T/sim" 0 1 $DT_ARGS > "$T/b1.txt"
	# shellcheck disable=SC2086
	SIM_BUCK1=1 "$T/sim" 1 1 $DT_ARGS > "$T/b1d.txt"; SIM_BUCK1=1 SIM_B1CTRL2=0xa0 "$T/sim" 0 1 $DT_ARGS > "$T/b1x.txt"
	egal "C14 BUCK1 décrit, option à 0 : lu, enregistré en lecture seule, jamais écrit" "0|1" \
		"$(grep -c '^ECRIT 0x0[bc]' "$T/b0.txt")|$(grep -c '^ENREGISTRE buck1' "$T/b0.txt")"
	egal "C15 buck1_ecrire=1, état d'OM (0x58/0xc0) : 0x0c <- 0x90 (1,3 V) puis 0x0b <- 0xd8 (en marche)" \
		"ECRIT 0x0c 0x90|ECRIT 0x0b 0xd8" "$(grep '^ECRIT 0x0[bc]' "$T/b1.txt" | paste -sd'|')"
	egal "C16 buck1_ecrire=1 et dry=1 : affiché, rien d'écrit" "0|2" \
		"$(grep -c '^ECRIT' "$T/b1d.txt")|$(grep -c 'would write 0x0[bc]' "$T/b1d.txt")"
	egal "C17 buck1_ecrire=1, état inconnu (0xa0) : rien d'écrit, dit" "0|1" \
		"$(grep -c '^ECRIT 0x0[bc]' "$T/b1x.txt")|$(grep -c 'buck1: unknown state' "$T/b1x.txt")"
	vrai "C18 BUCK1 jamais éteint : aucune écriture qui retire ses bits de marche" \
		bash -c '! grep -q "pb02_update(f, PB02_B1CTRL1, 0xc0, 0)" "$1"' _ "$C"
else KO "C0 compilation de la simulation"; head -20 "$T/gcc.txt"; fi

# D : objet noyau
if [ -f "$OUT_FLASH/include/generated/autoconf.h" ] && grep -q '^CONFIG_LEDS_CLASS=y' "$OUT_FLASH/.config"; then
	if grep -q '^CONFIG_REGULATOR=y' "$OUT_FLASH/.config"; then
		mkdir -p "$T/m"; cp "$C" "$SRC/kernel/beyond1lte/flash/Kbuild" "$T/m/"
		if make -s -C "$LINUX" O="$OUT_FLASH" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
			s2mpb02-flash-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/s2mpb02-flash-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
			OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
		else KO "D compilation"; head -20 "$T/cc.txt"; fi
	else SAUTE "D CONFIG_REGULATOR absent de $OUT_FLASH"; fi
else SAUTE "D sortie préparée absente ($OUT_FLASH)"; fi

echo "== $ok OK, $ko KO${saute:+, $saute sautés}"
[ "$ko" = 0 ]
