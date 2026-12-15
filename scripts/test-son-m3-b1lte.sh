#!/bin/bash
# test-son-m3-b1lte.sh : les trois corrections du pilote du son après la
# marche M3 du 15 décembre 2026 (3 h 31, BOOT #119, premier son en appel).
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic),
# 2026-12-15, branche 06-s14-son (0.6, veille, « son en appel (M3) »).
#
#  1. abox_pcm_close : PipeWire qui ferme sa sortie pendant un appel ne ferme
#     plus le flux temps réel (WDMA3, RDMA7) sous le VSS (son coupé après le
#     bouton haut-parleur, spk=0) ; à la fin de l'appel, rt_for_call le ferme ;
#  2. spk_route : l'écouteur en appel passe par sa protection (avant : gain 0
#     et « earpiece stays off », écouteur muet dans tout appel), au gain du
#     combiné de Samsung (gain_handset_rcv), sans dsp_vol_boost ;
#  3. call_diag : l'état réel des deux amplis (amp_bot, amp_rcv).
#
# Les vraies fonctions sont extraites du pilote et compilées avec des
# remplaçants qui notent ce qu'elles font. Chaque cas est aussi passé sur le
# pilote d'avant (mutant : l'ancien code remis) : il doit y échouer.
#   bash scripts/test-son-m3-b1lte.sh      (dans WSL, une seconde)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
T=$(mktemp -d /tmp/son-m3.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }

extrait() {	# extrait FICHIER : les fonctions essayées, dans l'ordre
	sed -n '/^static int amp_gain_now(int i)$/,/^}/p' "$1"
	sed -n '/^static void amp_volume_write(struct amp \*a)$/,/^}/p' "$1"
	sed -n '/^static bool spk_route(struct amp \*a, int i)$/,/^}/p' "$1"
	sed -n '/^static void rt_for_call(bool on)$/,/^}/p' "$1"
	sed -n '/^static int abox_pcm_close(struct snd_pcm_substream \*s)$/,/^}/p' "$1"
}

cat > "$T/stub.h" <<'EOF'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define BIT(n) (1u << (n))
#define ZLOG "z: "
#define min3(a, b, c) ((a) < (b) ? ((a) < (c) ? (a) : (c)) : ((b) < (c) ? (b) : (c)))
#define clamp(v, lo, hi) ((v) < (lo) ? (lo) : (v) > (hi) ? (hi) : (v))
enum { CS35L41_DAC_PCM1_SRC, CS35L41_AMP_GAIN_CTRL, CS35L41_AMP_DIG_VOL_CTRL, NREG };
#define CS35L41_INPUT_DSP_TX1 0x32
#define CS35L41_INPUT_SRC_ASPRX1 0x08
#define CS35L41_AMP_GAIN_PCM_MASK 0x3e0
#define CS35L41_AMP_GAIN_PCM_SHIFT 5
#define CS35L41_AMP_GAIN_PCM_MAX 20
#define CS35L41_AMP_PCM_VOL_MASK 0x3ff8
#define CS35L41_AMP_PCM_VOL_SHIFT 3
#define AMP_VOL_MUTE (-817)
struct device { int x; };
struct i2c_client { struct device dev; };
struct cs_dsp { bool running; };
struct amp {
	int *regmap;
	const char *name;
	bool fw_loaded, dsp_failed, dsp_reinit_due, dsp_routed, on;
	struct cs_dsp dsp;
	int gain_set;
	struct i2c_client *client;
};
static int regs[2][NREG];
static struct i2c_client cl[2];
static struct amp amps[2] = {
	{ regs[0], "bottom speaker", .client = &cl[0], .gain_set = -1 },
	{ regs[1], "earpiece", .client = &cl[1], .gain_set = -1 },
};
static void regmap_write(int *m, int r, int v) { m[r] = v; }
static void regmap_update_bits(int *m, int r, int mask, int v) { m[r] = (m[r] & ~mask) | (v & mask); }
#define dev_info(d, ...) printf(__VA_ARGS__)
static int dsp_lock;
static int mutex_trylock(int *l) { (void)l; return 1; }
static void mutex_unlock(int *l) { (void)l; }
static void spk_inputs(struct amp *a) { (void)a; }
static int spk_run(struct amp *a) { a->dsp.running = true; return 0; }
static void dsp_state_update(void) {}
static int call_on, amp_dsp = 3, earpiece_only;
static int gain_dual_bot = 17, gain_dual_rcv = 17, gain_handset_rcv = 16;
static int amp_volume = -200, dsp_vol_boost = 40, vol_max = -48, vol_cap = -48;
/* le flux temps réel et le côté AP */
static int graph = 1, rt_is_open, rt_run, ap_run, ap_open, rt_closes, amps_off, jiffies, last_sound;
static void *active, *cur_vdma;
struct snd_pcm_substream { int x; };
static int amp_on_work;
static void cancel_work_sync(int *w) { (void)w; }
static void rt_open(void) { rt_is_open = 1; }
static void rt_hw_params(void) {}
static void rt_prepare(void) {}
static void uaif_on(void) {}
static void uaif_off(void) {}
static void rt_trigger(bool on) { rt_run = on; }
static void rt_close(void) { if (rt_is_open) rt_closes++; rt_is_open = 0; }
static void amps_power(bool on) { if (!on) amps_off++; }
enum { PCM_PLTDAI_CLOSE, PCM_PLTDAI_HW_FREE };
static int pcm_msg(int t, int a, int b, int c) { (void)t; (void)a; (void)b; (void)c; return 0; }
#define HW0(t, a, b, c) pcm_msg(t, a, b, c)
EOF

