#!/bin/bash
# test-flash-b1lte : essai rapide (< 30 s) du pilote du flash arrière du S10
# (kernel/beyond1lte/flash/s2mpb02-flash-b1lte.c, marche K3). Écrit pour ztOS
# beyond1lte, 2026-12-06 (docs/procedures/flash-b1lte.md). Sans root, rien sur le téléphone.
#
#   scripts/test-flash-b1lte.sh
#
# A : source : dry=1 par défaut ; une seule fonction écrit (pb02_update), et
#     seulement après « if (dry) » ; seuls FLED_CTRL1 (bits 7:6 et 3) et
#     FLED_CUR1 (bits 3:0) sont écrits.
# B : valeurs : table des courants = torch_table du DT relevé ; adresses et
#     masques = ceux de Samsung (SAM a412cfa : enum s2mpb02_reg,
#     leds-s2mpb02.h), si SAM est lisible.
# C : simulation : le vrai code du pilote, compilé par le gcc du PC avec de
#     faux en-têtes noyau, contre un faux S2MPB02 (256 registres) : sonde
#     sans écriture, lampe allumée et éteinte en dry=1 puis en dry=0, niveaux
#     1 et 10, niveau 11 refusé, extinction au retrait et à l'arrêt.
# K2 (complété le 2026-12-06) : la sonde lit aussi, en lecture seule, l'état
#     que S-Boot laisse (ID, BUCK2 0x0D/0x0E, LDO 0x22, 0x23, 0x2A, 0x2D,
#     flash 0x12 à 0x15) et décode les alimentations de l'avant : A8 (liste),
#     B2 (adresses = SAM), B4 (pas et masques = SAM), C11 à C13 (simulation :
#     lectures, aucune écriture, décodage des valeurs calculées dans
#     procedure-camera.md 1.3 de camera-05).
# D : compilation de l'objet sur 7.3.7 (W=1, sans avertissement), si une
#     sortie préparée existe (OUT_FLASH, défaut ~/src/capteurs-05/out-hub ; jamais
#     out-b1, l'arbre des BOOT).
# E : la tuile lampe dans l'image (2026-12-06) : règle udev
#     90-zb1lte-lampe (white:torch au groupe video, rien de plus large) et
#     controle_lampe de layer.sh, sur une racine posée puis sur des pièges ;
#     appels avec arrêt dans layer.sh et build-b1lte-image.sh.
# Variables : DTS, SAM, LINUX, OUT_FLASH.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/flash/s2mpb02-flash-b1lte.c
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

# A
vrai "A1 dry=1 par défaut" grep -qx 'static bool dry = true;' "$C"
egal "A2 regmap_write : une seule fois, dans pb02_update" "pb02_update" \
	"$(awk '/^static .*\(/ { f = $0 } /regmap_write|regmap_update_bits|regmap_bulk_write|i2c_smbus_write|i2c_transfer/ { sub(/\(.*/, "", f); sub(/.* /, "", f); print f }' "$C" | sort -u | paste -sd' ')"
corps=$(sed -n '/^static int pb02_update(/,/^}/p' "$C")
vrai "A3 pb02_update : « if (dry) » et son return avant regmap_write" \
	test "$(printf '%s\n' "$corps" | grep -n 'if (dry)\|regmap_write' | cut -d: -f2- | tr -d '\t' | cut -c1-12 | paste -sd'|')" = "if (dry) {|ret = regmap"
egal "A4 registres écrits : FLED_CTRL1 et FLED_CUR1, et BUCK1 seulement dans pb02_buck1_mettre (option buck1_ecrire, 0)" "PB02_B1CTRL1 PB02_B1CTRL2 PB02_FLED_CTRL1 PB02_FLED_CUR1" \
	"$(grep -o 'pb02_update(f, PB02_[A-Z0-9_]*' "$C" | sed 's/.*, //' | sort -u | paste -sd' ')"
egal "A5 masques : CTRL1 0xc0 et 0x08, CUR1 0x0f" "0x08 0x0f 0xc0" \
	"$(grep -E '#define PB02_(FLED_MODE_MASK|FLED_LV_MASK|TORCH_MASK)' "$C" | awk '{print $3}' | sort | paste -sd' ')"
