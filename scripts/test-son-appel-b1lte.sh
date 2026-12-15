#!/bin/bash
# test-son-appel-b1lte.sh : essai à vide du chemin d'appel du pilote du son
# (kernel/beyond1lte/son/snd-zrn-abox-b1lte.c, section « chemin d'appel »,
# avec call_set, et ipc_set). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-12, branche 06-inventaire ; repris le
# 2026-12-13 sur 053-son (chemin réel verrouillé par seance_son). Étude :
# docs/etudes/etude-son-appel.md.
#
# Rapide, natif (gcc de WSL, sans noyau, sans racine arm64). La section et
# ipc_set sont extraits tels quels et compilés avec des remplaçants qui
# NOTENT chaque action (message au DSP, mémoire, flux, amplis, registre) au
# lieu de la faire. On compare :
#   - par défaut (rien posé) : les mêmes actions que le pilote de 053-boot
#     (6778657), c'est-à-dire aucune ;
#   - le chemin réel (call_mode=2, seance_son=1, vss_cp=1) : celui de beyondx
#     (b05e159, call_set l.838-887) plus Audio Mode et Sound Type ;
#   - la simulation (call_mode=1) : la même liste, dans le même ordre ;
#   - le reste du pilote : identique, octet pour octet, à la fusion de
#     06-son (f469b39), hors des zones de la 0.6 ;
#   - 2026-12-14 (0.6, shell 14, 06-s14-son) : call_libre, et les voies de
#     l'appel (call_voies) face aux formules de zcall-uplink.sh de beyondx,
#     recalculées ici en bash.
#   bash scripts/test-son-appel-b1lte.sh      (dans WSL ; un worktree de
#   Windows convient : son dossier Git est retrouvé sous /mnt)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
REF=6778657		# 053-boot, le pilote d'avant le chemin réel
REF2=f469b39		# la fusion de 06-son, le pilote d'avant les voies de la 0.6
# Git depuis WSL dans un worktree de Windows : « gitdir: A:/… » dans .git
GIT=(git -C "$ICI/..")
if [ -f "$ICI/../.git" ]; then
	g=$(sed -n 's/^gitdir: //p' "$ICI/../.git" | tr -d '\r')
	case $g in [A-Za-z]:/*) l=${g%%:*}; g=/mnt/$(printf %s "$l" | tr A-Z a-z)${g#*:} ;; esac
	[ -d "$g" ] && GIT=(git --git-dir="$g")
fi
BX=$HOME/src/omonullos-beyondx
T=$(mktemp -d /tmp/son-appel.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
fin() { echo "== $OK OK, $KO KO"; [ "$KO" = 0 ]; exit; }

# ------------------------------------------------------------ 0. sources
s=$(grep -n "==== chemin d'appel : début" "$D" | cut -d: -f1)
e=$(grep -n "==== chemin d'appel : fin ====" "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && [ "$s" -lt "$e" ] && pass "section du chemin d'appel trouvée (l. $s à $e)" || { fail "section introuvable"; fin; }
sed -n "${s},${e}p" "$D" > "$T/appel.c"
grep -q '^module_param_cb(call, &call_ops, &call_on, 0644);$' "$T/appel.c" && pass "call_set est dans la section" || fail "call_set hors de la section"
sed -n '/^static void vss_mark_clear(/,/^}/p;/^static int ipc_set(/,/^}/p' "$D" > "$T/ipc.c"
[ "$(grep -c '^}' "$T/ipc.c")" = 2 ] && pass "vss_mark_clear et ipc_set extraits" || fail "ipc_set : extraction"
if "${GIT[@]}" show "$REF:kernel/beyond1lte/son/snd-zrn-abox-b1lte.c" > "$T/pilote-ref.c" 2>/dev/null &&
	"${GIT[@]}" show "$REF2:kernel/beyond1lte/son/snd-zrn-abox-b1lte.c" > "$T/pilote-ref2.c" 2>/dev/null; then
	pass "pilotes de référence : 053-boot $REF, fusion de 06-son $REF2"
else
	fail "053-boot $REF ou $REF2 introuvable (lancer dans un clone Git)"; fin
fi
sed -n '/^static int call_set(/,/^module_param_cb(call, /p' "$T/pilote-ref.c" > "$T/ref-call.c"
if git -C "$BX" show b05e159:audio/beyondx/snd-zrn-abox-bx.c > "$T/bx.c" 2>/dev/null; then
	sed -n '/^static int call_set(/,/^module_param_cb(call, /p' "$T/bx.c" > "$T/bx-call.c"
	pass "beyondx b05e159 : call_set extrait ($(wc -l < "$T/bx-call.c") lignes)"
else
	fail "beyondx b05e159 introuvable dans $BX"; fin
fi
# les constantes et les macros, telles que le pilote les définit
grep -E '^#define +(ABOX_ROUTE_CTRL0|ABOX_SPUS_CTRL1|ABOX_SPUS_CTRL_FC1|ABOX_QCHANNEL_DISABLE|ABOX_UAIF3_CTRL0|ABOX_UAIF3_CTRL1|ABOX_SIFS2_CNT|QCH_BCLK_UAIF3|CMU_MUX_UAIF3|CMU_DIV_UAIF3|GPB2_CON|SET_SIFS2_RATE|SET_SIFS2_FORMAT|ABOX_ROUTE_CTRL1|ABOX_SPUM_CTRL0|ABOX_SPUS_CTRL0|ABOX_SPUS_CTRL5|ABOX_SPUS_SBANK_RDMA4|ABOX_SPUS_ASRC|ASRC_IS_PARA0|ASRC_IS_PARA1|ASRC_OS_PARA0|ASRC_OS_PARA1|ASRC_FILTER_CTRL|SET_SIFM0_RATE|SET_SIFM0_FORMAT|SET_SIFM1_RATE|SET_SIFM1_FORMAT|ABOX_STOP_VSS|ABOX_RESET_VSS|IPC_SYSTEM|IPC_PCMPLAYBACK|IPC_PCMCAPTURE|ABOX_SET_MODE|ABOX_SET_TYPE|ABOX_START_VSS|PCM_PLTDAI_OPEN|PCM_PLTDAI_CLOSE|PCM_PLTDAI_HW_PARAMS|PCM_PLTDAI_HW_FREE|PCM_PLTDAI_PREPARE|PCM_PLTDAI_TRIGGER|PCM_SET_BUFFER|IOVA_RDMA4|IOVA_WDMA2|CP_VSS_PA|CP_VSS_MAGIC|CALL_R|CALL_W)[[:space:](]' "$D" > "$T/const.h"
[ "$(wc -l < "$T/const.h")" = 49 ] && pass "49 constantes et macros reprises du pilote" || fail "constantes : $(wc -l < "$T/const.h") sur 49"

# ------------------------------------------------------------ remplaçants
cat > "$T/stub.h" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>
#include <errno.h>
typedef unsigned int u32;
#define ZLOG "snd-zrn-abox-b1lte: "
#define __iomem
#define pr_info(...) printf("L " __VA_ARGS__)
#define pr_warn(...) printf("L " __VA_ARGS__)
#define module_param(a, b, c)
#define module_param_cb(a, b, c, d)
#define MODULE_PARM_DESC(a, b)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define BIT(n) (1U << (n))
#define DIV_ROUND_CLOSEST(a, b) (((a) + (b) / 2) / (b))
#define CALL_BYTES 16384
#define CALL_PERIOD_BYTES 1280
struct kernel_param { int x; };
struct kernel_param_ops { int (*set)(const char *, const struct kernel_param *); int (*get)(char *, const struct kernel_param *); };
static int param_get_int(char *b, const struct kernel_param *k) { (void)b; (void)k; return 0; }
static int kstrtobool(const char *s, bool *r) { if (*s == '1') { *r = true; return 0; } if (*s == '0') { *r = false; return 0; } return -EINVAL; }
static int kstrtou32(const char *s, int b, u32 *r) { char *e; *r = strtoul(s, &e, b); return *e ? -EINVAL : 0; }
static void strscpy(char *d, const char *s, size_t n) { snprintf(d, n, "%s", s); }
#include "const.h"
/* l'état que lisent les fonctions */
static bool booted = true, seance_son;
static int vss_cp, call_on, call_rate = 48000, echec_a = -1, n_msg;
static char rbuf[CALL_BYTES], wbuf[CALL_BYTES];
static void *call_r = rbuf, *call_w = wbuf;
/* chaque action notée « A … » au lieu d'être faite */
static int act_msg(const char *k, const u32 *w, int n)
{
	int i, r = (n_msg++ == echec_a) ? -EBUSY : 0;

	printf("A %s", k);
	for (i = 0; i < n; i++)
		printf(" %#x", w[i]);
	printf(" -> %d\n", r);
	return r;
}
static int ipc_send(const u32 *w, int n) { return act_msg("ipc_send", w, n); }
static int dma_msg(u32 ipc, u32 ch, u32 type, u32 a, u32 b, u32 c)
{
	u32 m[7] = { ipc, ch, type, ch, a, b, c };
	return act_msg("ipc_send", m, 7);	/* ce que fait dma_msg du pilote */
}
static void rt_for_call(bool on) { printf("A rt_for_call %d (call_on=%d)\n", on, call_on); }
static void vi_start(void) { printf("A vi_start (call_on=%d)\n", call_on); }
static void vi_stop(void) { printf("A vi_stop (call_on=%d)\n", call_on); }
static void amps_power(bool on) { printf("A amps_power %d (call_on=%d)\n", on, call_on); }
static void amps_apply(void) { printf("A amps_apply (call_on=%d)\n", call_on); }
static void *ioremap(unsigned long pa, int n) { printf("A ioremap %#lx %d\n", pa, n); return rbuf; }
/* 0.6, les voies : les registres de l'ABOX (faux), les micros, les contrôles */
static u32 faux_sfr[0x4000 / 4], faux_cmu[0x2000 / 4], faux_pins[0x100 / 4];
static unsigned char *sfr = (unsigned char *)faux_sfr;
static unsigned char *cmu = (unsigned char *)faux_cmu, *pins = (unsigned char *)faux_pins;
static int mics_ret, mics_on, mic_bits_faux = 32;
/* les trois faux blocs de registres : l'ABOX, CMU_AUD, les broches */
static u32 *faux_bloc(void *p, const char **nom, unsigned *off)
{
	unsigned char *c = p;
	static struct { unsigned char **b; u32 *m; unsigned n; const char *nom; } blocs[] = {
		{ &sfr, faux_sfr, sizeof(faux_sfr), "sfr" }, { &cmu, faux_cmu, sizeof(faux_cmu), "cmu" },
		{ &pins, faux_pins, sizeof(faux_pins), "pins" } };
	for (unsigned i = 0; i < 3; i++)
		if (c >= *blocs[i].b && c < *blocs[i].b + blocs[i].n) {
			*nom = blocs[i].nom; *off = c - *blocs[i].b;
			return &blocs[i].m[*off / 4];
		}
	return NULL;
}
static int en_sfr(void *p) { const char *n; unsigned o; return faux_bloc(p, &n, &o) != NULL; }
static u32 readl(void *p) { const char *n; unsigned o; u32 *m = faux_bloc(p, &n, &o); return m ? *m : 0x12345678; }
static void writel(u32 v, void *p)
{
	const char *n; unsigned o; u32 *m = faux_bloc(p, &n, &o);
	if (!m) { printf("A writel %#x\n", v); return; }
	*m = v;
	printf("A %s+%04x <- %08x\n", n, o, v);
}
static int config_msg(u32 type, u32 a, u32 b) { printf("A config %u %u %u\n", type, a, b); return 0; }
static int comp_set_enum(const char *n, const char *x) { printf("A dspctl %s=%s\n", n, x); return 0; }
static int call_mics(bool on, bool hp) { printf("A call_mics %d hp=%d -> %d\n", on, hp, on ? mics_ret : 0); if (!on || !mics_ret) mics_on = on; return on ? mics_ret : 0; }
static int call_mics_gain(bool hp) { printf("A call_mics_gain hp=%d\n", hp); return 0; }
static int call_mic_bits(void) { return mic_bits_faux; }
static unsigned int call_graph_wait(void) { printf("A call_graph_wait\n"); return 1000; }
/* suite 1 : la capture écartée par un appel (sa logique : test-son-capture-appel-b1lte.sh) ;
 * notée seulement avec CAPTURE=1, pour que les autres listes restent celles d'avant */
