#!/bin/bash
# test-rtc-b1lte : essai rapide (< 1 min) de la voie B de la RTC du PMIC :
# kernel/beyond1lte/rtc/zrtc-b1lte.c (module), exynos9820-beyond1lte-rtc.dtsi,
# RTC=1 de scripts/build-boot-b1lte.sh et kernel/beyond1lte/rtc/rtc.sh. Écrit
# pour ztOS beyond1lte le 2026-12-06 (docs/etudes/etude-rtc.md 10). Sans root, rien
# sur le téléphone, aucune écriture matérielle.
#
#   scripts/test-rtc-b1lte.sh
#
# A : source : mode dry et ecrire_heure=0 par défaut ; un seul chemin vers le
#     PMIC (zr_xfer : liste blanche, puis mode, puis simulation ou ACPM) ;
#     ni ioremap « busy », ni regmap, ni état de broche « default » ; rtc.sh.
# B : valeurs : DT relevé (acpm_ipc, s2mps19mfd, m-pmic-irq), Samsung (SAM
#     a412cfa : rtc-s2mp.h, s2mps19.h, s2mps19-regulator.h, s2mps19_irq.c,
#     s2mps19_core.c, rtc-s2mps19.c) et constantes de zacpm-b1lte.sh.
# C : simulation : le vrai code du module, compilé par le gcc du PC avec de
#     faux en-têtes, contre une fausse APM (files de la SRAM, sonnette) et un
#     faux S2MPS19 qui consigne chaque écriture : modes dry, read, rudr,
#     alarme ; RTC perdue, verrou de zacpm-b1lte, APM muette, liste blanche,
#     drapeau RTCA0 ancien, tempête, retrait, codage de l'heure.
# D : compilation de l'objet sur 7.3.7 (W=1, sans avertissement), si une
#     sortie préparée existe (OUT_RTC, défaut ~/src/capteurs-05/out-hub ;
#     jamais out-b1, l'arbre des BOOT).
# E : choix_rtc et controle_dtb_rtc (extraits tels quels de build-boot) sur
#     des DTB compilés ici (cpp + dtc) avec et sans le dtsi, puis sur des
#     pièges ; RTC=1 dans build-boot.
# F : rtc.sh en essai (RTC_ESSAI=1, faux /sys, /proc, devmem, insmod).
# Variables : DTS, SAM, LINUX, OUT_RTC.
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
C=$SRC/kernel/beyond1lte/rtc/zrtc-b1lte.c
DTSI=$SRC/kernel/beyond1lte/exynos9820-beyond1lte-rtc.dtsi
SH=$SRC/kernel/beyond1lte/rtc/rtc.sh
BB=$SRC/scripts/build-boot-b1lte.sh
ZA=$SRC/kernel/beyond1lte/zacpm-b1lte.sh
DTS=${DTS:-$SRC/../ztos-device-samsung-beyond1lte/releves/06-live.dts}
SAM=${SAM:-$HOME/src/samsung-ref/k9820}
LINUX=${LINUX:-$HOME/src/capteurs-h2/linux-7.3.7}
OUT_RTC=${OUT_RTC:-$HOME/src/capteurs-05/out-hub}
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0; ko=0; saute=0
OK() { echo "OK  $*"; ok=$((ok+1)); }
KO() { echo "KO  $*"; ko=$((ko+1)); }
SAUTE() { echo "--  $*"; saute=$((saute+1)); }
vrai() { local n=$1; shift; if "$@"; then OK "$n"; else KO "$n"; fi; }
egal() { if [ "$2" = "$3" ]; then OK "$1"; else KO "$1 : attendu [$2], obtenu [$3]"; fi; }
# fonc MOT : les fonctions de zrtc-b1lte.c dont le corps contient MOT
fonc() { awk -v m="$1" '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.* \**/, "", f) } index($0, m) && !/^static/ { print f }' "$C" | sort -u | paste -sd' '; }

# A : source
vrai "A1 mode=dry par défaut" grep -qx 'static char \*mode = "dry";' "$C"
vrai "A2 ecrire_heure=0 par défaut" grep -qx 'static bool ecrire_heure;' "$C"
egal "A3 writel : seulement dans l'échange ACPM" "zr_envoie zr_swr zr_vide_rx" "$(fonc 'writel(')"
egal "A4 readl : seulement dans l'échange ACPM" "zr_appel zr_srd" "$(fonc 'readl(')"
egal "A5 zr_appel et zr_sim appelés par zr_xfer seulement" "zr_xfer" \
	"$(awk '/^static .*\(/ { f = $0; sub(/\(.*/, "", f); sub(/.* \**/, "", f) } /zr_appel\(z|zr_sim\(z/ && !/^static/ { print f }' "$C" | sort -u | paste -sd' ')"
corps=$(sed -n '/^static int zr_xfer(/,/^}/p' "$C")
egal "A6 zr_xfer : liste blanche, puis mode, puis simulation, puis ACPM" "zr_permis zr_mode_permet ZR_DRY zr_appel" \
	"$(printf '%s\n' "$corps" | grep -oE 'zr_permis|zr_mode_permet|ZR_DRY|zr_appel' | paste -sd' ')"
egal "A7 ni ioremap « busy », ni regmap, ni i2c, ni request_mem_region" 0 \
	"$(grep -cE 'devm_ioremap_resource|request_mem_region|devm_platform_ioremap|regmap|i2c_|devm_request_mem' "$C")"
vrai "A8 état de broche : « zrtc-irq », choisi en mode alarme seulement ; jamais « default »" \
	test "$(grep -c '"default"' "$C")" = 0 -a "$(sed -n '/if (z->mode == ZR_ALARME) {/,/^	}/p' "$C" | grep -c 'pinctrl_lookup_state(pc, "zrtc-irq")')" = 1
vrai "A9 interruption demandée éteinte (IRQF_NO_AUTOEN), fil à un coup" grep -q 'IRQF_ONESHOT | IRQF_NO_AUTOEN' "$C"
egal "A10 bits : RUDR WUDR AUDR ALARM_EN RTCA0 SRC_PMIC" "0x01 0x02 0x10 0x80 0x04 0x01" \
	"$(for n in RUDR WUDR AUDR ALARM_EN RTCA0 SRC_PMIC; do awk -v n="ZR_$n" '$1 == "#define" && $2 == n { print $3 }' "$C"; done | paste -sd' ')"
egal "A11 registres : UPDATE SEC A0SEC INT2M STATUS2 INTSRC INTSRC_MASK" "0x02 0x05 0x0c 0x08 0x0f 0x01 0x02" \
	"$(for n in RTC_UPDATE RTC_SEC RTC_A0SEC PM_INT2M PM_STATUS2 TOP_INTSRC TOP_SRCMASK; do awk -v n="ZR_$n" '$1 == "#define" && $2 == n { print $3 }' "$C"; done | paste -sd' ')"
vrai "A12 dtsi : pinctrl-names « zrtc-irq » seulement" \
	test "$(grep -c 'pinctrl-names = "zrtc-irq";' "$DTSI")" = 1 -a "$(grep -vE '^ ?\*|^/\*' "$DTSI" | grep -c 'default')" = 0
vrai "A13 rtc.sh : syntaxe (sh -n)" sh -n "$SH"
vrai "A14 rtc.sh : jamais ecrire_heure, rmmod ni modprobe" test "$(grep -v '^[[:space:]]*#' "$SH" | grep -cE 'ecrire_heure=1|rmmod|modprobe')" = 0
egal "A15 rtc.sh : un seul insmod, avec mode=\$M" '$INSMOD "$D/zrtc-b1lte.ko" mode=$M || arret "insmod refuse (code $?)"' \
	"$(grep -F '$INSMOD "' "$SH" | sed 's/^[[:space:]]*//')"
vrai "A16 rtc.sh : reel demande « oui » sur /dev/tty" grep -q 'read -r rep < /dev/tty' "$SH"
vrai "A17 rtc.sh : devmem à deux arguments seulement (lecture)" \
	test "$(grep -c '"$DEVMEM" "$1" 32 2>/dev/null' "$SH")" = 1 -a "$(grep -cE '\$DEVMEM|"\$DEVMEM"' "$SH")" = 1

