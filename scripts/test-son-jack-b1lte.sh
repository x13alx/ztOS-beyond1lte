#!/bin/bash
# test-son-jack-b1lte.sh : essai à vide de la prise jack du pilote du son
# (kernel/beyond1lte/son/snd-zrn-abox-b1lte.c, section « prise jack »,
# jack_mode=1 : simulation). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-12, branche 06-son ; étude :
# docs/etudes/etude-son-jack.md.
#
# Rapide, natif (gcc de WSL, sans noyau, sans racine arm64) : la section est
# extraite telle quelle et compilée avec des remplaçants minimes ; on vérifie
# les écritures de réglage (valeurs de l'arbre d'origine), la détection
# (casque, écouteurs-micro, boutons, humidité, retrait) et qu'aucune écriture
# réelle n'existe dans la section ni dans jack_sim_set.
#   bash scripts/test-son-jack-b1lte.sh      (dans WSL)
set -u
ICI=$(cd "$(dirname "$0")" && pwd)
D=$ICI/../kernel/beyond1lte/son/snd-zrn-abox-b1lte.c
T=$(mktemp -d /tmp/son-jack.XXXXXX)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { OK=$((OK + 1)); echo "OK $*"; }
fail() { KO=$((KO + 1)); echo "KO $*"; }

s=$(grep -n "==== prise jack : début" "$D" | cut -d: -f1)
e=$(grep -n "==== prise jack : fin ====" "$D" | cut -d: -f1)
[ -n "$s" ] && [ -n "$e" ] && [ "$s" -lt "$e" ] && pass "section de la prise jack trouvée (l. $s à $e)" || { fail "section introuvable"; echo "== $OK OK, $KO KO"; exit 1; }
sed -n "${s},${e}p" "$D" > "$T/jack.c"

cat > "$T/essai.c" <<'EOF'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <stdlib.h>
typedef unsigned int u32;
typedef unsigned short u16;
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define module_param(a, b, c)
#define MODULE_PARM_DESC(a, b)
#include "jack.c"
static struct jack_state st;
static void ev(const char *w, int ohms)
{
	struct jack_report r;
	int e = !strcmp(w, "insert") ? JK_EV_INSERT : !strcmp(w, "remove") ? JK_EV_REMOVE :
		!strcmp(w, "timeout") ? JK_EV_TIMEOUT : JK_EV_READING;

	/* the codec's power: "off", "on+" (jack there), "on-" (none) */
	if (!strcmp(w, "off"))
		jack_power_off(&st, &r);
	else if (!strcmp(w, "on+") || !strcmp(w, "on-"))
		jack_power_on(&st, w[2] == '+', &r);
	else
		jack_step(&st, e, ohms, &r);
	if (r.mech >= 0) printf("R jack %s\n", r.mech ? "in" : "out");
	if (r.mech < 0 && r.headphone == 0) printf("R headphone gone\n");
	if (r.mech < 0 && r.headset == 0) printf("R headset gone\n");
	if (r.headphone == 1) printf("R headphone %d\n", r.ohms);
	if (r.headset == 1) printf("R headset %d\n", r.ohms);
	if (r.key >= 0) printf("R key %d %s\n", r.key, r.key_down ? "down" : "up");
	printf("E %s\n", jk_state_name[st.st]);
}
int main(int argc, char **argv)
{
	int i, n;

	if (!strcmp(argv[1], "setup")) {
		struct jack_write w[JACK_WRITES_MAX];

		n = jack_setup(w);
		for (i = 0; i < n; i++)
			printf("W %04x %04x %04x %s\n", w[i].reg, w[i].mask, w[i].val, w[i].what);
		return 0;
	}
	if (!strcmp(argv[1], "vote")) {	/* vote c+ s+ c- ... : capture, screen */
		unsigned int held = 0;

		for (i = 2; i < argc; i++) {
			n = codec_vote(&held, argv[i][0] == 'c' ? CODEC_FOR_CAPTURE : CODEC_FOR_SCREEN, argv[i][1] == '+');
			printf("V %s %d %u\n", argv[i], n, held);
		}
		return 0;
	}
	if (!strcmp(argv[1], "present")) {
		printf("P %d %d %d\n", jack_present(0x0000), jack_present(0x0010), jack_present(0xffef));
		return 0;
	}
	/* the others: "a,b,c" events, "reading" as a number */
	for (i = 1; i < argc; i++) {
		if (strchr("0123456789", argv[i][0]))
			ev("reading", atoi(argv[i]));
		else
			ev(argv[i], 0);
	}
	return 0;
}
EOF
if gcc -std=gnu11 -O1 -Wall -Wno-unused-function -Wno-unused-variable -I"$T" -o "$T/essai" "$T/essai.c" 2> "$T/gcc.log"; then
	pass "compilation native de la section (gcc -Wall)"