static int cap_ecarte(bool real, int *k) { if (!getenv("CAPTURE")) return 0; printf("A cap_ecarte %d\n", real); (void)k; return 1; }
static int param_set_int(const char *s, const struct kernel_param *k);
static void iounmap(void *p) { (void)p; }
#define memset(p, v, n) (printf("A memset %s %d\n", (p) == call_r ? "call_r" : "call_w", (int)(n)), (p))
EOF
cat > "$T/main.h" <<'EOF'
/* essai MODE SEANCE VSS ECHEC_A OP... : OP 1 ou 0 (call=), iXXX (ipc=XXX, « _ » pour espace) */
int main(int argc, char **argv)
{
	int i;

	(void)argc;
#ifdef NEUF
	call_mode = atoi(argv[1]);
	if (getenv("HP"))
		call_speaker = 1;
	call_voies = getenv("VOIES") ? 1 : 0;
	call_libre = getenv("LIBRE") ? 1 : 0;
	call_bt = getenv("BT") ? 1 : 0;
	if (getenv("BT16"))
		call_bt_rate = 16000;
	if (getenv("BTOUT"))
		call_speaker = 2;
	mics_ret = getenv("MICS_KO") ? -EBUSY : 0;
	call_amp_mask = 2;
	/* des registres « comme trouvés », pour voir les masques agir */
	faux_sfr[ABOX_ROUTE_CTRL1 / 4] = 0x00009100;
	faux_sfr[ABOX_SPUM_CTRL0 / 4] = 0x00008880;
	faux_sfr[ABOX_SPUS_CTRL0 / 4] = 0x01f00002;
	faux_sfr[ABOX_SPUS_SBANK_RDMA4 / 4] = 0x3ff00123;
	faux_sfr[ABOX_SPUS_CTRL5 / 4] = 0x00000a53;
	faux_sfr[ABOX_SPUS_ASRC(3) / 4] = 0xfff12345;
	faux_sfr[(ABOX_SPUS_ASRC(3) + ASRC_FILTER_CTRL) / 4] = 0x00000001;
	faux_sfr[ABOX_ROUTE_CTRL0 / 4] = 0x00002021;
	faux_sfr[ABOX_SPUS_CTRL1 / 4] = 0x00000019;
	faux_sfr[ABOX_SPUS_CTRL_FC1 / 4] = 0x00000101;
	faux_sfr[ABOX_UAIF3_CTRL0 / 4] = 0x00000000;
	faux_sfr[ABOX_QCHANNEL_DISABLE / 4] = 0x0000000c;
	faux_cmu[CMU_DIV_UAIF3 / 4] = 0x10000007;
	faux_cmu[CMU_MUX_UAIF3 / 4] = 0x10000001;
	faux_pins[GPB2_CON / 4] = 0x00000000;
#endif
	seance_son = atoi(argv[2]);
	vss_cp = atoi(argv[3]);
	echec_a = atoi(argv[4]);
	for (i = 5; argv[i]; i++) {
		if (argv[i][0] == 'i') {
#ifdef IPC
			char *p;
			for (p = argv[i]; *p; p++)
				if (*p == '_')
					*p = ' ';
			printf("R ipc %d\n", ipc_set(argv[i] + 1, NULL));
#endif
			continue;
		}
#ifdef NEUF
		if (argv[i][0] == 's') {	/* s1, s0 : call_speaker écrit */
			int r = call_speaker_ops.set(argv[i] + 1, NULL);

			printf("R call_speaker=%s %d (call_amp_mask=%d)\n", argv[i] + 1, r, call_amp_mask);
			continue;
		}
#endif
		printf("R call=%s %d\n", argv[i], call_ops.set(argv[i], NULL));
	}
	return 0;
}
#ifdef NEUF
static int param_set_int(const char *s, const struct kernel_param *k) { (void)k; call_speaker = atoi(s); return 0; }
#else
static int param_set_int(const char *s, const struct kernel_param *k) { (void)s; (void)k; return 0; }
#endif
EOF
compile() {	# compile NOM FICHIER-C [DÉFINITIONS…]
	local n=$1 f=$2; shift 2
	{ echo '#include "stub.h"'; cat "$f"; echo '#include "main.h"'; } > "$T/$n.c"
	gcc -std=gnu11 -O1 -Wall -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable "$@" -I"$T" -o "$T/$n" "$T/$n.c" 2> "$T/$n.gcc"
}
cat "$T/appel.c" "$T/ipc.c" > "$T/neuf-src.c"
compile neuf "$T/neuf-src.c" -DNEUF -DIPC && pass "compilation : section d'appel et ipc_set (gcc -Wall)" || { fail "compilation (neuf)"; sed 's/^/    /' "$T/neuf.gcc" | head -20; fin; }
[ -s "$T/neuf.gcc" ] && { echo "  avertissements :"; sed 's/^/    /' "$T/neuf.gcc" | head; }
compile ref "$T/ref-call.c" && pass "compilation : call_set de 053-boot" || { fail "compilation (053-boot)"; sed 's/^/    /' "$T/ref.gcc" | head; fin; }
compile bx "$T/bx-call.c" && pass "compilation : call_set de beyondx" || { fail "compilation (beyondx)"; sed 's/^/    /' "$T/bx.gcc" | head; fin; }
actions() { grep -E '^(A|R) ' "$@"; }

