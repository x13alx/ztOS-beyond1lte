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
#   M6 (2026-12-10, branche micro-052, ztOS 0.5.2) : la capture (pcm 1,
#      « Microphones ») menée comme PipeWire (open, hw_params, prepare, start,
#      stop, hw_free, close) : registres et messages au DSP EXACTEMENT ceux de
#      micro-capture.py (séance du 2026-12-07), routes rendues, micros allumés
#      par prepare et éteints par hw_free (codec = M3) ; mic=1 posé à la main
#      laissé ; refus si NSRC0 est pris ou pendant un appel ; en simulation,
#      rien d'écrit. Créé seulement en mic_mode 3 (texte).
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
for n in ABOX_UAIF0_CTRL0 ABOX_QCHANNEL_DISABLE ABOX_ROUTE_CTRL1 ABOX_SPUM_CTRL0 IOVA_WDMA1 CAP_WDMA \
	IPC_PCMCAPTURE PCM_PLTDAI_OPEN PCM_PLTDAI_CLOSE PCM_PLTDAI_HW_PARAMS PCM_PLTDAI_HW_FREE PCM_PLTDAI_PREPARE \
	PCM_PLTDAI_TRIGGER PCM_SET_BUFFER SET_SIFM0_RATE SET_SIFM0_FORMAT RATE BRIDGE_BYTES; do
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
#define lockdep_assert_held(m) ((void)(m))
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define SZ_64K 0x10000

/* M6 : ce qu'il faut d'ALSA pour la capture, et les messages vers le DSP notés
 * « M ipc canal type tâche a b c » (dma_msg) ou « M 10 0 type a b 0 » (config_msg) */
typedef unsigned long snd_pcm_uframes_t;
typedef uint64_t dma_addr_t;
#define SNDRV_PCM_INFO_INTERLEAVED 1
#define SNDRV_PCM_INFO_BLOCK_TRANSFER 2
#define SNDRV_PCM_INFO_MMAP 4
#define SNDRV_PCM_INFO_MMAP_VALID 8
#define SNDRV_PCM_FMTBIT_S32_LE 0x1000
#define SNDRV_PCM_RATE_48000 0x80
#define SNDRV_PCM_HW_PARAM_PERIODS 1
#define SNDRV_PCM_HW_PARAM_PERIOD_BYTES 2
enum { SNDRV_PCM_TRIGGER_STOP, SNDRV_PCM_TRIGGER_START, SNDRV_PCM_TRIGGER_PAUSE_PUSH,
	SNDRV_PCM_TRIGGER_PAUSE_RELEASE, SNDRV_PCM_TRIGGER_SUSPEND, SNDRV_PCM_TRIGGER_RESUME };