# B : valeurs
if [ -f "$DTS" ]; then
	ipc=$(sed -n '/^\tacpm_ipc {/,/^\t};/p' "$DTS")
	vrai "B1 acpm_ipc : mailbox 0x15900000/0x1000, SRAM 0x2039000/0x30000, initdata 0x7000" \
		bash -c 'printf "%s\n" "$1" | grep -q "reg = <0x00 0x15900000 0x1000 0x00 0x2039000 0x30000>;" && printf "%s\n" "$1" | grep -q "initdata-base = <0x7000>;"' _ "$ipc"
	vrai "B2 acpm_ipc : dump-base 0x203c000, dump-size 0x2d000 (le « sram » du dtsi)" \
		bash -c 'printf "%s\n" "$1" | grep -q "dump-base = <0x203c000>;" && printf "%s\n" "$1" | grep -q "dump-size = <0x2d000>;" && grep -q "reg = <0x0203c000 0x2d000>, <0x15900000 0x1000>;" "$2"' _ "$ipc" "$DTSI"
	mfd=$(sed -n '/s2mps19mfd@00 {/,/regulators {/p' "$DTS")
	vrai "B3 s2mps19mfd : canal 2, speedy 0, irq-gpio gpa0 1" \
		bash -c 'printf "%s\n" "$1" | grep -q "acpm-ipc-channel = <0x02>;" && printf "%s\n" "$1" | grep -q "acpm-speedy-channel = <0x00>;" && printf "%s\n" "$1" | grep -q "s2mps19,irq-gpio = <0x134 0x01 0x00>;"' _ "$mfd"
	vrai "B4 phandle 0x134 = gpa0 (pinctrl@15850000)" \
		bash -c 'sed -n "/pinctrl@15850000 {/,/gpa1 {/p" "$1" | grep -q "phandle = <0x134>;"' _ "$DTS"
	pin=$(sed -n '/\tm-pmic-irq {/,/};/p' "$DTS")
	vrai "B5 m-pmic-irq : gpa0-1, tirage 3, force 3 (= dtsi)" \
		bash -c 'printf "%s\n" "$1" | grep -q "samsung,pins = \"gpa0-1\";" && printf "%s\n" "$1" | grep -q "pin-pud = <0x03>;" && printf "%s\n" "$1" | grep -q "pin-drv = <0x03>;" && grep -q "samsung,pin-pud = <3>;" "$2" && grep -q "samsung,pin-drv = <3>;" "$2"' _ "$pin" "$DTSI"
else SAUTE "B1-B5 DT relevé absent ($DTS)"; fi
if r=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/mfd/samsung/rtc-s2mp.h 2>/dev/null) &&
   m=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/mfd/samsung/s2mps19.h 2>/dev/null) &&
   g=$(timeout 60 git -C "$SAM" show a412cfa:include/linux/mfd/samsung/s2mps19-regulator.h 2>/dev/null) &&
   q=$(timeout 60 git -C "$SAM" show a412cfa:drivers/mfd/s2mps19_irq.c 2>/dev/null) &&
   o=$(timeout 60 git -C "$SAM" show a412cfa:drivers/mfd/s2mps19_core.c 2>/dev/null) &&
   v=$(timeout 60 git -C "$SAM" show a412cfa:drivers/rtc/rtc-s2mps19.c 2>/dev/null); then
	# rtc-s2mp.h, branche sans CONFIG_RTC_DRV_S2MP (après le #else)
	rr=$(printf '%s\n' "$r" | sed -n '/^#else/,/^#endif/p' | head -40)
	d() { printf '%s\n' "$1" | awk -v n="$2" '$1 == "#define" && $2 == n { print tolower($3); exit }'; }
	egal "B6 rtc-s2mp.h : CTRL WTSR UPDATE CAPSEL SEC A0SEC (= zrtc)" "0x00 0x01 0x02 0x03 0x05 0x0c" \
		"$(for n in CTRL WTSR_SMPL UPDATE CAPSEL SEC A0SEC; do d "$rr" S2MP_RTC_REG_$n; done | paste -sd' ')"
	egal "B7 rtc-s2mp.h : RUDR, WUDR, AUDR, MODEL24, HOUR_PM, ALARM_ENABLE, RTCA0E" \
		"(1 << rtc_rudr_shift) (1 << rtc_wudr_shift_rev) (1 << rtc_audr_shift_rev) (1 << model24_shift) (1 << hour_pm_shift) (1 << alarm_enable_shift) (1<<2)" \
		"$(for n in RTC_RUDR_MASK RTC_WUDR_MASK_REV RTC_AUDR_MASK_REV MODEL24_MASK HOUR_PM_MASK ALARM_ENABLE_MASK RTCA0E; do printf '%s\n' "$r" | awk -v n="$n" '$1 == "#define" && $2 == n { $1 = ""; $2 = ""; sub(/^ +/, ""); print tolower($0); exit }'; done | paste -sd' ')"
	egal "B8 décalages : RUDR 0, WUDR 1, AUDR 4, MODEL24 1, HOUR_PM 6, ALARM_ENABLE 7" "0 1 4 1 6 7" \
		"$(for n in RTC_RUDR_SHIFT RTC_WUDR_SHIFT_REV RTC_AUDR_SHIFT_REV MODEL24_SHIFT HOUR_PM_SHIFT ALARM_ENABLE_SHIFT; do d "$r" $n; done | paste -sd' ')"
	egal "B9 s2mps19-regulator.h : INTSRC 0x01, INTSRC_MASK 0x02, IRQSRC_PMIC (1 << 0)" "0x01 0x02 (1" \
		"$(d "$g" S2MPS19_PMIC_REG_INTSRC) $(d "$g" S2MPS19_PMIC_REG_INTSRC_MASK) $(d "$g" S2MPS19_IRQSRC_PMIC)"
	egal "B10 s2mps19-regulator.h : INT1 0x00, INT2 0x01, INT7 0x06, INT2M 0x08, STATUS2 0x0f" "0x00 0x01 0x06 0x08 0x0f" \
		"$(for n in INT1 INT2 INT7 INT2M STATUS2; do d "$g" S2MPS19_PMIC_REG_$n; done | paste -sd' ')"
	vrai "B11 s2mps19_irq.c : RTCA0 = INT2 bit 2" bash -c 'printf "%s\n" "$1" | grep -qE "DECLARE_IRQ\(S2MPS19_PMIC_IRQ_RTCA0_INT2,[[:space:]]+S2MPS19_PMIC_INT2, 1 << 2\)"' _ "$q"
	vrai "B12 s2mps19_irq.c : INTSRC lu sur le bloc du haut, puis INT1..INT7 ; niveau bas, un coup" \
		bash -c 'printf "%s\n" "$1" | grep -q "s2mps19_read_reg(s2mps19->i2c,$" && printf "%s\n" "$1" | grep -q "S2MPS19_PMIC_REG_INTSRC, &irq_src);" && printf "%s\n" "$1" | grep -q "IRQF_TRIGGER_LOW | IRQF_ONESHOT,"' _ "$q"
	egal "B13 s2mps19_core.c : types top 0, PMIC 1, RTC 2" "0x00 0x01 0x02" \
		"$(for n in I2C_ADDR_TOP I2C_ADDR_PMIC I2C_ADDR_RTC; do printf '%s\n' "$o" | awk -v n="$n" '$1 == "#define" && $2 == n { print tolower($3); exit }'; done | paste -sd' ')"
	vrai "B14 rtc-s2mps19.c : alarm_check vrai, use_alarm_workaround faux (S2MPS19)" \
		bash -c 'printf "%s\n" "$1" | grep -q "info->alarm_check = true;" && printf "%s\n" "$1" | grep -q "info->use_alarm_workaround = false;"' _ "$v"
	vrai "B15 rtc-s2mps19.c : interruption RTCA0, réveil" \
		bash -c 'printf "%s\n" "$1" | grep -q "info->irq = irq_base + S2MPS19_PMIC_IRQ_RTCA0_INT2;" && printf "%s\n" "$1" | grep -q "device_init_wakeup(&pdev->dev, true);"' _ "$v"