vrai "A6 éteinte au retrait (devm) et à l'arrêt (shutdown)" \
	test "$(grep -c 'devm_add_action_or_reset(dev, pb02_torch_off' "$C")" = 1 -a "$(grep -c 'pb02_torch_off(f);' "$C")" = 1
# 0.6 (06-camera) : les régulateurs des caméras sont dans ce pilote ; leur
# essai est test-s2mpb02-alims-b1lte.sh. Reste ici : aucune broche.
vrai "A7 aucune broche (torch1-gpio, flash1-gpio)" test "$(grep -c 'gpio' "$C")" = 0
egal "A8 K2 : registres lus à la sonde (0.6 : BUCK1 en plus, lecture seule)" "ID B1CTRL1 B1CTRL2 B2CTRL1 B2CTRL2 FLED_CTRL1 FLED_CTRL2 FLED_CUR1 FLED_TIME1 BST_CTRL2 L5CTRL L6CTRL L13CTRL L16CTRL" \
	"$(sed -n '/^} pb02_sboot\[\] = {/,/^};/p' "$C" | grep -o '"[A-Z0-9_]*"' | tr -d '"' | paste -sd' ')"

# B
if [ -f "$DTS" ]; then
	dt=$(awk '/torch_table = </ { sub(/.*</, ""); sub(/>.*/, ""); print; exit }' "$DTS" | tr ' ' '\n' | while read -r x; do printf '%d\n' "$x"; done | paste -sd,)
	src=$(grep -o 'pb02_torch_table\[\] = { [0-9, ]* }' "$C" | sed 's/.*{ //; s/ }//; s/ //g')
	egal "B1 courants = torch_table du DT (leds2)" "$dt" "$src"
else SAUTE "B1 DT relevé absent"; fi
if h=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/mfd/samsung/s2mpb02-regulator.h 2>/dev/null) &&
   l=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/leds-s2mpb02.h 2>/dev/null); then
	idx() { printf '%s\n' "$h" | sed -n '/^enum s2mpb02_reg {/,/};/p' | grep -o 'S2MPB02_REG_[A-Z0-9_]*' | grep -nx "$1" | cut -d: -f1; }
	R="ID B1CTRL1 B1CTRL2 B2CTRL1 B2CTRL2 FLED_CTRL1 FLED_CTRL2 FLED_CUR1 FLED_TIME1 BST_CTRL2 L5CTRL L6CTRL L13CTRL L16CTRL"
	sam=$(for r in $R; do printf '0x%02x ' $(( $(idx S2MPB02_REG_$r) - 1 )); done)
	nous=$(for r in $R; do printf '0x%02x ' $(( $(grep -E "#define PB02_$r[[:space:]]" "$C" | awk '{print $3}') )); done)
	egal "B2 adresses = enum s2mpb02_reg de SAM" "$sam" "$nous"
	m() { printf '%s\n' "$l" | awk -v n="$1" '$1 == "#define" && $2 == n { print tolower($3) }'; }
	egal "B3 masques et valeurs = leds-s2mpb02.h de SAM" \
		"$(m S2MPB02_FLED_ENABLE_MODE_MASK) $(m S2MPB02_FLED_TORCH_ON) $(m S2MPB02_FLED_FLASH_TORCH_OFF) $(m S2MPB02_FLED_CTRL1_LV_EN_MASK) $(m S2MPB02_TORCH_MASK)" \
		"$(for n in FLED_MODE_MASK FLED_TORCH_ON FLED_OFF FLED_LV_MASK TORCH_MASK; do grep -E "#define PB02_$n[[:space:]]" "$C" | awk '{print tolower($3)}'; done | paste -sd' ')"
	# B4 (K2) : minimum, pas et masques des alimentations = ceux de SAM ;
	# LDO5 au pas LDO_STEP1, LDO6, 13, 16 au pas LDO_STEP2 (s2mpb02-regulator.c)
	rc=$(timeout 60 git -C "$SAM" show a412cfa:drivers/regulator/s2mpb02-regulator.c 2>/dev/null)
	pas() { printf '%s\n' "$rc" | grep -A1 "\"s2mpb02-$1\"" | grep -o '_STEP[12]' | head -1; }
	v() { printf '%s\n' "$h" | awk -v n="$1" '$1 == "#define" && $2 == n { print $3 }'; }
	l1=$(v S2MPB02_LDO_STEP1); l2=$(v S2MPB02_LDO_STEP2)
	st() { case $(pas "$1") in _STEP1) echo "$l1" ;; _STEP2) echo "$l2" ;; esac; }
	egal "B4 alimentations = SAM (min, pas, masques)" \
		"BUCK2 $(( $(v S2MPB02_BUCK_ENABLE_MASK) )) $(( $(v S2MPB02_BUCK_VSEL_MASK) )) $(v S2MPB02_BUCK_MIN1) $(v S2MPB02_BUCK_STEP1)|LDO5 $(( $(v S2MPB02_LDO_ENABLE_MASK) )) $(( $(v S2MPB02_LDO_VSEL_MASK) )) $(v S2MPB02_LDO_MIN1) $(st ldo5)|LDO6 128 127 600000 $(st ldo6)|LDO13 128 127 600000 $(st ldo13)|LDO16 128 127 600000 $(st ldo16)" \
		"$(sed -n '/^} pb02_rails\[\] = {/,/^};/p' "$C" | grep '{ "' | tr -d '{},"' | while read -r n e m vr vm mn sp; do echo "$n $((m)) $((vm)) $mn $sp"; done | paste -sd'|')"