else
	fail "compilation"; sed 's/^/    /' "$T/gcc.log" | head -30; echo "== $OK OK, $KO KO"; exit 1
fi
[ -s "$T/gcc.log" ] && { echo "  avertissements :"; sed 's/^/    /' "$T/gcc.log" | head; }

# 1. le réglage, dans l'ordre de madera_extcon_probe, avec les valeurs de
# l'arbre d'origine (releves/06-live.dts, acc@1). Paliers des boutons : premier
# palier de madera_micd_levels >= max : 116 -> 37, 173 -> 43, 321 -> 51,
# 752 -> 60, 1257 -> 63 (0x25, 0x2b, 0x33, 0x3c, 0x3f).
"$T/essai" setup > "$T/setup"
cat > "$T/setup.attendu" <<'EOF'
W 02c8 0003 0003 gp switch 1 mode
W 02a3 f000 1000 micd bias start time
W 02a3 0f00 0700 micd rate
W 02a3 0002 0002 micd debounce time
W 02a4 00ff 0081 micd levels: all off
W 02a9 3f00 2500 micd level (button)
W 02a4 0001 0001 micd level on
W 02a9 003f 002b micd level (button)
W 02a4 0002 0002 micd level on
W 02a8 3f00 3300 micd level (button)
W 02a4 0004 0004 micd level on
W 02a8 003f 003c micd level (button)
W 02a4 0008 0008 micd level on
W 02a7 3f00 3f00 micd level (button)
W 02a4 0010 0010 micd level on
W 02a7 003f 003f micd level (unused)
W 02a6 3f00 3f00 micd level (unused)
W 02a6 003f 003f micd level (unused)
W 02c6 000f 0008 micd clamp mode JD1L_JD2L
W 1a06 0010 0010 micd clamp debounce
EOF
head -20 "$T/setup" | diff -u "$T/setup.attendu" - > "$T/d1" && pass "réglage : interrupteur, MICD, paliers des 5 boutons, pince JD1L_JD2L (20 écritures)" || { fail "réglage : début"; head -30 "$T/d1"; }
[ "$(wc -l < "$T/setup")" = 28 ] && pass "réglage : 28 écritures, toutes gardées (JACK_WRITES_MAX 32)" || fail "réglage : $(wc -l < "$T/setup") écritures"
cat > "$T/fin.attendu" <<'EOF'
W 02a3 00f0 0040 micd bias source MICBIAS2A
W 02a2 00f0 0000 micd sense
W 02a2 0007 0001 micd ground
W 0299 0007 0001 hpdet ground
W 041a 0007 0001 hpout2 ground
W 029b 0600 0200 hpdet starting range
W 1a06 0005 0005 jd1 jd2 debounce
W 02d3 0003 0003 jd1 jd2 on
EOF
tail -8 "$T/setup" | diff -u "$T/fin.attendu" - > "$T/d2" && pass "réglage : mode micro <0 1 4 0 1>, HPOUT2 (0x41a), plage HPDET 1 (résistance de 33 ohms), JD1 et JD2" || { fail "réglage : fin"; head -30 "$T/d2"; }