else SAUTE "B6-B15 SAM illisible ($SAM)"; fi
egal "B16 constantes ACPM = zacpm-b1lte.sh" \
	"SRAM=0x02039000 MBOX=0x15900000 INITDATA=0x7000 INTGR0=0x08 INTCR1=0x20 INTSR1=0x28 MFD_CHANNEL=2 SPEEDY=0 TYPE_RTC=2" \
	"$(for n in SRAM MBOX INITDATA INTGR0 INTCR1 INTSR1 MFD_CHANNEL SPEEDY TYPE_RTC; do grep -oE "(^| )$n=(\\\$\(\()?[0-9a-fx]+" "$ZA" | head -1 | sed 's/^ //; s/\$((//'; done | paste -sd' ')"
egal "B17 zrtc : mêmes constantes" "0x02039000u 0x15900000u 0x7000u 0x08 0x20 0x28 2 0" \
	"$(for n in SRAM_BASE MBOX_BASE INITDATA INTGR0 INTCR1 INTSR1 CHANNEL SPEEDY; do awk -v n="ZR_$n" '$1 == "#define" && $2 == n { print $3 }' "$C"; done | paste -sd' ')"

# C : simulation
F=$T/fake
mkdir -p "$F/linux/pinctrl"
cat > "$F/fake.h" <<'EOF'
#pragma once
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdarg.h>
#include <errno.h>
typedef uint8_t u8; typedef uint32_t u32; typedef int64_t time64_t; typedef int64_t s64;
#define __iomem
#define BIT(n) (1u << (n))
#define __fls(x) (31 - __builtin_clz((unsigned)(x)))
#undef abs
#define abs(x) ({ __typeof__(x) _x = (x); _x < 0 ? -_x : _x; })
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define IS_ERR(p) ((uintptr_t)(p) >= (uintptr_t)-4095)
#define IS_ERR_OR_NULL(p) (!(p) || IS_ERR(p))
#define PTR_ERR(p) ((long)(intptr_t)(p))
#define GFP_KERNEL 0
#define HZ 100
#define time_after(a, b) ((long)((b) - (a)) < 0)
extern unsigned long jiffies;
extern char LOG[1 << 20];
static inline void journal(const char *n, const char *f, ...)
{ char b[512]; va_list a; va_start(a, f); vsnprintf(b, sizeof(b), f, a); va_end(a);
  size_t l = strlen(LOG); snprintf(LOG + l, sizeof(LOG) - l, "%s: %s", n, b); }
#define dev_dbg(d, f, ...) do { } while (0)
#define dev_info(d, f, ...) journal("info", f, ##__VA_ARGS__)
#define dev_warn(d, f, ...) journal("warn", f, ##__VA_ARGS__)
#define dev_err(d, f, ...) journal("err", f, ##__VA_ARGS__)
#define module_param(n, t, p)
#define module_param_named(n, v, t, p)
#define WRITE_ONCE(x, v) ((x) = (v))
#define smp_mb() do { } while (0)
#define MODULE_PARM_DESC(n, d)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(d)
#define MODULE_LICENSE(l)
#define module_platform_driver(d) void *d##_ref = &d
struct mutex { int n; };
#define mutex_init(m) ((m)->n = 0)
#define mutex_lock(m) ((m)->n++)
#define mutex_unlock(m) ((m)->n--)
extern int nb_dort;
static inline void usleep_range(unsigned long a, unsigned long b) { (void)a; (void)b; nb_dort++; }
static inline void msleep(unsigned int m) { (void)m; nb_dort++; }
/* io : fausse SRAM et fausse mailbox */
extern uint8_t SRAM[0x30000], MBOX[0x1000];
extern int nb_io, nb_ioremap;
void apm(void);
static inline u32 readl(const void *p) { nb_io++; return *(const u32 *)p; }
static inline void writel(u32 v, void *p)
{ nb_io++; *(u32 *)p = v;
  if ((uint8_t *)p == MBOX + 0x08) apm();
  if ((uint8_t *)p == MBOX + 0x20) *(u32 *)(MBOX + 0x28) &= ~v; }
struct device_node { int x; };
struct device { void *drvdata; struct device_node *of_node; bool reveil; };
struct platform_device { struct device dev; };
struct resource { unsigned long start, end; };
#define IORESOURCE_MEM 0x200
static inline unsigned long resource_size(const struct resource *r) { return r->end - r->start + 1; }
extern struct resource RS, RM;
static inline struct resource *platform_get_resource_byname(struct platform_device *p, int t, const char *n)
{ (void)p; (void)t; return !strcmp(n, "sram") ? &RS : !strcmp(n, "mbox") ? &RM : NULL; }
static inline void *devm_ioremap(struct device *d, unsigned long a, unsigned long s)
{ (void)d; (void)s; nb_ioremap++; return a == 0x0203c000 ? (void *)(SRAM + 0x3000) : a == 0x15900000 ? (void *)MBOX : NULL; }
static inline void *devm_kzalloc(struct device *d, size_t s, int g) { (void)d; (void)g; return calloc(1, s); }
static inline void *dev_get_drvdata(struct device *d) { return d->drvdata; }
static inline void platform_set_drvdata(struct platform_device *p, void *v) { p->dev.drvdata = v; }
static inline void *platform_get_drvdata(struct platform_device *p) { return p->dev.drvdata; }
extern u32 PROP[3];
static inline int of_property_read_u32(struct device_node *n, const char *p, u32 *v)
{ (void)n; *v = !strcmp(p, "ztos,acpm-channel") ? PROP[0] : !strcmp(p, "ztos,speedy-channel") ? PROP[1] : PROP[2]; return 0; }
static inline int devm_add_action_or_reset(struct device *d, void (*f)(void *), void *x) { (void)d; (void)f; (void)x; return 0; }
struct path { void *dentry, *mnt; };
#define LOOKUP_DIRECTORY 1
extern int verrou, kern_path_ret;
static inline int kern_path(const char *n, int f, struct path *p) { (void)n; (void)f; (void)p; return kern_path_ret; }
static inline int vfs_path_lookup(void *d, void *m, const char *n, int f, struct path *p) { (void)d; (void)m; (void)n; (void)f; (void)p; return verrou ? 0 : -ENOENT; }
static inline void path_put(const struct path *p) { (void)p; }
/* irq */
typedef int irqreturn_t;
#define IRQ_HANDLED 1
#define IRQF_ONESHOT 0x2000
#define IRQF_NO_AUTOEN 0x80000
extern int irq_en, irq_req, irq_wake;
extern irqreturn_t (*irq_fn)(int, void *); extern void *irq_data;
static inline int platform_get_irq(struct platform_device *p, int i) { (void)p; (void)i; return 42; }
static inline int devm_request_threaded_irq(struct device *d, int irq, void *h, irqreturn_t (*t)(int, void *), unsigned long f, const char *n, void *x)
{ (void)d; (void)irq; (void)h; (void)n; irq_req++; irq_fn = t; irq_data = x; if (!(f & IRQF_NO_AUTOEN)) irq_en++; return 0; }
static inline void enable_irq(int i) { (void)i; irq_en++; }
static inline void disable_irq_nosync(int i) { (void)i; irq_en--; }
static inline int enable_irq_wake(int i) { (void)i; irq_wake++; return 0; }
static inline int disable_irq_wake(int i) { (void)i; irq_wake--; return 0; }
/* pinctrl */
struct pinctrl { int x; }; struct pinctrl_state { int x; };
extern int nb_pinctrl;
static inline struct pinctrl *devm_pinctrl_get(struct device *d) { static struct pinctrl p; (void)d; return &p; }
static inline struct pinctrl_state *pinctrl_lookup_state(struct pinctrl *p, const char *n) { static struct pinctrl_state s; (void)p; return !strcmp(n, "zrtc-irq") ? &s : (struct pinctrl_state *)(intptr_t)-19; }
static inline int pinctrl_select_state(struct pinctrl *p, struct pinctrl_state *s) { (void)p; (void)s; nb_pinctrl++; return 0; }
/* rtc */
struct rtc_time { int tm_sec, tm_min, tm_hour, tm_mday, tm_mon, tm_year, tm_wday, tm_yday, tm_isdst; };
struct rtc_wkalrm { unsigned char enabled, pending; struct rtc_time time; };
struct rtc_class_ops {
	int (*read_time)(struct device *, struct rtc_time *);
	int (*set_time)(struct device *, struct rtc_time *);
	int (*read_alarm)(struct device *, struct rtc_wkalrm *);
	int (*set_alarm)(struct device *, struct rtc_wkalrm *);
	int (*alarm_irq_enable)(struct device *, unsigned int);
};
struct rtc_device { const struct rtc_class_ops *ops; time64_t range_min, range_max; unsigned long features[1]; };
#define RTC_FEATURE_ALARM 0
#define RTC_FEATURE_UPDATE_INTERRUPT 4
#define RTC_TIMESTAMP_BEGIN_2000 946684800LL
#define RTC_TIMESTAMP_END_2099 4102444799LL
#define RTC_IRQF 0x80
#define RTC_AF 0x20
static inline void clear_bit(int n, unsigned long *a) { *a &= ~(1UL << n); }
extern struct rtc_device *g_rtc; extern int nb_update_irq, nb_wakeup_ev;
static inline struct rtc_device *devm_rtc_allocate_device(struct device *d)
{ (void)d; struct rtc_device *r = calloc(1, sizeof(*r)); r->features[0] = 1UL << RTC_FEATURE_ALARM | 1UL << RTC_FEATURE_UPDATE_INTERRUPT; return r; }
static inline int devm_rtc_register_device(struct rtc_device *r) { g_rtc = r; return 0; }
static inline void rtc_update_irq(struct rtc_device *r, unsigned long n, unsigned long e) { (void)r; (void)n; if (e == (RTC_IRQF | RTC_AF)) nb_update_irq++; }
static inline long long jours(long long y, unsigned m, unsigned d)
{ y -= m <= 2; long long e = (y >= 0 ? y : y - 399) / 400; unsigned yoe = (unsigned)(y - e * 400);
  unsigned doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1; unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return e * 146097 + (long long)doe - 719468; }
static inline time64_t rtc_tm_to_time64(const struct rtc_time *t)
{ return jours(t->tm_year + 1900, t->tm_mon + 1, t->tm_mday) * 86400 + t->tm_hour * 3600 + t->tm_min * 60 + t->tm_sec; }
static inline void rtc_time64_to_tm(time64_t s, struct rtc_time *t)
{ long long z = s / 86400, r = s % 86400; if (r < 0) { r += 86400; z--; }
  t->tm_hour = r / 3600; t->tm_min = r / 60 % 60; t->tm_sec = r % 60; t->tm_wday = (int)((z % 7 + 11) % 7);
  z += 719468; long long e = (z >= 0 ? z : z - 146096) / 146097; unsigned doe = (unsigned)(z - e * 146097);
  unsigned yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365; long long y = yoe + e * 400;
  unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153;
  t->tm_mday = doy - (153 * mp + 2) / 5 + 1; t->tm_mon = (mp < 10 ? mp + 3 : mp - 9) - 1; y += t->tm_mon <= 1;
  t->tm_year = (int)(y - 1900); t->tm_yday = 0; t->tm_isdst = 0; }
static inline int rtc_valid_tm(struct rtc_time *t)
{ static const int j[] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }; int y = t->tm_year + 1900;
  int n = t->tm_mon >= 0 && t->tm_mon < 12 ? j[t->tm_mon] + (t->tm_mon == 1 && ((y % 4 == 0 && y % 100) || y % 400 == 0)) : 0;
  return (t->tm_year < 70 || t->tm_mon < 0 || t->tm_mon > 11 || t->tm_mday < 1 || t->tm_mday > n ||
	  t->tm_hour < 0 || t->tm_hour > 23 || t->tm_min < 0 || t->tm_min > 59 || t->tm_sec < 0 || t->tm_sec > 59) ? -EINVAL : 0; }
extern time64_t maintenant;
static inline time64_t ktime_get_real_seconds(void) { return maintenant; }
static long maintenant_ns;
#define NSEC_PER_SEC 1000000000L
#define NSEC_PER_MSEC 1000000L
static inline unsigned long long ktime_get_real_ns(void) { return (unsigned long long)maintenant * NSEC_PER_SEC + maintenant_ns; }
static inline int device_init_wakeup(struct device *d, bool e) { d->reveil = e; return 0; }
static inline bool device_may_wakeup(struct device *d) { return d->reveil; }
static inline void pm_wakeup_event(struct device *d, unsigned int m) { (void)d; (void)m; nb_wakeup_ev++; }
/* travail différé */
struct work_struct { void (*fn)(struct work_struct *); };
struct delayed_work { struct work_struct work; unsigned long delai; int planifie; };
#define INIT_DELAYED_WORK(d, f) do { (d)->work.fn = (f); (d)->planifie = 0; } while (0)
static inline bool schedule_delayed_work(struct delayed_work *d, unsigned long j) { d->planifie = 1; d->delai = j; return true; }
#define system_wq NULL
static inline bool mod_delayed_work(void *q, struct delayed_work *d, unsigned long j) { (void)q; d->planifie++; d->delai = j; return true; }
static inline bool cancel_delayed_work_sync(struct delayed_work *d) { d->planifie = 0; return true; }
#define to_delayed_work(w) container_of(w, struct delayed_work, work)
#define msecs_to_jiffies(m) ((unsigned long)(m))
struct dev_pm_ops { int (*s)(struct device *); int (*r)(struct device *); };
#define DEFINE_SIMPLE_DEV_PM_OPS(n, a, b) const struct dev_pm_ops n = { a, b }
#define pm_sleep_ptr(x) (x)
struct of_device_id { const char *compatible; };
struct platform_driver {
	struct { const char *name; const struct of_device_id *of_match_table; const struct dev_pm_ops *pm; } driver;
	int (*probe)(struct platform_device *); void (*remove)(struct platform_device *); void (*shutdown)(struct platform_device *);
};
EOF
for h in delay interrupt io module mutex namei of platform_device pm_wakeup rtc string timekeeping workqueue pinctrl/consumer; do
	echo '#include "'"$(case $h in */*) echo ../../fake.h ;; *) echo ../fake.h ;; esac)"'"' > "$F/linux/$h.h"
done
cat > "$T/sim.c" <<'EOF'
#include "zrtc-b1lte.c"
uint8_t SRAM[0x30000], MBOX[0x1000];
int nb_io, nb_ioremap, nb_dort, verrou, kern_path_ret, irq_en, irq_req, irq_wake, nb_pinctrl, nb_update_irq, nb_wakeup_ev;
irqreturn_t (*irq_fn)(int, void *); void *irq_data;
struct rtc_device *g_rtc; unsigned long jiffies; time64_t maintenant; char LOG[1 << 20];
struct resource RS, RM; u32 PROP[3];
/* faux S2MPS19 */
u8 P[3][0x20]; time64_t compteur; u8 alarme[7]; int alarme_ok, muette, nb_ecr, nb_lect_int, seq_hors;
struct { int t, r; u8 v, m; } ECR[256];
#define S(o) (*(u32 *)(SRAM + (o)))
static void pmic_init(void)
{ struct rtc_time tm; memset(P, 0, sizeof(P)); P[2][0] = 0x02; P[2][1] = 0x93; P[2][3] = 0xf0;
  rtc_time64_to_tm(compteur, &tm); zr_code(&tm, &P[2][5]); memset(&P[1][0x07], 0xff, 7); P[0][2] = 0xff; alarme_ok = 0; }
static u8 pmic(int f, int t, int r, u8 v, u8 m)
{ struct rtc_time tm; int i; u8 x;
  if (f == 0) { if (t == 0 && r == 1) { P[0][1] = 0; for (i = 0; i < 7; i++) if (P[1][i] & ~P[1][7 + i]) P[0][1] = 1; }
    x = P[t][r]; if (t == 1 && r <= 6) { P[1][r] = 0; nb_lect_int++; } return x; }
  if (nb_ecr < 256) { ECR[nb_ecr].t = t; ECR[nb_ecr].r = r; ECR[nb_ecr].v = v; ECR[nb_ecr].m = m; } nb_ecr++;
  P[t][r] = (P[t][r] & ~m) | (v & m);
  if (t == 2 && r == 2) { if (P[2][2] & 1) { rtc_time64_to_tm(compteur, &tm); zr_code(&tm, &P[2][5]); }
    if ((P[2][2] & 2) && !zr_decode(&P[2][5], &tm)) compteur = rtc_tm_to_time64(&tm);
    if (P[2][2] & 0x10) { memcpy(alarme, &P[2][0x0c], 7); alarme_ok = 1; } P[2][2] &= ~0x13; }
  return 0; }
void apm(void)
{ u32 txr = S(0x9000), txf = S(0x9004), rxf, w0, w1, b; u8 v;
  if (muette) return;
  while (txr != txf) { b = 0xa000 + 16 * txr; w0 = S(b); w1 = S(b + 4);
    if (((w0 >> 16) & 0x3f) < 48) seq_hors++;
    v = pmic(w1 & 0xff, (w0 >> 8) & 0xf, w0 & 0xff, (w1 >> 8) & 0xff, (w1 >> 16) & 0xff);
    rxf = S(0x900c); S(0xb000 + 16 * rxf) = w0; S(0xb000 + 16 * rxf + 4) = (u32)v << 8 | (w1 & 0xff);
    S(0x900c) = (rxf + 1) % 8; txr = (txr + 1) % 8; S(0x9000) = txr; *(u32 *)(MBOX + 0x28) |= 4; } }
static void apm_init(void)
{ memset(SRAM, 0, sizeof(SRAM)); memset(MBOX, 0, sizeof(MBOX));
  S(0x7000 + 8) = 0x8000; S(0x7000 + 24) = 3; S(0x8000) = 0; S(0x8000 + 72) = 2;
  u32 b = 0x8000 + 72; S(b + 16) = 0x9000; S(b + 20) = 0x9004; S(b + 24) = 0xa000; S(b + 40) = 0x9008;
  S(b + 44) = 0x900c; S(b + 48) = 0xb000; S(b + 52) = 8; S(b + 56) = 16; }
static struct platform_device PD; static struct zr *Z; static int ok, ko;
#define V(n, c) do { if (c) { printf("OK  %s\n", n); ok++; } else { printf("KO  %s\n", n); ko++; puts(LOG); } } while (0)
static int sonde(const char *m)
{ LOG[0] = 0; nb_io = nb_ioremap = nb_dort = irq_en = irq_req = nb_pinctrl = nb_update_irq = nb_ecr = nb_lect_int = seq_hors = 0;
  g_rtc = NULL; memset(&PD, 0, sizeof(PD)); mode = (char *)m; apm_init(); pmic_init();
  int r = zr_drv.probe(&PD); Z = PD.dev.drvdata; return r; }
static int dans(const char *s) { return strstr(LOG, s) != NULL; }
static int ecr_est(int i, int t, int r, int v, int m) { return i < nb_ecr && ECR[i].t == t && ECR[i].r == r && ECR[i].v == v && ECR[i].m == m; }
static struct rtc_wkalrm alarme_a(time64_t t, int en) { struct rtc_wkalrm a; memset(&a, 0, sizeof(a)); rtc_time64_to_tm(t, &a.time); a.enabled = en; return a; }
int main(void)
{ struct rtc_time tm; struct rtc_wkalrm a; time64_t t0; int i, r, n0;
  RS.start = 0x0203c000; RS.end = 0x0203c000 + 0x2d000 - 1; RM.start = 0x15900000; RM.end = 0x15900fff;
  PROP[0] = 2; PROP[1] = 0; PROP[2] = 0x7000; maintenant = compteur = 1796600000; /* 2026-12-06 */
  /* C1 dry */
  r = sonde("dry");
  V("C1a dry : sonde, aucun accès (ni ioremap, ni io, ni APM)", r == 0 && nb_io == 0 && nb_ioremap == 0 && nb_ecr == 0 && g_rtc);
  V("C1b dry : alarme et réveil annoncés, pas d'interruption demandée", (g_rtc->features[0] & 1) && PD.dev.reveil && irq_req == 0);
  maintenant += 100; r = zr_read_time(&PD.dev, &tm);
  V("C1c dry : heure = heure du système", r == 0 && rtc_tm_to_time64(&tm) == maintenant);
  r = zr_set_time(&PD.dev, &tm); i = zr_set_time(&PD.dev, &tm);
  V("C1d dry : set_time refusé (ecrire_heure=0), dit une fois", r == -ENODEV && i == -ENODEV && strstr(LOG, "set_time refused") == strrchr(LOG, 's') - 0 + 0 ? 1 : dans("set_time refused"));
  maintenant_ns = 250000000; a = alarme_a(maintenant + 15, 1); r = zr_set_alarm(&PD.dev, &a); maintenant_ns = 0;
  V("C1e dry : alarme simulée, travail à la seconde juste (+14,75 s), masques simulés ouverts", r == 0 && Z->sim_a0_ok && Z->sim_travail.planifie && Z->sim_travail.delai == 14750 &&
    !(Z->sim_pm[8] & 4) && !(Z->sim_top[2] & 1) && Z->irq_on && nb_io == 0 && nb_ecr == 0);
  maintenant += 15; Z->sim_travail.work.fn(&Z->sim_travail.work);
  V("C1f dry : alarme reçue, rtc_update_irq, réveil", nb_update_irq == 1 && nb_wakeup_ev == 1 && dans("alarm 0 received (simulation)"));
  V("C1g dry : après l'alarme, désarmée, masques simulés remis (0xff, 0xff)", !Z->armee && !Z->irq_on && Z->sim_pm[8] == 0xff && Z->sim_top[2] == 0xff && !(Z->sim_rtc[0x0c] & 0x80));
  V("C1h dry : toujours aucun accès matériel", nb_io == 0 && nb_ecr == 0);
  /* C2 read : heure figée (2026-12-04 01:17:35) différente du compteur */
  r = sonde("read");
  V("C2a read : sonde, lectures seulement, aucune écriture PMIC", r == 0 && nb_io > 0 && nb_ecr == 0 && nb_lect_int == 0);
  t0 = 1796433455; rtc_time64_to_tm(t0, &tm); zr_code(&tm, &P[2][5]); LOG[0] = 0;
  r = zr_read_time(&PD.dev, &tm);
  V("C2b read : heure figée, sans RUDR", r == 0 && rtc_tm_to_time64(&tm) == t0 && nb_ecr == 0);
  V("C2c read : pas d'alarme (fonction retirée), set_alarm et set_time refusés sans accès",
    !(g_rtc->features[0] & 1) && !PD.dev.reveil && (a = alarme_a(maintenant + 30, 1), zr_set_alarm(&PD.dev, &a)) == -EPERM &&
    zr_set_time(&PD.dev, &tm) == -ENODEV && nb_ecr == 0);
  V("C2d read : numéros de séquence 48 à 63", seq_hors == 0);
  /* C3 rudr */
  r = sonde("rudr"); n0 = nb_ecr;
  V("C3a rudr : sonde ; ses seules écritures sont RUDR", r == 0 && n0 >= 1 && ecr_est(0, 2, 2, 1, 1));
  compteur += 500; r = zr_read_time(&PD.dev, &tm);
  V("C3b rudr : heure du compteur, une écriture RUDR de plus", r == 0 && rtc_tm_to_time64(&tm) == compteur && nb_ecr == n0 + 1 && ecr_est(n0, 2, 2, 1, 1));
  for (i = 0, r = 1; i < nb_ecr && i < 256; i++) r &= ecr_est(i, 2, 2, 1, 1);
  V("C3c rudr : rien d'autre que RUDR", r);
  a = alarme_a(maintenant + 30, 1);
  V("C3d rudr : set_alarm et set_time refusés", zr_set_alarm(&PD.dev, &a) == -EPERM && zr_set_time(&PD.dev, &tm) == -ENODEV);
  ecrire_heure = 1; n0 = nb_ecr; rtc_time64_to_tm(maintenant, &tm); r = zr_set_time(&PD.dev, &tm);
  { u8 d[7]; zr_code(&tm, d); int k = r == 0;
    for (i = 0; i < 7; i++) k &= ecr_est(n0 + i, 2, 5 + i, d[i], 0xff);
    V("C3e rudr + ecrire_heure=1 : SEC..YEAR puis WUDR, relue", k && ecr_est(n0 + 7, 2, 2, 2, 2) && compteur == maintenant); }
  rtc_time64_to_tm(1704067200, &tm); /* 2024 */
  n0 = nb_ecr;
  V("C3f ecrire_heure=1 : année hors de 2026-2099 refusée sans écriture, -ENODEV (pas de nouvel essai chaque seconde)", zr_set_time(&PD.dev, &tm) == -ENODEV && nb_ecr == n0 && dans("outside 2026-2099"));
  /* garde de la 0.6 : RTC_SYSTOHC réessaie chaque seconde après une erreur */
  rtc_time64_to_tm(maintenant, &tm);
  V("C3g une seule ligne par écriture de l'heure", dans("time written: ") && !dans("written: type 2 reg 0x05"));
  muette = 1; r = zr_set_time(&PD.dev, &tm); i = zr_set_time(&PD.dev, &tm); muette = 0;
  V("C3h APM muette : deux échecs comptés, l'erreur est rendue", r == -ETIMEDOUT && i == -ETIMEDOUT && Z->heure_echecs == 2 && dans("failure 2 of 3"));
  apm_init(); r = zr_canal(Z); n0 = nb_ecr; i = zr_set_time(&PD.dev, &tm);
  V("C3i un succès remet le compte à 0", r == 0 && i == 0 && Z->heure_echecs == 0 && nb_ecr == n0 + 9);
  muette = 1; for (i = 0; i < 3; i++) r = zr_set_time(&PD.dev, &tm); muette = 0;
  apm_init(); zr_canal(Z); n0 = nb_ecr; LOG[0] = 0; r = zr_set_time(&PD.dev, &tm); i = zr_set_time(&PD.dev, &tm);
  V("C3j trois échecs de suite : plus d'écriture jusqu'au redémarrage, -ENODEV, dit une fois, aucun accès", r == -ENODEV && i == -ENODEV && nb_ecr == n0 &&
    dans("THE TIME IS NO LONGER WRITTEN") && strstr(strstr(LOG, "NO LONGER WRITTEN") + 1, "NO LONGER WRITTEN") == NULL);
  V("C3k la lecture de l'heure marche toujours", zr_read_time(&PD.dev, &tm) == 0);
  ecrire_heure = 0;
  /* C4 alarme */
  r = sonde("alarme");
  V("C4a alarme : sonde, broche zrtc-irq, interruption demandée éteinte", r == 0 && nb_pinctrl == 1 && irq_req == 1 && irq_en == 0 && PD.dev.reveil);
  n0 = nb_ecr; a = alarme_a(maintenant + 30, 1); r = zr_set_alarm(&PD.dev, &a);
  { u8 d[7]; zr_code(&a.time, d); int k = r == 0, j = n0;
    for (i = 0; i < 7; i++) k &= ecr_est(j++, 2, 0x0c + i, d[i], 0xff);
    k &= ecr_est(j++, 2, 2, 0x10, 0x10);
    for (i = 0; i < 7; i++) k &= ecr_est(j++, 2, 0x0c + i, d[i] | 0x80, 0xff);
    k &= ecr_est(j++, 2, 2, 0x10, 0x10) && ecr_est(j++, 2, 2, 1, 1) && ecr_est(j++, 1, 8, 0, 4) && ecr_est(j++, 0, 2, 0, 1) && j == nb_ecr;
    V("C4b alarme : A0 sans bit 7, AUDR, A0 avec, AUDR, RUDR, INT2M.2, INTSRC_MASK.0 ; rien d'autre", k); }
  V("C4c alarme : PMIC armé, masques ouverts, interruption allumée", alarme_ok && !(P[1][8] & 4) && !(P[0][2] & 1) && P[1][8] == 0xfb && P[0][2] == 0xfe && irq_en == 1);
  compteur += 30; P[1][1] |= 4; P[1][0x0f] |= 4; n0 = nb_ecr; LOG[0] = 0;
  irq_fn(42, irq_data);
  V("C4d alarme : interruption, INTSRC puis INT1..INT7 lus, rtc_update_irq", nb_update_irq == 1 && nb_lect_int == 7 && P[1][1] == 0 && dans("alarm 0 received"));
  { int k = ecr_est(n0, 2, 2, 1, 1) && ecr_est(n0 + 1, 1, 8, 4, 4) && ecr_est(n0 + 2, 0, 2, 1, 1) && ecr_est(n0 + 10, 2, 2, 0x10, 0x10) && nb_ecr == n0 + 11 && !(P[2][0x0c] & 0x80);
    V("C4e alarme : masques remis comme trouvés, alarme désarmée, interruption éteinte", k && P[1][8] == 0xff && P[0][2] == 0xff && irq_en == 0 && !Z->armee); }
  n0 = nb_ecr; r = zr_alarm_irq_enable(&PD.dev, 0);
  V("C4f alarme : alarm_irq_enable(0) du cœur ensuite : aucune écriture de plus", r == 0 && nb_ecr == n0);
  V("C4g alarme : numéros de séquence 48 à 63", seq_hors == 0);
  /* C4h drapeau ancien */
  a = alarme_a(compteur + 60, 1); zr_set_alarm(&PD.dev, &a); P[1][1] |= 4; i = nb_update_irq; LOG[0] = 0; irq_fn(42, irq_data);
  V("C4h RTCA0 avant l'heure : ignoré", nb_update_irq == i && dans("ignored") && Z->armee);
  /* C4i tempête : INT1 (touche) sans RTCA0, masques ouverts par l'alarme */
  P[1][7] = 0xfe; LOG[0] = 0;
  for (i = 0; i < 11; i++) { P[1][0] |= 1; irq_fn(42, irq_data); }
  V("C4i tempête : coupée au 11e coup, masques remis", dans("STORM") && irq_en == 0 && P[1][8] == 0xff && P[0][2] == 0xff);
  /* C4j retrait avec alarme armée */
  P[1][7] = 0xff; a = alarme_a(compteur + 60, 1); zr_set_alarm(&PD.dev, &a); zr_drv.remove(&PD);
  V("C4j retrait : alarme désarmée, masques remis", !Z->armee && !(P[2][0x0c] & 0x80) && P[1][8] == 0xff && P[0][2] == 0xff && irq_en == 0 && !PD.dev.reveil);
  r = sonde("alarme"); a = alarme_a(compteur + 60, 1); zr_set_alarm(&PD.dev, &a); zr_drv.shutdown(&PD);
  V("C4k arrêt : alarme désarmée, masques remis", !Z->armee && !(P[2][0x0c] & 0x80) && P[1][8] == 0xff && P[0][2] == 0xff);
  a = alarme_a(compteur + 60, 0); n0 = nb_ecr; r = zr_set_alarm(&PD.dev, &a);
  V("C4l alarme non armée (enabled=0) : jamais de bit 7", r == 0 && !(P[2][0x0c] & 0x80) && !Z->armee && irq_en == 0);
  /* C5 RTC perdue */
  for (i = 0; i < 3; i++) { const char *m = i == 0 ? "read" : i == 1 ? "rudr" : "alarme";
    LOG[0] = 0; nb_ecr = 0; mode = (char *)m; apm_init(); pmic_init(); P[2][0] = 0; memset(&PD, 0, sizeof(PD));
    r = zr_drv.probe(&PD);
    V(i == 0 ? "C5a RTC perdue (CTRL 0) en read : refus, rien écrit" : i == 1 ? "C5b en rudr : refus, rien écrit" : "C5c en alarme : refus, rien écrit",
      r == -ENODEV && nb_ecr == 0 && dans("RTC LOST")); }
  apm_init(); pmic_init(); P[2][3] = 0x00; LOG[0] = 0; nb_ecr = 0; memset(&PD, 0, sizeof(PD)); mode = "rudr";
  V("C5d CAPSEL sans ses bits 7:4 : refus, rien écrit", zr_drv.probe(&PD) == -ENODEV && nb_ecr == 0);
  /* C6 verrou de zacpm-b1lte */
  verrou = 1; r = sonde("rudr");
  V("C6a verrou pris : sonde abandonnée après 5 s (50 attentes), aucun accès", r == -EBUSY && nb_io == 0 && nb_dort == 50 && dans("held for 5 s"));
  verrou = 0; r = sonde("rudr"); verrou = 1; i = nb_ecr; r = zr_read_time(&PD.dev, &tm); verrou = 0;
  V("C6b verrou pris pendant l'usage : lecture refusée, aucun accès", r == -EBUSY && nb_ecr == i);
  /* 0.6, revue du shell 13 (défaut 1) : la marque « occupe » est rendue
   * à la fin de chaque opération, et pas posée quand on recule */
  V("C6d occupe rendu après un refus (verrou tenu 5 s)", !zr_occupe);
  r = zr_read_time(&PD.dev, &tm);
  V("C6e occupe rendu après une lecture réussie", r == 0 && !zr_occupe);
  kern_path_ret = -ENOENT; r = sonde("read"); kern_path_ret = 0;
  V("C6c /run introuvable : refus (le verrou ne serait pas respecté)", r == -ENOENT);
  /* C7 APM muette */
  muette = 1; r = sonde("read"); muette = 0;
  V("C7 APM muette : -ETIMEDOUT, rien d'enregistré", r == -ETIMEDOUT && !g_rtc && dans("no answer"));
  /* C8 liste blanche */
  r = sonde("alarme"); { static const int L[][5] = {
    { 2, 2, 0x00, 0x02, 0xff }, { 2, 2, 0x01, 0x00, 0xff }, { 2, 2, 0x03, 0xf0, 0xff }, { 2, 2, 0x04, 0, 0xff },
    { 2, 2, 0x13, 0, 0xff }, { 2, 2, 0x1a, 0, 0xff }, { 2, 2, 0x02, 0x04, 0x04 }, { 2, 2, 0x02, 0x13, 0x13 }, { 2, 2, 0x02, 0x01, 0xff },
    { 2, 2, 0x05, 0x01, 0x7f }, { 2, 1, 0x07, 0, 0x01 }, { 2, 1, 0x08, 0, 0xff }, { 2, 1, 0x08, 0x08, 0x04 }, { 2, 0, 0x02, 0, 0xff },
    { 2, 0, 0x01, 0, 0xff }, { 2, 1, 0x58, 0x80, 0xc0 }, { 0, 2, 0x13, 0, 0 }, { 0, 2, 0x1a, 0, 0 }, { 0, 1, 0x58, 0, 0 },
    { 0, 1, 0x10, 0, 0 }, { 0, 0, 0x03, 0, 0 }, { 1, 2, 0x02, 0, 0 } };
    int k = 1; n0 = nb_ecr; i = nb_io;
    for (unsigned j = 0; j < sizeof(L) / sizeof(L[0]); j++) k &= zr_xfer(Z, L[j][0], L[j][1], L[j][2], L[j][3], L[j][4], NULL) == -EPERM;
    V("C8a liste blanche : 22 accès interdits refusés, aucun accès", k && nb_ecr == n0 && nb_io == i); }
  r = sonde("read"); i = nb_io; LOG[0] = 0;
  V("C8b mode read : INT1 (effacé à la lecture) et INT2M refusés, sans accès",
    zr_xfer(Z, 0, 1, 0x00, 0, 0, NULL) == -EPERM && zr_xfer(Z, 2, 1, 0x08, 0, 4, NULL) == -EPERM && nb_io == i && dans("would write"));
  /* C9 codage */
  { u8 d[7]; memset(&tm, 0, sizeof(tm)); tm.tm_year = 119; tm.tm_mday = 1; tm.tm_hour = 12; zr_code(&tm, d);
    V("C9a heure d'initialisation du DT (2019-01-01 12:00, mardi) : 00 00 4c 04 01 01 13",
      d[0] == 0 && d[1] == 0 && d[2] == 0x4c && d[3] == 0x04 && d[4] == 1 && d[5] == 1 && d[6] == 0x13);
    int k = 1; time64_t e;
    for (e = 1767225600; e < 4102444800LL; e += 86400 * 37 + 3601) { rtc_time64_to_tm(e, &tm); zr_code(&tm, d); struct rtc_time u; k &= !zr_decode(d, &u) && rtc_tm_to_time64(&u) == e; }
    V("C9b aller-retour de 2026 à 2099", k);
    tm.tm_wday = 9; tm.tm_year = 126; zr_code(&tm, d);
    V("C9c jour de la semaine recalculé (un tm_wday faux ne passe pas)", d[3] && !(d[3] & (d[3] - 1)) && d[3] < 0x80);
    d[3] = 0; V("C9d WEEK = 0 : refusé", zr_decode(d, &tm) == -EINVAL); }
  /* C10 DT et ressources */
  RS.start = 0x02039000; r = sonde("read"); RS.start = 0x0203c000;
  V("C10a sram autre que 0x0203c000 : refus, aucun accès", r == -EINVAL && nb_io == 0 && nb_ioremap == 0);
  PROP[0] = 4; r = sonde("dry"); PROP[0] = 2;
  V("C10b canal ACPM autre que 2 : refus", r == -EINVAL);
  r = sonde("on");
  V("C10c mode inconnu (« on ») : refus", r == -EINVAL);
  printf("== %d OK, %d KO (simulation)\n", ok, ko); return ko != 0; }
EOF
if gcc -std=gnu11 -O1 -Wall -Wno-format -Wno-unused-function -I "$F" -I "$(dirname "$C")" -o "$T/sim" "$T/sim.c" > "$T/gcc.txt" 2>&1; then
	OK "C0 le module compile avec gcc contre les faux en-têtes"
	"$T/sim" > "$T/sim.txt" 2>&1; rs=$?
	while read -r l; do case $l in "OK  "*) OK "${l#OK  }" ;; "KO  "*) KO "${l#KO  }" ;; esac; done < "$T/sim.txt"
	[ $rs = 0 ] || { KO "C simulation : code $rs"; grep -v '^OK' "$T/sim.txt" | head -40; }
