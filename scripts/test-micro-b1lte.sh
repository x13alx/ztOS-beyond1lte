#!/bin/bash
# test-micro-b1lte : essai à vide du chemin des micros de snd-zrn-abox-b1lte
# (marches M3 à M5 de docs/etudes/etude-micro.md, branche micro-05). Écrit pour ztOS
# beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06, ztOS 0.5.
#
#   scripts/test-micro-b1lte.sh
#
# Rapide, natif (gcc de WSL, pas de noyau, pas de racine arm64) : la section
# « the codec (CS47L93) » du pilote est tirée TELLE QUELLE de
# kernel/beyond1lte/son/snd-zrn-abox-b1lte.c (du titre de la section jusqu'à
# « starting and stopping »), compilée avec des bouchons autour :
# - readl/writel sur une fausse mémoire (banc GPIO de PERIC0, CMU_AUD, broches
#   de l'audio, SFR de l'ABOX), chaque écriture notée ;
# - un CS47L93 émulé sur le SPI bit-bang (gpp0-4 CLK, -5 MOSI, -6 MISO, -7 CS ;
#   reset gpg1-0) : trame de 64 bits du pilote (adresse 32 bits, bit 31 =
#   lecture, 16 de bourrage, valeur 16 bits), registres après le démarrage
#   (id 6371, BOOT_DONE, FLL1 verrouillé, GPIO5 à 8 en GPIO) ; sans LDO18M, il
#   ne répond pas (MISO à 1 : id ffff) ;
# - msleep, usleep_range et udelay ne font que noter leur durée.
# Cas :
#   T0 le texte : mic_mode = 1 par défaut, 0444 ; plus aucun writel/readl brut
#      dans la section hors cwrite/cread, codec_state (lecture) et cmu_div réel ;
#   M0 mic_mode=0 : mic_probe=1 et mic=1 refusés (-EOPNOTSUPP), rien d'écrit ;
#      une valeur inconnue (7) vaut 0 ;
#   M1 mic_mode=1 (simulation, défaut) : mic_probe=1, mic=1, mic=0 réussissent,
#      AUCUNE écriture dans la fausse mémoire, tout noté « sim: » ;
#   M2 mic_mode=2 : mic_probe=1 réel, seulement gpp0-4..7 et gpg1-0 (jamais
#      gpg1-2..5, la révision lue par le modem, ni gpg1-7, le vibreur), reset
#      tenu 20 ms, id 6371, correctif du codec écrit (38 registres) ; mic=1
#      refusé sans rien écrire ;
#   M2b mic_mode=2 sans LDO18M : id ffff, -ENODEV, les six registres des deux
#      bancs rendus exactement comme trouvés ;
#   M3 mic_mode=3 : mic_probe=1, mic=1, mic=0 réels contre le codec émulé ; la
#      suite des écritures du codec, et celles de l'UAIF0, de son horloge et de
#      ses broches, est EXACTEMENT celle que la simulation de M1 a notée.
# Variables : aucune. Code de sortie : 0 seulement sans KO.
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
D=$SRC/kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { echo "OK  $*"; OK=$((OK + 1)); }
fail() { echo "KO  $*"; KO=$((KO + 1)); }
[ -f "$D" ] || { echo "pilote introuvable : $D" >&2; exit 1; }