# 2. la détection
"$T/essai" insert 5 10 40 > "$T/hp"
printf 'E moisture\nR jack in\nE microphone\nE hpdet\nR headphone 7\nE idle\n' | diff -u - "$T/hp" > /dev/null && pass "écouteurs simples : jack, micro court, HPDET 40 - 33 = 7 ohms, casque sans micro" || { fail "écouteurs"; cat "$T/hp"; }
"$T/essai" insert 5 2000 65 100 30000 200 remove > "$T/hs"
printf 'E moisture\nR jack in\nE microphone\nE hpdet\nR headset 32\nE buttons\nR key 226 down\nE buttons\nR key 226 up\nE buttons\nR key 115 down\nE buttons\nR jack out\nR key 115 up\nE idle\n' | diff -u - "$T/hs" > "$T/d3" && pass "écouteurs-micro : casque à micro, bouton média, relâché, volume +, retrait (touche relâchée, jack sorti)" || { fail "écouteurs-micro"; cat "$T/d3"; }
args="insert"; for i in $(seq 100); do args="$args 5000"; done
"$T/essai" $args > "$T/eau"
! grep -q '^R' "$T/eau" && [ "$(tail -1 "$T/eau")" = "E idle" ] && [ "$(sed -n 100p "$T/eau")" = "E moisture" ] && pass "humidité : 100 lectures >= 2000 ohms, ignorée, rien d'annoncé" || fail "humidité"
"$T/essai" insert 5 timeout 50 > "$T/to"
printf 'E moisture\nR jack in\nE microphone\nE hpdet\nR headphone 17\nE idle\n' | diff -u - "$T/to" > /dev/null && pass "délai du micro dépassé : passe à HPDET, casque sans micro" || { fail "délai"; cat "$T/to"; }
"$T/essai" insert 5 40000 40 > "$T/oc"
grep -q '^R headset 7$' "$T/oc" && pass "circuit ouvert : micro déclaré (micd-open-circuit-declare 1)" || fail "circuit ouvert"
"$T/essai" insert insert remove remove > "$T/dbl"
printf 'E moisture\nE moisture\nR jack out\nE idle\nE idle\n' | diff -u - "$T/dbl" > /dev/null && pass "doublons d'entrée et de sortie sans effet" || { fail "doublons"; cat "$T/dbl"; }

# 2 bis. LDO18M avec l'écran (décision de x13alx du 2026-12-12, voie 2) : un seul
# propriétaire, deux raisons ; reprise au réveil, jack relu une fois
"$T/essai" vote s+ c+ s- c- c+ c+ c- > "$T/vote"
printf 'V s+ 1 2\nV c+ 0 3\nV s- 0 1\nV c- -1 0\nV c+ 1 1\nV c+ 0 1\nV c- -1 0\n' | diff -u - "$T/vote" > /dev/null && pass "LDO18M : allumé à la première raison, éteint à la dernière (écran, capture), doublons sans effet" || { fail "raisons de LDO18M"; cat "$T/vote"; }
[ "$("$T/essai" present)" = "P 1 0 1" ] && pass "présence lue dans 0x1886 : bit 0x10 à 0 = jack là (madera_jack_present, jd-use-jd2)" || fail "présence"
"$T/essai" insert 5 10 40 off on+ 5 10 40 > "$T/r1"
printf 'E moisture\nR jack in\nE microphone\nE hpdet\nR headphone 7\nE idle\nE idle\nE moisture\nE microphone\nE hpdet\nE idle\n' | diff -u - "$T/r1" > /dev/null && pass "réveil, mêmes écouteurs : détection refaite, rien d'annoncé" || { fail "réveil, mêmes écouteurs"; cat "$T/r1"; }
"$T/essai" insert 5 10 40 off on- > "$T/r2"
[ "$(tail -2 "$T/r2" | tr '\n' '|')" = "R jack out|E idle|" ] && pass "débranché écran éteint : « jack out » au réveil" || { fail "débranché écran éteint"; cat "$T/r2"; }
"$T/essai" off on+ 5 2000 65 > "$T/r3"
printf 'E idle\nE moisture\nR jack in\nE microphone\nE hpdet\nR headset 32\nE buttons\n' | diff -u - "$T/r3" > /dev/null && pass "branché écran éteint : vu au réveil, comme une entrée" || { fail "branché écran éteint"; cat "$T/r3"; }
"$T/essai" insert 5 10 40 off on+ 5 2000 65 > "$T/r4"
[ "$(tail -4 "$T/r4" | tr '\n' '|')" = "E hpdet|R headphone gone|R headset 32|E buttons|" ] && ! sed -n '7,$p' "$T/r4" | grep -q 'jack in' && pass "écouteurs changés écran éteint : seul le changement annoncé" || { fail "changement écran éteint"; cat "$T/r4"; }
"$T/essai" insert 5 2000 65 100 off on+ 5 2000 65 > "$T/r5"
[ "$(sed -n 9,10p "$T/r5" | tr '\n' '|')" = "R key 226 up|E idle|" ] && [ "$(tail -1 "$T/r5")" = "E buttons" ] && [ "$(sed -n '11,$p' "$T/r5" | grep -c '^R')" = 0 ] && pass "écran éteint, touche tenue : relâchée ; au réveil, boutons repris sans annonce" || { fail "touche à l'extinction"; cat "$T/r5"; }
args="insert 5 10 40 off on+"; for i in $(seq 100); do args="$args 5000"; done
"$T/essai" $args > "$T/r6"
[ "$(tail -2 "$T/r6" | tr '\n' '|')" = "R jack out|E idle|" ] && pass "au réveil, humidité à la place du jack : « jack out »" || { fail "humidité au réveil"; tail -4 "$T/r6"; }