else KO "C0 compilation de la simulation"; head -30 "$T/gcc.txt"; fi

# A20 (0.6, revue du shell 13, défaut 1) : occupe posé, barrière, PUIS regard
# sur le verrou ; autant de rendus que de prises ; le paramètre lisible
a20=$(sed -n "/^static int zr_verrou(/,/^}/p" "$SRC/kernel/beyond1lte/rtc/zrtc-b1lte.c")
a20o=$(grep -n "WRITE_ONCE(zr_occupe, true);" <<< "$a20" | cut -d: -f1)
a20b=$(grep -n "smp_mb();" <<< "$a20" | cut -d: -f1)
a20v=$(grep -n "vfs_path_lookup" <<< "$a20" | cut -d: -f1)
vrai "A20 occupe posé (et la barrière) AVANT de regarder le verrou ; rendu dans chaque opération" \
	test -n "$a20o" -a -n "$a20b" -a -n "$a20v" -a "${a20o:-0}" -lt "${a20b:-0}" -a "${a20b:-0}" -lt "${a20v:-0}" \
	-a "$(grep -c "zr_verrou(z)" "$SRC/kernel/beyond1lte/rtc/zrtc-b1lte.c")" = "$(grep -c "zr_rend(z);" "$SRC/kernel/beyond1lte/rtc/zrtc-b1lte.c")" \
	-a "$(grep -c "^module_param_named(occupe, zr_occupe, bool, 0444);" "$SRC/kernel/beyond1lte/rtc/zrtc-b1lte.c")" = 1

