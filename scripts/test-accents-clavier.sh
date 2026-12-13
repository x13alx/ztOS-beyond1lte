#!/bin/bash
# test-accents-clavier : les lettres accentuées du clavier de ztMETRO
# (correctif 0063), essayées par le gcc du PC et la libxkbcommon du PC, sans
# root, sans la racine arm64 ni le téléphone. Écrit pour ztOS beyond1lte,
# 2026-12-06 (branche interface-053, version corrective 0.5.1).
#
#   scripts/test-accents-clavier.sh
#
# ztmetro/ de omonullos-beyondx b05e159 reçoit nos correctifs (comme
# build-b1lte-image.sh). La table OSK_ACCENTS, utf8_put et la boucle de main
# qui donne une touche à chaque lettre accentuée sont extraites TELLES QUELLES
# de ztmetro.c, puis un petit programme vérifie :
# - les 16 lettres du français (à â æ ç é è ê ë î ï ô œ ù û ü ÿ) et « ö »
#   (correctif 0075, 2026-12-12), 17 en tout, chacune avec
#   sa capitale (towupper) et sous sa lettre de base ;
# - la table de touches compilée par xkbcommon comme le fait le shell (celle
#   par défaut, puis la nôtre par-dessus) : chaque code donne la lettre, et la
#   capitale avec shift, en UTF-8 ; utf8_put donne la même chose ;
# - aucun code des lettres accentuées ne retombe sur ceux des 24 émojis.
#
# Variables : BX (défaut ~/src/omonullos-beyondx).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
die() { echo "test-accents-clavier: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = b05e159 ] || die "$BX n'est pas omonullos-beyondx b05e159"
command -v gcc > /dev/null || die "pas de gcc"
XKB=$(ls /usr/lib/*-linux-gnu/libxkbcommon.so.0 /usr/lib/libxkbcommon.so.0 2>/dev/null | head -1 || true)
[ -n "$XKB" ] || die "pas de libxkbcommon.so.0 sur le PC"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-accents.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
git -C "$BX" archive b05e159 ztmetro | tar -x -C "$T" --strip-components=1
for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
	patch -d "$T" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" || die "${p##*/} ne s'applique pas"
done
Z=$T/ztmetro.c
grep -q '^static const struct osk_accent ' "$Z" || die "pas de table OSK_ACCENTS dans ztmetro.c (0063 absent ?)"
{
	cat <<'C'
#define _GNU_SOURCE
#include <locale.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wctype.h>
/* ce qu'il faut de xkbcommon (pas d'en-têtes sur le PC : la bibliothèque seule) */
struct xkb_context; struct xkb_keymap;
typedef uint32_t xkb_keysym_t;
struct xkb_rule_names { const char *rules, *model, *layout, *variant, *options; };
struct xkb_context *xkb_context_new(int flags);
void xkb_context_unref(struct xkb_context *);
struct xkb_keymap *xkb_keymap_new_from_names(struct xkb_context *, const struct xkb_rule_names *, int);
struct xkb_keymap *xkb_keymap_new_from_string(struct xkb_context *, const char *, int, int);
const char *xkb_keymap_key_get_name(struct xkb_keymap *, uint32_t);
int xkb_keymap_key_get_syms_by_level(struct xkb_keymap *, uint32_t, uint32_t, uint32_t, const xkb_keysym_t **);
int xkb_keysym_to_utf8(xkb_keysym_t, char *, size_t);
void xkb_keymap_unref(struct xkb_keymap *);
#define XKB_CONTEXT_NO_FLAGS 0
#define XKB_KEYMAP_FORMAT_TEXT_V1 1
#define XKB_KEYMAP_COMPILE_NO_FLAGS 0
#define KEY_F13 183
#define WLR_ERROR 1
#define wlr_log(level, ...) (fprintf(stderr, __VA_ARGS__), fputc('\n', stderr))
C
	sed -n '/^static const struct osk_accent /,/^};/p' "$Z"
	grep -E '^#define (OSK_N_ACCENTS|OSK_ACCENT_CODE0)\b' "$Z"
	sed -n '/^static void utf8_put(uint32_t cp, char out\[4\]) {/,/^}/p' "$Z"
	echo 'static char map[8192];'; echo 'static size_t used;'; echo 'static void accent_keys(struct xkb_keymap *base) {'
	echo '	struct { struct { struct xkb_keymap *keymap; } vkbd; } server = { { base } };'
	# la boucle de main, telle quelle (de son commentaire à son accolade)
	sed -n '/ztOS 0063: the accented letters, each on its own key/,/^        }$/p' "$Z"
	echo '}'
	cat <<'C'
static int ok, ko;
static void verdict(int good, const char *what) {
	printf("%s  %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	setlocale(LC_ALL, "C.UTF-8");
	static const uint32_t french[] = { 0xe0, 0xe2, 0xe6, 0xe7, 0xe9, 0xe8, 0xea, 0xeb, 0xee, 0xef,
		0xf4, 0x153, 0xf6, 0xf9, 0xfb, 0xfc, 0xff };	/* 0xf6 : « ö », 0075 */
	verdict(OSK_N_ACCENTS == 17, "17 lettres accentuées (16 du français, et « ö » de 0075)");
	for (size_t k = 0; k < sizeof(french) / sizeof(french[0]); k++) {
		int found = 0;
		for (int i = 0; i < OSK_N_ACCENTS; i++) found += OSK_ACCENTS[i].lower == french[k];
		char what[64], u[4];
		utf8_put(french[k], u);
		snprintf(what, sizeof(what), "« %s » une fois dans la table", u);
		verdict(found == 1, what);
	}
	for (int i = 0; i < OSK_N_ACCENTS; i++) {
		char l[4], u[4], what[96];
		utf8_put(OSK_ACCENTS[i].lower, l);
		utf8_put(OSK_ACCENTS[i].upper, u);
		snprintf(what, sizeof(what), "« %s » : capitale « %s », sous « %c »", l, u, OSK_ACCENTS[i].base);
		verdict(towupper(OSK_ACCENTS[i].lower) == (wint_t)OSK_ACCENTS[i].upper &&
			strchr("aceiouy", OSK_ACCENTS[i].base) != NULL, what);
	}
	/* la bande d'une lettre prend la table à partir de sa première entrée
	 * (accent_first + i) : les lettres d'une même base se suivent (0075) */
	int suivies = 1;
	for (int i = 0; i < OSK_N_ACCENTS; i++)
		for (int j = i + 2; j < OSK_N_ACCENTS; j++)
			if (OSK_ACCENTS[j].base == OSK_ACCENTS[i].base && OSK_ACCENTS[j - 1].base != OSK_ACCENTS[i].base) suivies = 0;
	verdict(suivies, "les lettres d'une même base se suivent dans la table (bande de la lettre tenue)");
	verdict(OSK_ACCENT_CODE0 == KEY_F13 + 24, "les codes suivent ceux des 24 émojis (KEY_F13 + 24)");
	/* la table du shell : celle par défaut (set_default_keymap), puis la nôtre */
	struct xkb_context *ctx = xkb_context_new(XKB_CONTEXT_NO_FLAGS);
	struct xkb_keymap *base = ctx ? xkb_keymap_new_from_names(ctx, NULL, XKB_KEYMAP_COMPILE_NO_FLAGS) : NULL;
	verdict(base != NULL, "table par défaut compilée (xkbcommon du PC)");
	if (!base) return 1;

	used = snprintf(map, sizeof(map),
		"xkb_keymap { xkb_keycodes { include \"evdev+aliases(qwerty)\" }; "
		"xkb_types { include \"complete\" }; xkb_compatibility { include \"complete\" }; "
		"xkb_symbols { include \"pc+us+inet(evdev)\" ");
	accent_keys(base);
	snprintf(map + used, sizeof(map) - used, "}; };");
	struct xkb_keymap *km = xkb_keymap_new_from_string(ctx, map, XKB_KEYMAP_FORMAT_TEXT_V1, XKB_KEYMAP_COMPILE_NO_FLAGS);
	verdict(km != NULL, "table du shell compilée avec les lettres accentuées");
	if (!km) return 1;
	for (int i = 0; i < OSK_N_ACCENTS; i++) {
		for (int level = 0; level < 2; level++) {
			const xkb_keysym_t *syms = NULL;
			char got[16] = "", want[4], what[96];
			int n = xkb_keymap_key_get_syms_by_level(km, OSK_ACCENT_CODE0 + i + 8, 0, level, &syms);
			if (n == 1) xkb_keysym_to_utf8(syms[0], got, sizeof(got));
			utf8_put(level ? OSK_ACCENTS[i].upper : OSK_ACCENTS[i].lower, want);
			snprintf(what, sizeof(what), "code %d%s : « %s » (attendu « %s »)", OSK_ACCENT_CODE0 + i,
				level ? " + shift" : "", got, want);
			verdict(n == 1 && strcmp(got, want) == 0, what);
		}
	}
	/* les émojis gardent les leurs (24 premiers codes, une seule lettre chacun) */
	const xkb_keysym_t *syms = NULL;
	verdict(xkb_keymap_key_get_syms_by_level(km, KEY_F13 + 8, 0, 0, &syms) == 1,
		"le premier code des émojis a toujours un symbole");
	xkb_keymap_unref(km);
	xkb_keymap_unref(base);
	xkb_context_unref(ctx);
	printf("== %d OK, %d KO (test-accents-clavier)\n", ok, ko);
	return ko != 0;
}
C
} > "$T/essai.c"
gcc -std=gnu11 -Wall -Wno-unused-function -o "$T/essai" "$T/essai.c" "$XKB" || die "l'essai ne compile pas"
"$T/essai"