# ------------------------------------------------------------ 1. par défaut
echo "--- 1. rien posé : comme 053-boot"
"$T/neuf" 0 0 0 -1 1 0 1 0 > "$T/d-neuf"; "$T/ref" 0 0 0 -1 1 0 1 0 > "$T/d-ref"
cmp -s <(actions "$T/d-neuf") <(actions "$T/d-ref") && pass "call=1, 0, 1, 0 : mêmes retours et mêmes actions que 053-boot" || { fail "défaut : différent de 053-boot"; diff <(actions "$T/d-ref") <(actions "$T/d-neuf") | head; }
[ "$(grep -c '^A ' "$T/d-neuf")" = 0 ] && pass "défaut : aucune action (ni message, ni mémoire, ni flux, ni amplis)" || fail "défaut : $(grep -c '^A ' "$T/d-neuf") action(s)"
grep -qx 'R call=1 -95' "$T/d-neuf" && pass "défaut : call=1 refusé (-EOPNOTSUPP), comme avant" || fail "défaut : call=1 pas refusé"
for c in "2 0 0" "2 0 1" "2 1 0" "0 1 1" "3 1 1"; do
	"$T/neuf" $c -1 1 0 > "$T/v"; "$T/ref" $c -1 1 0 > "$T/v-ref"
	cmp -s <(actions "$T/v") <(actions "$T/v-ref") && pass "call_mode, seance_son, vss_cp = $c : refusé, comme 053-boot" || fail "$c : pas comme 053-boot"
done
"$T/neuf" 0 0 0 -1 i1_0_0xa0 i2_4_11_0 > "$T/i0"
[ "$(grep -c '^A ' "$T/i0")" = 0 ] && [ "$(grep -c '^R ipc -1$' "$T/i0")" = 2 ] && pass "ipc sans seance_son : refusé (-EPERM), rien envoyé, marque du VSS non touchée" || { fail "ipc sans seance_son"; cat "$T/i0"; }

# ------------------------------------------------------------ 2. chemin réel
echo "--- 2. call_mode=2, seance_son=1, vss_cp=1 : le chemin réel"
"$T/neuf" 2 1 1 -1 1 1 0 0 > "$T/reel"
cat > "$T/reel.attendu" <<'EOF'
A memset call_r 16384
A memset call_w 16384
A ipc_send 0x1 0 0x50 0x2 -> 0
A ipc_send 0x1 0 0x60 0 -> 0
A ipc_send 0x2 0x4 0xb 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0xb 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0x14 0x4 0x91400000 0x500 0x4 -> 0
A ipc_send 0x2 0x4 0xe 0x4 0xbb80 0x10 0x2 -> 0
A ipc_send 0x3 0x2 0x14 0x2 0x92200000 0x500 0x4 -> 0
A ipc_send 0x3 0x2 0xe 0x2 0xbb80 0x10 0x2 -> 0
A ipc_send 0x2 0x4 0x10 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0x10 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0x11 0x4 0x1 0 0 -> 0
A ipc_send 0x3 0x2 0x11 0x2 0x1 0 0 -> 0
A rt_for_call 1 (call_on=1)
A vi_start (call_on=1)
A amps_power 0 (call_on=1)
A amps_apply (call_on=1)
R call=1 0
R call=1 0
A vi_stop (call_on=1)
A ipc_send 0x3 0x2 0x11 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0x11 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0xf 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0xf 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0xc 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0xc 0x4 0 0 0 -> 0
A ipc_send 0x1 0 0x50 0 -> 0
A rt_for_call 0 (call_on=0)
A amps_power 0 (call_on=0)
A amps_apply (call_on=0)
R call=0 0
R call=0 0
EOF
diff -u "$T/reel.attendu" <(actions "$T/reel") > "$T/dr" && pass "call=1 puis call=0 : 29 actions attendues (Audio Mode, Sound Type, RDMA4, WDMA2, flux, WDMA4, amplis) ; un second call=1 ou call=0 ne fait rien" || { fail "chemin réel : suite"; head -30 "$T/dr"; }
"$T/bx" 0 0 0 -1 1 0 > "$T/bx-t"
cmp -s <(actions "$T/reel" | grep -vE 'ipc_send 0x1 0 0x[56]0 ' | grep -v '^R call=[01] 0$') <(actions "$T/bx-t" | grep -v '^R call=[01] 0$') &&
	pass "chemin réel = call_set de beyondx (mêmes actions, même ordre, même call_on), plus Audio Mode et Sound Type" ||
	{ fail "chemin réel différent de beyondx"; diff <(actions "$T/bx-t") <(actions "$T/reel") | head -20; }
for k in 2 5; do	# un message refusé par le DSP : même suite de repli que beyondx
	"$T/neuf" 2 1 1 $((k + 2)) 1 0 > "$T/e"; "$T/bx" 0 0 0 $k 1 0 > "$T/e-bx"
	cmp -s <(actions "$T/e" | grep -vE 'ipc_send 0x1 0 0x[56]0 ') <(actions "$T/e-bx") &&
		pass "message n° $((k + 1)) des DMA refusé : arrêt des messages, flux, WDMA4 et amplis faits, retour d'erreur, comme beyondx" ||
		{ fail "échec au message $k : différent de beyondx"; diff <(actions "$T/e-bx") <(actions "$T/e") | head; }