# D : objet noyau
if [ -f "$OUT_RTC/include/generated/autoconf.h" ] && grep -q '^CONFIG_RTC_CLASS=y' "$OUT_RTC/.config"; then
	mkdir -p "$T/m"; cp "$C" "$SRC/kernel/beyond1lte/rtc/Kbuild" "$T/m/"
	if make -s -C "$LINUX" O="$OUT_RTC" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M="$T/m" W=1 \
		zrtc-b1lte.o > "$T/cc.txt" 2>&1 && [ -f "$T/m/zrtc-b1lte.o" ] && ! grep -q 'warning:' "$T/cc.txt"; then
		OK "D objet compilé sur 7.3.7, W=1, sans avertissement"
	else KO "D compilation"; head -30 "$T/cc.txt"; fi
else SAUTE "D sortie préparée absente ($OUT_RTC)"; fi

# E : DT
sed -n '/^# >>> rtc$/,/^# <<< rtc$/p' "$BB" > "$T/rtc-fn.sh"
if grep -q '^controle_dtb_rtc()' "$T/rtc-fn.sh" && grep -q '^choix_rtc()' "$T/rtc-fn.sh"; then
	# shellcheck disable=SC1091
	. "$T/rtc-fn.sh"
	egal "E1 choix_rtc : vide, 0, 1 root" "0 0 1" "$(choix_rtc '' root) $(choix_rtc 0 rescue2c) $(choix_rtc 1 root)"
	vrai "E2 choix_rtc : 1 hors root et 2 refusés" bash -c '! (. "$1"; choix_rtc 1 rescue2c 2>/dev/null) && ! (. "$1"; choix_rtc 2 root 2>/dev/null)' _ "$T/rtc-fn.sh"
	EX=$LINUX/arch/arm64/boot/dts/exynos
	if [ -d "$EX" ] && [ -d "$LINUX/scripts/dtc/include-prefixes" ]; then
		dtb() {	# dtb NOM [dtsi de la RTC] : un DTB du profil root réduit (keys, et la RTC si donnée)
			local w=$T/dt-$1
			mkdir -p "$w"; cp -r "$EX/." "$w/"
			cp "$SRC/kernel/beyond1lte/exynos9820.dtsi" "$SRC/kernel/beyond1lte/exynos9820-beyond1lte.dts" "$SRC"/kernel/beyond1lte/exynos9820-beyond1lte-*.dtsi "$w/"
			printf '\n#include "exynos9820-beyond1lte-keys.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"
			if [ -n "${2:-}" ]; then cp "$2" "$w/exynos9820-beyond1lte-rtc.dtsi"; printf '#include "exynos9820-beyond1lte-rtc.dtsi"\n' >> "$w/exynos9820-beyond1lte.dts"; fi
			cpp -nostdinc -undef -x assembler-with-cpp -D__DTS__ -I "$w" -I "$LINUX/scripts/dtc/include-prefixes" \
				"$w/exynos9820-beyond1lte.dts" 2>/dev/null | dtc -q -I dts -O dtb -o "$T/$1.dtb" - 2>/dev/null
		}
		if dtb sans && dtb avec "$DTSI"; then
			vrai "E3 DTB sans RTC : controle_dtb_rtc 0 accepte" controle_dtb_rtc "$T/sans.dtb" 0
			vrai "E4 DTB sans RTC : controle_dtb_rtc 1 refuse" bash -c '! (. "$1"; controle_dtb_rtc "$2" 1 2>/dev/null)' _ "$T/rtc-fn.sh" "$T/sans.dtb"
			vrai "E5 DTB avec le dtsi : controle_dtb_rtc 1 accepte" controle_dtb_rtc "$T/avec.dtb" 1
			vrai "E6 DTB avec le dtsi : controle_dtb_rtc 0 refuse" bash -c '! (. "$1"; controle_dtb_rtc "$2" 0 2>/dev/null)' _ "$T/rtc-fn.sh" "$T/avec.dtb"
			n=0
			for p in 's/pinctrl-names = "zrtc-irq"/pinctrl-names = "default"/' 's/samsung,pin-pud = <3>/samsung,pin-pud = <0>/' \
				's/<0x15900000 0x1000>/<0x15900000 0x2000>/' 's/IRQ_TYPE_LEVEL_LOW/IRQ_TYPE_EDGE_FALLING/' \
				's/ztos,initdata = <0x7000>;/ztos,initdata = <0x7000>; status = "okay";/' 's/"gpa0-1"/"gpa0-2"/' \
				's/&gpa0 1 /\&gpa0 2 /' 's/ztos,acpm-channel = <2>/ztos,acpm-channel = <4>/'; do
				sed "$p" "$DTSI" > "$T/piege.dtsi"
				cmp -s "$T/piege.dtsi" "$DTSI" && { KO "E7 piège sans effet : $p"; continue; }
				rm -f "$T/piege.dtb"; rm -rf "$T/dt-piege"
				dtb piege "$T/piege.dtsi" && ! (controle_dtb_rtc "$T/piege.dtb" 1 2>/dev/null) && n=$((n + 1)) || KO "E7 piège accepté : $p"
			done
			egal "E7 pièges refusés (default, tirage, mailbox, front, status, broche, ligne, canal)" 8 "$n"
		else KO "E3 DTB non compilés (cpp, dtc)"; fi
	else SAUTE "E3-E7 arbre $LINUX absent"; fi