cat > "$T/essai.c" <<'EOF'
#include "stub.h"
#include "f.c"
static int gain(int i) { return (regs[i][CS35L41_AMP_GAIN_CTRL] & CS35L41_AMP_GAIN_PCM_MASK) >> CS35L41_AMP_GAIN_PCM_SHIFT; }
static int vol(int i) { int v = (regs[i][CS35L41_AMP_DIG_VOL_CTRL] & CS35L41_AMP_PCM_VOL_MASK) >> CS35L41_AMP_PCM_VOL_SHIFT; return v >= 0x400 ? v - 0x800 : v; }
int main(int argc, char **argv)
{
	struct snd_pcm_substream s;
	const char *cas = argc > 1 ? argv[1] : "";

	amps[0].fw_loaded = amps[1].fw_loaded = true;
	if (!strcmp(cas, "rt-appel")) {
		/* M3 : l'appel garde le flux ; PipeWire ouvre puis ferme pendant l'appel */
		call_on = 1; rt_for_call(true);
		ap_open = 1; rt_open(); ap_run = 0;
		abox_pcm_close(&s);
		printf("pendant %d %d %d\n", rt_is_open, rt_run, rt_closes);
		call_on = 0; rt_for_call(false);
		printf("apres %d %d %d\n", rt_is_open, rt_run, rt_closes);
	} else if (!strcmp(cas, "rt-sans-appel")) {
		ap_open = 1; rt_open();
		abox_pcm_close(&s);
		printf("%d %d %d\n", rt_is_open, rt_closes, amps_off);
	} else if (!strcmp(cas, "ecouteur-appel")) {
		call_on = 1;
		int d = spk_route(&amps[1], 1);
		printf("%d %d %#x %d %d\n", d, gain(1), regs[1][CS35L41_DAC_PCM1_SRC], vol(1), amps[1].dsp_routed);
	} else if (!strcmp(cas, "ecouteur-musique")) {
		int d = spk_route(&amps[1], 1);
		printf("%d %d %d\n", d, gain(1), vol(1));
	} else if (!strcmp(cas, "ecouteur-sans-protection")) {
		call_on = 1; amps[1].dsp_failed = true;
		int d = spk_route(&amps[1], 1);
		printf("%d %d %d\n", d, gain(1), vol(1));
	} else if (!strcmp(cas, "bas-appel")) {
		call_on = 1;
		int d = spk_route(&amps[0], 0);
		printf("%d %d\n", d, gain(0));
	}
	return 0;
}
EOF

compile() {	# compile NOM FICHIER-DU-PILOTE
	mkdir -p "$T/$1"
	extrait "$2" > "$T/$1/f.c"
	cp "$T/stub.h" "$T/essai.c" "$T/$1/"
	gcc -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -I"$T/$1" -o "$T/$1/essai" "$T/$1/essai.c" 2> "$T/$1/gcc"
}
r() { "$T/$1/essai" "$2" | grep -v '^z: '; }

