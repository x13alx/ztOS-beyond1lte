#!/bin/bash
# test-toucher-b1lte : essai à vide des correctifs ztMETRO 0028 (toucher) et
# 0029 (listes déroulantes). Écrit pour ztOS beyond1lte par x13alx, avec
# Claude (Anthropic), 2026-12-04, ztOS 0.4.5.
#
#   scripts/test-toucher-b1lte.sh
#
# Rapide, natif (gcc de WSL, pas de racine arm64, pas de rendu) : le code
# essayé est tiré tel quel de core/zrnmetrocore.c de deux arbres,
# b05e159 + 0001-0025 (« avant », la 0.4.4) et + 0028-0029 (« après ») :
# - zmc_picker, la condition de frame_done qui redessine une liste en
#   mouvement, fling_step, la décision du toucher dans touch_down ;
# - autour, des bouchons : cairo ne dessine rien, zmc_add_hit note les
#   cibles, une horloge simulée.
# Défauts reproduits sur « avant », absents sur « après » :
#   P1 (a, b, c, e) image de 150 ms : la liste s'arrête à moitié ouverte,
#      et un toucher sur une ligne ne donne que « ouvrir / fermer » ;
#   P2 (a) toucher juste après un défilement presque arrêté : mangé ;
#   P3 (d) page raccourcie (liste refermée) : défilement au-delà de la fin
#      gardé hors d'une longue liste (contrôle du texte de cache_ensure).
# Variables : BX (défaut ~/src/omonullos-beyondx).
set -u
SRC=$(cd "$(dirname "$0")/.." && pwd)
BX=${BX:-$HOME/src/omonullos-beyondx}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
OK=0 KO=0
pass() { echo "OK  $*"; OK=$((OK + 1)); }
fail() { echo "KO  $*"; KO=$((KO + 1)); }