done
"$T/neuf" 2 1 1 -1 i1_0_0xa0 > "$T/i1"
diff <(actions "$T/i1") <(printf 'A ioremap 0xf7f00000 4\nA writel 0\nA ipc_send 0x1 0 0xa0 -> 0\nR ipc 0\n') >/dev/null && pass "ipc avec seance_son et vss_cp : marque du VSS (0xf7f00000) remise à zéro, puis ABOX_START_VSS (S1)" || { fail "ipc en séance"; cat "$T/i1"; }
"$T/neuf" 0 1 0 -1 i1_0_0xa0 > "$T/i2"
diff <(actions "$T/i2") <(printf 'A ipc_send 0x1 0 0xa0 -> 0\nR ipc 0\n') >/dev/null && pass "ipc avec seance_son sans vss_cp : message seul, aucune mémoire du CP touchée" || { fail "ipc sans vss_cp"; cat "$T/i2"; }

# ------------------------------------------------------------ 3. simulation
echo "--- 3. call_mode=1 : la simulation"
"$T/neuf" 1 1 1 -1 1 0 > "$T/sim"
[ "$(grep -c '^A ' "$T/sim")" = 0 ] && pass "simulation : aucune action" || fail "simulation : $(grep -c '^A ' "$T/sim") action(s)"
liste() { sed -nE "s/^L snd-zrn-abox-b1lte: call( sim)? #([0-9]+): (.*) \((not sent|not done|sent, -?[0-9]+|done)\)$/\2 \3/p" "$1"; }
[ "$(liste "$T/sim" | wc -l)" = 27 ] && pass "simulation : 27 lignes numérotées (16 pour call=1, 11 pour call=0)" || fail "simulation : $(liste "$T/sim" | wc -l) lignes"
cmp -s <(liste "$T/sim") <(liste "$T/reel") && pass "simulation = chemin réel : mêmes lignes, mêmes valeurs, même ordre" || { fail "simulation différente du réel"; diff <(liste "$T/sim") <(liste "$T/reel") | head; }
[ "$(grep -c '(not sent)$' "$T/sim")" = 19 ] && pass "simulation : 19 messages « (not sent) »" || fail "simulation : $(grep -c '(not sent)$' "$T/sim") « not sent »"
grep -qx 'L snd-zrn-abox-b1lte: call sim #2: audio mode IN_CALL: ipc 1 ch 0 type 80 (0x2 0 0) (not sent)' "$T/sim" && pass "simulation : forme d'une ligne du journal" || fail "simulation : forme"
grep -qx 'L snd-zrn-abox-b1lte: call sim: call_mode=2 would do the following (seance_son=1 vss_cp=1)' "$T/sim" && pass "simulation : dit ce que ferait call_mode=2 avec les clés posées" || fail "simulation : annonce"
"$T/neuf" 1 0 0 -1 1 > "$T/sim0"
grep -qx 'L snd-zrn-abox-b1lte: call sim: call_mode=2 would refuse call=1 (seance_son=0 vss_cp=0)' "$T/sim0" && [ "$(grep -c '^A ' "$T/sim0")" = 0 ] && pass "simulation sans les clés : dit que call_mode=2 refuserait, aucune action" || fail "simulation sans clés"
grep -q 'sound type VOICE: ipc 1 ch 0 type 96 (0 0 0) (not sent)$' "$T/sim" && pass "simulation : écouteur (Sound Type VOICE) par défaut" || fail "simulation : type VOICE"
HP=1 "$T/neuf" 1 1 1 -1 1 > "$T/simhp"
grep -q 'sound type SPEAKER: ipc 1 ch 0 type 96 (0x1 0 0) (not sent)$' "$T/simhp" && pass "simulation : call_speaker=1, Sound Type SPEAKER" || fail "simulation : type SPEAKER"

# ------------------------------------------------------------ 4. texte
echo "--- 4. paramètres et reste du pilote"
grep -qx 'static bool seance_son;' "$D" && grep -qx 'module_param(seance_son, bool, 0600);' "$D" && pass "seance_son : 0 par défaut, root seulement (0600)" || fail "seance_son"
grep -qx 'static int vss_cp;' "$D" && grep -qx 'module_param(vss_cp, int, 0444);' "$D" && pass "vss_cp : paramètre de chargement, 0 par défaut" || fail "vss_cp"
grep -qx 'static int call_mode;' "$D" && grep -qx 'module_param(call_mode, int, 0444);' "$D" && pass "call_mode : 0 par défaut, fixé au chargement" || fail "call_mode"
g=$(grep -n 'if (vss_cp && !call_key()) {' "$D" | cut -d: -f1); m=$(grep -n 'ret = vss_cp ? mmu_map(IOVA_VSS, CP_VSS_PA' "$D" | cut -d: -f1)
[ -n "$g" ] && [ -n "$m" ] && [ "$g" -lt "$m" ] && sed -n "$g,$((g + 4))p" "$D" | grep -qx '		vss_cp = 0;' && pass "sondage : vss_cp sans seance_son ni call_libre remis à 0 avant toute projection" || fail "sondage : garde de vss_cp"
! grep -rqE 'seance_son|vss_cp|call_mode' "$ICI/../devices/samsung-beyond1lte/overlay/etc/modprobe.d" 2>/dev/null && pass "image : ni seance_son, ni vss_cp, ni call_mode dans modprobe.d" || fail "une clé dans modprobe.d"
# ------------------------------------------------------------ 5. la 0.6
echo "--- 5. call_libre et call_voies (0.6, shell 14)"
grep -qx 'static bool call_libre;' "$D" && grep -qx 'module_param(call_libre, bool, 0444);' "$D" && pass "call_libre : 0 par défaut, fixé au chargement" || fail "call_libre"
grep -qx 'static int call_voies;' "$D" && grep -qx 'module_param(call_voies, int, 0444);' "$D" && pass "call_voies : 0 par défaut, fixé au chargement" || fail "call_voies"
grep -qx 'static bool fw_no_uf_report;	/\* ztOS 0.6: off by default (it can act now) \*/' "$D" && pass "fw_no_uf_report : 0 par défaut (il a maintenant une empreinte de référence)" || fail "fw_no_uf_report par défaut"
! grep -rhv '^[[:space:]]*#' "$ICI/../devices/samsung-beyond1lte/overlay-son/etc/modprobe.d" "$ICI/../devices/samsung-beyond1lte/overlay/etc/modprobe.d" 2>/dev/null | grep -qE 'seance_son|vss_cp|call_mode|call_libre|call_voies|fw_no_uf_report' &&
	pass "image : aucune clé d'appel dans modprobe.d (ni call_libre, ni call_voies, ni fw_no_uf_report)" || fail "une clé d'appel dans modprobe.d"
# call_libre vaut seance_son pour le chemin réel, et rien de plus
LIBRE=1 "$T/neuf" 2 0 1 -1 1 1 0 0 > "$T/libre"
cmp -s <(actions "$T/libre") <(actions "$T/reel") && pass "call_libre=1 sans seance_son : le même chemin réel, action pour action" || { fail "call_libre : chemin différent"; diff <(actions "$T/reel") <(actions "$T/libre") | head; }
LIBRE=1 "$T/neuf" 2 0 0 -1 1 > "$T/libre0"
[ "$(grep -c '^A ' "$T/libre0")" = 0 ] && grep -qx 'R call=1 -95' "$T/libre0" && pass "call_libre=1 sans vss_cp : call=1 refusé, aucune action" || fail "call_libre sans vss_cp"
LIBRE=1 "$T/neuf" 0 0 1 -1 i1_0_0xa0 i1_0_0xa1 i1_0_0xa2 i1_0_0x50_2 i2_4_11_0 i0xa_0_5_48000_0 > "$T/libre-ipc"
diff <(actions "$T/libre-ipc") <(printf 'A ioremap 0xf7f00000 4\nA writel 0\nA ipc_send 0x1 0 0xa0 -> 0\nR ipc 0\nA ipc_send 0x1 0 0xa1 -> 0\nR ipc 0\nA ipc_send 0x1 0 0xa2 -> 0\nR ipc 0\nR ipc -1\nR ipc -1\nR ipc -1\n') > "$T/dli" &&
	pass "ipc avec call_libre : START, STOP et RESET_VSS passent ; Audio Mode, un message de DMA et une configuration sont refusés" || { fail "ipc avec call_libre"; cat "$T/dli"; }