# --- T0 : le texte ---
s=$(grep -n '^/\* ---- the codec (CS47L93)' "$D" | cut -d: -f1)
e=$(grep -n '^/\* ---- starting and stopping' "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && [ "$s" -lt "$e" ] && pass "T0 section du codec : lignes $s à $((e - 1))" ||
	{ fail "T0 section du codec introuvable"; echo "== $OK OK, $KO KO"; exit 1; }
sed -n "${s},$((e - 1))p" "$D" > "$T/codec.c"
grep -qx 'static int mic_mode = MIC_SIM;' "$T/codec.c" && grep -qx '#define MIC_SIM		1' "$T/codec.c" &&
	grep -qx 'module_param(mic_mode, int, 0444);' "$T/codec.c" &&
	pass "T0 mic_mode : 1 (simulation) par défaut, 0444" || fail "T0 mic_mode : défaut ou droits"
brut=$(grep -nE 'writel\(|readl\(' "$T/codec.c" | grep -vE 'return readl\(base \+ off\);|writel\(val, base \+ off\);|cwrite\(cmu, CMU_DIV_UAIF0, \(readl\(cmu \+ CMU_DIV_UAIF0\)' |
	grep -vE '^[0-9]+:		readl\((gpio0|pins|sfr|cmu) \+ ' || true)
[ -z "$brut" ] && pass "T0 aucun readl/writel brut hors cread/cwrite, codec_state et la lecture du diviseur" ||
	fail "T0 accès bruts : $brut"
grep -q 'mic=1 refused: no microphones in ztOS 0.4' "$T/codec.c" && fail "T0 ancien refus de la 0.4 resté" ||
	pass "T0 refus de la 0.4 remplacés par mic_allowed"
grep -q 'msleep(20);	/\* reset held, as madera_dev_init' "$T/codec.c" && pass "T0 reset tenu 20 ms (madera-core.c l.755-756)" ||
	fail "T0 reset de 20 ms absent"

# définitions tirées d'ailleurs dans le pilote (utilisées par la section)
for n in ABOX_UAIF0_CTRL0 ABOX_QCHANNEL_DISABLE; do
	grep -m1 -E "^#define +$n\b" "$D" || { echo "$n introuvable" >&2; exit 1; }
done > "$T/defs.h"

# --- les bouchons ---
cat > "$T/pre.h" <<'EOF'
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <errno.h>
#include <stdlib.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;
#define __iomem
#define BIT(n) (1U << (n))
#define BIT_ULL(n) (1ULL << (n))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define clamp(v, lo, hi) ((v) < (lo) ? (lo) : (v) > (hi) ? (hi) : (v))
#define ZLOG "snd-zrn-abox-b1lte: "
#define pr_info(...) do { printf("LOG "); printf(__VA_ARGS__); } while (0)
#define pr_warn pr_info
#define pr_err pr_info
#define module_param(a, b, c)
#define module_param_cb(a, b, c, d)
#define MODULE_PARM_DESC(a, b)
#define DEFINE_MUTEX(m) int m
#define mutex_lock(m) ((void)(m))
#define mutex_unlock(m) ((void)(m))
#define sysfs_emit sprintf
struct kernel_param { int unused; };
struct kernel_param_ops {
	int (*set)(const char *, const struct kernel_param *);
	int (*get)(char *, const struct kernel_param *);
};
static int kstrtobool(const char *s, bool *r) { if (*s == '1') { *r = 1; return 0; } if (*s == '0') { *r = 0; return 0; } return -EINVAL; }
static int kstrtou32(const char *s, unsigned b, u32 *r) { *r = strtoul(s, NULL, b); return 0; }

/* fausse mémoire, journal des écritures */
static u32 m_gpio0[0x100 / 4], m_cmu[0x2000 / 4], m_pins[0x100 / 4], m_sfr[0x1000 / 4];
static void *sfr = m_sfr, *cmu = m_cmu, *pins = m_pins;
static bool booted = true;
static FILE *wlog;	/* « W région décalage ancienne nouvelle » et « S durée » */
static int ldo18 = 1;	/* LDO18M allumé ? */

static const char *region(const void *a, u32 **base, u32 *off)
{
	const char *p = a;
#define R(m, n) if (p >= (char *)m && p < (char *)m + sizeof(m)) { *base = m; *off = p - (char *)m; return n; }
	R(m_gpio0, "gpio0") R(m_cmu, "cmu") R(m_pins, "pins") R(m_sfr, "sfr")
	fprintf(stderr, "accès hors de la fausse mémoire\n"); exit(3);
}
static void spi_write_hook(u32 old, u32 val);
static u32 readl(const void *a) { u32 *b, o; region(a, &b, &o); return b[o / 4]; }
static void writel(u32 v, void *a)
{
	u32 *b, o; const char *n = region(a, &b, &o);
	u32 old = b[o / 4];
	b[o / 4] = v;
	fprintf(wlog, "W %s %04x %08x %08x\n", n, o, old, v);
	if (b == m_gpio0 && o == 0x0004)
		spi_write_hook(old, v);
}
static void udelay(int us) { (void)us; }
static void usleep_range(int a, int b) { (void)a; (void)b; }
static void msleep(int ms) { fprintf(wlog, "S %d\n", ms); }
static void cmu_div(u32 reg, u32 ratio)	/* comme le pilote (l. de cmu_div) */
{
	int i;
	writel((readl((char *)cmu + reg) & ~0xfU) | ratio, (char *)cmu + reg);
	for (i = 0; i < 1000 && (readl((char *)cmu + reg) & BIT(16)); i++)
		udelay(10);
}

/* le CS47L93 émulé */
static struct { u32 reg; u16 val; } creg[256];
static int ncreg;
static FILE *clog;	/* écritures reçues par le codec : « C reg val » */
static u16 c_rd(u32 r)
{
	int i;
	for (i = 0; i < ncreg; i++) if (creg[i].reg == r) return creg[i].val;
	switch (r) {
	case 0x0000: return 0x6371; case 0x1880: return 0x0080; case 0x1881: return 0x0100;
	case 0x1708: case 0x170a: case 0x170c: case 0x170e: return 0x0001;
	}
	return 0;
}
static void c_wr(u32 r, u16 v)
{
	int i;
	fprintf(clog, "C %04x %04x\n", r, v);
	for (i = 0; i < ncreg; i++) if (creg[i].reg == r) { creg[i].val = v; return; }
	creg[ncreg].reg = r; creg[ncreg++].val = v;
}
static int c_nbits; static u64 c_in; static u16 c_out; static int c_read;
static int codec_alive(void) { return ldo18 && (m_gpio0[0xa4 / 4] & 1); }	/* reset (gpg1-0) relâché */
static void fin_trame(void)	/* CS remonte : une trame d'écriture complète va au codec */
{
	if (c_nbits == 64 && !c_read && codec_alive())
		c_wr((u32)(c_in >> 32) & 0x7fffffff, (u16)c_in);
	c_nbits = 0;
}
static void spi_write_hook(u32 old, u32 val)
{
	int cs_o = (old >> 7) & 1, cs = (val >> 7) & 1, clk_o = (old >> 4) & 1, clk = (val >> 4) & 1;
	if (cs_o && !cs) { c_nbits = 0; c_in = 0; c_read = 0; }
	if (!cs && !clk_o && clk) {
		int bit, i;
		c_in = (c_in << 1) | ((val >> 5) & 1);
		i = c_nbits++;
		if (c_nbits == 32) { c_read = (c_in >> 31) & 1; c_out = c_read ? c_rd(c_in & 0x7fffffff) : 0; }
		bit = !codec_alive() ? 1 : (i >= 48 ? (c_out >> (63 - i)) & 1 : 0);
		m_gpio0[1] = (m_gpio0[1] & ~BIT(6)) | (bit ? BIT(6) : 0);	/* MISO */
	}
	if (!cs_o && cs)
		fin_trame();
}
EOF
cat > "$T/post.c" <<'EOF'
static u32 init_gpio[6];
static const u32 offs[6] = { 0x00, 0x04, 0x08, 0xa0, 0xa4, 0xa8 };
static void init(void)
{
	/* bancs comme les a laissés S-Boot (valeurs d'essai, broches voisines
	 * occupées : révision du modem gpg1-2..5, vibreur gpg1-7) */
	m_gpio0[0x00 / 4] = 0x22221111; m_gpio0[0x04 / 4] = 0x0000000a; m_gpio0[0x08 / 4] = 0x33330101;
	m_gpio0[0xa0 / 4] = 0x1f0000f2; m_gpio0[0xa4 / 4] = 0x000000bc; m_gpio0[0xa8 / 4] = 0x00005550;
	for (int i = 0; i < 6; i++) init_gpio[i] = m_gpio0[offs[i] / 4];
	m_sfr[0x500 / 4] = 0x00000001; m_sfr[0x504 / 4] = 0x11111111; m_sfr[0x38 / 4] = 0x00000100;
	m_cmu[0x100c / 4] = 0x00000003; m_cmu[0x182c / 4] = 0x0000000f; m_pins[0] = 0x55555555;
}
static int poser(const struct kernel_param_ops *o, const char *v) { int r = o->set(v, NULL); printf("RET %d\n", r); return r; }
int main(int argc, char **argv)
{
	char buf[256];
	wlog = fopen(argv[2], "w"); clog = fopen(argv[3], "w");
	setvbuf(stdout, NULL, _IONBF, 0);
	gpio0 = m_gpio0;
	mic_mode = atoi(argv[1]);
	ldo18 = argc > 4 ? atoi(argv[4]) : 1;
	init();
	poser(&mic_probe_ops, "1");
	mic_probe_ops.get(buf, NULL); printf("PROBE %s", buf);
	poser(&mic_ops, "1");
	poser(&mic_ops, "0");
	mic_probe_ops.get(buf, NULL); printf("PROBE %s", buf);
	for (int i = 0; i < 6; i++) printf("GPIO %02x %08x %08x\n", offs[i], init_gpio[i], m_gpio0[offs[i] / 4]);
	fclose(wlog); fclose(clog);
	return 0;
}
EOF
{ cat "$T/pre.h" "$T/defs.h"; echo '#line 1 "codec.c"'; cat "$T/codec.c"; cat "$T/post.c"; } > "$T/essai.c"
if gcc -std=gnu11 -O1 -Wall -Wno-unused-function -Wno-unused-variable -o "$T/essai" "$T/essai.c" 2> "$T/gcc.log"; then
	pass "compilation native de la section du codec (gcc -Wall)"
else
	fail "compilation"; sed 's/^/    /' "$T/gcc.log" | head -30; echo "== $OK OK, $KO KO"; exit 1
fi
[ -s "$T/gcc.log" ] && { echo "  avertissements :"; sed 's/^/    /' "$T/gcc.log" | head -20; }

lance() {	# lance NOM MODE [LDO18]
	"$T/essai" "$2" "$T/$1.w" "$T/$1.c" "${3:-1}" > "$T/$1.out" 2>&1
}
rets() { grep '^RET ' "$T/$1.out" | cut -d' ' -f2 | paste -sd' '; }
ecrit() { grep -c '^W ' "$T/$1.w"; }

# --- M0 : refusé ---
lance m0 0
[ "$(rets m0)" = "-95 -95 0" ] && pass "M0 mic_mode=0 : mic_probe=1 et mic=1 refusés (-EOPNOTSUPP), mic=0 sans effet" ||
	fail "M0 retours : $(rets m0)"
[ "$(ecrit m0)" = 0 ] && [ ! -s "$T/m0.c" ] && pass "M0 aucune écriture" || fail "M0 écritures : $(ecrit m0)"
lance m0b 7
[ "$(rets m0b)" = "-95 -95 0" ] && [ "$(ecrit m0b)" = 0 ] && pass "M0 mic_mode=7 (inconnu) : refusé comme 0" || fail "M0 7 : $(rets m0b)"

# --- M1 : simulation ---
lance m1 1
[ "$(rets m1)" = "0 0 0" ] && pass "M1 simulation : mic_probe=1, mic=1, mic=0 réussissent" || fail "M1 retours : $(rets m1)"
[ "$(ecrit m1)" = 0 ] && pass "M1 AUCUNE écriture dans la fausse mémoire (GPIO, CMU, broches, ABOX)" ||
	fail "M1 $(ecrit m1) écritures : $(grep '^W ' "$T/m1.w" | head -3 | paste -sd';')"
[ ! -s "$T/m1.c" ] && pass "M1 aucune trame SPI vers le codec" || fail "M1 trames SPI"
grep -q '^PROBE up=1 id=6371 .* mode=1 sim_writes=' "$T/m1.out" && pass "M1 mic_probe lit up=1 id=6371 mode=1" ||
	fail "M1 mic_probe : $(grep -m1 PROBE "$T/m1.out")"
grep -q 'mic on (32 bit), SIMULATION: nothing written' "$T/m1.out" && pass "M1 « mic on … SIMULATION » au journal" || fail "M1 message"
grep 'sim: codec ' "$T/m1.out" | sed 's/^LOG snd-zrn-abox-b1lte: sim: codec \(....\) <- \(....\) .*/C \1 \2/' > "$T/m1.codec"
grep 'sim: \(sfr\|cmu\|pins\)+' "$T/m1.out" | sed 's/^LOG snd-zrn-abox-b1lte: sim: \([a-z]*\)+\(....\) <- \(........\) .*/\1 \2 \3/' > "$T/m1.mmio"
n1=$(wc -l < "$T/m1.codec")
[ "$n1" -gt 38 ] && pass "M1 $n1 écritures du codec notées (correctif 38, puis le chemin des micros)" || fail "M1 $n1 écritures du codec"
grep -c 'sim: gpio0+' "$T/m1.out" > "$T/m1.ng"
[ "$(cat "$T/m1.ng")" -gt 0 ] && pass "M1 $(cat "$T/m1.ng") écritures GPIO notées, aucune faite" || fail "M1 GPIO non notées"

# --- M2 : mic_probe réel seulement ---
lance m2 2
[ "$(rets m2)" = "0 -95 0" ] && pass "M2 mic_probe=1 réel ; mic=1 refusé" || fail "M2 retours : $(rets m2)"
grep -q '^PROBE up=1 id=6371 rev=0000 boot=0080 errors=0 mode=2 sim_writes=0' "$T/m2.out" && pass "M2 id 6371 lu par le SPI émulé, boot 0080" ||
	fail "M2 : $(grep -m1 PROBE "$T/m2.out")"
hors=$(awk '$1 == "W" && !($2 == "gpio0" && ($3 == "0000" || $3 == "0004" || $3 == "0008" || $3 == "00a0" || $3 == "00a4" || $3 == "00a8"))' "$T/m2.w")
[ -z "$hors" ] && pass "M2 écritures seulement dans GPP0 et GPG1 (CON, DAT, PUD)" || fail "M2 hors des deux bancs : $(head -3 <<<"$hors")"
# masque permis par registre : GPP0 CON/PUD broches 4-7, DAT bits 4-7 ; GPG1 CON/PUD broche 0, DAT bit 0
bits=$(awk '$1 == "W" { o = strtonum("0x" $4); n = strtonum("0x" $5); d = xor(o, n);
	m = ($3 == "0000" || $3 == "0008") ? 0xffff0000 : ($3 == "0004") ? 0xf0 : ($3 == "00a0" || $3 == "00a8") ? 0xf : 0x1;
	if (and(d, compl(m)) != 0) print $0 }' "$T/m2.w")
[ -z "$bits" ] && pass "M2 chaque écriture ne change que gpp0-4..7 ou gpg1-0 (jamais gpg1-2..5 ni gpg1-7)" ||
	fail "M2 bits hors des broches : $(head -3 <<<"$bits")"
seq=$(awk '$1 == "W" && $3 == "00a4" { b = and(strtonum("0x" $5), 1); print "R" b } $1 == "S" { print "S" $2 }' "$T/m2.w" | paste -sd' ')
case "$seq" in R0\ S20\ R1*) pass "M2 reset : gpg1-0 bas, 20 ms, puis haut ($seq)" ;; *) fail "M2 séquence du reset : $seq" ;; esac
[ "$(grep -c '^C ' "$T/m2.c")" -ge 42 ] && head -38 "$T/m2.c" | awk 'NR == 1 && $2 != "1800" { exit 1 }' &&
	pass "M2 codec : acquittement BOOT_DONE puis correctif ($(grep -c '^C ' "$T/m2.c") écritures)" || fail "M2 écritures du codec : $(grep -c '^C ' "$T/m2.c")"