arbre() {	# $1 dossier, $2 dernier correctif appliqué (numéro)
	mkdir -p "$1"
	git -C "$BX" archive b05e159 ztmetro | tar -x -C "$1" --strip-components=1
	for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
		n=${p##*/}; n=${n%%-*}
		[ "$((10#$n))" -le "$2" ] || continue
		patch -d "$1" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
			{ echo "correctif refusé : $p"; return 1; }
	done
}

# une fonction C entière, de sa ligne de tête à la } en colonne 0
fonction() { awk -v h="$2" 'index($0, h) == 1 { on = 1 } on { print } on && /^}/ { exit }' "$1"; }

extraire() {	# $1 arbre, $2 sortie .c
	local C=$1/core/zrnmetrocore.c
	{
		grep -E '^#define (PICKER_OPEN_MS|PICKER_CLOSE_MS|TAP_STOP_VEL)' "$C"
		fonction "$C" 'double zmc_picker('
		fonction "$C" 'static void fling_step(void) {'
		# la condition de frame_done, telle quelle
		echo 'static bool frame_redraws(void) {'
		grep -m1 -E '^\s*if \(zmc\.picker_until' "$C" | sed -E 's/^\s*if \((.*)\) \{$/\treturn \1;/'
		echo '}'
		# la décision du toucher de touch_down : de « bool caught » à zmc.moved
		echo 'static bool tap_is_catch(bool caught) {'
		awk '/^static void touch_down\(/ { on = 1 } on && /zmc\.moved = / { if (/fling \|\| caught/) print "\treturn zmc.fling || caught;"; else print "\treturn coasting || caught;"; exit }
			on && /double stop_max|bool coasting|zmc\.scroll < 0 \|\| zmc\.scroll > stop_max/ { print }' "$C"
		echo '}'
	} > "$2"
}

cat > "$T/banc.c" <<'EOF'
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef struct { int unused; } cairo_t;
typedef struct { int unused; } cairo_pattern_t;
static uint32_t horloge = 1000;
static uint32_t now_ms(void) { return horloge; }
static double clamp01(double v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
#define MARGIN 18
#define FONT_REGULAR "r"
static struct { double width, height, scroll, content_h, vel; bool configured, fling, anim_active;
	uint32_t picker_until, fling_last; } zmc = { 360, 760, 0, 0, 0, true, false, false, 0, 0 };
static bool vl_frozen;
static double scroll_max(void) { return zmc.content_h > zmc.height ? zmc.content_h - zmc.height : 0; }
struct cible { double y, h; int action, arg; };
static struct cible cibles[64]; static int n_cibles;
static void zmc_add_hit(double x, double y, double w, double h, int action, int arg) {
	(void)x; (void)w; cibles[n_cibles++] = (struct cible){ y, h, action, arg }; }
static double alpha_lignes;	/* l'opacité des lignes dessinées, la dernière fois */
static void cairo_set_source_rgb(cairo_t *c, double r, double g, double b) { (void)c; (void)r; (void)g; (void)b; }
static void cairo_set_source_rgba(cairo_t *c, double r, double g, double b, double a) { (void)c; (void)r; (void)g; (void)b; alpha_lignes = a; }
static void cairo_rectangle(cairo_t *c, double x, double y, double w, double h) { (void)c; (void)x; (void)y; (void)w; (void)h; }
static void cairo_fill(cairo_t *c) { (void)c; }
static void cairo_stroke(cairo_t *c) { (void)c; }
static void cairo_set_line_width(cairo_t *c, double w) { (void)c; (void)w; }
static void cairo_save(cairo_t *c) { (void)c; }
static void cairo_restore(cairo_t *c) { (void)c; }
static void cairo_clip(cairo_t *c) { (void)c; }
static cairo_pattern_t motif;
static cairo_pattern_t *cairo_get_source(cairo_t *c) { (void)c; return &motif; }
static void cairo_pattern_get_rgba(cairo_pattern_t *m, double *r, double *g, double *b, double *a) { (void)m; *r = *g = *b = 0.5; if (a) *a = 1; }
static void zmc_accent(cairo_t *c) { (void)c; }
static double zmc_text(cairo_t *c, const char *s, const char *f, double z, double x, double y, double w) {
	(void)c; (void)s; (void)f; (void)z; (void)x; (void)y; (void)w; return 20; }
#include "extrait.c"

#define ACT 700
static const char *const noms[] = { "Nokia-Tune", "Ring01", "Ring02", "Ring03", "Ring04", "Ring05",
	"Ring06", "Ring07", "Ring08", "Ring09" };
static bool ouvert; static int choix;
static cairo_t cr;
static void dessiner(void) { n_cibles = 0; zmc_picker(&cr, 200, "Ringtone", noms, 10, choix, ouvert, ACT); }
/* un toucher en y (page) : la première cible qui le contient, comme touch_up */
static void toucher(double y) {
	for (int i = 0; i < n_cibles; i++) {
		if (y >= cibles[i].y && y < cibles[i].y + cibles[i].h) {
			if (cibles[i].arg < 0) ouvert = !ouvert;	/* activate() de ztsettings */
			else { choix = cibles[i].arg; ouvert = false; }
			return;
		}
	}
}
/* des images de `ms` ms : une redessinée tant que frame_done le demande */
static int images(int ms, int max) {
	int n = 0;
	for (; n < max; n++) {
		horloge += (uint32_t)ms;
		if (!frame_redraws()) break;
		dessiner();
	}
	return n;
}
int main(void) {
	/* P1 : la liste s'ouvre avec des images de 150 ms (page de Paramètres
	 * redessinée entière sur le téléphone) */
	dessiner();
	toucher(220);			/* le champ */
	dessiner();
	int n = images(150, 50);
	printf("P1 images=%d alpha=%.2f cibles=%d\n", n, alpha_lignes, n_cibles);
	toucher(200 + 24 + 4 + 8 * 40 + 20);	/* Ring08 */
	printf("P1 choix=%d ouvert=%d\n", choix, ouvert);
	/* P1b : Ring09 touché juste après l'ouverture, sur la première image (p = 0) */
	choix = 0; ouvert = false;
	dessiner(); horloge += 1000;	/* la fermeture commence, puis finie */
	dessiner();
	toucher(220);
	dessiner();
	toucher(200 + 24 + 4 + 9 * 40 + 20);	/* Ring09 */
	printf("P1b choix=%d ouvert=%d\n", choix, ouvert);
	/* P2 : un défilement lancé à 2 points/ms, des images de 16 ms ; le
	 * toucher qui arrive quand la liste ne bouge plus que de moins d'un
	 * point par image est-il pris comme un toucher ? */
	zmc.content_h = 5000; zmc.scroll = 1000; zmc.vel = 2; zmc.fling = true; zmc.fling_last = horloge;
	int mange = 0, total = 0;
	while (zmc.fling) {
		horloge += 16;
		fling_step();
		if (zmc.fling && fabs(zmc.vel) * 16 < 1.0) { total++; if (tap_is_catch(false)) mange++; }
	}
	printf("P2 images_lentes=%d touchers_manges=%d\n", total, mange);
	return 0;
}
EOF

echo "== arbres (b05e159 + correctifs) et extraits"
arbre "$T/avant" 25 || exit 1
arbre "$T/apres" 29 || exit 1
for a in avant apres; do
	mkdir -p "$T/b-$a"
	extraire "$T/$a" "$T/b-$a/extrait.c"
	cp "$T/banc.c" "$T/b-$a/"
	if gcc -std=c11 -O1 -Wall -Wno-unused-function -Wno-unused-parameter -o "$T/b-$a/banc" "$T/b-$a/banc.c" -lm 2> "$T/b-$a/cc.log"; then
		pass "$a : banc compilé"
	else
		fail "$a : banc non compilé"; sed 's/^/    /' "$T/b-$a/cc.log" | head -20; exit 1
	fi
	"$T/b-$a/banc" > "$T/b-$a/out"
	sed "s/^/    $a : /" "$T/b-$a/out"
done
v() { grep "^$2 " "$T/b-$1/out" | tr ' ' '\n' | grep "^$3=" | cut -d= -f2; }

echo "== P1 : liste ouverte avec des images de 150 ms"
[ "$(v avant P1 images)" -le 2 ] && [ "$(v avant P1 choix)" != 8 ] &&
	pass "avant : liste arrêtée après $(v avant P1 images) image(s), lignes à $(v avant P1 alpha), Ring08 touché -> choix $(v avant P1 choix), ouverte=$(v avant P1 ouvert) (défaut reproduit)" ||
	fail "avant : défaut P1 non reproduit"
awk "BEGIN { exit !($(v apres P1 alpha) >= 0.999) }" && [ "$(v apres P1 choix)" = 8 ] && [ "$(v apres P1 ouvert)" = 0 ] &&
	pass "après : ouverte jusqu'au bout ($(v apres P1 images) images, lignes à $(v apres P1 alpha)), Ring08 pris, liste fermée" ||
	fail "après : P1"

[ "$(v avant P1b choix)" != 9 ] &&
	pass "avant : Ring09 touché sur la première image -> choix $(v avant P1b choix) (défaut reproduit)" || fail "avant : P1b non reproduit"
[ "$(v apres P1b choix)" = 9 ] && [ "$(v apres P1b ouvert)" = 0 ] &&
	pass "après : Ring09 touché sur la première image, pris" || fail "après : P1b"

echo "== P2 : toucher sur une liste presque arrêtée"
[ "$(v avant P2 touchers_manges)" -gt 0 ] &&
	pass "avant : $(v avant P2 touchers_manges) image(s) de 16 ms, la liste bougeant de moins d'un point, où un toucher est mangé (défaut reproduit)" ||
	fail "avant : défaut P2 non reproduit"
[ "$(v apres P2 touchers_manges)" = 0 ] && pass "après : aucun toucher mangé quand la liste ne bouge plus à l'œil" ||
	fail "après : P2 ($(v apres P2 touchers_manges))"

echo "== P3 : page raccourcie, défilement ramené dans la page (cache_ensure)"
garde() { awk '/^static void cache_ensure\(int scale\) \{/ { on = 1 } on && /zmc\.scroll = scroll_max\(\);/ { print prev; exit } on { prev = $0 }' "$1/core/zrnmetrocore.c"; }
awk '/^static void cache_ensure\(int scale\) \{/ { on = 1 } on && /if \(vl\.active\) \{/ { f = 1 } on && /zmc\.scroll = scroll_max\(\);.*fewer people/ { print f; exit }' "$T/avant/core/zrnmetrocore.c" | grep -qx 1 &&
	pass "avant : ramené seulement pour une longue liste (vl.active) : une page de Paramètres reste défilée au-delà de sa fin (défaut reproduit)" ||
	fail "avant : P3 non reproduit"
g=$(garde "$T/apres")
grep -qF 'if (!vl_frozen && zmc.scroll > scroll_max() && !zmc.touching && !zmc.fling) {' <<<"$g" &&
	! awk '/^static void cache_ensure\(int scale\) \{/ { on = 1 } on && /if \(vl\.active\) \{/ { print; exit } on && /^}/ { exit }' "$T/apres/core/zrnmetrocore.c" | grep -q . &&
	pass "après : toute page ramenée à sa fin, hors doigt posé et élan" || fail "après : P3"

echo "== contrôles du texte"
C=$T/apres/core/zrnmetrocore.c
grep -q 'zmc_add_hit(0, y + 4 + i \* row, zmc.width, row, action, i);' "$C" && pass "0029 : lignes touchables dès l'ouverture, à leur place finale" || fail "0029 : cibles des lignes"
grep -q 'zmc_add_hit(0, y - 28, zmc.width, row + 32, action, -1);' "$C" && pass "0029 : le champ n'ouvre et ne ferme que liste fermée" || fail "0029 : cible du champ"
grep -q '^#define TAP_STOP_VEL	0.25$' "$C" && pass "0028 : TAP_STOP_VEL 0.25 point/ms" || fail "0028 : TAP_STOP_VEL"
[ "$(grep -c 'ztOS 002[89]' "$C")" -ge 6 ] && pass "0028/0029 : changements marqués dans le source" || fail "marques ztOS 0028/0029"

echo "== bilan : $OK OK, $KO KO"
[ "$KO" -eq 0 ]