# les voies : les valeurs attendues recalculées ici avec les formules de
# beyondx b05e159 audio/beyondx/zcall-uplink.sh (l.110-112, l.114-127, l.152,
# l.158-159, l.170-177, « off » l.191-199), sur les registres « comme trouvés »
# que main.h pose dans le faux ABOX
r1=0x00009100 m0=0x00008880 c0=0x01f00002 b4=0x3ff00123 c5=0x00000a53 ac=0xfff12345 fi=0x00000001
x8() { printf '%08x' "$(($1))"; }
e_c0=$(x8 "(c0 & ~0x1f00000) | (1 << 21)")
e_b4=$(x8 "(b4 & ~0x3ff00000) | (512 << 16)")
a=$(printf '%04x' $((0x2000 + (c5 & 0xf) * 0x100)))
e_ac=$(x8 "(ac & 0x000fff00) | 0x00900000 | 0xfc")
e_fi=$(x8 "fi | 0x40")
e_c0b=$(x8 "0x$e_c0 | (1 << 20)")
e_r1=$(x8 "(r1 & ~0xff) | 0x88")
e_r1ko=$(x8 "(r1 & ~0xff) | 0x11")
e_m0=$(x8 "(m0 & ~0x880) | 0x110")
voies_attendu() {	# $1 : la route de NSRC0/1 ; $2 : retour de call_mics ; $3 : hp
	cat <<EOF
A memset call_r 16384
A memset call_w 16384
A rt_for_call 1 (call_on=1)
A call_graph_wait
A ipc_send 0x1 0 0x50 0x2 -> 0
A ipc_send 0x1 0 0x60 $([ "$3" = 1 ] && echo 0x1 || echo 0) -> 0
A sfr+0200 <- $e_c0
A sfr+0230 <- $e_b4
A sfr+$a <- $e_ac
A sfr+${a%00}10 <- 00018000
A sfr+${a%00}14 <- 00001333
A sfr+${a%00}18 <- 00010000
A sfr+${a%00}1c <- 00000ccc
A sfr+${a%00}2c <- $e_fi
A sfr+0200 <- $e_c0b
A call_mics 1 hp=$3 -> $2
A sfr+0044 <- $1
A sfr+0300 <- $e_m0
A config 5 48000 0
A config 20 16 2
A config 6 48000 0
A config 21 32 2
A dspctl WDMA1_EN=On
A dspctl VPCMIN_DAI0_EN=On
A dspctl VPCMIN_DAI0_A=WDMA1
A ipc_send 0x2 0x4 0xb 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0xb 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0x14 0x4 0x91400000 0x500 0x4 -> 0
A ipc_send 0x2 0x4 0xe 0x4 0x7d00 0x10 0x2 -> 0
A ipc_send 0x3 0x2 0x14 0x2 0x92200000 0x500 0x4 -> 0
A ipc_send 0x3 0x2 0xe 0x2 0x7d00 0x10 0x2 -> 0
A ipc_send 0x2 0x4 0x10 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0x10 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0x11 0x4 0x1 0 0 -> 0
A ipc_send 0x3 0x2 0x11 0x2 0x1 0 0 -> 0
A vi_start (call_on=1)
A amps_power 0 (call_on=1)
A amps_apply (call_on=1)
R call=1 0
A vi_stop (call_on=1)
A ipc_send 0x3 0x2 0x11 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0x11 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0xf 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0xf 0x4 0 0 0 -> 0
A ipc_send 0x3 0x2 0xc 0x2 0 0 0 -> 0
A ipc_send 0x2 0x4 0xc 0x4 0 0 0 -> 0
A dspctl VPCMIN_DAI0_EN=Off
A dspctl WDMA1_EN=Off
$([ "$2" = 0 ] && echo "A call_mics 0 hp=0 -> 0")
A sfr+0044 <- $(x8 r1)
A sfr+0300 <- $(x8 m0)
A sfr+0200 <- $(x8 c0)
A sfr+0230 <- $(x8 b4)
A sfr+${a%00}2c <- $(x8 fi)
A sfr+${a%00}1c <- 00000000
A sfr+${a%00}18 <- 00000000
A sfr+${a%00}14 <- 00000000
A sfr+${a%00}10 <- 00000000
A sfr+$a <- $(x8 ac)
A ipc_send 0x1 0 0x50 0 -> 0
A rt_for_call 0 (call_on=0)
A amps_power 0 (call_on=0)
A amps_apply (call_on=0)
R call=0 0
EOF
}
VOIES=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/voies"
diff -u <(voies_attendu "$e_r1" 0 0 | grep .) <(actions "$T/voies") > "$T/dv" &&
	pass "call_voies=1 : graphe attendu avant Audio Mode ; RDMA4 vers SIFS0, banque, convertisseur 32 vers 48 kHz, micros, NSRC0/1 sur UAIF0, SIFM0/1, trois contrôles du DSP ; DMA à 32 kHz ; à call=0 tout rendu comme trouvé avant Audio Mode NORMAL" ||
	{ fail "call_voies : actions inattendues"; sed 's/^/    /' "$T/dv" | head -30; }
[ "$e_c0 $e_b4 $e_ac $e_fi $e_c0b $e_r1 $e_m0 $a" = "00200002 02000123 009123fc 00000041 00300002 00009188 00008110 2300" ] &&
	pass "formules de zcall-uplink.sh : valeurs de contrôle (SPUS_CTRL0 00200002 puis 00300002, banque 02000123, convertisseur 3 à 009123fc, filtre 41, ROUTE_CTRL1 9188, SPUM_CTRL0 8110)" ||
	fail "formules : $e_c0 $e_b4 $e_ac $e_fi $e_c0b $e_r1 $e_m0 $a"
VOIES=1 MICS_KO=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/voies-ko"
diff -u <(voies_attendu "$e_r1ko" -16 0 | grep .) <(actions "$T/voies-ko") > "$T/dvk" &&
	pass "call_voies, micros refusés (capture en cours, ou pas en réel) : NSRC0/1 sur SIFS0 (le remplaçant de beyondx), l'appel continue, pas de call_mics 0 à la fin" ||
	{ fail "call_voies, micros refusés"; sed 's/^/    /' "$T/dvk" | head -20; }
VOIES=1 HP=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/voies-hp"
diff -u <(voies_attendu "$e_r1" 0 1 | grep .) <(actions "$T/voies-hp") > "$T/dvh" && grep -q 'call_amp_mask=1, the bottom speaker' "$T/voies-hp" &&
	pass "call_voies, call_speaker=1 au décroché : Sound Type SPEAKER, micros au gain du haut-parleur, call_amp_mask=1" ||
	{ fail "call_voies en haut-parleur"; sed 's/^/    /' "$T/dvh" | head -20; }