else KO "E extraction de choix_rtc et controle_dtb_rtc ratée"; fi
vrai "E8 build-boot : syntaxe (bash -n)" bash -n "$BB"
vrai "E9 build-boot : RO choisi, dtsi inclus, module construit (W=1), contrôle du DTB" bash -c '
	grep -qx "RO=\$(choix_rtc \"\${RTC:-0}\" \"\$PROFILE\") || exit 1" "$1" &&
	grep -qx "\[ \"\$RO\" = 0 \] || printf '"'"'#include \"exynos9820-beyond1lte-rtc.dtsi\"\\\\n'"'"' >> \"\$E/\$DTS\"" "$1" &&
	grep -q "M=\"\$WORK/rtc-module\" W=1 modules" "$1" &&
	grep -qx "DTC=\$SRC/\$KOUT/scripts/dtc/dtc controle_dtb_rtc \"\$DTB\" \"\$RO\" || exit 1" "$1"' _ "$BB"
vrai "E10 build-boot : modinfo exige mode dry, ecrire_heure 0, le compatible, aucune dépendance" \
	bash -c 'grep -q "modinfo -F parm \"\$EM/zrtc-b1lte.ko\" | grep -q '"'"'^mode:.*dry (default'"'"'" "$1" && grep -q "Cztos,beyond1lte-s2mps19-rtc" "$1"' _ "$BB"