else SAUTE "B2-B4 SAM illisible ($SAM)"; fi

# C : simulation
mkdir -p "$T/inc/linux"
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
/* 0.6 : de quoi compiler les régulateurs ; ici, jamais de nœud
 * « regulators » (essai à part : test-s2mpb02-alims-b1lte.sh) */
static inline struct device_node *of_get_child_by_name(const struct device_node *n, const char *s) { return NULL; }
static inline void of_node_put(struct device_node *n) { }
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
static inline int regulator_list_voltage_linear(struct regulator_dev *r, unsigned int s) { return 0; }
static inline int regulator_map_voltage_linear(struct regulator_dev *r, int a, int b) { return 0; }
static inline struct regulator_dev *devm_regulator_register(struct device *d, const struct regulator_desc *x,
	const struct regulator_config *c) { return NULL; }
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
/* faux S2MPB02 et journal de la simulation (sim.c) */
extern u8 sim_reg[256]; extern int sim_writes, sim_reads;
extern void (*sim_action)(void *); extern void *sim_action_data;
extern struct led_classdev *sim_led;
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
mkdir -p "$T/inc/linux/regulator"
for h in i2c leds module mutex of regmap delay regulator/driver; do echo '#include "'"$( [ "$h" = regulator/driver ] && echo ../)"'kernel_faux.h"' > "$T/inc/linux/$h.h"; done
cat > "$T/sim.c" <<'EOF'
#include "linux/kernel_faux.h"
u8 sim_reg[256]; int sim_writes, sim_reads;
void (*sim_action)(void *); void *sim_action_data; struct led_classdev *sim_led;
static struct regmap la_carte;
int sim_trace;
int regmap_read(struct regmap *m, unsigned int r, unsigned int *v)
{ sim_reads++; if (sim_trace) printf("LU 0x%02x\n", r); *v = sim_reg[r]; return 0; }
int regmap_write(struct regmap *m, unsigned int r, unsigned int v)
{ sim_writes++; printf("ECRIT 0x%02x 0x%02x\n", r, v); sim_reg[r] = v; return 0; }
struct regmap *devm_regmap_init_i2c(struct i2c_client *c, const struct regmap_config *cfg) { return &la_carte; }
void *devm_kzalloc(struct device *d, size_t n, int f) { return calloc(1, n); }
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data) { sim_action = fn; sim_action_data = data; return 0; }
int devm_led_classdev_register(struct device *d, struct led_classdev *l) { sim_led = l; return 0; }
bool of_machine_is_compatible(const char *c) { return !strcmp(c, "samsung,beyond1lte"); }
#include "pilote.c"
int main(int argc, char **argv)
{
	struct i2c_client cl = { .addr = 0x59 };
	int ret;
	dry = argv[1][0] == '1';
	/* état laissé par S-Boot, supposé : flash éteint, LV allumé, CUR1 0xc5 */
	sim_reg[0x00] = 0x00; sim_reg[0x12] = 0x08; sim_reg[0x14] = 0xc5; sim_reg[0x15] = 0x7f; sim_reg[0x1d] = 0x90;
	/* K2 : les valeurs calculées de procedure-camera.md 1.3 (camera-05),
	 * LDO5 éteint (bit 7 à 0) pour voir les deux cas */
	sim_reg[0x0d] = 0xc0; sim_reg[0x0e] = 0x90; sim_reg[0x2d] = 0xd8; sim_reg[0x2a] = 0xde;
	sim_reg[0x23] = 0xb0; sim_reg[0x22] = 0x24;
	sim_trace = 1;
	ret = pb02_probe(&cl);
	sim_trace = 0;
	printf("SONDE %d nom=%s max=%u ecritures=%d\n", ret, sim_led->name, sim_led->max_brightness, sim_writes);
	printf("N1 %d\n", sim_led->brightness_set_blocking(sim_led, 1));
	printf("ETAT 0x%02x 0x%02x\n", sim_reg[0x12], sim_reg[0x14]);
	printf("N10 %d\n", sim_led->brightness_set_blocking(sim_led, 10));
	printf("ETAT 0x%02x 0x%02x\n", sim_reg[0x12], sim_reg[0x14]);
	printf("N11 %d\n", sim_led->brightness_set_blocking(sim_led, 11));
	printf("N0 %d\n", sim_led->brightness_set_blocking(sim_led, 0));
	printf("ETAT 0x%02x 0x%02x\n", sim_reg[0x12], sim_reg[0x14]);
	sim_led->brightness_set_blocking(sim_led, 3);
	pb02_shutdown(&cl);
	printf("ARRET 0x%02x\n", sim_reg[0x12]);
	sim_led->brightness_set_blocking(sim_led, 3);
	sim_action(sim_action_data);
	printf("RETRAIT 0x%02x\n", sim_reg[0x12]);
	printf("TOTAL ecritures=%d 0x13=0x%02x 0x15=0x%02x\n", sim_writes, sim_reg[0x13], sim_reg[0x15]);
	return 0;
}
EOF
cp "$C" "$T/pilote.c"
if gcc -std=gnu11 -Wall -Wno-unused-function -I"$T/inc" -o "$T/sim" "$T/sim.c" 2> "$T/gcc.txt"; then
	OK "C0 pilote compilé pour la simulation"
	"$T/sim" 1 > "$T/dry.txt"; "$T/sim" 0 > "$T/reel.txt"
	egal "C1 dry=1 : sonde, aucune écriture" "SONDE 0 nom=white:torch max=10 ecritures=0" "$(grep '^SONDE' "$T/dry.txt")"
	egal "C2 dry=1 : rien d'écrit de toute la séance" "TOTAL ecritures=0 0x13=0x00 0x15=0x7f" "$(grep '^TOTAL' "$T/dry.txt")"
	egal "C3 dry=1 : niveau 1 annoncé (CUR1 0xc5 -> 0xc2, CTRL1 0x08 -> 0xc0)" \
		"info: dry: would write 0x14: 0xc5 -> 0xc2|info: dry: would write 0x12: 0x08 -> 0xc0" \
		"$(grep 'would write' "$T/dry.txt" | head -2 | paste -sd'|')"
	egal "C4 dry=0 : sonde sans écriture" "SONDE 0 nom=white:torch max=10 ecritures=0" "$(grep '^SONDE' "$T/reel.txt")"
	egal "C5 dry=0 : niveau 1 (CUR1 puis CTRL1, torche 40 mA, LV coupé)" "ECRIT 0x14 0xc2|ECRIT 0x12 0xc0|N1 0|ETAT 0xc0 0xc2" \
		"$(sed -n '/^SONDE/,/^ETAT/p' "$T/reel.txt" | grep -v '^SONDE' | paste -sd'|')"
	egal "C6 dry=0 : niveau 10 (code 12, 240 mA), CTRL1 inchangé" "ECRIT 0x14 0xcc|N10 0|ETAT 0xc0 0xcc" \
		"$(sed -n '/^N1 /,/^N11/p' "$T/reel.txt" | sed -n '3,5p' | paste -sd'|')"
	egal "C7 niveau 11 refusé, sans écriture" "N11 -22" "$(grep '^N11' "$T/reel.txt")"
	egal "C8 éteinte : CTRL1 bits 7:6 à 0, courant gardé" "ECRIT 0x12 0x00|N0 0|ETAT 0x00 0xcc" \
		"$(sed -n '/^N11/,/^ETAT/p' "$T/reel.txt" | sed 1d | paste -sd'|')"
	egal "C9 éteinte à l'arrêt et au retrait" "ARRET 0x00|RETRAIT 0x00" "$(grep -E '^(ARRET|RETRAIT)' "$T/reel.txt" | paste -sd'|')"
	egal "C10 jamais FLED_CTRL2 (0x13) ni FLED_TIME1 (0x15)" "" "$(grep -E '^ECRIT 0x1[35] ' "$T/reel.txt")"
	egal "C11 K2 : la sonde lit les 14 registres, une fois chacun, dans l'ordre" \
		"0x00 0x0b 0x0c 0x0d 0x0e 0x12 0x13 0x14 0x15 0x1d 0x22 0x23 0x2a 0x2d" "$(grep '^LU ' "$T/dry.txt" | cut -d' ' -f2 | paste -sd' ')"
	egal "C12 K2 : chaque registre au journal" "info: sboot: 0x0d B2CTRL1 = 0xc0|info: sboot: 0x2d L16CTRL = 0xd8" \
		"$(grep -E 'sboot: 0x(0d|2d) ' "$T/reel.txt" | paste -sd'|')"
	egal "C13 K2 : alimentations décodées (1.3 de camera-05)" \
		"info: sboot: BUCK2 on, 1300000 uV|info: sboot: LDO5 off, 1050000 uV|info: sboot: LDO6 on, 1800000 uV|info: sboot: LDO13 on, 2950000 uV|info: sboot: LDO16 on, 2800000 uV" \
		"$(grep -E 'sboot: (BUCK|LDO)' "$T/dry.txt" | paste -sd'|')"