VOIES=1 "$T/neuf" 2 1 1 -1 1 s1 s1 s0 0 s1 > "$T/voies-s"
diff <(actions "$T/voies-s" | grep -A40 '^R call=1 0' | sed -n '2,12p') <(printf 'A amps_power 0 (call_on=1)\nA amps_apply (call_on=1)\nA call_mics_gain hp=1\nA ipc_send 0x1 0 0x60 0x1 -> 0\nR call_speaker=1 0 (call_amp_mask=1)\nR call_speaker=1 0 (call_amp_mask=1)\nA amps_power 0 (call_on=1)\nA amps_apply (call_on=1)\nA call_mics_gain hp=0\nA ipc_send 0x1 0 0x60 0 -> 0\nR call_speaker=0 0 (call_amp_mask=2)\n') > "$T/dvs" &&
	[ "$(actions "$T/voies-s" | tail -n 1)" = 'R call_speaker=1 0 (call_amp_mask=2)' ] &&
	[ "$(grep -A40 '^R call=1 0' "$T/voies-s" | grep -c 'ipc_send 0x1 0 0x60')" = 2 ] &&
	pass "call_speaker écrit pendant l'appel : les amplis tout de suite (masque 1 puis 2), le gain des micros, PUIS Sound Type (SPEAKER, VOICE) ; la même valeur ou hors appel : rien" ||
	{ fail "call_speaker pendant l'appel"; cat "$T/dvs"; actions "$T/voies-s" | tail -n 3; }
"$T/neuf" 2 1 1 -1 1 s1 s0 0 > "$T/sans-s"
diff <(actions "$T/sans-s" | sed -n '/^R call=1 0$/,/^A vi_stop/p') <(printf '%s\n' 'R call=1 0' 'A ipc_send 0x1 0 0x60 0x1 -> 0' 'R call_speaker=1 0 (call_amp_mask=2)' \
	'A ipc_send 0x1 0 0x60 0 -> 0' 'R call_speaker=0 0 (call_amp_mask=2)' 'A vi_stop (call_on=1)') > "$T/dss" &&
	pass "sans call_voies : call_speaker pendant l'appel envoie seulement Sound Type (SPEAKER puis VOICE), amplis et micros pas touchés" || { fail "call_speaker sans call_voies"; cat "$T/dss"; }
"$T/neuf" 2 1 1 -1 s1 s0 > "$T/hors"
! grep -q '^A ' "$T/hors" && pass "call_speaker hors appel : rien envoyé" || fail "call_speaker hors appel"
"$T/neuf" 1 1 1 -1 1 s1 0 > "$T/sim-s"
[ "$(grep -c '^A ' "$T/sim-s")" = 0 ] && grep -q 'call sim: call_speaker=1 in the call: sound type SPEAKER: ipc 1 ch 0 type 96 (0x1 0 0) (not sent)' "$T/sim-s" &&
	pass "simulation : call_speaker pendant l'appel dit le Sound Type qu'il enverrait, rien envoyé" || { fail "simulation call_speaker"; grep 'call_speaker' "$T/sim-s"; }
VOIES=1 "$T/neuf" 1 1 1 -1 1 s1 0 > "$T/voies-sim"
[ "$(grep -c '^A ' "$T/voies-sim")" = 0 ] && pass "call_voies en simulation (call_mode=1) : aucune action (ni registre, ni message, ni micros, ni contrôle)" || { fail "voies en simulation : $(grep -c '^A ' "$T/voies-sim") action(s)"; grep '^A ' "$T/voies-sim" | head; }
liste2() { sed -n '/call streams on/q;p' "$1" | sed -nE "s/^L snd-zrn-abox-b1lte: call( sim)? #([0-9]+): (.*) \((not sent|not done|not written|not set|sent, -?[0-9]+|done|written|set, -?[0-9]+|on, 0)\)$/\2 \3/p"; }
[ "$(liste2 "$T/voies-sim" | wc -l)" = 36 ] && cmp -s <(liste2 "$T/voies-sim") <(liste2 "$T/voies") &&
	pass "call_voies : la simulation de call=1 dit les 36 étapes du réel, mêmes registres, mêmes valeurs, même ordre" ||
	{ fail "voies : simulation différente du réel ($(liste2 "$T/voies-sim" | wc -l) lignes)"; diff <(liste2 "$T/voies-sim") <(liste2 "$T/voies") | head; }
grep -qx "L snd-zrn-abox-b1lte: call sim #6: rx: RDMA4's bank: sfr+0230 <- $e_b4 (not written)" "$T/voies-sim" && grep -q 'call sim: call_speaker=1 in the call: call_amp_mask=1' "$T/voies-sim" &&
	pass "call_voies en simulation : forme d'une ligne, et call_speaker pendant l'appel simulé" || { fail "voies en simulation : forme"; grep 'call sim' "$T/voies-sim" | sed -n '5,10p'; }
g=$(grep -n '^static int call_mics(bool on, bool speaker)$' "$D" | cut -d: -f1)
[ -n "$g" ] && sed -n "$g,$((g + 14))p" "$D" | grep -q 'if (on && mic_mode != MIC_REAL)' && sed -n "$g,$((g + 14))p" "$D" | grep -q "if (on && (cap_mic || mic_on))" &&
	pass "call_mics : micros en réel seulement (mic_mode 3), jamais pris à une capture en cours" || fail "call_mics : gardes"
grep -q '"b3afb1a41154630f25284e2358af0b28936e6e8cc508d4552cfd56bf99bc57e8";' "$D" && sed -n '/^static void patch_firmware(void)/,/^}/p' "$D" | grep -q 'if (w\[0\] != 0xe3700001 || w\[1\] != 0x0a000001) {' &&
	pass "fw_no_uf_report : empreinte du calliope_dram.bin du S10, mots vérifiés avant l'écriture" || fail "fw_no_uf_report"

# --- 6. call_bt (lot 6) : l'appel vers un casque Bluetooth, par UAIF3
grep -qx 'static int call_bt;' "$D" && grep -qx 'module_param(call_bt, int, 0444);' "$D" && pass "call_bt : 0 par défaut, fixé au chargement (né coupé)" || fail "call_bt"
"$T/neuf" 2 1 1 -1 s2 > "$T/bt0"; VOIES=1 "$T/neuf" 2 1 1 -1 s2 > "$T/bt1"
grep -qx 'R call_speaker=2 -22 (call_amp_mask=2)' "$T/bt0" && grep -qx 'R call_speaker=2 -22 (call_amp_mask=2)' "$T/bt1" &&
	pass "call_speaker=2 refusé (-EINVAL) sans call_bt, avec ou sans call_voies" || { fail "call_speaker=2 sans call_bt"; cat "$T/bt0" "$T/bt1" | grep '^R'; }