# 3. aucune écriture réelle
! grep -vE '^[[:space:]]*(/\*|\*)' "$T/jack.c" | grep -qE 'writel|codec_write|codec_update|cwrite|regmap|spi_|gpiod_|gpio_set' && pass "section : aucune écriture (ni registre, ni codec, ni SPI, ni GPIO)" || fail "section : une écriture réelle"
f=$(sed -n '/^static int jack_sim_set/,/^}/p' "$D")
[ -n "$f" ] && ! grep -qE 'writel|codec_write|codec_update|cwrite|regmap|spi_|gpio|request_irq' <<<"$f" && pass "jack_sim_set : journal seul, ni écriture ni interruption" || fail "jack_sim_set"
grep -q 'if (jack_mode != 1)' <<<"$f" && pass "jack_sim refusé hors jack_mode=1" || fail "refus hors simulation"
grep -q '^module_param(jack_mode, int, 0444);' "$D" && grep -q '^static int jack_mode;' "$D" && pass "jack_mode 0444, 0 par défaut" || fail "jack_mode"
grep -q '^module_param_cb(jack_sim, &jack_sim_ops, NULL, 0200);' "$D" && pass "jack_sim en écriture seule (0200)" || fail "jack_sim"
g=$(sed -n '/^static int jack_sim_codec/,/^}/p;/^static int codec_screen_set/,/^}/p' "$D" | grep -vE '^[[:space:]]*(/\*|\*)')
[ -n "$g" ] && ! grep -qE 'call_usermodehelper|cap_codec_power|codec_write|codec_update|codec_power_up|writel|cwrite|request_irq|enable_irq|regmap' <<<"$g" && pass "écran et capture simulés : ni zacpm lancé, ni codec, ni interruption" || fail "jack_sim_codec ou codec_screen_set : une action réelle"
grep -q 'if (jack_mode != 1)' <<<"$(sed -n '/^static int codec_screen_set/,/^}/p' "$D")" && grep -q '^module_param_cb(codec_screen, &codec_screen_ops, NULL, 0200);' "$D" && pass "codec_screen : 0200, refusé hors jack_mode=1" || fail "codec_screen"
# la partie hors section (jack_sim, codec_screen) compilée aussi, avec des
# remplaçants des fonctions du noyau, puis menée comme par echo > paramètre
f2=$(grep -n '^module_param_cb(jack_sim, &jack_sim_ops, NULL, 0200);' "$D" | cut -d: -f1)
sed -n "${s},${f2}p" "$D" > "$T/jack2.c"
cat > "$T/essai2.c" <<'EOF'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#include <ctype.h>
typedef unsigned int u32;
typedef unsigned short u16;
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define ZLOG "snd-zrn-abox-b1lte: "
#define pr_info(...) printf(__VA_ARGS__)
#define module_param(a, b, c)
#define MODULE_PARM_DESC(a, b)
struct kernel_param { int x; };
struct kernel_param_ops { int (*set)(const char *, const struct kernel_param *); };
#define module_param_cb(n, o, a, p) static const struct kernel_param_ops *param_##n = o
#define EOPNOTSUPP 95
static bool sysfs_streq(const char *a, const char *b) { size_t l = strlen(b); return !strncmp(a, b, l) && (!a[l] || (a[l] == '\n' && !a[l + 1])); }
static void strscpy(char *d, const char *s, size_t n) { snprintf(d, n, "%s", s); }
static char *strim(char *s) { size_t l = strlen(s); while (l && isspace((unsigned char)s[l - 1])) s[--l] = 0; return s; }
static int kstrtoint(const char *s, int b, int *v) { char *e; *v = strtol(s, &e, b); return *e ? -EINVAL : 0; }
#include "jack2.c"
int main(int argc, char **argv)
{
	int i;

	jack_mode = atoi(argv[1]);
	for (i = 2; i < argc; i++)
		printf("= %s %d\n", argv[i], !strncmp(argv[i], "screen ", 7) ? param_codec_screen->set(argv[i] + 7, NULL) : param_jack_sim->set(argv[i], NULL));
	return 0;
}
EOF
if gcc -std=gnu11 -O1 -Wall -Wno-unused-function -Wno-unused-variable -I"$T" -o "$T/essai2" "$T/essai2.c" 2> "$T/gcc2.log" && [ ! -s "$T/gcc2.log" ]; then
	pass "partie hors section (jack_sim, codec_screen) : compilation native sans avertissement"
	"$T/essai2" 0 "screen on" insert > "$T/m0"
	[ "$(grep -c '^= .* -95$' "$T/m0")" = 2 ] && pass "jack_mode=0 : codec_screen et jack_sim refusés (EOPNOTSUPP)" || { fail "jack_mode=0"; cat "$T/m0"; }
	"$T/essai2" 1 insert "screen on" "reading 5" "reading 10" "reading 40" "screen off" remove "screen on" > "$T/m1"
	grep -q 'insert, codec off: not seen' "$T/m1" &&
	grep -q 'zacpm-b1lte codec on (not run): 0x57 bits 7:6 0x28 -> 0xe8' "$T/m1" &&
	grep -q 'jack set-up, 28 codec writes (not written)' "$T/m1" &&
	grep -q 'codec 1886 read once: jack present' "$T/m1" &&
	grep -q 'report headphone (7 ohms)' "$T/m1" &&
	grep -q 'zacpm-b1lte codec off (not run): 0x57 bits 7:6 0xe8 -> 0x28' "$T/m1" &&
	grep -q 'remove, codec off: not seen' "$T/m1" &&
	grep -q 'codec 1886 read once: jack absent' "$T/m1" &&
	[ "$(tail -3 "$T/m1" | head -1)" = "snd-zrn-abox-b1lte: jack sim: report jack out" ] &&
	pass "simulation de bout en bout : branché écran éteint, vu au rallumage, écouteurs ; débranché écran éteint, « jack out » au rallumage" || { fail "simulation de bout en bout"; cat "$T/m1"; }
	"$T/essai2" 1 "screen on" "capture on" "screen off" "capture off" > "$T/m2"
	[ "$(grep -c 'codec on (not run)' "$T/m2")" = 1 ] && [ "$(grep -c 'codec off (not run)' "$T/m2")" = 1 ] &&
	[ "$(grep -n 'codec off (not run)' "$T/m2" | cut -d: -f1)" -gt "$(grep -n 'capture off: LDO18M held by nobody' "$T/m2" | cut -d: -f1)" ] &&
	pass "capture pendant l'écran allumé, puis écran éteint : LDO18M gardé par la capture, éteint à sa fin seulement" || { fail "capture et écran"; cat "$T/m2"; }
	"$T/essai2" 1 "reading 5" > "$T/m3"
	grep -q 'refused: codec off' "$T/m3" && grep -q '^= reading 5 -11$' "$T/m3" && pass "codec éteint : aucune lecture acceptée (EAGAIN)" || { fail "lecture codec éteint"; cat "$T/m3"; }
else
	fail "partie hors section : compilation"; sed 's/^/    /' "$T/gcc2.log" | head -20
fi
c=$(sed -nE '/^static int cap_(prepare|hw_free|codec_power)\(/,/^}/p' "$D")
[ "$(grep -c '^static int cap_' <<<"$c")" = 3 ] && grep -q 'call_usermodehelper(argv\[0\], argv, envp, UMH_WAIT_PROC);' <<<"$c" && ! grep -qE 'codec_vote|CODEC_FOR_|jack_' <<<"$c" && pass "capture réelle : son code de LDO18M inchangé, pas encore relié aux raisons (attend l accord)" || fail "capture réelle : changée ou reliée aux raisons avant l accord"
echo "== $OK OK, $KO KO"
[ "$KO" = 0 ]
