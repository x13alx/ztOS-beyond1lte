#!/bin/bash
# test-son-capture-appel-b1lte.sh : une capture ouverte qui cède à un appel
# décroché (pilote du son, section « capture écartée par un appel »,
# cap_ecarte ; et les gardes de cap_open, cap_hw_params, cap_prepare,
# cap_trigger, cap_hw_free, cap_close). Écrit pour ztOS beyond1lte par x13alx,
# avec Claude (Anthropic), 2026-12-14, branche 06-s14-son (0.6, suite 1, lot 1).
#
# Rapide, natif (gcc de WSL, sans noyau) : la section est extraite telle quelle
# et compilée avec des remplaçants qui notent chaque action (ALSA, DSP,
# micros, LDO18M, routes) ; les gardes sont contrôlées sur le texte du pilote.
#   bash scripts/test-son-capture-appel-b1lte.sh      (dans WSL)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
T=$(mktemp -d /tmp/son-capture.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }
fin() { echo "== $OK OK, $KO KO"; [ "$KO" = 0 ]; exit; }

s=$(grep -n "==== 0.6, capture écartée par un appel : début" "$D" | cut -d: -f1)
e=$(grep -n "==== 0.6, capture écartée par un appel : fin ====" "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && [ "$s" -lt "$e" ] && pass "section trouvée (l. $s à $e)" || { fail "section introuvable"; fin; }
sed -n "${s},${e}p" "$D" > "$T/cap.c"
cp "$ICI/test-son-capture-appel-b1lte.c" "$T/essai.c" 2>/dev/null || cat > "$T/essai.c" <<'FIN'
#include <stdio.h>
#include <stdlib.h>
#include <stdbool.h>
#include <string.h>
typedef unsigned int u32;
#define ZLOG "snd-zrn-abox-b1lte: "
#define pr_info(...) printf("L " __VA_ARGS__)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
enum { SNDRV_PCM_STATE_OPEN, SNDRV_PCM_STATE_SETUP, SNDRV_PCM_STATE_PREPARED, SNDRV_PCM_STATE_RUNNING,
       SNDRV_PCM_STATE_DISCONNECTED = 8 };
#define PCM_PLTDAI_HW_FREE 15
#define PCM_PLTDAI_CLOSE 12
struct snd_pcm_runtime { int state; };
struct snd_pcm_substream { struct snd_pcm_runtime *runtime; };
static struct snd_pcm_runtime rt;
static struct snd_pcm_substream sub = { &rt };
static struct snd_pcm_substream *cap_ouvert, *cap_active;
static bool cap_ecartee, cap_mic, cap_ldo, mic_on, verrou;
static int mutex;
#define mic_lock mutex
static void snd_pcm_stream_lock_irqsave(struct snd_pcm_substream *s, unsigned long f) { (void)s; (void)f; verrou = true; printf("A verrou\n"); }
static void snd_pcm_stream_unlock_irqrestore(struct snd_pcm_substream *s, unsigned long f) { (void)s; (void)f; verrou = false; printf("A deverrou\n"); }
static int snd_pcm_stop(struct snd_pcm_substream *s, int st) { printf("A stop %d (verrou %d)\n", st, verrou); s->runtime->state = st; return 0; }
static void mutex_lock(int *m) { (void)m; }
static void mutex_unlock(int *m) { (void)m; }
static int mic_switch(bool on, int g) { printf("A micros %d\n", on); (void)g; mic_on = on; return 0; }
static int cap_codec_power(bool on) { printf("A ldo %d\n", on); return 0; }
static int cap_msg(u32 t, u32 a, u32 b, u32 c) { printf("A dsp %u\n", t); (void)a; (void)b; (void)c; return 0; }
static void cap_routes_back(void) { printf("A routes\n"); }
#include "cap.c"
int main(int argc, char **argv)
{
	int k = 0;

	(void)argc;
	rt.state = atoi(argv[1]);
	cap_ouvert = atoi(argv[2]) ? &sub : NULL;
	cap_active = rt.state >= SNDRV_PCM_STATE_PREPARED ? &sub : NULL;
	cap_mic = mic_on = cap_ldo = rt.state >= SNDRV_PCM_STATE_PREPARED;
	cap_ecartee = atoi(argv[4]);
	printf("R %d\n", cap_ecarte(atoi(argv[3]), &k));
	printf("R ecartee=%d active=%d mic=%d ldo=%d\n", cap_ecartee, cap_active != NULL, cap_mic, cap_ldo);
	printf("R second %d\n", cap_ecarte(atoi(argv[3]), &k));
	return 0;
}
FIN
gcc -std=gnu11 -O1 -Wall -Wextra -Wno-unused-parameter -I"$T" -o "$T/essai" "$T/essai.c" 2> "$T/gcc" &&
	[ ! -s "$T/gcc" ] && pass "compilation de la section (gcc -Wall -Wextra), sans avertissement" || { fail "compilation"; head -20 "$T/gcc"; fin; }
a() { grep -E '^(A|R) ' "$1"; }

# une capture qui tourne (état RUNNING = 3), réel
"$T/essai" 3 1 1 0 > "$T/run"
diff <(a "$T/run") <(printf '%s\n' 'A verrou' 'A stop 8 (verrou 1)' 'A deverrou' 'A micros 0' 'A ldo 0' 'A dsp 15' 'A dsp 12' 'A routes' 'R 1' \
	'R ecartee=1 active=0 mic=0 ldo=0' 'R second 0') > "$T/d" &&
	pass "capture en cours : arrêtée DISCONNECTED sous son verrou, micros puis LDO18M éteints, WDMA1 HW_FREE puis CLOSE, routes rendues ; une seconde fois : rien" ||
	{ fail "capture en cours"; cat "$T/d"; }
grep -q 'call #1: a capture was open: stopped (DISCONNECTED)' "$T/run" && pass "dit au journal (call #n)" || fail "journal"
# ouverte, pas encore configurée (état OPEN = 0) : pas de stop ni de HW_FREE
"$T/essai" 0 1 1 0 > "$T/open"
diff <(a "$T/open") <(printf '%s\n' 'A verrou' 'A deverrou' 'A dsp 12' 'A routes' 'R 1' 'R ecartee=1 active=0 mic=0 ldo=0' 'R second 0') > "$T/d" &&
	pass "capture ouverte sans réglage : ni stop ni HW_FREE (rien à arrêter), CLOSE de WDMA1 et routes rendues" || { fail "capture ouverte"; cat "$T/d"; }
# aucune capture
"$T/essai" 3 0 1 0 > "$T/rien"
[ "$(a "$T/rien" | head -1)" = 'R 0' ] && ! grep -q '^A ' "$T/rien" && pass "aucune capture : rien" || fail "aucune capture"
# déjà écartée
"$T/essai" 3 1 1 1 > "$T/deja"
! grep -q '^A ' "$T/deja" && pass "capture déjà écartée : rien de plus" || fail "déjà écartée"
# simulation
"$T/essai" 3 1 0 0 > "$T/sim"
! grep -q '^A ' "$T/sim" && grep -q 'call sim #1: a capture is open: stopped (DISCONNECTED).*(not done)' "$T/sim" &&
	grep -q 'R ecartee=0' "$T/sim" && pass "simulation : dite, rien fait, la capture continue" || fail "simulation"

# les gardes, dans le texte du pilote
fn() { sed -n "/^static int $1(/,/^}/p" "$D"; }
fn cap_open | grep -q 'WRITE_ONCE(cap_ouvert, s);' && fn cap_open | grep -q 'if (READ_ONCE(call_on))' &&
	pass "cap_open : refusée pendant un appel ; la capture ouverte retenue (cap_ouvert)" || fail "cap_open"
fn cap_hw_params | grep -q 'if (cap_ecartee)' && pass "cap_hw_params : -ENODEV une fois écartée" || fail "cap_hw_params"
fn cap_prepare | grep -q 'if (cap_ecartee || READ_ONCE(call_on))' && pass "cap_prepare : -EBUSY pendant un appel ou une fois écartée (pas de reprise des micros)" || fail "cap_prepare"
fn cap_trigger | grep -q 'if (cap_ecartee)' && pass "cap_trigger : départ refusé, arrêt sans message à WDMA1 une fois écartée" || fail "cap_trigger"
fn cap_hw_free | grep -A6 'if (cap_ecartee)' | grep -q 'return 0;' && pass "cap_hw_free : une fois écartée, ni micros, ni LDO18M, ni WDMA1" || fail "cap_hw_free"
fn cap_close | grep -A4 'if (cap_ecartee)' | grep -q 'return 0;' && fn cap_close | grep -q 'WRITE_ONCE(cap_ouvert, NULL);' &&
	pass "cap_close : une fois écartée, ni CLOSE ni routes (l'appel les tient)" || fail "cap_close"
sed -n '/^static int call_run(/,/^}/p' "$D" | grep -B1 -A1 'cap_ecarte(real, &k);' | grep -q 'if (call_voies)' &&
	pass "call_run : cap_ecarte au décroché, avec call_voies seulement" || fail "call_run"
fin