struct snd_pcm_hardware {
	unsigned info, formats, rates, rate_min, rate_max, channels_min, channels_max;
	size_t buffer_bytes_max, period_bytes_min, period_bytes_max;
	unsigned periods_min, periods_max;
};
struct snd_pcm_runtime { struct snd_pcm_hardware hw; void *dma_area; dma_addr_t dma_addr; size_t dma_bytes; int state; };
struct snd_pcm_substream { struct snd_pcm_runtime *runtime; };
/* 0.6, suite 1 : cap_ecarte (la capture qui cède à un appel), essayée par test-son-capture-appel */
enum { SNDRV_PCM_STATE_OPEN, SNDRV_PCM_STATE_DISCONNECTED = 8 };
static void snd_pcm_stream_lock_irqsave(struct snd_pcm_substream *s, unsigned long f) { (void)s; (void)f; }
static void snd_pcm_stream_unlock_irqrestore(struct snd_pcm_substream *s, unsigned long f) { (void)s; (void)f; }
static int snd_pcm_stop(struct snd_pcm_substream *s, int st) { s->runtime->state = st; return 0; }
struct snd_pcm_hw_params { unsigned rate, width, channels, period_bytes, periods; };
struct vm_area_struct { int unused; };
struct snd_pcm_ops {
	int (*open)(struct snd_pcm_substream *);
	int (*close)(struct snd_pcm_substream *);
	int (*hw_params)(struct snd_pcm_substream *, struct snd_pcm_hw_params *);
	int (*hw_free)(struct snd_pcm_substream *);
	int (*prepare)(struct snd_pcm_substream *);
	int (*trigger)(struct snd_pcm_substream *, int);
	snd_pcm_uframes_t (*pointer)(struct snd_pcm_substream *);
	int (*mmap)(struct snd_pcm_substream *, struct vm_area_struct *);
};
static unsigned params_rate(struct snd_pcm_hw_params *p) { return p->rate; }
static unsigned params_width(struct snd_pcm_hw_params *p) { return p->width; }
static unsigned params_channels(struct snd_pcm_hw_params *p) { return p->channels; }
static unsigned params_period_bytes(struct snd_pcm_hw_params *p) { return p->period_bytes; }
static unsigned params_periods(struct snd_pcm_hw_params *p) { return p->periods; }
static size_t params_buffer_bytes(struct snd_pcm_hw_params *p) { return (size_t)p->period_bytes * p->periods; }
static int snd_pcm_hw_constraint_integer(struct snd_pcm_runtime *r, int v) { (void)r; (void)v; return 0; }
static int snd_pcm_hw_constraint_step(struct snd_pcm_runtime *r, int c, int v, unsigned s) { (void)r; (void)c; (void)v; (void)s; return 0; }
static size_t snd_pcm_lib_buffer_bytes(struct snd_pcm_substream *s) { return s->runtime->dma_bytes; }
static snd_pcm_uframes_t bytes_to_frames(struct snd_pcm_runtime *r, size_t b) { (void)r; return b / 8; }	/* 2 x 32 bit */
struct platform_device { int dev; };
static struct platform_device pdev_essai, *pdev = &pdev_essai;
static int dma_mmap_coherent(int *d, struct vm_area_struct *v, void *a, dma_addr_t pa, size_t n) { (void)d; (void)v; (void)a; (void)pa; (void)n; return 0; }
static u8 wdma1_essai[0x10000];
static void *wdma1_buf = wdma1_essai;
static dma_addr_t wdma1_pa = 0xf1100000;
static int call_on;
static struct snd_pcm_substream *cap_active;
static u32 cap_pointer;
static FILE *wlog;
static int dma_msg(u32 ipc, u32 ch, u32 type, u32 a, u32 b, u32 c)
{
	fprintf(wlog, "M %u %u %u %u %u %u %u\n", ipc, ch, type, ch, a, b, c);
	return 0;
}
static int config_msg(u32 type, u32 a, u32 b)
{
	fprintf(wlog, "M 10 0 %u %u %u 0\n", type, a, b);
	return 0;
}

/* fausse mémoire, journal des écritures */
static u32 m_gpio0[0x100 / 4], m_cmu[0x2000 / 4], m_pins[0x100 / 4], m_sfr[0x1000 / 4];
static void *sfr = m_sfr, *cmu = m_cmu, *pins = m_pins;
static bool booted = true;
/* wlog (plus haut) : « W région décalage ancienne nouvelle », « S durée », « M … » */
static int ldo18 = 1;	/* LDO18M allumé ? */
/* M6 : zacpm-b1lte lancé par le pilote, noté « U … » ; umh_ret : son code ;
 * umh_sec : 1 = mode dry de zacpm (rien d'allumé, code 0) */
#define UMH_WAIT_PROC 2
static int umh_ret, umh_sec;
static int call_usermodehelper(const char *path, char **argv, char **envp, int wait)
{
	(void)envp;
	fprintf(wlog, "U %s %s %s %d\n", path, argv[1], argv[2], wait);
	if (!umh_ret && !umh_sec)
		ldo18 = !strcmp(argv[2], "on");
	return umh_ret;
}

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
	/* M6 : NSRC2 <- SIFS0, NSRC3 <- UAIF1 (route_setup), NSRC0 libre ; SIFM0 vers SIFMS */
	m_sfr[0x44 / 4] = 0x00009100; m_sfr[0x300 / 4] = 0x00000080;
}
static int poser(const struct kernel_param_ops *o, const char *v) { int r = o->set(v, NULL); printf("RET %d\n", r); return r; }
/* M6 : la capture comme PipeWire la mène (open, hw_params, prepare, start,
 * stop, hw_free, close), 16 périodes de 10 ms */