# valeurs attendues, recalculées ici depuis les sources (mixer_paths, abox_cmpnt_v20.c, abox_soc.h, cmucal-sfr.c)
x8() { printf '%08x' "$(($1))"; }
r0=0x00002021 s1=0x00000019 fc=0x00000101 q=0x0000000c dv=0x10000007 mx=0x10000001
bt_regs() {	# $1 : débit
	local ratio=$(( 1179648000 / 16 / ($1 * 32) - 1 ))
	printf '%s\n' 'A dspctl WDMA3_EN=On' 'A dspctl RDMA6_A=WDMA3' 'A dspctl RDMA6_EN=On' \
		"A sfr+0218 <- $(x8 "(fc & ~0xe) | (2 << 1)")" \
		"A sfr+0204 <- $(x8 "(s1 & ~0xf0000) | (6 << 16)")" \
		"A sfr+0298 <- $(x8 "(12288000 * 2 + $1) / (2 * $1) - 1")" \
		"A config 3 $1 0" 'A config 18 16 2' \
		"A sfr+0040 <- $(x8 "(r0 & ~0xf000) | (3 << 12)")" \
		'A pins+0040 <- 00002222' \
		"A cmu+1838 <- $(x8 "(dv & ~0x1ff) | $ratio")" \
		"A cmu+1018 <- $(x8 "mx & ~1")" \
		"A sfr+0534 <- $(x8 "(9 << 24) | (1 << 23) | (1 << 18) | (15 << 12)")" \
		"A sfr+0038 <- $(x8 "q | (1 << 5)")" \
		'A sfr+0530 <- 00000007' 'A sfr+0044 <- 000091bb' 'A sfr+0300 <- 00008110' \
		'A config 5 48000 0' 'A config 20 16 2' 'A config 6 48000 0' 'A config 21 16 2' \
		'A dspctl WDMA1_EN=On' 'A dspctl VPCMIN_DAI0_EN=On' 'A dspctl VPCMIN_DAI0_A=WDMA1'
}
bt_vu() { actions "$1" | sed -n '/^A sfr+0200 <- 00300002$/,/^A ipc_send 0x2 0x4 0xb /p' | sed '1d;$d'; }
BT=1 BTOUT=1 VOIES=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/bt"
diff -u <(bt_regs 8000) <(bt_vu "$T/bt") > "$T/dbt" &&
	pass "call_bt, 8 kHz : RDMA6 depuis WDMA3, flux 6 vers SIFS2, SIFS2 à 8000, UAIF3 sur SIFS2, broches gpb2 en fonction 2, horloge de UAIF3 à 256 kHz (rapport 287), UAIF3 maître I2S 16 bits 2 voies, NSRC0/1 sur UAIF3 (0xbb), sans micros" ||
	{ fail "call_bt : écritures inattendues"; sed 's/^/    /' "$T/dbt" | head -30; }
BT=1 BT16=1 BTOUT=1 VOIES=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/bt16"
diff -u <(bt_regs 16000) <(bt_vu "$T/bt16") > /dev/null &&
	pass "call_bt, 16 kHz (mSBC) : SIFS2 à 16000, horloge de UAIF3 à 512 kHz (rapport 143)" || fail "call_bt 16 kHz"
grep -q 'ipc_send 0x1 0 0x60 0x3 -> 0' "$T/bt" && ! grep -q 'call_mics 1' "$T/bt" && grep -q 'call_amp_mask=0, no amp (Bluetooth)' "$T/bt" &&
	pass "call_bt : Sound Type BTVOICE (3), aucun micro, aucun ampli" || fail "call_bt : type, micros ou amplis"
diff <(actions "$T/bt" | sed -n '/^A dspctl WDMA1_EN=Off$/,/^A ipc_send 0x1 0 0x50 0 /p') <(printf '%s\n' 'A dspctl WDMA1_EN=Off' 'A dspctl RDMA6_EN=Off' \
	"A sfr+0530 <- 00000000" "A sfr+0038 <- $(x8 q)" "A sfr+0534 <- 00000000" "A cmu+1018 <- $(x8 mx)" "A cmu+1838 <- $(x8 dv)" \
	"A sfr+0040 <- $(x8 r0)" 'A sfr+0298 <- 00000000' "A sfr+0204 <- $(x8 s1)" "A sfr+0218 <- $(x8 fc)" 'A pins+0040 <- 00000000' \
	'A sfr+0044 <- 00009100' 'A sfr+0300 <- 00008880' 'A sfr+0200 <- 01f00002' 'A sfr+0230 <- 3ff00123' \
	'A sfr+232c <- 00000001' 'A sfr+231c <- 00000000' 'A sfr+2318 <- 00000000' 'A sfr+2314 <- 00000000' 'A sfr+2310 <- 00000000' \
	'A sfr+2300 <- fff12345' 'A ipc_send 0x1 0 0x50 0 -> 0') > "$T/dbo" &&
	pass "call_bt, fin de l'appel : RDMA6 coupé, UAIF3, ROUTE_CTRL0, SPUS_CTRL1, SPUS_CTRL_FC1 et les broches rendus comme trouvés, avant Audio Mode NORMAL" ||
	{ fail "call_bt : fin de l'appel"; cat "$T/dbo"; }
LIBRE=1 BT=1 BTOUT=1 VOIES=1 "$T/neuf" 2 0 1 -1 1 > "$T/btlibre"
! grep -q 'A pins+\|A cmu+\|0x60 0x3' "$T/btlibre" && grep -q 'Bluetooth (call_speaker=2) needs seance_son=1' "$T/btlibre" && grep -q 'ipc_send 0x1 0 0x60 0 -> 0' "$T/btlibre" &&
	pass "call_bt sans seance_son (image, call_libre) : pas de Bluetooth, l'appel passe à l'écouteur (règle 11)" || { fail "call_bt hors séance"; grep -E 'Bluetooth|0x60' "$T/btlibre"; }
BT=1 BTOUT=1 VOIES=1 "$T/neuf" 1 1 1 -1 1 0 > "$T/btsim"
[ "$(grep -c '^A ' "$T/btsim")" = 0 ] && grep -q "call sim #.*bt: UAIF3 master, speaker and mic on: sfr+0530 <- 00000007 (not written)" "$T/btsim" && grep -q 'call sim #.*bt: gpb2-0..3 as aud-i2s3_bus (function 2): pins+0040 <- 00002222 (not written)' "$T/btsim" &&
	pass "call_bt en simulation : chaque écriture dite avec sa valeur, aucune faite" || { fail "call_bt en simulation"; grep '^A ' "$T/btsim" | head -3; }
# vague 2, lot 1 : au casque pendant l'appel, puis retour à l'écouteur
BT=1 VOIES=1 "$T/neuf" 2 1 1 -1 1 s2 s0 0 > "$T/btmid"
apres() { actions "$1" | sed -n "/^$2\$/,/^R call_speaker=/p"; }
apres "$T/btmid" 'R call=1 0' | sed '1d' > "$T/aller"
diff <(head -n 1 "$T/aller"; sed -n '/^A dspctl WDMA3_EN=On$/,$p' "$T/aller" | grep -E 'WDMA3_EN|sfr\+0530|sfr\+0044|config 21|amps_power|call_mics_gain|0x60|^R ') \
	<(printf '%s\n' 'A call_mics 0 hp=0 -> 0' 'A dspctl WDMA3_EN=On' 'A sfr+0530 <- 00000007' 'A sfr+0044 <- 000091bb' 'A config 21 16 2' \
	'A amps_power 0 (call_on=1)' 'A ipc_send 0x1 0 0x60 0x3 -> 0' 'R call_speaker=2 0 (call_amp_mask=0)') > "$T/dal" &&
	pass "au casque pendant l'appel : micros éteints, voie Bluetooth posée (UAIF3, NSRC0/1 sur UAIF3), amplis éteints, Sound Type BTVOICE, sans gain des micros" ||
	{ fail "au casque pendant l'appel"; cat "$T/dal"; }
apres "$T/btmid" 'R call_speaker=2 0 (call_amp_mask=0)' | sed '1d' > "$T/retour"
diff <(grep -E 'RDMA6_EN=Off|sfr\+0530|pins\+0040|call_mics 1|sfr\+0044|config 21|call_mics_gain|0x60|^R ' "$T/retour") \
	<(printf '%s\n' 'A dspctl RDMA6_EN=Off' 'A sfr+0530 <- 00000000' 'A pins+0040 <- 00000000' 'A call_mics 1 hp=0 -> 0' 'A sfr+0044 <- 00009188' \
	'A config 21 32 2' 'A call_mics_gain hp=0' 'A ipc_send 0x1 0 0x60 0 -> 0' 'R call_speaker=0 0 (call_amp_mask=2)') > "$T/dre" &&
	pass "retour à l'écouteur pendant l'appel : voie Bluetooth rendue comme trouvée, micros rallumés, NSRC0/1 sur UAIF0, Sound Type VOICE" ||
	{ fail "retour à l'écouteur"; cat "$T/dre"; }