else KO "C0 compilation de la simulation"; head -20 "$T/gcc.txt"; fi

# D : objet noyau
if [ -f "$OUT_FLASH/include/generated/autoconf.h" ] && grep -q '^CONFIG_LEDS_CLASS=y' "$OUT_FLASH/.config"; then
	mkdir -p "$T/m"; cp "$C" "$SRC/kernel/beyond1lte/flash/Kbuild" "$T/m/"
	if make -s -C "$LINUX" O="$OUT_FLASH" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		s2mpb02-flash-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/s2mpb02-flash-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "D compilation"; head -20 "$T/cc.txt"; fi
else SAUTE "D sortie préparée absente ($OUT_FLASH)"; fi

# E : la tuile lampe dans l'image (2026-12-06) : règle udev 90-zb1lte-lampe
# et controle_lampe, extrait TEL QUEL de layer.sh, sur une racine posée avec
# la vraie règle, puis sur des pièges ; appels avec arrêt
L=$SRC/devices/samsung-beyond1lte/layer.sh
RULE=$SRC/devices/samsung-beyond1lte/overlay/etc/udev/rules.d/90-zb1lte-lampe.rules
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/couche.sh"
if grep -q '^controle_lampe()' "$T/couche.sh"; then
	# shellcheck disable=SC1091
	. "$T/couche.sh"
	racine() {	# racine DOSSIER : la vraie règle, une autre règle sans white:torch
		mkdir -p "$1/etc/udev/rules.d" "$1/usr/lib/udev/rules.d" "$1/etc/modprobe.d" \
			"$1/usr/lib/modprobe.d" "$1/usr/lib/modules/7.3.7-ztos0.5.1-beyond1lte"
		install -m644 "$RULE" "$1/etc/udev/rules.d/90-zb1lte-lampe.rules"
		echo 'ACTION=="add", SUBSYSTEM=="backlight", KERNEL=="bx-panel"' > "$1/etc/udev/rules.d/90-zb1lte-backlight.rules"
	}
	lampe() { if controle_lampe "$2"; then r=oui; else r=non; fi; egal "$1" "$3" "$r"; }
	racine "$T/l0"; lampe "E1 racine posée avec la vraie règle : acceptée" "$T/l0" oui
	p=$T/l1; racine "$p"; rm "$p/etc/udev/rules.d/90-zb1lte-lampe.rules"
	lampe "E2 piège : règle absente" "$p" non
	p=$T/l2; racine "$p"; ln -sf "$RULE" "$p/etc/udev/rules.d/90-zb1lte-lampe.rules"
	lampe "E3 piège : règle en lien" "$p" non
	p=$T/l3; racine "$p"; sed -i 's/chmod g+w/chmod 666/' "$p/etc/udev/rules.d/90-zb1lte-lampe.rules"
	lampe "E4 piège : brightness ouvert à tous (666)" "$p" non
	p=$T/l4; racine "$p"; sed -i 's/KERNEL=="white:torch", //' "$p/etc/udev/rules.d/90-zb1lte-lampe.rules"
	lampe "E5 piège : toutes les LED (KERNEL ôté)" "$p" non
	p=$T/l5; racine "$p"; echo 'ACTION=="add", SUBSYSTEM=="leds", RUN+="/usr/bin/chmod 666 /sys%p/brightness"' >> "$p/etc/udev/rules.d/90-zb1lte-lampe.rules"
	lampe "E6 piège : une ligne de plus" "$p" non
	p=$T/l6; racine "$p"; echo 'KERNEL=="white:torch", MODE="0666"' > "$p/usr/lib/udev/rules.d/99-autre.rules"
	lampe "E7 piège : une autre règle nomme white:torch" "$p" non
	p=$T/l7; racine "$p"; echo "options s2mpb02_flash_b1lte dry=0" > "$p/etc/modprobe.d/flash.conf"
	lampe "E8 piège : dry=0 dans /etc/modprobe.d" "$p" non
	p=$T/l8; racine "$p"; echo "softdep foo pre: s2mpb02-flash-b1lte" > "$p/usr/lib/modprobe.d/flash.conf"
	lampe "E9 piège : pilote nommé dans /usr/lib/modprobe.d" "$p" non
	p=$T/l9; racine "$p"; : > "$p/usr/lib/modules/7.3.7-ztos0.5.1-beyond1lte/s2mpb02-flash-b1lte.ko"
	lampe "E10 module du flash dans l'image : accepté depuis la 0.5.1 (chargé par zlampe-b1lte seulement)" "$p" oui
	p=$T/l11; racine "$p"; echo "blacklist s2mpb02_flash_b1lte" > "$p/etc/modprobe.d/zlampe-b1lte.conf"
	lampe "E12 la liste noire de zlampe-b1lte.conf : acceptée" "$p" oui
	p=$T/l12; racine "$p"; printf "blacklist s2mpb02_flash_b1lte
