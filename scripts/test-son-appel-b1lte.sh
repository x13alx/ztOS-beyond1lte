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
#   - le reste du pilote : identique, octet pour octet, à 053-boot.
#   bash scripts/test-son-appel-b1lte.sh      (dans WSL, dans un clone Git)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
REF=6778657		# 053-boot, le pilote d'avant ce lot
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
if git -C "$ICI/.." show "$REF:kernel/beyond1lte/son/snd-zrn-abox-b1lte.c" > "$T/pilote-ref.c" 2>/dev/null; then
	pass "pilote de référence : 053-boot $REF"
else
	fail "053-boot $REF introuvable (lancer dans un clone Git)"; fin
fi
sed -n '/^static int call_set(/,/^module_param_cb(call, /p' "$T/pilote-ref.c" > "$T/ref-call.c"
if git -C "$BX" show b05e159:audio/beyondx/snd-zrn-abox-bx.c > "$T/bx.c" 2>/dev/null; then
	sed -n '/^static int call_set(/,/^module_param_cb(call, /p' "$T/bx.c" > "$T/bx-call.c"
	pass "beyondx b05e159 : call_set extrait ($(wc -l < "$T/bx-call.c") lignes)"
else
	fail "beyondx b05e159 introuvable dans $BX"; fin
fi
# les constantes et les macros, telles que le pilote les définit
grep -E '^#define +(IPC_SYSTEM|IPC_PCMPLAYBACK|IPC_PCMCAPTURE|ABOX_SET_MODE|ABOX_SET_TYPE|ABOX_START_VSS|PCM_PLTDAI_OPEN|PCM_PLTDAI_CLOSE|PCM_PLTDAI_HW_PARAMS|PCM_PLTDAI_HW_FREE|PCM_PLTDAI_PREPARE|PCM_PLTDAI_TRIGGER|PCM_SET_BUFFER|IOVA_RDMA4|IOVA_WDMA2|CP_VSS_PA|CP_VSS_MAGIC|CALL_R|CALL_W)[[:space:](]' "$D" > "$T/const.h"
[ "$(wc -l < "$T/const.h")" = 19 ] && pass "19 constantes et macros reprises du pilote" || fail "constantes : $(wc -l < "$T/const.h") sur 19"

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
static u32 readl(void *p) { (void)p; return 0x12345678; }
static void writel(u32 v, void *p) { (void)p; printf("A writel %#x\n", v); }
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
		printf("R call=%s %d\n", argv[i], call_ops.set(argv[i], NULL));
	}
	return 0;
}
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
g=$(grep -n 'if (vss_cp && !READ_ONCE(seance_son)) {' "$D" | cut -d: -f1); m=$(grep -n 'ret = vss_cp ? mmu_map(IOVA_VSS, CP_VSS_PA' "$D" | cut -d: -f1)
[ -n "$g" ] && [ -n "$m" ] && [ "$g" -lt "$m" ] && sed -n "$g,$((g + 4))p" "$D" | grep -qx '		vss_cp = 0;' && pass "sondage : vss_cp sans seance_son remis à 0 avant toute projection" || fail "sondage : garde de vss_cp"
! grep -rqE 'seance_son|vss_cp|call_mode' "$ICI/../devices/samsung-beyond1lte/overlay/etc/modprobe.d" 2>/dev/null && pass "image : ni seance_son, ni vss_cp, ni call_mode dans modprobe.d" || fail "une clé dans modprobe.d"
# le reste du pilote, hors des cinq zones de ce lot, identique à 053-boot
reste() {
	awk '
		NR == 1 { tete = 1 }
		tete { if ($0 == " */") tete = 0; next }
		/^\/\* 1: the DSP sees the CP/ { z = 1 }
		z == 1 && /^static int rt_streams = 3;/ { z = 0 }
		/^\/\* ==== chemin d.appel : d|^static int call_set\(/ { z = 2 }
		z == 2 { if (/^module_param_cb\(call, &call_ops/) z = 0; next }
		/^\/\* ==== chemin d.appel : fin/ { next }
		/^static int ipc_set\(/ { z = 3 }
		z == 3 { if ($0 == "}") z = 0; next }
		/^\t\/\* ztOS 0.5.3, 053-son: vss_cp only with seance_son \*\/$/ { z = 4 }
		z == 4 { if ($0 == "\t}") z = 0; next }
		z == 1 { next }
		{ print }' "$1"
}
reste "$D" > "$T/r-neuf"; reste "$T/pilote-ref.c" > "$T/r-ref"
[ "$(wc -l < "$T/r-ref")" -gt 4000 ] && cmp -s "$T/r-neuf" "$T/r-ref" &&
	pass "reste du pilote ($(wc -l < "$T/r-ref") lignes : amplis, micro, codec, flux, DSP, sondage) identique à 053-boot" ||
	{ fail "le reste du pilote a changé"; diff "$T/r-ref" "$T/r-neuf" | head -20; }
fin