# le pilote d'avant : les trois corrections retirées (mutant)
sed -e 's/	if (graph \&\& !READ_ONCE(call_on))$/	if (graph)/' \
    -e 's/^	bool dsp = false, call_rcv = i == 1 \&\& READ_ONCE(call_on);$/	bool dsp = false, call_rcv = false;\n	if (i == 1 \&\& READ_ONCE(call_on))\n		goto route;/' \
    -e 's/^	if (dsp) {$/route:\n	if (dsp) {/' \
    -e 's/^	int boost = (a == \&amps\[1\] \&\& READ_ONCE(call_on)) ? 0 : dsp_vol_boost;$/	int boost = dsp_vol_boost;/' "$D" > "$T/avant.c"

compile neuf "$D" && [ ! -s "$T/neuf/gcc" ] && pass "compilation des fonctions du pilote (gcc -Wall), sans avertissement" ||
	{ fail "compilation"; head -20 "$T/neuf/gcc"; echo "== $OK OK, $KO KO"; exit 1; }
compile avant "$T/avant.c" || { fail "compilation du pilote d'avant (mutant)"; head "$T/avant/gcc"; }
[ "$(grep -c '^route:$' "$T/avant/f.c")" = 1 ] && [ "$(grep -c 'if (graph)$' "$T/avant/f.c")" = 1 ] &&
	pass "mutant : l'ancien code bien remis (goto route, rt_close sans garde, boost)" || fail "mutant mal fait"

# 1. le flux temps réel
[ "$(r neuf rt-appel | tr '\n' ' ')" = "pendant 1 1 0 apres 0 0 1 " ] &&
	pass "PipeWire ferme sa sortie pendant l'appel : WDMA3/RDMA7 restent ouverts et en marche ; fermés à la fin de l'appel" ||
	fail "rt pendant l'appel : $(r neuf rt-appel | tr '\n' ' ')"
[ "$(r avant rt-appel | head -n 1)" = "pendant 0 1 1" ] &&
	pass "… et le pilote d'avant y échoue comme M3 : fermés sous le VSS, rt_run resté vrai (rien ne les relance)" ||
	fail "mutant rt : $(r avant rt-appel | tr '\n' ' ')"
[ "$(r neuf rt-sans-appel)" = "0 1 1" ] &&
	pass "hors appel : fermeture comme avant (flux fermé, amplis coupés)" || fail "hors appel : $(r neuf rt-sans-appel)"

# 2. l'écouteur en appel
[ "$(r neuf ecouteur-appel)" = "1 16 0x32 -200 1" ] &&
	pass "écouteur en appel : par sa protection (DSP_TX1), gain 16 du combiné, volume sans dsp_vol_boost (-200)" ||
	fail "écouteur en appel : $(r neuf ecouteur-appel)"
[ "$(r avant ecouteur-appel)" = "0 0 0x8 -817 0" ] &&
	pass "… et le pilote d'avant y échoue comme M3 : gain 0, muet (-817), « earpiece stays off »" ||
	fail "mutant écouteur : $(r avant ecouteur-appel)"
[ "$(r neuf ecouteur-musique)" = "1 17 -160" ] &&
	pass "écouteur hors appel (stéréo) : inchangé, gain 17, dsp_vol_boost (-200 + 40)" || fail "écouteur musique : $(r neuf ecouteur-musique)"
[ "$(r neuf ecouteur-sans-protection)" = "0 0 -817" ] &&
	pass "garde-fou inchangé : protection en défaut, l'écouteur reste muet même en appel" || fail "sans protection : $(r neuf ecouteur-sans-protection)"
[ "$(r neuf bas-appel)" = "1 17" ] &&
	pass "haut-parleur du bas en appel : inchangé (protection, gain 17)" || fail "bas en appel : $(r neuf bas-appel)"
"$T/neuf/essai" ecouteur-appel | grep -q 'z: earpiece: AMP PCM Gain 16 (call on the earpiece, stock handset)' &&
	pass "journal : « AMP PCM Gain 16 (call on the earpiece, stock handset) »" || fail "journal de l'écouteur"

