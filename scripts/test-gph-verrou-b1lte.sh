#!/bin/bash
# test-gph-verrou-b1lte : essai rapide (< 1 min) du verrou commun du banc gph0
# entre le son et le pinctrl (docs/etudes/gph0-son-hub.md, voie A ; décision de x13alx
# du 2026-12-07). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-07, ztOS 0.5.1. Sans root, rien sur le téléphone.
#
#   scripts/test-gph-verrou-b1lte.sh
#
# T : le texte du pilote (kernel/beyond1lte/son/snd-zrn-abox-b1lte.c) :
#     la section « gph-verrou » ; les écritures du chemin direct sont celles
#     de la 0.4, ligne pour ligne ; aucune écriture de gph0 ou de gph1 hors de
#     la section ; les travaux des amplis gelables en gpiolib seulement.
# V : les valeurs (règle 11) : broches et fonctions de releves/06-live.dts
#     (hsi2c38-bus, spk-amp-rst-n, rcv-amp-rst-n, reset-gpios, gpio_scl,
#     gpio_sda), si le relevé est lisible.
# N : le pinctrl du noyau 7.3.7 (LINUX), s'il est lisible : DAT avant CON
#     sous le verrou du banc, sortie = fonction 1, sans tirage = 0, fonctions
#     de gpiolib exportées, pas de gpio_request_enable.
# S : simulation : la section tirée TELLE QUELLE du pilote, compilée par le
#     gcc du PC contre un faux banc (registres CON, DAT, PUD de gph0 et de
#     gph1, lignes tirées vers le haut, un esclave qui acquitte) et un faux
#     gpiolib qui écrit comme pinctrl-samsung.c, sous le verrou du banc :
#       S1 sans pilote de gph0 : chemin direct, aucun appel à gpiolib ;
#       S2 avec pilote : chemin gpiolib, aucune écriture brute du son ;
#       S3 mêmes niveaux de SCL et de SDA, dans le même ordre, sur les deux
#          chemins (mise en place, sortie de remise à zéro, une transaction
#          I2C vers 0x40 acquittée, remise à zéro) ; jamais de niveau haut
#          forcé sur le bus ; nRESET sans impulsion contraire ;
#       S4 mêmes registres à la fin ; broches voisines jamais changées ;
#       S5 broche déjà prise : refus, rien d'écrit, tout rendu ;
#       S6 gph_direct=1 avec un pilote : chemin direct ;
#       S7 faute volontaire (une écriture brute restée sur le chemin
#          gpiolib) : vue par S2.
# R : concurrence : un fil écrit gph0-0..3 comme samsung_pinmux_setup (sous
#     le verrou du banc) pendant mille transactions du son. Chemin gpiolib :
#     aucune mise à jour perdue, d'aucun côté. Chemin direct : la perte doit
#     se voir (preuve que l'essai voit le défaut) ; sinon AV, pas KO.
# D : l'objet du pilote compilé sur 7.3.7 sans avertissement, si une sortie
#     préparée existe (OUT_SON, défaut ~/src/capteurs-05/out-hub ; jamais
#     l'arbre des BOOT).
# Variables : DTS, LINUX, OUT_SON.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
P=$SRC/kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
OUT_SON=${OUT_SON:-$HOME/src/capteurs-05/out-hub}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; av=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
AV() { echo "AV  $*"; av=$((av+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
[ -f "$P" ] || { echo "pilote introuvable : $P" >&2; exit 1; }

# --- T : le texte ---
s=$(grep -n '^/\* >>> gph-verrou$' "$P" | cut -d: -f1)
e=$(grep -n '^/\* <<< gph-verrou \*/$' "$P" | cut -d: -f1)
if [ -n "$s" ] && [ -n "$e" ] && [ "$s" -lt "$e" ]; then OK "T1 section gph-verrou : lignes $s à $e"
else KO "T1 section gph-verrou introuvable"; echo "== $ok OK, $ko KO"; exit 1; fi
sed -n "${s},${e}p" "$P" > "$T/section.c"
cat > "$T/direct.txt" <<'EOF'
	writel(con, gpio + GPH0_CON);
	writel(readl(gpio + GPH0_PUD) & ~m, gpio + GPH0_PUD);
	writel(readl(gpio + GPH0_DAT) & ~(BIT(AMP_SCL) | BIT(AMP_SDA)), gpio + GPH0_DAT);
	writel(readl(gpio + GPH0_CON) & ~m, gpio + GPH0_CON);
	writel(dat | (run ? bits : 0), gpio + GPH1_DAT);
	writel((readl(gpio + GPH1_CON) & ~m) | (1 << 4) | (1 << 8), gpio + GPH1_CON);
EOF
vrai "T2 écritures du chemin direct : les six de la 0.4, ligne pour ligne, dans l'ordre" \
	cmp -s "$T/direct.txt" <(grep 'writel(' "$T/section.c")
cat > "$T/pinset.txt" <<'EOF'
static void pin_set(int pin, int high)
{
	unsigned long flags;
	u32 con;

	spin_lock_irqsave(&gpio_lock, flags);
	con = readl(gpio + GPH0_CON) & ~(0xfU << (pin * 4));
	if (!high)
		con |= 1U << (pin * 4);
	writel(con, gpio + GPH0_CON);
	spin_unlock_irqrestore(&gpio_lock, flags);
}
EOF
vrai "T3 pin_set : le corps de la 0.4, tel quel" \
	cmp -s "$T/pinset.txt" <(sed -n '/^static void pin_set(/,/^}/p' "$T/section.c")
vrai "T4 hors de la section : aucune écriture de gph0 ni de gph1" \
	test "$(sed "${s},${e}d" "$P" | grep -c 'writel(.*gpio + GPH[01]_')" = 0
egal "T5 hors de la section : gph0 et gph1 lus par le seul relevé « amps again » (3 lignes)" 3 \
	"$(sed "${s},${e}d" "$P" | grep -c 'gpio + GPH[01]_')"
egal "T6 table : gph0-6 et gph0-7 en drain ouvert, gph1-1 et gph1-2" \
	'"gph0", AMP_SCL, "amp-i2c", 0, GPIO_OPEN_DRAIN|"gph0", AMP_SDA, "amp-i2c", 1, GPIO_OPEN_DRAIN|"gph1", 1, "amp-reset", 0, GPIO_ACTIVE_HIGH|"gph1", 2, "amp-reset", 1, GPIO_ACTIVE_HIGH' \
	"$(grep -o 'GPIO_LOOKUP_IDX(.*)' "$T/section.c" | sed 's/GPIO_LOOKUP_IDX(//; s/)$//' | paste -sd'|')"
egal "T7 broches : AMP_SCL 6, AMP_SDA 7" "6 7" \
	"$(grep -E '^#define +AMP_(SCL|SDA)\s' "$P" | awk '{print $3}' | paste -sd' ')"
vrai "T8 prise sans écriture (GPIOD_ASIS partout, jamais GPIOD_IN ni GPIOD_OUT)" \
	test "$(grep -c 'gpiod_get_index(dev, .*GPIOD_ASIS)' "$T/section.c")" = 2 -a "$(grep -c 'GPIOD_IN\|GPIOD_OUT' "$T/section.c")" = 0
egal "T9 amp_on_work : gelable en gpiolib, schedule_work sinon" \
	"queue_work(system_freezable_wq, &amp_on_work);|else|schedule_work(&amp_on_work);" \
	"$(grep -A3 '^	if (gph_mode == GPH_LIB)	/\* ztOS 0.5.1: never across a sleep' "$P" | tail -n 3 |
		sed 's/^[[:space:]]*//; s/[[:space:]]*\/\*.*//' | paste -sd'|')"
vrai "T10 dsp_reinit_work : gelable en gpiolib, system_wq sinon" \
	grep -q 'queue_delayed_work(gph_mode == GPH_LIB ? system_freezable_wq : system_wq,$' "$P"
vrai "T11 gph_take avant la première écriture d'une broche (sonde et dry=2)" \
	test "$(grep -B4 '^	bus_pins_setup();$\|^		bus_pins_setup();$' "$P" | grep -c 'gph_take(')" = 2
egal "T12 à l'arrêt : broches rendues après la remise à zéro" 1 \
	"$(grep -A1 '^		amps_reset(false);$' "$P" | grep -c '^	gph_release();')"

# --- V : les valeurs du relevé ---
if [ -r "$DTS" ]; then
	bloc() { awk -v n="$1" '$1 == n && $2 == "{" { f = 1 } f { print } f && /};/ { exit }' "$DTS"; }
	ph() { bloc "$1" | sed -n 's/^[[:space:]]*phandle = <\(0x[0-9a-f]*\)>;/\1/p' | head -1; }
	g0=$(ph gph0); g1=$(ph gph1)
	b=$(bloc hsi2c38-bus)
	vrai "V1 hsi2c38-bus : gph0-6 et gph0-7, sans tirage (pin-pud 0)" \
		test "$(printf '%s\n' "$b" | grep -c 'samsung,pins = "gph0-6", "gph0-7";\|samsung,pin-pud = <0x00>;')" = 2
	for r in "spk-amp-rst-n gph1-1" "rcv-amp-rst-n gph1-2"; do
		set -- $r; b=$(bloc "$1")
		vrai "V2 $1 : $2, sortie (fonction 1), sans tirage" \
			test "$(printf '%s\n' "$b" | grep -c "samsung,pins = \"$2\";\|samsung,pin-function = <0x01>;\|samsung,pin-pud = <0x00>;")" = 3
	done
	egal "V3 cs35l40@40 et @41 : reset-gpios = gph1 1 et gph1 2, actifs à 1" "<$g1 0x01 0x00>;|<$g1 0x02 0x00>;" \
		"$(grep 'reset-gpios' "$DTS" | grep "<$g1 0x0[12] " | sed 's/.*= //' | paste -sd'|')"
	egal "V4 hsi2c@109A0000 : gpio_scl = gph0 6, gpio_sda = gph0 7" "<$g0 0x06 0x01>;|<$g0 0x07 0x01>;" \
		"$(bloc 'hsi2c@109A0000' | grep 'gpio_scl\|gpio_sda' | sed 's/.*= //' | paste -sd'|')"
else SAUTE "V relevé absent ($DTS)"; fi

# --- N : le pinctrl du noyau ---
PS=$LINUX/drivers/pinctrl/samsung/pinctrl-samsung
if [ -r "$PS.c" ]; then
	egal "N1 samsung_gpio_direction_output : verrou, DAT, CON, verrou rendu" \
		"raw_spin_lock_irqsave(&bank->slock, flags);|samsung_gpio_set_value(gc, offset, value);|ret = samsung_gpio_set_direction(gc, offset, false);|raw_spin_unlock_irqrestore(&bank->slock, flags);" \
		"$(sed -n '/^static int samsung_gpio_direction_output(/,/^}/p' "$PS.c" | grep 'slock\|samsung_gpio_set_' | sed 's/^[[:space:]]*//' | paste -sd'|')"
	egal "N2 sortie = fonction 1, entrée = 0, sans tirage = 0" "0x0 0x1 0x0" \
		"$(grep -E '#define (PIN_CON_FUNC_INPUT|PIN_CON_FUNC_OUTPUT|EXYNOS_PIN_PUD_PULL_DISABLE)\s' "$PS.h" | awk '{print $3}' | paste -sd' ')"
	vrai "N3 samsung_gpio_set_config accepte PIN_CONFIG_BIAS_DISABLE, sous le verrou" \
		test "$(sed -n '/^static int samsung_gpio_set_config(/,/^}/p' "$PS.c" | grep -c 'case PIN_CONFIG_BIAS_DISABLE:\|raw_spin_lock_irqsave(&bank->slock, flags);')" = 2
	vrai "N4 samsung_pinmux_ops : ni gpio_request_enable ni strict (la prise n'écrit pas CON)" \
		test "$(sed -n '/^static const struct pinmux_ops samsung_pinmux_ops/,/^};/p' "$PS.c" | grep -c 'gpio_request_enable\|strict')" = 0
	n=0
	for f in gpio_device_find_by_label gpio_device_put gpiod_add_lookup_table gpiod_remove_lookup_table \
		gpiod_get_index gpiod_put gpiod_set_value gpiod_get_value gpiod_direction_input \
		gpiod_direction_output gpiod_set_config; do
		grep -q "^EXPORT_SYMBOL_GPL($f);" "$LINUX/drivers/gpio/gpiolib.c" && n=$((n+1))
	done
	egal "N5 les onze fonctions de gpiolib du pilote sont exportées" 11 "$n"
	egal "N6 la section n'appelle aucune autre fonction de gpiolib" \
		"gpio_device_find_by_label gpio_device_put gpiod_add_lookup_table gpiod_direction_input gpiod_direction_output gpiod_get_index gpiod_get_value gpiod_put gpiod_remove_lookup_table gpiod_set_config gpiod_set_value" \
		"$(grep -o 'gpio[d_][a-z_]*(' "$T/section.c" | tr -d '(' | sort -u | paste -sd' ')"
	vrai "N7 drain ouvert émulé par gpiolib : 1 = entrée, 0 = sortie à 0" \
		test "$(sed -n '/^static int gpio_set_open_drain_value_commit(/,/^}/p' "$LINUX/drivers/gpio/gpiolib.c" | grep -c 'gpiochip_direction_input(guard.gc, offset);\|gpiochip_direction_output(guard.gc, offset, 0);')" = 2
else SAUTE "N noyau absent ($LINUX)"; fi

# --- S, R : simulation ---
grep -E '^#define +(GPH[01]_(CON|DAT|PUD|DRV)|AMP_(SCL|SDA))\s' "$P" > "$T/defs.h"
cat > "$T/pre.h" <<'EOF'
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint32_t u32;
typedef uint16_t u16;
#define ZLOG "zrn: "
static FILE *zlog;
#define pr_info(...) fprintf(zlog, __VA_ARGS__)
#define pr_warn(...) fprintf(zlog, __VA_ARGS__)
#define pr_err(...) fprintf(zlog, __VA_ARGS__)
#define BIT(n) (1U << (n))
#define module_param(n, t, p)
#define module_param_string(n, s, l, p)
#define MODULE_PARM_DESC(n, d)
#define strscpy(d, s, n) snprintf(d, n, "%s", s)
#define THIS_MODULE NULL
#define HZ 250
#define AMP_BUS 38
#define ERR_PTR(e) ((void *)(intptr_t)(e))
#define PTR_ERR(p) ((int)(intptr_t)(p))
#define IS_ERR(p) ((uintptr_t)(p) >= (uintptr_t)-4095)
#define IS_ERR_OR_NULL(p) (!(p) || IS_ERR(p))
#define PIN_CONFIG_BIAS_DISABLE 3
#define EPROBE_DEFER 517
#define PIN_CONF_PACKED(p, a) (((a) << 8) | ((unsigned long)(p) & 0xffUL))
#include "defs.h"

/* ---- le faux banc : CON, DAT, PUD de gph0 (0) et de gph1 (1) ---- */
static u32 con[2], lat[2], pud[2];	/* lat : la bascule de DAT */
static u32 con0[2], lat0[2], pud0[2];	/* au départ */
static int slave_low;			/* l'esclave tire SDA à 0 (acquittement) */
static int race;			/* élargit la fenêtre lire-modifier-écrire */
static long raw_w, lib_w, lib_calls, high_forced, neighbours;
static int pmux;			/* le fil du pinctrl écrit gph0-0..3 */
static char bus_log[1 << 16], rst_log[1 << 12];

static char etat(int b, int pin)
{
	if (((con[b] >> (pin * 4)) & 0xf) != 1)
		return 'Z';
	return (lat[b] >> pin) & 1 ? 'H' : 'L';
}

static void note(char *log, size_t n, char a, char b)
{
	size_t l = strlen(log);

	if (l >= 2 && log[l - 2] == a && log[l - 1] == b)
		return;
	if (l + 4 < n)
		sprintf(log + l, "%s%c%c", l ? "," : "", a, b);
}

/* après chaque écriture, d'où qu'elle vienne */
static void vu(void)
{
	u32 m0 = pmux ? 0xff00ffffU : 0xff000000U;
	int b, pin;

	if (race)
		return;
	note(bus_log, sizeof(bus_log), etat(0, AMP_SCL), etat(0, AMP_SDA));
	note(rst_log, sizeof(rst_log), etat(1, 1), etat(1, 2));
	if (etat(0, AMP_SCL) == 'H' || etat(0, AMP_SDA) == 'H')
		high_forced++;
	if (((con[0] ^ con0[0]) & ~m0) || ((pud[0] ^ pud0[0]) & ~m0) ||
	    ((con[1] ^ con0[1]) & ~0xff0U) || (pud[1] ^ pud0[1]))
		neighbours++;
	/* la bascule d'une voisine en sortie ne bouge jamais (celle d'une
	 * entrée reprend le niveau de sa ligne à chaque lire-modifier-écrire
	 * de DAT, sur le vrai banc aussi : sans effet) */
	for (b = 0; b < 2; b++)
		for (pin = 0; pin < 8; pin++)
			if (((con0[b] >> (pin * 4)) & 0xf) == 1 && ((lat[b] ^ lat0[b]) >> pin) & 1)
				neighbours++;
}

static const char *etats(int b, int n)
{
	static char s[2][9];
	int pin;

	for (pin = 0; pin < n; pin++)
		s[b][pin] = etat(b, pin);
	s[b][n] = 0;
	return s[b];
}

static void large(void)
{
	volatile int i;

	if (!race)
		return;
	for (i = 0; i < 50; i++)
		;
	sched_yield();
}

static u32 reg_read(unsigned int off)
{
	int b = off >= GPH1_CON, pin;
	u32 v = 0;

	switch (off) {
	case GPH0_CON: case GPH1_CON: v = __atomic_load_n(&con[b], __ATOMIC_SEQ_CST); break;
	case GPH0_PUD: case GPH1_CON + 8: v = __atomic_load_n(&pud[b], __ATOMIC_SEQ_CST); break;
	case GPH0_DAT: case GPH1_DAT:
		/* une sortie relit sa bascule ; une entrée lit la ligne, tirée
		 * vers le haut, sauf SDA tenue par l'esclave */
		for (pin = 0; pin < 8; pin++) {
			if (((con[b] >> (pin * 4)) & 0xf) == 1)
				v |= lat[b] & (1U << pin);
			else if (!(b == 0 && pin == AMP_SDA && slave_low))
				v |= 1U << pin;
		}
		break;
	default:
		fprintf(stderr, "lecture hors du banc : %#x\n", off);
		exit(3);
	}
	large();
	return v;
}

static void reg_write(unsigned int off, u32 v)
{
	int b = off >= GPH1_CON;

	switch (off) {
	case GPH0_CON: case GPH1_CON: __atomic_store_n(&con[b], v, __ATOMIC_SEQ_CST); break;
	case GPH0_PUD: case GPH1_CON + 8: __atomic_store_n(&pud[b], v, __ATOMIC_SEQ_CST); break;
	case GPH0_DAT: case GPH1_DAT: __atomic_store_n(&lat[b], v & 0xff, __ATOMIC_SEQ_CST); break;
	default:
		fprintf(stderr, "écriture hors du banc : %#x\n", off);
		exit(3);
	}
	vu();
}

/* les accès bruts du pilote */
static unsigned char *gpio = (unsigned char *)0x1000;
#define OFF(a) ((unsigned int)((unsigned char *)(a) - gpio))
#define readl(a) reg_read(OFF(a))
#define writel(v, a) do { raw_w++; reg_write(OFF(a), (v)); } while (0)

typedef pthread_mutex_t spinlock_t;
#define DEFINE_SPINLOCK(x) pthread_mutex_t x = PTHREAD_MUTEX_INITIALIZER
#define spin_lock_irqsave(l, f) do { (f) = 0; pthread_mutex_lock(l); } while (0)
#define spin_unlock_irqrestore(l, f) do { (void)(f); pthread_mutex_unlock(l); } while (0)

/* ---- le faux gpiolib : écrit comme pinctrl-samsung.c, sous le verrou du banc ---- */
static pthread_mutex_t slock = PTHREAD_MUTEX_INITIALIZER;	/* bank->slock */
static const unsigned int R_CON[2] = { GPH0_CON, GPH1_CON }, R_DAT[2] = { GPH0_DAT, GPH1_DAT },
	R_PUD[2] = { GPH0_PUD, GPH1_CON + 8 };
struct device { const char *name; };
struct gpio_device { int x; };
struct gpio_desc { int b, pin, od, taken; };
enum gpiod_flags { GPIOD_ASIS = 0 };
enum { GPIO_ACTIVE_HIGH = 0, GPIO_OPEN_DRAIN = 2 };
struct gpiod_lookup { const char *key; u16 chip_hwnum; const char *con_id; unsigned int idx; unsigned long flags; };
struct gpiod_lookup_table { const char *dev_id; struct gpiod_lookup table[]; };
#define GPIO_LOOKUP_IDX(k, n, c, i, f) { .key = k, .chip_hwnum = n, .con_id = c, .idx = i, .flags = f }
static struct gpio_device the_gdev;
static struct gpio_desc descs[2][8];
static struct gpiod_lookup_table *the_table;
static int has_driver, busy_b = -1, busy_pin = -1;
static long gets, puts_, finds, dputs, tables;

static struct gpio_device *gpio_device_find_by_label(const char *l)
{
	lib_calls++; finds++;
	return has_driver && !strcmp(l, "gph0") ? &the_gdev : NULL;
}
static void gpio_device_put(struct gpio_device *g) { lib_calls++; dputs++; }
static void gpiod_add_lookup_table(struct gpiod_lookup_table *t) { lib_calls++; tables++; the_table = t; }
static void gpiod_remove_lookup_table(struct gpiod_lookup_table *t) { lib_calls++; tables--; the_table = NULL; }

static struct gpio_desc *gpiod_get_index(struct device *dev, const char *c, unsigned int idx, enum gpiod_flags fl)
{
	struct gpiod_lookup *p;
	struct gpio_desc *d;
	int b;

	lib_calls++;
	if (!the_table || strcmp(the_table->dev_id, dev->name))
		return ERR_PTR(-ENOENT);
	for (p = the_table->table; p->key; p++)
		if (!strcmp(p->con_id, c) && p->idx == idx)
			break;
	if (!p->key)
		return ERR_PTR(-ENOENT);
	b = !strcmp(p->key, "gph0") ? 0 : !strcmp(p->key, "gph1") ? 1 : -1;
	if (b < 0 || !has_driver)
		return ERR_PTR(-EPROBE_DEFER);
	d = &descs[b][p->chip_hwnum];
	if (d->taken || (b == busy_b && p->chip_hwnum == busy_pin))
		return ERR_PTR(-EBUSY);
	d->b = b; d->pin = p->chip_hwnum; d->od = !!(p->flags & GPIO_OPEN_DRAIN); d->taken = 1;
	gets++;
	return d;
}
static void gpiod_put(struct gpio_desc *d) { lib_calls++; puts_++; d->taken = 0; }

/* samsung_gpio_set_direction, samsung_gpio_set_value, samsung_gpio_set_pud */
static void bank_dir(struct gpio_desc *d, int input)
{
	u32 v = reg_read(R_CON[d->b]) & ~(0xfU << (d->pin * 4));

	if (!input)
		v |= 1U << (d->pin * 4);
	lib_w++;
	reg_write(R_CON[d->b], v);
}
static void bank_val(struct gpio_desc *d, int value)
{
	u32 v = (reg_read(R_DAT[d->b]) & ~(1U << d->pin)) | (value ? 1U << d->pin : 0);

	lib_w++;
	reg_write(R_DAT[d->b], v);
}
static int gpiod_direction_input(struct gpio_desc *d)
{
	lib_calls++;
	pthread_mutex_lock(&slock);
	bank_dir(d, 1);
	pthread_mutex_unlock(&slock);
	return 0;
}
static int gpiod_direction_output(struct gpio_desc *d, int value)
{
	lib_calls++;
	pthread_mutex_lock(&slock);
	bank_val(d, value);
	bank_dir(d, 0);
	pthread_mutex_unlock(&slock);
	return 0;
}
static int gpiod_set_value(struct gpio_desc *d, int value)
{
	if (!d->od) {
		lib_calls++;
		pthread_mutex_lock(&slock);
		bank_val(d, value);
		pthread_mutex_unlock(&slock);
		return 0;
	}
	return value ? gpiod_direction_input(d) : gpiod_direction_output(d, 0);
}
static int gpiod_get_value(struct gpio_desc *d)
{
	lib_calls++;
	return (reg_read(R_DAT[d->b]) >> d->pin) & 1;
}
static int gpiod_set_config(struct gpio_desc *d, unsigned long cfg)
{
	u32 v;

	lib_calls++;
	if ((cfg & 0xff) != PIN_CONFIG_BIAS_DISABLE)
		return -524;	/* ENOTSUPP */
	pthread_mutex_lock(&slock);
	v = reg_read(R_PUD[d->b]) & ~(0xfU << (d->pin * 4));
	lib_w++;
	reg_write(R_PUD[d->b], v);
	pthread_mutex_unlock(&slock);
	return 0;
}

struct i2c_algo_bit_data {
	void (*setsda)(void *, int); void (*setscl)(void *, int);
	int (*getsda)(void *); int (*getscl)(void *);
	int udelay, timeout;
};
struct i2c_adapter { void *owner; const char *name; void *algo_data; int nr; };
EOF
cat > "$T/main.c" <<'EOF'
#include "pre.h"
#include "section.c"

/* ce que le son a demandé en dernier à chaque ligne : 1 relâchée, 0 tenue */
static int voulu[8];
static long lost_s, lost_p;

static void verifie(void)
{
	if ((etat(0, AMP_SCL) == 'Z') != voulu[AMP_SCL] || (etat(0, AMP_SDA) == 'Z') != voulu[AMP_SDA])
		lost_s++;
}
static void scl(int v) { if (race) verifie(); bb_data.setscl(NULL, v); voulu[AMP_SCL] = v; }
static void sda(int v) { if (race) verifie(); bb_data.setsda(NULL, v); voulu[AMP_SDA] = v; }

/* comme i2c-algo-bit : départ, un octet, le neuvième coup d'horloge, arrêt */
static int octet(unsigned char o)
{
	int i, ack;

	for (i = 7; i >= 0; i--) {
		sda((o >> i) & 1);
		scl(1);
		if (!bb_data.getscl(NULL))
			return -1;
		scl(0);
	}
	sda(1);
	slave_low = 1;		/* l'ampli acquitte */
	scl(1);
	ack = !bb_data.getsda(NULL);
	scl(0);
	slave_low = 0;
	return ack;
}
static int transaction(void)
{
	int a, b;

	sda(0); scl(0);			/* départ */
	a = octet(0x40 << 1);		/* l'ampli du bas, en écriture */
	b = octet(0x00);
	sda(0); scl(1); sda(1);		/* arrêt */
	return a == 1 && b == 1 && bb_data.getsda(NULL) && bb_data.getscl(NULL);
}

static volatile int stop;
static void *pinctrl(void *x)
{
	u32 motif = 0x2222, v;

	/* samsung_pinmux_setup sur gph0-0..3, sous le verrou du banc */
	while (!stop) {
		pthread_mutex_lock(&slock);
		if ((con[0] & 0xffff) != motif)
			lost_p++;
		motif ^= 0x2222;
		v = (reg_read(GPH0_CON) & ~0xffffU) | motif;
		reg_write(GPH0_CON, v);
		pthread_mutex_unlock(&slock);
		sched_yield();
	}
	return NULL;
}

int main(int argc, char **argv)
{
	struct device dev = { "snd-zrn-abox-b1lte" };
	const char *m = argc > 1 ? argv[1] : "";
	pthread_t th;
	int ret, i, acks = 0;

	zlog = fopen(argc > 2 ? argv[2] : "/dev/null", "w");
	/* comme S-Boot : SPI17 en fonction 2, le bus en fonction 3 avec un
	 * tirage, des voisins de gph1 en sortie */
	con[0] = con0[0] = 0x33002222; lat[0] = lat0[0] = 0xc5; pud[0] = pud0[0] = 0x33110000;
	con[1] = con0[1] = 0x00011001; lat[1] = lat0[1] = 0x11; pud[1] = pud0[1] = 0x00030000;
	has_driver = strcmp(m, "direct") && strcmp(m, "course-direct");
	if (!strcmp(m, "force") || !strcmp(m, "course-direct"))
		gph_direct = 1;
	if (!strcmp(m, "prise"))
		busy_b = 0, busy_pin = AMP_SDA;
	if (!strcmp(m, "prise1"))
		busy_b = 1, busy_pin = 2;

	ret = gph_take(&dev);
	printf("take=%d mode=%d path=%s libw_prise=%ld\n", ret, gph_mode, gph_path, lib_w);
	bus_pins_setup();
	printf("pose=%08x %02x %08x\n", con[0], lat[0], pud[0]);
	amps_reset(true);
	if (!strncmp(m, "course", 6)) {
		race = 1; pmux = 1;
		voulu[AMP_SCL] = voulu[AMP_SDA] = 1;
		pthread_create(&th, NULL, pinctrl, NULL);
		for (i = 0; i < 1000; i++)
			acks += transaction();
		stop = 1;
		pthread_join(th, NULL);
		printf("acks=%d lost_s=%ld lost_p=%ld\n", acks, lost_s, lost_p);
	} else if (!ret) {
		printf("ack=%d\n", transaction());
	}
	amps_reset(false);
	gph_release();
	printf("bus=%s\nrst=%s\n", bus_log, rst_log);
	printf("fin=%08x %08x %s %08x %08x %s\n", con[0], pud[0], etats(0, 8), con[1], pud[1], etats(1, 5));
	printf("brut=%08x %02x %08x %08x %02x %08x\n", con[0], lat[0], pud[0], con[1], lat[1], pud[1]);
	printf("raw=%ld libw=%ld lib=%ld high=%ld voisins=%ld gets=%ld puts=%ld tables=%ld finds=%ld dputs=%ld\n",
	       raw_w, lib_w, lib_calls, high_forced, neighbours, gets, puts_, tables, finds, dputs);
	return 0;
}
EOF
val() { sed -n "s/.*\b$2=\([^ ]*\).*/\1/p" "$T/$1.txt" | head -1; }
ligne() { sed -n "s/^$2=//p" "$T/$1.txt"; }
if gcc -O1 -Wall -Wno-unused-function -Wno-unused-variable -I"$T" -o "$T/sim" "$T/main.c" -lpthread > "$T/gcc.txt" 2>&1 &&
   ! grep -q 'warning:' "$T/gcc.txt"; then
	OK "S0 simulation compilée (la section du pilote telle quelle), sans avertissement"
	for m in direct lib prise prise1 force; do "$T/sim" "$m" "$T/$m.log" > "$T/$m.txt" 2>&1 || KO "S0 $m : code $?"; done

	egal "S1 sans pilote : chemin direct" "0 1 direct" "$(val direct take) $(val direct mode) $(val direct path)"
	egal "S1 sans pilote : gpiolib seulement interrogé (une recherche de gph0), rien d'autre" "1 1 0" \
		"$(val direct lib) $(val direct finds) $(val direct libw)"
	vrai "S1 sans pilote : le journal le dit" grep -q "by their registers (PERIC1 has no driver)" "$T/direct.log"
	egal "S2 avec pilote : chemin gpiolib" "0 2 gpiolib" "$(val lib take) $(val lib mode) $(val lib path)"
	egal "S2 avec pilote : aucune écriture brute du son, aucune écriture à la prise" "0 0" "$(val lib raw) $(val lib libw_prise)"
	vrai "S2 avec pilote : le son écrit par gpiolib ($(val lib libw) écritures sous le verrou)" test "$(val lib libw)" -gt 40
	egal "S2 broches prises puis rendues (4 et 4), table retirée" "4 4 0" "$(val lib gets) $(val lib puts) $(val lib tables)"
	egal "S3 transaction vers 0x40 acquittée, sur les deux chemins" "1 1" "$(ligne direct ack) $(ligne lib ack)"
	b=$(ligne direct bus)
	vrai "S3 le bus bouge (plus de 40 fronts)" test "$(printf '%s' "$b" | tr -cd , | wc -c)" -gt 40
	egal "S3 SCL et SDA : mêmes niveaux, même ordre, sur les deux chemins" "$b" "$(ligne lib bus)"
	egal "S3 jamais de niveau haut forcé sur le bus" "0 0" "$(val direct high) $(val lib high)"
	egal "S3 nRESET, chemin direct : relâché, 1 et 1, 0 et 0" "ZZ,HH,LL" "$(ligne direct rst)"
	egal "S3 nRESET, chemin gpiolib : une broche après l'autre, sans impulsion contraire" "ZZ,HZ,HH,LH,LL" "$(ligne lib rst)"
	egal "S4 après la mise en place : mêmes CON et PUD (bus en entrée, sans tirage)" \
		"$(ligne direct pose | awk '{print $1, $3}')" "$(ligne lib pose | awk '{print $1, $3}')"
	egal "S4 à la fin : mêmes CON, PUD et niveaux, gph0 et gph1" "$(ligne direct fin)" "$(ligne lib fin)"
	egal "S4 à la fin : bus en entrée sans tirage, nRESET en sortie à 0, voisins intacts" \
		"00002222 00110000 ZZZZZZZZ 00011111 00030000 HLLLH" "$(ligne lib fin)"
	egal "S4 broches voisines jamais changées (gph0-0..5, gph1-0, 3, 4)" "0 0" "$(val direct voisins) $(val lib voisins)"
	for m in prise prise1; do
		vrai "S5 $m : broche déjà prise : refus (-EBUSY), mode non décidé" \
			test "$(val $m take) $(val $m mode) $(val $m path)" = "-16 0 none"
		egal "S5 $m : rien d'écrit, ni brut ni par gpiolib ; tout rendu, table retirée" "0 0 0 0" \
			"$(val $m raw) $(val $m libw) $(( $(val $m gets) - $(val $m puts) )) $(val $m tables)"
		egal "S5 $m : registres comme au départ" "33002222 c5 33110000 00011001 11 00030000" "$(ligne $m brut)"
		vrai "S5 $m : le journal le dit" grep -q "cannot be taken (-16): nothing written, not loaded" "$T/$m.log"
	done
	egal "S6 gph_direct=1 avec un pilote : chemin direct, gpiolib jamais appelé" "1 direct 0" \
		"$(val force mode) $(val force path) $(val force lib)"
	egal "S6 gph_direct=1 : mêmes niveaux que le chemin direct" "$b" "$(ligne force bus)"

	# S7 : faute volontaire
	mkdir -p "$T/f"
	sed '/^static void bb_setscl(/,/^}/ s/if (gph_mode == GPH_LIB)/if (0)/' "$T/section.c" > "$T/f/section.c"
	cp "$T/pre.h" "$T/defs.h" "$T/main.c" "$T/f/"
	if ! cmp -s "$T/section.c" "$T/f/section.c" &&
	   gcc -O1 -I"$T/f" -o "$T/f/sim" "$T/f/main.c" -lpthread > /dev/null 2>&1; then
		"$T/f/sim" lib > "$T/faute.txt" 2>&1
		vrai "S7 faute volontaire (bb_setscl resté brut) : vue ($(val faute raw) écritures brutes en gpiolib)" \
			test "$(val faute raw)" -gt 0
	else KO "S7 faute volontaire : non construite"; fi

	# R : concurrence
	"$T/sim" course "$T/c-lib.log" > "$T/c-lib.txt" 2>&1
	"$T/sim" course-direct "$T/c-dir.log" > "$T/c-dir.txt" 2>&1
	egal "R1 gpiolib, mille transactions pendant que le pinctrl écrit gph0-0..3 : aucune perte" "2 0 0 1000" \
		"$(val c-lib mode) $(val c-lib lost_s) $(val c-lib lost_p) $(val c-lib acks)"
	ls_=$(val c-dir lost_s); lp=$(val c-dir lost_p)
	if [ "${ls_:-0}" -gt 0 ] || [ "${lp:-0}" -gt 0 ]; then
		OK "R2 chemin direct avec un pilote (le défaut d'aujourd'hui) : pertes vues (son $ls_, pinctrl $lp)"
	else AV "R2 chemin direct : aucune perte vue cette fois (l'essai ne prouve pas qu'il voit le défaut)"; fi
else KO "S0 compilation de la simulation"; head -30 "$T/gcc.txt"; fi

# --- G : gph.sh, le script de la séance, à vide ---
G=$SRC/scripts/telephone/gph.sh
racine() {	# racine DOSSIER : un téléphone conforme, réveillé d'une veille
	local p=$1/sys/module/snd_zrn_abox_b1lte/parameters
	mkdir -p "$p" "$1/sys/bus/platform/drivers/samsung-pinctrl/10830000.pinctrl" "$1/proc" "$1/sys/power/suspend_stats" "$1/home"
	echo gpiolib > "$p/gph_path"; echo 0 > "$p/gph_direct"; echo 0 > "$p/amp_rescue_ret"
	echo 1 > "$p/amp_rescues"; echo 1 > "$p/amps_kept"; echo "running" > "$p/dsp_state"
	echo "console=ttyGS0 zboot.veille=essai zboot.chg=reel" > "$1/proc/cmdline"
	echo 1 > "$1/sys/power/suspend_stats/success"
	printf '%s\n' '#!/bin/sh' 'case $1 in' '0x108300e0) echo 0x00002222 ;;' '0x108300e8) echo 0x00110000 ;;' \
		'0x10830100) echo 0x00011111 ;;' '0x10830104) echo 0x00000017 ;;' '*) exit 1 ;;' 'esac' \
		'[ $# = 2 ] || { echo "devmem à trois arguments" >&2; exit 9; }' > "$1/devmem"
	printf '%s\n' '#!/bin/sh' "echo \"snd-zrn-abox-b1lte: gph: PERIC1 has a driver: the amps' pins through gpiolib, under its bank lock\"" > "$1/dmesg"
	chmod +x "$1/devmem" "$1/dmesg"
}
gph() {	# gph DOSSIER MODE [RÉPONSE] : lance gph.sh sur la fausse racine
	echo "${3-}" | GPH_RACINE=$1 GPH_SORTIE=$1/home GPH_DEVMEM=$1/devmem GPH_DMESG=$1/dmesg GPH_SUDO=true \
		GPH_SANS_SON=1 GPH_ATTENTE=0 sh "$G" "$2" > /dev/null 2>&1
}
vrai "G0 gph.sh : syntaxe (sh), jamais de devmem à trois arguments ni de veille" \
	sh -c "sh -n '$G' && ! grep -v '^#' '$G' | grep -q 'systemctl suspend\|rmmod\|modprobe\|DEVMEM [^\"]*\" 32 [0-9]'"
racine "$T/g1"; gph "$T/g1" apres
egal "G1 après la veille, téléphone conforme : 0 écart, fini" "ecarts : 0|FIN apres" "$(tail -n 2 "$T/g1/home/gph.txt" | paste -sd'|')"
racine "$T/g2"; sed -i 's/0x108300e0) echo 0x00002222/0x108300e0) echo 0x00002022/' "$T/g2/devmem"; gph "$T/g2" apres
vrai "G2 SPI17 perdu au réveil (gph0-2 revenue en entrée) : écart" grep -q '^ECART  gph0 CON .*0x00002022' "$T/g2/home/gph.txt"
racine "$T/g3"; sed -i 's/0x108300e0) echo 0x00002222/0x108300e0) echo 0x01002222/' "$T/g3/devmem"; gph "$T/g3" apres
vrai "G3 SCL tenue à 0 au repos : écart" grep -q '^ECART  gph0 CON .*0x01002222' "$T/g3/home/gph.txt"
racine "$T/g4"; echo direct > "$T/g4/sys/module/snd_zrn_abox_b1lte/parameters/gph_path"; gph "$T/g4" avant oui
vrai "G4 chemin direct sur ce BOOT : arrêt avant le son et avant amp_rescue" \
	test "$(grep -c '^ARRET : .* rien n.a été fait\|^ECART  chemin des broches du son' "$T/g4/home/gph.txt")" = 2
racine "$T/g5"; gph "$T/g5" avant non
vrai "G5 « non » à la remise à zéro : refus noté, un écart, rien d'écrit" \
	test "$(grep -c '^REFUS : amp_rescue pas fait\|^ecarts : 1$' "$T/g5/home/gph.txt")" = 2
racine "$T/g6"
printf '%s\n' '#!/bin/sh' "echo \"snd-zrn-abox-b1lte: gph: PERIC1 has a driver: the amps' pins through gpiolib, under its bank lock\"" 'echo "i2c i2c-38: timeout waiting for bus ready"' > "$T/g6/dmesg"; gph "$T/g6" apres
vrai "G6 bus des amplis en erreur au journal : écart" grep -q '^ECART  journal : aucune erreur' "$T/g6/home/gph.txt"
# G7, G8 : la séance du 2026-12-07, arrêtée à tort par la ligne normale du réveil
racine "$T/g7"; echo 'echo "snd-zrn-abox-b1lte: amps kept through the sleep: not set up again"' >> "$T/g7/dmesg"; gph "$T/g7" apres
egal "G7 « amps kept through the sleep: not set up again » (réveil normal) : 0 écart" "ecarts : 0|FIN apres" "$(tail -n 2 "$T/g7/home/gph.txt" | paste -sd'|')"
racine "$T/g8"; echo 'echo "snd-zrn-abox-b1lte: gph: gph0-6 not set up (-16)"' >> "$T/g8/dmesg"; gph "$T/g8" apres
vrai "G8 « gph: gph0-6 not set up (-16) » : écart" grep -q '^ECART  journal : aucune erreur' "$T/g8/home/gph.txt"

# --- D : objet noyau ---
if [ -f "$OUT_SON/include/generated/autoconf.h" ] && grep -q '^CONFIG_I2C_ALGOBIT=[ym]' "$OUT_SON/.config" &&
   grep -q '^CONFIG_SND_PCM=[ym]' "$OUT_SON/.config" && grep -q '^CONFIG_GPIOLIB=y' "$OUT_SON/.config"; then
	mkdir -p "$T/m"; cp "$SRC"/kernel/beyond1lte/son/* "$T/m/"
	if make -s -C "$LINUX" O="$OUT_SON" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" -j"$(nproc)" \
		abox.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/abox.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet du pilote compilé sur 7.3.7, sans avertissement"
	else KO "D compilation"; head -30 "$T/cc.txt"; fi
else SAUTE "D sortie préparée absente ou sans le son ($OUT_SON)"; fi

echo "== test-gph-verrou-b1lte : $ok OK, $ko KO, $av AV, $saute sautés"
[ "$ko" = 0 ]