static struct snd_pcm_runtime rt;
static struct snd_pcm_substream sub = { .runtime = &rt };
static void capture(const char *how)
{
	struct snd_pcm_hw_params p = { .rate = 48000, .width = 32, .channels = 2, .period_bytes = 3840, .periods = 16 };
	int r;

	if (!strcmp(how, "nsrc"))
		m_sfr[0x44 / 4] |= 8;
	if (!strcmp(how, "appel"))
		call_on = 1;
	if (!strcmp(how, "main"))
		poser(&mic_ops, "1");
	if (!strcmp(how, "umhko"))
		umh_ret = 256;	/* zacpm-b1lte sorti en 1 */
	if (!strcmp(how, "dry"))
		umh_sec = 1;
	fprintf(wlog, "OPEN\n");
	r = cap_ops.open(&sub); printf("RET %d\n", r);
	if (r)
		return;
	printf("HW %zu %zu %zu %u %u\n", rt.hw.buffer_bytes_max, rt.hw.period_bytes_min, rt.hw.period_bytes_max, rt.hw.formats, rt.hw.channels_max);
	printf("RET %d\n", cap_ops.hw_params(&sub, &p));
	r = cap_ops.prepare(&sub); printf("RET %d\n", r);
	if (r) {	/* ALSA : pas de marche ; hw_free et close */
		printf("MIC %d LDO %d\n", mic_on, ldo18);
		printf("RET %d\n", cap_ops.hw_free(&sub));
		printf("RET %d\n", cap_ops.close(&sub));
		printf("FIN LDO %d\n", ldo18);
		return;
	}
	printf("ACTIF %d\n", cap_active == &sub);
	printf("RET %d\n", cap_ops.trigger(&sub, SNDRV_PCM_TRIGGER_START));
	cap_pointer = IOVA_WDMA1 + 2 * 3840; printf("PTR %lu\n", cap_ops.pointer(&sub));
	cap_pointer = IOVA_WDMA1 + 16 * 3840; printf("PTR %lu\n", cap_ops.pointer(&sub));
	printf("MIC %d\n", mic_on);
	printf("RET %d\n", cap_ops.trigger(&sub, SNDRV_PCM_TRIGGER_STOP));
	printf("RET %d\n", cap_ops.hw_free(&sub));
	printf("RET %d\n", cap_ops.close(&sub));
	printf("MIC %d\n", mic_on);
	printf("ACTIF %d\n", cap_active == &sub);
	printf("FIN LDO %d\n", ldo18);
}
int main(int argc, char **argv)
{
	char buf[256];
	wlog = fopen(argv[2], "w"); clog = fopen(argv[3], "w");
	setvbuf(stdout, NULL, _IONBF, 0);
	gpio0 = m_gpio0;
	mic_mode = atoi(argv[1]);
	ldo18 = argc > 4 ? atoi(argv[4]) : 1;
	init();
	if (argc > 5) {	/* M6 */
		poser(&mic_probe_ops, "1");
		capture(argv[5]);
		printf("SFR %08x %08x\n", m_sfr[0x44 / 4], m_sfr[0x300 / 4]);
		fclose(wlog); fclose(clog);
		return 0;
	}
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

lance() {	# lance NOM MODE [LDO18 [CAPTURE]]
	"$T/essai" "$2" "$T/$1.w" "$T/$1.c" "${3:-1}" ${4:+"$4"} > "$T/$1.out" 2>&1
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

# --- M6 : la capture (ztOS 0.5.2), comparée à micro-capture.py ---
grep -qF 'if (!ret && mic_mode == MIC_REAL && wdma1_buf) {' "$D" && grep -qF 'snd_pcm_new(card, "Microphones", 1, 0, 1, &cap_pcm);' "$D" &&
	pass "M6 T0 le périphérique de capture (pcm 1, « Microphones ») n'est créé qu'en mic_mode 3" || fail "M6 T0 condition de création"
grep -qF 'w[3] == CAP_WDMA) {' "$D" && grep -qF 'snd_pcm_period_elapsed(s);' "$D" &&
	pass "M6 T0 POINTER de WDMA1 (IPC_PCMCAPTURE, canal 1) -> période de la capture" || fail "M6 T0 POINTER"
# La suite de micro-capture.py (essai(), l.193-210, et son retour à l'envers),
# celle de la séance du 2026-12-07 (micro-parole CONFORME) : routes, SIFM0,
# WDMA1 ouvert, tampon (IOVA_WDMA_BUFFER(1), 3840 x 16), 48 kHz 32 bits 2
# voies, prepare, marche ; puis arrêt, hw_free, fermeture, routes rendues.
cat > "$T/m6.attendu" <<'EOF'
W sfr 0044 00009100 00009108
W sfr 0300 00000080 00000000
M 10 0 5 48000 0 0
M 10 0 20 32 2 0
M 3 1 11 1 0 0 0
M 3 1 20 1 2450522112 3840 16
M 3 1 14 1 48000 32 2
M 3 1 16 1 0 0 0
M 3 1 17 1 1 0 0
M 3 1 17 1 0 0 0
M 3 1 15 1 0 0 0
M 3 1 12 1 0 0 0
W sfr 0300 00000000 00000080
W sfr 0044 00009108 00009100
EOF
suite() { sed -n '/^OPEN$/,$p' "$T/$1.w" | awk '$1 == "M" || ($1 == "W" && $2 == "sfr" && ($3 == "0044" || $3 == "0300"))'; }
lance m6 3 1 cap
[ "$(rets m6)" = "0 0 0 0 0 0 0 0" ] && pass "M6 mic_mode=3 : mic_probe, open, hw_params, prepare, start, stop, hw_free, close réussissent" ||
	fail "M6 retours : $(rets m6)"
grep -qx 'HW 61440 3840 30720 4096 2' "$T/m6.out" && pass "M6 S32_LE, 2 voies, périodes de 3840 octets (10 ms), tampon de 61440 dans les 64 Kio de WDMA1" ||
	fail "M6 matériel : $(grep '^HW' "$T/m6.out")"
if suite m6 | cmp -s - "$T/m6.attendu"; then
	pass "M6 registres et messages = ceux de micro-capture.py, même ordre ($(wc -l < "$T/m6.attendu"))"
else
	fail "M6 suite différente de micro-capture.py"; suite m6 | diff "$T/m6.attendu" - | head -12
fi
[ "$(grep '^PTR' "$T/m6.out" | paste -sd' ')" = "PTR 960 PTR 0" ] && pass "M6 pointeur : IOVA + 7680 -> 960 trames ; hors du tampon -> 0" ||
	fail "M6 pointeur : $(grep '^PTR' "$T/m6.out" | paste -sd' ')"
[ "$(grep -E '^(MIC|ACTIF)' "$T/m6.out" | paste -sd' ')" = "ACTIF 1 MIC 1 MIC 0 ACTIF 0" ] &&
	pass "M6 micros allumés par prepare, éteints par hw_free ; flux actif seulement entre les deux" ||
	fail "M6 micros : $(grep -E '^(MIC|ACTIF)' "$T/m6.out" | paste -sd' ')"
grep -qx 'SFR 00009100 00000080' "$T/m6.out" && pass "M6 ROUTE_CTRL1 et SPUM_CTRL0 rendus comme trouvés" || fail "M6 $(grep '^SFR' "$T/m6.out")"
ordre=$(sed -n '/^OPEN$/,$p' "$T/m6.w" | awk '$1 == "M" && $3 == 1 && $4 == 16 { p = NR } $1 == "M" && $3 == 1 && $4 == 17 && $6 == 1 { s = NR }
	$1 == "M" && $3 == 1 && $4 == 17 && $6 == 0 { a = NR } $1 == "M" && $3 == 1 && $4 == 15 { f = NR }
	$1 == "W" && $2 == "sfr" && $3 == "0500" { if (!u) u = NR; v = NR } END { print (p < u && u < s && a < v && v < f) ? "ok" : "non" }')
[ "$ordre" = ok ] && pass "M6 UAIF0 allumé entre PREPARE et la marche, rendu entre l'arrêt et HW_FREE (comme mic=1 et mic=0 de la séance)" ||
	fail "M6 ordre des micros et des messages"
# 2026-12-11 (décision de x13alx) : la capture prend cap_gain=48 (0x80 + 48 = 0xb0,
# +24 dB, gain-media-mic de Samsung, mixer_paths.xml l.4500-4503) ; mic=1 garde
# mic_gain=12 (0x8c). Seul l'octet du gain de 0x0321 et 0x0329 change.
sed -E 's/^(C 03(21|29) 0.)8c$/\1b0/' "$T/m3.c" > "$T/m3-cap.c"
cmp -s "$T/m3-cap.c" "$T/m6.c" && pass "M6 écritures du codec = celles de M3, même ordre, sauf le gain de 0x0321/0x0329 (8c -> b0)" ||
	{ fail "M6 écritures du codec différentes de M3 (gain mis à part)"; diff "$T/m3-cap.c" "$T/m6.c" | head -6; }
[ "$(grep -cE '^C 03(21|29) 0.8c$' "$T/m3.c")" -ge 2 ] && [ "$(grep -cE '^C 03(21|29) 0.b0$' "$T/m6.c")" -ge 2 ] &&
	! grep -qE '^C 03(21|29) 0.8c$' "$T/m6.c" && grep -q 'gain +24.0 dB' "$T/m6.out" && grep -q 'gain +6.0 dB' "$T/m3.out" &&
	pass "M6 gain : capture +24 dB (0x0321/0x0329 <- 00b0, cap_gain 48) ; mic=1 +6 dB (008c, mic_gain 12)" ||
	fail "M6 gain : m3 $(grep -E '^C 03(21|29) ' "$T/m3.c" | head -2 | paste -sd' ') ; m6 $(grep -E '^C 03(21|29) ' "$T/m6.c" | head -2 | paste -sd' ')"
grep -q 'codec off: done (0 ; on 1, off 1, failed 0)' "$T/m6.out" &&
	pass "M6 compteur de LDO18M : on 1, off 1, failed 0 après une capture" || fail "M6 compteur : $(grep -m2 'capture: /usr' "$T/m6.out" | paste -sd'|')"

# LDO18M le temps d'une capture (décision de x13alx du 2026-12-10)
u() { grep '^U ' "$T/$1.w" | cut -d' ' -f2- | paste -sd';'; }
[ "$(u m6)" = "/usr/bin/zacpm-b1lte codec on 2;/usr/bin/zacpm-b1lte codec off 2" ] && grep -qx 'FIN LDO 0' "$T/m6.out" &&
	pass "M6 LDO18M : zacpm-b1lte codec on, puis off (attendu jusqu'à la fin), LDO18M éteint à la fin" || fail "M6 LDO18M : $(u m6)"
ordre=$(sed -n '/^OPEN$/,$p' "$T/m6.w" | awk '$1 == "M" && $3 == 1 && $4 == 16 { p = NR } $1 == "M" && $3 == 1 && $4 == 15 { f = NR }
	$1 == "U" && $4 == "on" { on = NR } $1 == "U" && $4 == "off" { off = NR }
	$1 == "W" && $2 == "sfr" && $3 == "0500" { if (!u) u = NR; v = NR } END { print (p < on && on < u && v < off && off < f) ? "ok" : "non" }')
[ "$ordre" = ok ] && pass "M6 LDO18M allumé après PREPARE et avant les micros, éteint après eux et avant HW_FREE" || fail "M6 ordre de LDO18M"
lance m6l 3 0 cap
[ "$(rets m6l)" = "-19 0 0 0 0 0 0 0" ] && [ "$(grep -E '^(MIC|FIN)' "$T/m6l.out" | paste -sd' ')" = "MIC 1 MIC 0 FIN LDO 0" ] &&
	grep -q 'codec id 6371' "$T/m6l.out" &&
	pass "M6 LDO18M éteint au départ (mic_probe : -ENODEV) : la capture l'allume, le codec répond (6371), tout est rendu" ||
	fail "M6 sans LDO18M au départ : $(rets m6l) ; $(grep -E '^(MIC|FIN)' "$T/m6l.out" | paste -sd' ')"
lance m6u 3 1 umhko
[ "$(rets m6u)" = "0 0 0 -5 0 0" ] && [ "$(u m6u)" = "/usr/bin/zacpm-b1lte codec on 2" ] &&
	[ -z "$(sed -n '/^OPEN$/,$p' "$T/m6u.w" | awk '$1 == "W" && $3 == "0500"')" ] &&
	pass "M6 zacpm-b1lte en échec : prepare -EIO, micros jamais allumés, rien à éteindre" || fail "M6 échec de zacpm : $(rets m6u) ; $(u m6u)"
grep -q 'codec on: FAILED (256 ; on 1, off 0, failed 1)' "$T/m6u.out" &&
	pass "M6 compteur : l'échec de zacpm-b1lte compté (on 1, off 0, failed 1)" || fail "M6 compteur d'échec : $(grep -m1 'capture: /usr' "$T/m6u.out")"
lance m6d 3 0 dry
[ "$(rets m6d)" = "-19 0 0 -19 0 0" ] && [ "$(u m6d)" = "/usr/bin/zacpm-b1lte codec on 2;/usr/bin/zacpm-b1lte codec off 2" ] &&
	grep -qx 'MIC 0 LDO 0' "$T/m6d.out" &&
	pass "M6 zacpm-b1lte en mode dry (rien d'allumé) : codec muet, prepare -ENODEV, codec off rendu aussitôt" ||
	fail "M6 dry : $(rets m6d) ; $(u m6d)"
lance m6b 3 1 main
[ "$(rets m6b)" = "0 0 0 0 0 0 0 0 0" ] && [ "$(grep '^MIC' "$T/m6b.out" | paste -sd' ')" = "MIC 1 MIC 1" ] &&
	[ -z "$(u m6b)" ] && pass "M6 mic=1 posé à la main avant : la capture le laisse allumé, LDO18M non touché" || fail "M6 main : $(rets m6b) ; $(grep '^MIC' "$T/m6b.out" | paste -sd' ')"
for cas in nsrc:"NSRC0 déjà pris" appel:"pendant un appel"; do
	lance "m6-${cas%%:*}" 3 1 "${cas%%:*}"
	[ "$(rets "m6-${cas%%:*}")" = "0 -16" ] && [ -z "$(suite "m6-${cas%%:*}")" ] &&
		pass "M6 ${cas#*:} : open refusé (-EBUSY), rien écrit ni envoyé" || fail "M6 ${cas#*:} : $(rets "m6-${cas%%:*}")"
done
lance m6s 1 1 cap
[ "$(rets m6s)" = "0 0 0 0 0 0 0 0" ] && [ -z "$(sed -n '/^OPEN$/,$p' "$T/m6s.w" | grep '^W ')" ] &&
	grep -q 'sim: sfr+0044 <- 00009108' "$T/m6s.out" && grep -qx 'SFR 00009100 00000080' "$T/m6s.out" && [ -z "$(u m6s)" ] &&
	grep -q 'sim: /usr/bin/zacpm-b1lte codec on (not run)' "$T/m6s.out" && grep -q 'sim: /usr/bin/zacpm-b1lte codec off (not run)' "$T/m6s.out" &&
	pass "M6 mic_mode=1 (simulation) : routes, UAIF0 et zacpm-b1lte notés « sim: », rien écrit ni lancé" ||
	fail "M6 simulation : $(rets m6s) ; $(sed -n '/^OPEN$/,$p' "$T/m6s.w" | grep -c '^W ') écritures"
grep -q 'sim: codec 0321 <- 00b0 (not written)' "$T/m6s.out" && grep -q 'sim: codec 0329 <- 00b0 (not written)' "$T/m6s.out" &&
	! grep -q 'capture: /usr/bin/zacpm' "$T/m6s.out" &&
	pass "M6 simulation (règle 11) : le gain de la capture noté 0x0321/0x0329 <- 00b0, rien écrit ; zacpm pas compté" ||
	fail "M6 simulation du gain : $(grep -E 'sim: codec 03(21|29)' "$T/m6s.out" | head -2 | paste -sd'|')"

echo
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