vrai "E11 build-boot : zrtc jamais dans l'initramfs" grep -q "industrialio|kfifo_buf|bcm4775|s2mpb02|zrtc' \"\$LIST\"" "$BB"
p=$(grep -o 'MODULE_PARM_DESC(mode, "[^"]*")' "$C"); q=$(grep -o 'MODULE_PARM_DESC(ecrire_heure, "[^"]*")' "$C")
vrai "E12 les descriptions des paramètres passent les grep de build-boot" bash -c '
	printf "mode:%s (charp)\n" "$1" | grep -q "^mode:.*dry (default" && printf "ecrire_heure:%s (bool)\n" "$2" | grep -q "^ecrire_heure:.*(default 0"' _ \
	"$(printf '%s' "$p" | sed 's/.*, "//; s/")$//')" "$(printf '%s' "$q" | sed 's/.*, "//; s/")$//')"

# F : rtc.sh en essai
E=$T/essai; Y=$E/sys; P=$E/proc; RN=$E/run; Dd=$E/d; HM=$E/home
prepare() {
	rm -rf "${E:?}"; mkdir -p "$Y/class/rtc" "$Y/module" "$Y/bus/platform/devices/alarmtimer.0.auto" "$P/device-tree/soc@0/rtc@203c000" "$RN" "$Dd" "$HM" "$E/bin"
	printf 'ztos,beyond1lte-s2mps19-rtc\0' > "$P/device-tree/soc@0/rtc@203c000/compatible"
	printf 'zrtc-irq\0' > "$P/device-tree/soc@0/rtc@203c000/pinctrl-names"
	echo ' 42:          0          0     gpa0   1 Level     zrtc-b1lte' > "$P/interrupts"
	echo 'mode=on etat=regle' > "$RN/zclock-b1lte"
	cp "$SH" "$Dd/rtc.sh"; echo module > "$Dd/zrtc-b1lte.ko"; echo 7.3.7-essai > "$Dd/kernel.release"
	(cd "$Dd" && sha256sum rtc.sh zrtc-b1lte.ko kernel.release > SUMS)
	: > "$E/kmsg"
	printf '#!/bin/sh\ncase $1 in 0x15850000) echo 0x000000f0 ;; 0x15850004) echo 0x0000005e ;; 0x15850008) echo 0x00000030 ;; 0x1585000c) echo 0x00000030 ;; *) exit 1 ;; esac\n' > "$E/bin/devmem"
	printf '#!/bin/sh\necho masked\n' > "$E/bin/systemctl"
	printf '#!/bin/sh\necho yes\n' > "$E/bin/timedatectl"
	printf '#!/bin/sh\necho on\n' > "$E/bin/zacpm"
	printf '#!/bin/sh\ncat "%s"\n' "$E/kmsg" > "$E/bin/dmesg"
	# faux insmod : le module en simulation, tel que le noyau le montrerait
	cat > "$E/bin/insmod" <<EOS
#!/bin/sh
echo "\$*" > "$E/insmod.fait"
m=\${2#mode=}
r=$Y/class/rtc/rtc0; mkdir -p \$r/device/power $Y/module/zrtc_b1lte/parameters
echo "zrtc-b1lte 203c000.rtc" > \$r/name; date +%s > \$r/since_epoch; date -u +%F > \$r/date; date -u +%T > \$r/time
echo enabled > \$r/device/power/wakeup; : > \$r/wakealarm; echo \$m > $Y/module/zrtc_b1lte/parameters/mode
echo "zrtc-b1lte 203c000.rtc: RTC: CTRL 0x02, WTSR_SMPL 0x93, UPDATE 0x00, CAPSEL 0xf0" >> "$E/kmsg"
echo "zrtc-b1lte 203c000.rtc: mode \$m, ecrire_heure=0: SIMULATION, no hardware access" >> "$E/kmsg"
EOS
	# fausse attente : l'alarme simulée arrive pendant le sommeil
	cat > "$E/bin/dort" <<EOS
#!/bin/sh
echo "zrtc-b1lte 203c000.rtc: simulation: would write type 2 reg 0x0c value 0x2d mask 0xff" >> "$E/kmsg"
echo "zrtc-b1lte 203c000.rtc: alarm 0 received (simulation)" >> "$E/kmsg"
: > $Y/class/rtc/rtc0/wakealarm
EOS
	chmod +x "$E"/bin/*
}
lance() { RTC_ESSAI=1 RTC_SYS=$Y RTC_PROC=$P RTC_RUN=$RN RTC_DEVMEM=$E/bin/devmem RTC_INSMOD=$E/bin/insmod \
	RTC_DMESG=$E/bin/dmesg RTC_DORT=$E/bin/dort RTC_HOME=$HM RTC_UNAME_R=7.3.7-essai RTC_SYSTEMCTL=$E/bin/systemctl \
	RTC_TIMEDATECTL=$E/bin/timedatectl RTC_ZACPM=$E/bin/zacpm RTC_KMSG=$E/kmsg sh "$Dd/rtc.sh" "$@" > "$E/sortie" 2>&1; }
fini() { [ "$(tail -1 "$HM/rtc.txt")" = FIN ] && [ "$(tail -2 "$HM/rtc.txt" | head -1)" = "== resultat : $1" ]; }
prepare; lance
vrai "F1 lire : CONFORME, se termine par FIN" bash -c '[ $1 = 0 ]' _ $?
vrai "F1b lire : fichier fini, gpa0-1 décodé (fonction 15, niveau 1, tirage 3, force 3)" \
	bash -c 'tail -1 "$1" | grep -qx FIN && grep -q "resultat : CONFORME" "$1" && grep -q "gpa0-1 : fonction 15, niveau 1, tirage 3, force 3" "$1"' _ "$HM/rtc.txt"
prepare; rm -f "$P/device-tree/soc@0/rtc@203c000/compatible"; lance; r=$?
vrai "F2 lire sur un BOOT sans RTC=1 : ARRET" bash -c '[ $1 != 0 ] && grep -q "ARRET pas de noeud rtc@203c000" "$2" && tail -1 "$2" | grep -qx FIN' _ $r "$HM/rtc.txt"
prepare; printf 'default\0' > "$P/device-tree/soc@0/rtc@203c000/pinctrl-names"; lance; r=$?
vrai "F2b état de broche « default » : ARRET" bash -c '[ $1 != 0 ] && grep -q "ARRET rtc@203c000 : pinctrl-names" "$2"' _ $r "$HM/rtc.txt"
prepare; RTC_OUI=non lance reel alarme; r=$?
vrai "F3 reel alarme, réponse « non » : ARRET, insmod jamais lancé" bash -c '[ $1 != 0 ] && [ ! -e "$2" ] && grep -q "ARRET reponse « non »" "$3"' _ $r "$E/insmod.fait" "$HM/rtc.txt"
prepare; lance sim; r=$?
vrai "F4 sim : CONFORME (insmod mode=dry, heure, alarme simulée reçue)" bash -c '[ $1 = 0 ] && grep -qx "$2/zrtc-b1lte.ko mode=dry" "$3" && grep -q "ok  alarme 0 recue" "$4" && grep -q "resultat : CONFORME" "$4"' _ $r "$Dd" "$E/insmod.fait" "$HM/rtc.txt"
lance sim; r=$?
vrai "F5 sim une deuxième fois (module déjà chargé) : ARRET, l'ancien rtc.txt gardé en rtc.txt.1" bash -c '[ $1 != 0 ] && grep -q "ARRET zrtc-b1lte deja charge" "$2" && grep -q "resultat : CONFORME" "$3"' _ $r "$HM/rtc.txt" "$HM/rtc.txt.1"
prepare; lance reel; r=$?
vrai "F6 « reel » sans passage : usage, code 2" bash -c '[ $1 = 2 ]' _ $r
prepare; echo autre > "$Dd/zrtc-b1lte.ko"; lance; r=$?
vrai "F7 empreinte fausse : ARRET" bash -c '[ $1 != 0 ] && grep -q "ARRET empreintes (SUMS) differentes" "$2"' _ $r "$HM/rtc.txt"
prepare; echo 7.3.7-autre > "$Dd/kernel.release"; (cd "$Dd" && sha256sum rtc.sh zrtc-b1lte.ko kernel.release > SUMS); lance; r=$?
vrai "F8 module d'un autre noyau : ARRET" bash -c '[ $1 != 0 ] && grep -q "ARRET noyau 7.3.7-essai, module construit pour 7.3.7-autre" "$2"' _ $r "$HM/rtc.txt"
prepare; mkdir "$RN/zacpm-b1lte.lock"; lance sim; r=$?
vrai "F9 sim avec le verrou de zacpm-b1lte pris : ARRET avant insmod" bash -c '[ $1 != 0 ] && [ ! -e "$2" ] && grep -q "ARRET verrou de zacpm-b1lte pris" "$3"' _ $r "$E/insmod.fait" "$HM/rtc.txt"

echo "== $ok OK, $ko KO (test-rtc-b1lte, $saute sautés)"
[ "$ko" = 0 ]