actions "$T/btmid" | sed -n '/^R call_speaker=0 0/,$p' | grep -q 'RDMA6_EN=Off' && fail "fin d'appel : Bluetooth défait deux fois" ||
	pass "fin de l'appel après le retour : rien du Bluetooth à défaire une seconde fois"
LIBRE=1 BT=1 VOIES=1 "$T/neuf" 2 0 1 -1 1 s2 0 > "$T/btlib"
grep -qx 'R call_speaker=2 -16 (call_amp_mask=2)' "$T/btlib" && ! grep -q 'A pins+\|0x60 0x3' "$T/btlib" &&
	pass "au casque pendant l'appel sans seance_son (image) : refusé (-EBUSY), rien écrit (règle 11)" || { fail "bascule hors séance"; grep '^R' "$T/btlib"; }
BT=1 VOIES=1 "$T/neuf" 1 1 1 -1 1 s2 s0 0 > "$T/btmsim"
[ "$(grep -c '^A ' "$T/btmsim")" = 0 ] && grep -q 'call sim #1: the old output undone' "$T/btmsim" && grep -q 'call sim #.*: bt: UAIF3 master, speaker and mic on: sfr+0530 <- 00000007 (not written)' "$T/btmsim" &&
	grep -q 'sound type BTVOICE: ipc 1 ch 0 type 96 (0x3 0 0) (not sent)' "$T/btmsim" &&
	pass "bascule en simulation : chaque écriture dite, aucune faite" || { fail "bascule en simulation"; grep -c '^A ' "$T/btmsim"; }

# --- 7. suite 1 : une capture ouverte cède au décroché (avant les voies)
CAPTURE=1 VOIES=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/cap"
actions "$T/cap" | awk '/^A cap_ecarte 1$/ { c = NR } /^A rt_for_call 1/ && !r { r = NR } /^A sfr\+0044/ && !s { s = NR } END { exit !(c && r && s && c < r && r < s) }' &&
	pass "décroché avec call_voies : la capture est écartée d'abord, avant le graphe et avant que NSRC0/1 soient pris" || { fail "capture au décroché"; actions "$T/cap" | head -8; }
CAPTURE=1 "$T/neuf" 2 1 1 -1 1 0 > "$T/cap0"
! grep -q 'cap_ecarte' "$T/cap0" && pass "sans call_voies : la capture n'est pas touchée (l'appel ne prend ni micros ni WDMA1)" || fail "capture sans voies"
CAPTURE=1 VOIES=1 "$T/neuf" 1 1 1 -1 1 0 > "$T/capsim"
grep -qx 'A cap_ecarte 0' "$T/capsim" && pass "simulation : la capture est seulement dite (cap_ecarte en simulation)" || fail "capture en simulation"

# le reste du pilote, hors des zones de la 0.6, identique à la fusion de 06-son
reste() {
	awk '
		NR == 1 { tete = 1 }
		tete { if ($0 == " */") tete = 0; next }
		/^#define +(ABOX_STOP_VSS|ABOX_RESET_VSS|SET_SIFM1_RATE|SET_SIFM1_FORMAT|SET_SIFS2_RATE|SET_SIFS2_FORMAT|ABOX_SPUS_CTRL5|ABOX_SPUS_SBANK_RDMA4|ABOX_SPUS_ASRC|ASRC_[A-Z0-9_]+|ABOX_UAIF3_CTRL[01]|ABOX_SIFS2_CNT|QCH_BCLK_UAIF3|CMU_MUX_UAIF3|CMU_DIV_UAIF3|GPB2_CON)[[:space:](]/ { next }
		/^\/\* ztOS 0\.6, call_bt: UAIF3, the Bluetooth chip.s PCM pins/ { z = 8 }
		z == 8 { if (/\*\/$/) z = 0; next }
		/^\/\* ==== 0\.6, attente du graphe : d/ { z = 5 }
		vide { vide = 0; if ($0 == "") next }	# la ligne vide qui suit un bloc de la 0.6
		z == 5 { if (/^\/\* ==== 0\.6, attente du graphe : fin/) { z = 0; vide = 1 } next }
		/^\/\* ==== chemin d.appel : d/ { z = 2 }
		z == 2 { if (/^\/\* ==== chemin d.appel : fin/) z = 0; next }
		/^static int ipc_set\(/ { z = 3 }
		z == 3 { if ($0 == "}") z = 0; next }
		/^\t\/\* ztOS 0\.5\.3, 053-son: vss_cp only with seance_son/ { z = 4 }
		z == 4 { if ($0 == "\t}") z = 0; next }
		/^\/\* ==== 0\.6, micros d.un appel : d/ { z = 6 }
		z == 6 { if (/^\/\* ==== 0\.6, micros d.un appel : fin/) { z = 0; vide = 1 } next }
		/^static int jack_sim_codec\(/ { z = 9 }	# 0.6 : corrigé (avertissements), essayé par test-son-jack
		z == 9 { if ($0 == "}") z = 0; next }
		# suite 1 : le bloc de la capture (écartée par un appel), essayé par test-son-capture-appel
		/^\/\* ---- capture: the microphones for applications/ { z = 10 }
		z == 10 { if (/^static const struct snd_pcm_ops cap_ops = \{/) z = 0; next }
		/^static int cap_ecarte\(bool real, int \*k\);/ { next }
		# suite 2 : le plafond à 0 dB (H2), essayé par test-son-vol0db ; et sa borne dans params_check
		/^\/\* ==== 0\.6, plafond à 0 dB \(H2\) : d/ { z = 11 }
		z == 11 { if (/^\/\* ==== 0\.6, plafond à 0 dB \(H2\) : fin/) z = 0; next }
		/^\tif \(vol_max < AMP_VOL_MIN \|\| vol_max > / { z = 12 }
		z == 12 { if ($0 == "\t}") z = 0; next }
		# 15 décembre (M3) : essayés par test-son-m3-b1lte
		/^static bool spk_route\(/ { z = 13 }
		z == 13 { if ($0 == "}") z = 0; next }
		/^static void amp_volume_write\(/ { z = 14 }
		z == 14 { if ($0 == "}") z = 0; next }
		/^static int abox_pcm_close\(/ { z = 15 }
		z == 15 { if ($0 == "}") z = 0; next }
		/^\/\* call_diag \(0\.6\): amp i on/ { z = 16 }
		z == 16 { if ($0 == "}") z = 17; next }
		z == 17 { z = 0; if ($0 == "") next }
		/^static int amp_etat\(int i, bool protection\);/ { z = 17; next }
		/^static int call_diag_get\(/ { z = 18 }
		z == 18 { if ($0 == "}") z = 0; next }
		/^static bool fw_no_uf_report/ { z = 7 }
		z == 7 && /^static int load_firmware\(/ { z = 0 }
		z == 7 { next }
		{ print }' "$1"
}
reste "$D" > "$T/r-neuf"; reste "$T/pilote-ref2.c" > "$T/r-ref"
[ "$(wc -l < "$T/r-ref")" -gt 4500 ] && diff "$T/r-ref" "$T/r-neuf" > "$T/dreste" &&
	pass "reste du pilote ($(wc -l < "$T/r-ref") lignes : amplis, codec, prise jack, flux, DSP, sondage) identique à la fusion de 06-son $REF2" ||
	{ fail "le reste du pilote a changé"; head -20 "$T/dreste"; }
fin
