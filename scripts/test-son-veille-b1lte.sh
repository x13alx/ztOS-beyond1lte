#!/bin/bash
# test-son-veille-b1lte : essai à vide de la reprise des amplis après une
# veille dans snd-zrn-abox-b1lte (correction (b), points 1 et 2, décision de
# x13alx du 2026-12-06 : docs/journal.md, « reprise de V2 et V3a »). Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-06, ztOS 0.5.
#
#   scripts/test-son-veille-b1lte.sh
#
# Rapide, natif (gcc de WSL, pas de noyau) : la section « amps-kept » du
# pilote (de « >>> amps-kept » à « <<< amps-kept ») est tirée TELLE QUELLE de
# kernel/beyond1lte/son/snd-zrn-abox-b1lte.c et compilée avec des bouchons :
# - un faux regmap à deux mémoires par ampli, le CACHE et la PUCE ;
#   regcache_cache_bypass choisit celle qu'on lit ; une lecture peut échouer ;
# - spk_ctl_read rend HALO_STATE de la fausse puce ;
# - amps_rescue et dsp_state_update ne font que se compter.
# Cas :
#   T0 le texte : la section, amp_rescue_fn appelle amps_resume, la
#      notification met amp_rescue_work sur system_freezable_wq (plus de
#      schedule_work), amp_rescue=1 (à la main) appelle toujours amps_rescue ;
#   K1 deux amplis gardés, protection en marche (HALO 2) : pas de remise à
#      zéro, amps_kept = 1 ;
#   K2 puce remise à zéro (pic du boost 0x4a), cache encore à 0x42 : remise à
#      zéro (la lecture passe bien par la puce, pas par le cache) ;
#   K3 DEVID illisible : remise à zéro ;
#   K4 protection en marche mais HALO_STATE 0 : remise à zéro ;
#   K5 protection chargée, pas en marche : HALO_STATE non lu, gardés ;
#   K6 un ampli jamais monté (regmap NULL) : remise à zéro ;
#   K7 rescue_always=1 : remise à zéro sans rien lire ;
#   K8 après chaque cas, le cache est rendu (bypass revenu à 0).
# Code de sortie : 0 seulement sans KO.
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
s=$(grep -n '^/\* >>> amps-kept' "$D" | cut -d: -f1)
e=$(grep -n '^/\* <<< amps-kept \*/' "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && [ "$s" -lt "$e" ] && pass "T0 section amps-kept : lignes $s à $e" ||
	{ fail "T0 section amps-kept introuvable"; echo "== $OK OK, $KO KO"; exit 1; }
sed -n "${s},${e}p" "$D" > "$T/kept.c"
grep -A3 '^static void amp_rescue_fn' "$D" | grep -q '^	amps_resume();$' &&
	pass "T0 amp_rescue_fn appelle amps_resume" || fail "T0 amp_rescue_fn"
grep -q '^		queue_work(system_freezable_wq, &amp_rescue_work);$' "$D" &&
	! grep -q 'schedule_work(&amp_rescue_work)' "$D" &&
	pass "T0 amp_rescue_work sur system_freezable_wq, plus de schedule_work" || fail "T0 file de travail"
grep -A6 '^static int amp_rescue_set' "$D" | grep -q '^	amps_rescue();$' &&
	pass "T0 amp_rescue=1 (à la main) remet toujours à zéro" || fail "T0 amp_rescue_set"

cat > "$T/pre.h" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
typedef unsigned int u32;
#define ZLOG "zrn: "
#define pr_info(...) printf(__VA_ARGS__)
#define READ_ONCE(x) (x)
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define module_param(n, t, p)
#define MODULE_PARM_DESC(n, d)
#define CS35L41_DEVID 0x0
#define CS35L41_BSTCVRT_PEAK_CUR 0x4808
#define CS35L41_BST_IPK_MASK 0x7f
#define CS35L41_CHIP_ID 0x35a40
#define BST_IPK_4100MA (((4100 - 1600) / 50) + 0x10)
#define HALO_ALG 0x400a4
#define HALO_STATE_RUN 2
struct mutex { int n; };
static struct mutex amp_lock, dsp_lock;
static void mutex_lock(struct mutex *m) { m->n++; }
static void mutex_unlock(struct mutex *m) { m->n--; }
struct regmap { int id; int bypass; int fail; u32 cache[2], chip[2]; u32 halo; };
struct i2c_client { int x; };
struct cs_dsp { bool running; };
struct amp {
	const char *name;
	struct i2c_client *client;
	struct regmap *regmap;
	struct cs_dsp dsp;
	bool fw_loaded, dsp_failed;
};
static int nreads, nhalo, nrescue, nstate;
static void regcache_cache_bypass(struct regmap *m, bool b) { m->bypass = b; }
static int regmap_read(struct regmap *m, u32 reg, unsigned int *v)
{
	int i = reg == CS35L41_DEVID ? 0 : 1;
	nreads++;
	if (m->fail) return -5;
	*v = m->bypass ? m->chip[i] : m->cache[i];
	return 0;
}
static int spk_ctl_read(struct amp *a, const char *name, int alg, u32 *v)
{
	nhalo++;
	*v = a->regmap->halo;
	return 0;
}
static void amps_rescue(void) { nrescue++; }
static void dsp_state_update(void) { nstate++; }
static struct i2c_client cl[2];
static struct regmap rm[2];
static struct amp amps[2] = { { "bottom speaker" }, { "earpiece" } };
EOF
cat > "$T/post.c" <<'EOF'
static void mise(int i, bool running, bool loaded)
{
	struct regmap *m = &rm[i];
	memset(m, 0, sizeof(*m));
	m->cache[0] = m->chip[0] = CS35L41_CHIP_ID;
	m->cache[1] = m->chip[1] = BST_IPK_4100MA;
	m->halo = HALO_STATE_RUN;
	amps[i].regmap = m; amps[i].client = &cl[i];
	amps[i].fw_loaded = loaded; amps[i].dsp_failed = false; amps[i].dsp.running = running;
}
int main(int argc, char **argv)
{
	int c = atoi(argv[1]);
	setvbuf(stdout, NULL, _IONBF, 0);
	mise(0, true, true); mise(1, true, true);
	rescue_always = 0;
	switch (c) {
	case 1: break;
	case 2: rm[0].chip[1] = 0x4a; break;		/* puce remise à zéro, cache ancien */
	case 3: rm[1].fail = 1; break;
	case 4: rm[0].halo = 0; break;
	case 5: mise(0, false, true); mise(1, false, false); rm[0].halo = 0; rm[1].halo = 0; break;
	case 6: amps[1].regmap = NULL; break;
	case 7: rescue_always = 1; break;
	}
	amps_resume();
	printf("RES rescue=%d kept=%u reads=%d halo=%d bypass=%d,%d locks=%d,%d\n",
	       nrescue, amps_kept, nreads, nhalo, rm[0].bypass, rm[1].bypass, amp_lock.n, dsp_lock.n);
	return 0;
}
EOF
{ cat "$T/pre.h"; echo '#line 1 "kept.c"'; cat "$T/kept.c"; cat "$T/post.c"; } > "$T/essai.c"
if gcc -std=gnu11 -O1 -Wall -Wno-unused-function -Wno-unused-variable -o "$T/essai" "$T/essai.c" 2> "$T/gcc.log"; then
	pass "compilation native de la section amps-kept (gcc -Wall)"
else
	fail "compilation"; sed 's/^/    /' "$T/gcc.log" | head -30; echo "== $OK OK, $KO KO"; exit 1
fi
[ -s "$T/gcc.log" ] && { echo "  avertissements :"; sed 's/^/    /' "$T/gcc.log" | head -20; }

r() { "$T/essai" "$1" > "$T/k$1.out"; grep '^RES' "$T/k$1.out"; }
k() {	# k CAS ATTENDU LIBELLÉ
	local v; v=$(r "$1")
	case "$v" in $2) pass "K$1 $3" ;; *) fail "K$1 $3 (vu : $v)"; sed 's/^/    /' "$T/k$1.out" ;; esac
}
k 1 'RES rescue=0 kept=1 reads=4 halo=2 bypass=0,0 locks=0,0' "deux amplis gardés, protection en marche : pas de remise à zéro"
grep -q 'amps kept through the sleep: not set up again' "$T/k1.out" && pass "K1 journal « amps kept through the sleep »" || fail "K1 journal"
k 2 'RES rescue=1 kept=0 reads=2 halo=0 bypass=0,0 locks=0,0' "puce remise à zéro, cache encore bon : remise à zéro (lecture de la puce)"
grep -q 'bottom speaker after the sleep: id 0x35a40, boost peak 0x4a, protection running: lost' "$T/k2.out" && pass "K2 journal : boost peak 0x4a, lost" || fail "K2 journal"
k 3 'RES rescue=1 kept=0 reads=3 halo=1 bypass=0,0 locks=0,0' "DEVID illisible (écouteur) : remise à zéro"
k 4 'RES rescue=1 kept=0 reads=2 halo=1 bypass=0,0 locks=0,0' "protection en marche mais HALO_STATE 0 : remise à zéro"
k 5 'RES rescue=0 kept=1 reads=4 halo=0 bypass=0,0 locks=0,0' "protection chargée sans marche, ou pas chargée : HALO non lu, gardés"
k 6 'RES rescue=1 kept=0 reads=2 halo=1 bypass=0,0 locks=0,0' "un ampli jamais monté : remise à zéro"
k 7 'RES rescue=1 kept=0 reads=0 halo=0 bypass=0,0 locks=0,0' "rescue_always=1 : remise à zéro sans rien lire"
pass "K8 cache rendu (bypass 0) et verrous rendus dans chaque cas (vérifié dans K1 à K7)"

echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
