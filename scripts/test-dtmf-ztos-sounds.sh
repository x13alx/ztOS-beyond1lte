#!/bin/bash
# test-dtmf-ztos-sounds : les tonalités du pavé fabriquées par ztos-sounds
# (correctif ztMETRO 0057), essayées par le gcc du PC, sans root, sans la racine
# arm64 ni le téléphone. Écrit pour ztOS beyond1lte, 2026-12-06 (branche
# interface-051, version corrective de la 0.5).
#
#   scripts/test-dtmf-ztos-sounds.sh
#
# ztmetro/ de omonullos-beyondx b05e159 reçoit nos correctifs (comme
# build-b1lte-image.sh) ; make_dtmf et load_sounds sont extraits TELS QUELS de
# sounds/ztos-sounds.c, avec les définitions dont ils ont besoin, et appelés
# par un petit programme (pas de PulseAudio) qui vérifie, pour les 12 touches :
# la durée (DTMF_FRAMES), le silence au début et à la fin (fondus), le niveau
# (au plus 0,6 de la pleine échelle), les deux fréquences normalisées par
# Goertzel (chacune au moins 10 fois au-dessus des cinq autres), puis qu'un son
# déjà chargé (un fichier de phone/) n'est pas remplacé.
#
# Variables : BX (défaut ~/src/omonullos-beyondx).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
die() { echo "test-dtmf-ztos-sounds: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = b05e159 ] || die "$BX n'est pas omonullos-beyondx b05e159"
command -v gcc > /dev/null || die "pas de gcc"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-dtmf.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
git -C "$BX" archive b05e159 ztmetro | tar -x -C "$T" --strip-components=1
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$T" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" || die "${p##*/} ne s'applique pas"
done
S=$T/sounds/ztos-sounds.c
{
	echo '#define _GNU_SOURCE'
	echo '#include <math.h>'
	echo '#include <stdbool.h>'
	echo '#include <stdint.h>'
	echo '#include <stdio.h>'
	echo '#include <stdlib.h>'
	echo '#include <string.h>'
	grep -E '^#define (RATE|SOUNDS|SOUND_[A-Z]+|KEY_TONE|DTMF_FRAMES|DTMF_FADE|CHOSEN)\b' "$S"
	grep -E '^struct sound \{' "$S"
	echo 'static struct sound sounds[SOUNDS];'
	echo 'static const char *sounds_dir = "(essai)";'
	echo 'static int loaded[SOUNDS];'
	echo 'static void load_sound(int i) { if (loaded[i]) { sounds[i].pcm = calloc(2, sizeof(int16_t)); sounds[i].frames = 1; } }'
	echo 'static void load_choices(void) {}'
	sed -n '/^static void make_dtmf(int index) {/,/^}/p' "$S"
	sed -n '/^static void load_sounds(void) {/,/^}/p' "$S"
	cat <<'C'
static double goertzel(const int16_t *pcm, size_t n, double f) {
	double w = 2 * M_PI * f / RATE, c = 2 * cos(w), s1 = 0, s2 = 0;
	for (size_t i = 0; i < n; i++) {
		double s = pcm[i * 2] + c * s1 - s2;
		s2 = s1; s1 = s;
	}
	return s1 * s1 + s2 * s2 - c * s1 * s2;
}
static int ok, ko;
static void verdict(int good, const char *what, int key) {
	static const char names[] = "0123456789*#";
	printf("%s  touche %c : %s\n", good ? "OK" : "KO", names[key], what);
	if (good) ok++; else ko++;
}
int main(void) {
	static const double f[7] = { 697, 770, 852, 941, 1209, 1336, 1477 };
	static const int want[12][2] = { {3,5},{0,4},{0,5},{0,6},{1,4},{1,5},{1,6},{2,4},{2,5},{2,6},{3,4},{3,6} };
	loaded[SOUND_DTMF + 5] = 1;	/* "5" : un fichier dans phone/ */
	load_sounds();
	for (int k = 0; k < 12; k++) {
		struct sound *s = &sounds[SOUND_DTMF + k];
		if (k == 5) {
			verdict(s->pcm && s->frames == 1, "le son du fichier gardé (pas fabriqué)", k);
			continue;
		}
		verdict(s->pcm && s->frames == DTMF_FRAMES, "fabriquée, 150 ms (DTMF_FRAMES)", k);
		if (!s->pcm) continue;
		int peak = 0, same = 1;
		for (size_t i = 0; i < s->frames; i++) {
			int a = abs(s->pcm[i * 2]);
			peak = a > peak ? a : peak;
			same = same && s->pcm[i * 2] == s->pcm[i * 2 + 1];
		}
		verdict(peak <= (int)(0.6 * 32767) + 1 && peak > 16000, "niveau entre 0,49 et 0,6 de la pleine échelle", k);
		verdict(same, "même son à gauche et à droite", k);
		verdict(s->pcm[0] == 0 && s->pcm[(s->frames - 1) * 2] == 0, "fondus : silence au début et à la fin", k);
		double e[7];
		for (int j = 0; j < 7; j++) e[j] = goertzel(s->pcm, s->frames, f[j]);
		double other = 0;
		for (int j = 0; j < 7; j++) if (j != want[k][0] && j != want[k][1] && e[j] > other) other = e[j];
		char what[96];
		snprintf(what, sizeof(what), "%.0f + %.0f Hz, chacune au moins 10 fois les autres", f[want[k][0]], f[want[k][1]]);
		verdict(e[want[k][0]] > 10 * other && e[want[k][1]] > 10 * other, what, k);
	}
	int others = 1;
	for (int i = 0; i < SOUNDS; i++) if ((i < SOUND_DTMF || i >= SOUND_DTMF + 12) && sounds[i].pcm) others = 0;
	printf("%s  aucun autre son fabriqué\n", others ? "OK" : "KO");
	if (others) ok++; else ko++;
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
C
} > "$T/essai.c"
grep -q '^static void make_dtmf(int index) {' "$T/essai.c" || die "make_dtmf absent de ztos-sounds.c (0057 manque ?)"
gcc -std=gnu11 -O1 -Wall -Wextra -Werror -o "$T/essai" "$T/essai.c" -lm || die "l'essai ne compile pas"
"$T/essai"