n2w=$(ecrit m2)
grep -q 'mic=1 refused: mic_mode=2' "$T/m2.out" && pass "M2 refus de mic=1 au journal ($n2w écritures GPIO, toutes de mic_probe)" || fail "M2 message de refus"

# --- M2b : sans LDO18M ---
lance m2b 2 0
[ "$(rets m2b)" = "-19 -95 0" ] && pass "M2b sans LDO18M : mic_probe=1 -> -ENODEV" || fail "M2b retours : $(rets m2b)"
grep -q '^PROBE up=0 id=ffff .* errors=1 mode=2' "$T/m2b.out" && pass "M2b id ffff, errors=1" || fail "M2b : $(grep -m1 PROBE "$T/m2b.out")"
diffg=$(awk '$1 == "GPIO" && $3 != $4' "$T/m2b.out")
[ -z "$diffg" ] && pass "M2b les six registres des deux bancs rendus exactement comme trouvés" || fail "M2b bancs changés : $diffg"
[ ! -s "$T/m2b.c" ] && pass "M2b rien n'est écrit dans le codec" || fail "M2b écritures du codec"

# --- M3 : réel, comparé à la simulation ---
lance m3 3
[ "$(rets m3)" = "0 0 0" ] && pass "M3 mic_probe=1, mic=1, mic=0 réels contre le codec émulé" || fail "M3 retours : $(rets m3)"
grep -q 'codec mics on (inputs 00a0, AIF1 TX 0003, sysclk 0444, gain +6.0 dB)' "$T/m3.out" &&
	pass "M3 codec : IN3L et IN4L, AIF1TX1/2, SYSCLK 0444, +6 dB relus par le SPI" || fail "M3 : $(grep -m1 'codec mics' "$T/m3.out")"
if cmp -s "$T/m1.codec" "$T/m3.c"; then
	pass "M3 les $(wc -l < "$T/m3.c") écritures du codec = celles notées par la simulation (même ordre)"
else
	fail "M3 écritures du codec différentes de la simulation"; diff "$T/m1.codec" "$T/m3.c" | head -10
fi
awk '$1 == "W" && $2 != "gpio0" { print $2, $3, $5 }' "$T/m3.w" > "$T/m3.mmio"
if cmp -s "$T/m1.mmio" "$T/m3.mmio"; then
	pass "M3 les $(wc -l < "$T/m3.mmio") écritures UAIF0, CMU et broches = celles notées par la simulation"
else
	fail "M3 écritures UAIF0/CMU/broches différentes"; diff "$T/m1.mmio" "$T/m3.mmio" | head -10
fi
awk '$1 == "W" && $2 == "sfr" && $3 == "0500"' "$T/m3.w" | tail -1 | grep -q ' 00000005$' &&
	pass "M3 mic=0 : MIC_ENABLE (bit 1) retiré, UAIF0 reste maître (bit 2), comme le pilote d'ABX" || fail "M3 UAIF0_CTRL0 final"

echo
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