options s2mpb02_flash_b1lte dry=0
" > "$p/etc/modprobe.d/zlampe-b1lte.conf"
	lampe "E13 piège : dry=0 ajouté dans zlampe-b1lte.conf" "$p" non
	p=$T/l10; racine "$p"; echo "# options s2mpb02_flash_b1lte dry=0 (exemple)" > "$p/etc/modprobe.d/flash.conf"
	lampe "E11 pilote en commentaire seulement : accepté" "$p" oui
else KO "E extraction de controle_lampe ratée"; fi
vrai "E12 règle : KERNEL = nom de la LED du pilote" grep -qF 'f->torch.name = "white:torch";' "$C"
vrai "E13 règle : chemin écrit par 0041 (/sys/class/leds/white:torch/brightness)" \
	grep -qF '+#define TORCH_PATH	"/sys/class/leds/white:torch/brightness"' "$SRC/devices/samsung-beyond1lte/patches/ztmetro/0041-lampe.patch"
vrai "E14 layer.sh : controle_lampe appelé, arrêt sur refus" \
	bash -c 'grep -A1 -x "controle_lampe \"\$R\" ||" "$1" | grep -q "^	die \"lampe : "' _ "$L"
vrai "E15 build-b1lte-image.sh : relu sur l'image finie, arrêt sur refus" \
	bash -c 'grep -A1 -x "controle_lampe \"\$R\" ||" "$1" | grep -q "^	die \"lampe : "' _ "$SRC/scripts/build-b1lte-image.sh"
vrai "E16 layer.sh : syntaxe (bash -n)" bash -n "$L"

echo "== $ok OK, $ko KO (test-flash-b1lte, $saute sautés)"
[ "$ko" = 0 ]