# 3. call_diag
grep -q '"amp_bot=%d%s amp_rcv=%d%s\\n",' "$D" &&
	sed -n '/^static int call_diag_get(/,/^}/p' "$D" | grep -q 'amp_etat(1, false), amp_etat(1, true) ? "p" : ""' &&
	pass "call_diag : amp_bot et amp_rcv en fin de ligne (1 allumé, p par la protection)" || fail "call_diag"
sed -n '/^static int amp_etat(int i, bool protection)$/,/^}/p' "$D" | grep -q 'READ_ONCE(amps\[i\].dsp_routed) : READ_ONCE(amps\[i\].on)' &&
	pass "amp_etat : lecture seule de on et dsp_routed" || fail "amp_etat"
# 4. (M3d, 15 décembre) les micros en appel : LDO18M d'abord, comme la capture
mkdir -p "$T/mic"
cat > "$T/mic/essai.c" <<'EOF'
#include <stdio.h>
#include <stdbool.h>
#include <errno.h>
#define MIC_REAL 3
static int mic_mode = MIC_REAL, mic_lock;
static bool cap_mic, mic_on, call_mic_held;
static int ldo_ok = 1, mic_ok = 1;
static void mutex_lock(int *l) { (void)l; }
static void mutex_unlock(int *l) { (void)l; }
static int call_mic_gain(bool s) { return s ? 0 : 12; }
static bool ldo;
static int cap_codec_power(bool on) { printf("ldo %s\n", on ? "on" : "off"); if (on && !ldo_ok) return -EIO; ldo = on; return 0; }
static int mic_switch(bool on, int g) { (void)g; printf("mics %s\n", on ? "on" : "off"); if (on && !ldo) return -ENODEV; if (on && !mic_ok) return -EIO; mic_on = on; return 0; }
#include "f.c"
int main(int argc, char **argv)
{
	if (argc > 1 && argv[1][0] == 'm') mic_ok = 0;
	printf("r %d\n", call_mics(true, false));
	printf("r %d\n", call_mics(false, false));
	return 0;
}
EOF
micsrc() { sed -n '/^static int cap_codec_power(bool on);/p;/^static bool call_ldo;/p;/^static int call_mics(bool on, bool speaker)$/,/^}/p' "$1"; }
micsrc "$D" > "$T/mic/f.c"
gcc -std=gnu11 -Wall -o "$T/mic/essai" "$T/mic/essai.c" 2> "$T/mic/gcc" && [ ! -s "$T/mic/gcc" ] &&
	[ "$("$T/mic/essai" | tr '\n' ' ')" = "ldo on mics on r 0 mics off ldo off r 0 " ] &&
	pass "micros en appel : LDO18M allumé AVANT les micros, coupé APRÈS eux à la fin de l'appel" ||
	{ fail "micros en appel : $("$T/mic/essai" 2>&1 | tr '\n' ' ')"; cat "$T/mic/gcc"; }
[ "$("$T/mic/essai" m | tr '\n' ' ')" = "ldo on mics on ldo off r -5 r 0 " ] &&
	pass "micros refusés : LDO18M rendu, l'erreur remontée (la voie montante prend le remplaçant)" ||
	fail "micros refusés : $("$T/mic/essai" m | tr '\n' ' ')"
# le pilote d'avant (sans LDO18M) : -19 comme en M3d
git -C "$ICI/.." show 105ca42a:kernel/beyond1lte/son/snd-zrn-abox-b1lte.c > "$T/avant-mic.c" 2>/dev/null ||
	git --git-dir="$(sed -n 's/^gitdir: //p' "$ICI/../.git" 2>/dev/null | tr -d '\r' | sed 's#^\([A-Za-z]\):#/mnt/\L\1#')" show 105ca42a:kernel/beyond1lte/son/snd-zrn-abox-b1lte.c > "$T/avant-mic.c" 2>/dev/null
{ echo 'static bool call_ldo;'; micsrc "$T/avant-mic.c"; } > "$T/mic/f.c"
gcc -std=gnu11 -Wall -Wno-unused-variable -Wno-unused-function -o "$T/mic/avant" "$T/mic/essai.c" 2>/dev/null &&
	[ "$("$T/mic/avant" | head -n 2 | tr '\n' ' ')" = "mics on r -19 " ] &&
	pass "… et le pilote d'avant (105ca42a) y donne -19, comme M3d" || fail "mutant micros : $("$T/mic/avant" 2>&1 | head -n 3 | tr '\n' ' ')"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
