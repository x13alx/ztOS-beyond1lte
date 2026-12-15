#!/bin/bash
# test-accueil-06 : les correctifs du shell 04 de la 0.6 (accueil et
# verrouillage, ztmetro.c, numéros 0400 et suivants), essayés sans root et sans
# téléphone. Écrit pour ztOS beyond1lte, 2026-12-14 (branche 06-s04-accueil).
#
#   scripts/test-accueil-06.sh            mode rapide : gcc du PC, pas de qemu
#   scripts/test-accueil-06.sh --compile  en plus : ztmetro compilé dans la
#                                         racine arm64 (qemu), rendus --render
#
# Mode rapide (quelques secondes) :
# 1. ztmetro/ de omonullos-beyondx b05e159 reçoit tous nos correctifs, comme
#    build-b1lte-image.sh (patch -p1 --forward --fuzz=0) ;
# 2. contrôles sur le texte obtenu ;
# 3. les fonctions touchées sont extraites TELLES QUELLES de ztmetro.c et
#    essayées par le gcc du PC contre un faux serveur (essais de logique).
# --compile (plusieurs minutes, racine arm64 émulée, règle 13) : `make ztmetro`
# seul, avertissements comptés, puis `ztmetro --render` ; les images vont dans
# releves/accueil-06-rendus/ (ignoré par Git), pour être regardées.
#
# Variables : BX (défaut ~/src/omonullos-beyondx), ROOTFS (défaut
# ~/src/b1-image/root), ARBRE (un arbre ztmetro déjà corrigé, à la place de
# l'étape 1 : pour le travail en cours ; il n'est pas modifié), SANFLAGS
# (options de plus pour chaque essai compilé par le gcc du PC, suite 1 :
# SANFLAGS="-fsanitize=address,undefined -fno-omit-frame-pointer
# -fno-sanitize-recover=all" ; une erreur d'un sanitizer fait échouer l'essai).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SANFLAGS=${SANFLAGS:-}
export SANFLAGS
BX=${BX:-$HOME/src/omonullos-beyondx}
ROOTFS=${ROOTFS:-$HOME/src/b1-image/root}
OUT=${OUT:-$SRC/releves/accueil-06-rendus}
PATCHES=$SRC/devices/samsung-beyond1lte/patches/ztmetro
ok=0 ko=0
pass() { echo "OK  $*"; ok=$((ok + 1)); }
fail() { echo "KO  $*"; ko=$((ko + 1)); }
die() { echo "test-accueil-06: $*" >&2; exit 1; }
check() {	# check DESCRIPTION COMMANDE… : OK si la commande réussit
	local d=$1; shift
	if "$@" > /dev/null 2>&1; then pass "$d"; else fail "$d"; fi
}
COMPILE=0
case ${1:-} in
"") ;;
--compile) COMPILE=1 ;;
*) die "option inconnue : $1 (--compile)" ;;
esac
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
command -v gcc > /dev/null || die "pas de gcc"
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-accueil.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT
Z=$T/src
mkdir -p "$Z"
if [ -n "${ARBRE:-}" ]; then
	[ -f "$ARBRE/ztmetro.c" ] || die "ARBRE : pas de ztmetro.c dans $ARBRE"
	cp -a "$ARBRE/." "$Z/"
	rm -rf --one-file-system "${Z:?}/.git"
	echo "  (arbre de travail : $ARBRE, copié)"
else
	[ "$(git -C "$BX" rev-parse --short HEAD 2>/dev/null)" = b05e159 ] || die "$BX n'est pas omonullos-beyondx b05e159"
	git -C "$BX" archive b05e159 ztmetro | tar -x -C "$Z" --strip-components=1
	rm -rf --one-file-system "${Z:?}/ref"
	n=0
	for p in "$PATCHES"/[0-9][0-9][0-9][0-9]-*.patch; do
		patch -d "$Z" -p1 --forward --fuzz=0 --no-backup-if-mismatch --reject-file=- -s < "$p" ||
			die "${p##*/} ne s'applique pas"
		n=$((n + 1))
	done
	pass "les $n correctifs s'appliquent exactement (--fuzz=0)"
fi
ZM=$Z/ztmetro.c
# une fonction de ztmetro.c, de sa première ligne à son accolade fermante
fn() { sed -n "/^$1/,/^}/p" "$ZM"; }

# ---------------------------------------------------------------------------
# 0400 : la tuile mise en avant au lancement (5.2)
# ---------------------------------------------------------------------------
fn 'static void launch(struct zt_server \*server, const char \*command) {' > "$T/launch.c"
fn 'static void launch_tile(' > "$T/launch_tile.c"
fn 'static void launch_item(' > "$T/launch_item.c"
fn 'static void launch_cmd(' > "$T/launch_cmd.c"
fn 'static void show_toplevel(' > "$T/show_toplevel.c"
fn 'static void launch_origin(' > "$T/launch_origin.c"
check "0400 : launch_origin existe" test -s "$T/launch_origin.c"
check "0400 : launch() commence par launch_origin(server, command)" bash -c \
	'sed -n "2,6p" "$1" | grep -qF "launch_origin(server, command);"' _ "$T/launch.c"
check "0400 : les trois retours de launch() vers une fenêtre déjà là gardent l'origine (origin_set avant show_toplevel)" bash -c \
	'[ "$(grep -c "show_toplevel(server, " "$1")" = 3 ] &&
	 [ "$(grep -B1 "show_toplevel(server, " "$1" | grep -c "server->origin_set = true;")" = 3 ]' _ "$T/launch.c"
check "0400 : launch_tile et launch_item nomment l'origine avant launch()" bash -c \
	'for f in "$1" "$2"; do grep -B1 -E "^	launch\(server, " "$f" | grep -qF "server->origin_set = true;" || exit 1; done' _ \
	"$T/launch_tile.c" "$T/launch_item.c"
check "0400 : show_toplevel cherche l'origine quand l'accueil part, puis l'oublie" bash -c \
	'grep -A3 -F "if (anim_target(server, &server->start_t) < 0.999f) {" "$1" | grep -qF "launch_origin(server, toplevel->launch_command);" &&
	 grep -qF "server->origin_set = false;" "$1"' _ "$T/show_toplevel.c"
check "0400 : launch_cmd ne cherche plus par strstr, ne passe plus par launch_tile" bash -c \
	'! grep -qE "strstr\(|launch_tile\(" "$1" && grep -qF "launch(server, cmd);" "$1"' _ "$T/launch_cmd.c"
check "0400 : origin_set n'est mis à vrai que par launch_tile, launch_item et launch()" bash -c \
	'[ "$(grep -c "origin_set = true;" "$1")" = 5 ]' _ "$ZM"
check "0400 : l'attente de la tuile touchée n'est plus comptée sans tuile (start_out_ms, turn_at)" bash -c \
	'[ "$(grep -c "TILE_TAPPED_WAIT_MS + TILE_TAPPED_LIFE_MS" "$1")" = 1 ] &&
	 [ "$(grep -c "tapped_tail_ms(server)" "$1")" = 2 ]' _ "$ZM"
{
	cat <<'C'
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
/* le faux serveur : les seuls champs que lisent les fonctions extraites */
struct tile { double x, y, w, h; char command[256]; };
struct app_item { bool header, hidden; char command[256]; double y; };
struct zt_server {
	int width, height, n_tiles, n_items, tapped, tapped_item;
	bool origin_set, start_back, retro;
	float page, start_t, out_ms, return_ms;
	double scroll, list_scroll;
	struct tile tiles[8];
	struct app_item items[8];
};
static int status_h = 28, nav_h = 48;
#define STATUS_H status_h
#define NAV_H nav_h
static bool retro_on(struct zt_server *server) { return server->retro; }
C
	grep -E '^#define (LIST_ICON|TILE_[A-Z_]+_MS|TILE_JITTER_SPEED)\b' "$ZM"
	fn 'static int tile_of(struct zt_server \*server, const char \*command) {'
	fn 'static float tapped_tail_ms('
	cat "$T/launch_origin.c"
	fn 'static float turn_at('
	cat <<'C'
static int ok, ko;
static void verdict(int good, const char *what) {
	printf("%s  0400, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static struct zt_server s;
/* l'accueil du S10 : 360x760 points, trois tuiles ; la liste : quatre lignes */
static void scene(void) {
	memset(&s, 0, sizeof(s));
	s.width = 360; s.height = 760;
	s.n_tiles = 4;
	strcpy(s.tiles[0].command, "ztphone");
	strcpy(s.tiles[1].command, "ztsettings app foot");	/* (une tuile dont la commande CONTIENT « ztsettings ») */
	strcpy(s.tiles[2].command, "ztsettings");
	strcpy(s.tiles[3].command, "ztmessages");
	for (int i = 0; i < 4; i++) { s.tiles[i].y = 120 * i; s.tiles[i].h = 116; s.tiles[i].w = 116; }
	s.tiles[3].y = 2000;	/* loin sous l'écran */
	s.n_items = 5;
	s.items[0].header = true; strcpy(s.items[0].command, "foot");
	strcpy(s.items[1].command, "foot"); s.items[1].y = 60;
	strcpy(s.items[2].command, "ztsettings"); s.items[2].y = 120;
	strcpy(s.items[3].command, "ztphone"); s.items[3].y = 180; s.items[3].hidden = true;
	strcpy(s.items[4].command, "ztmessages"); s.items[4].y = 5000;
	s.tapped = -1; s.tapped_item = -1;
}
int main(void) {
	/* nommée par un toucher : gardée, puis oubliée */
	scene(); s.tapped = 0; s.origin_set = true;
	launch_origin(&s, "ztphone");
	verdict(s.tapped == 0 && s.tapped_item == -1 && !s.origin_set, "tuile touchée : gardée, le nom est consommé");
	/* le défaut de la 0.5.3 : tuile A touchée, puis « ztsettings app wifi » sans tuile */
	launch_origin(&s, "ztsettings app wifi");
	verdict(s.tapped == -1 && s.tapped_item == -1, "lancement suivant sans tuile (notification, panneau) : plus aucune tuile retenue");
	/* sans nom : la tuile de l'appli, par sa commande entière */
	scene(); s.tapped = 0;
	launch_origin(&s, "ztsettings");
	verdict(s.tapped == 2, "« ztsettings » sans nom : sa tuile (2), pas celle de « ztsettings app foot » (1) ni la dernière touchée (0)");
	scene(); s.tapped = 0;
	launch_origin(&s, "ztmessages");
	verdict(s.tapped == -1, "tuile de l'appli hors de l'écran : aucune");
	s.scroll = 1900;
	launch_origin(&s, "ztmessages");
	verdict(s.tapped == 3, "la même, l'accueil défilé jusqu'à elle : elle");
	scene(); s.tapped = 0; s.retro = true;
	launch_origin(&s, "ztsettings");
	verdict(s.tapped == -1 && s.tapped_item == -1, "DotMatrix : aucune");
	scene(); s.tapped = 2;
	launch_origin(&s, "");
	verdict(s.tapped == -1, "fenêtre venue seule (commande vide) : aucune");
	launch_origin(&s, NULL);
	verdict(s.tapped == -1, "commande absente : aucune");
	/* la liste à l'écran */
	scene(); s.page = 1.0f; s.tapped = 2;
	launch_origin(&s, "ztsettings");
	verdict(s.tapped == -1 && s.tapped_item == 2, "liste à l'écran : la ligne de l'appli, aucune tuile");
	launch_origin(&s, "foot");
	verdict(s.tapped_item == 1, "liste : la ligne, pas l'en-tête de même texte");
	launch_origin(&s, "ztphone");
	verdict(s.tapped_item == -1, "liste : ligne masquée par la recherche : aucune");
	launch_origin(&s, "ztmessages");
	verdict(s.tapped_item == -1, "liste : ligne hors de l'écran : aucune");
	s.tapped_item = 4; s.origin_set = true;
	launch_origin(&s, "ztmessages");
	verdict(s.tapped_item == 4 && !s.origin_set, "liste : ligne touchée : gardée");
	/* la durée du départ */
	scene();
	verdict(tapped_tail_ms(&s) == 0.0f, "sans tuile retenue : pas d'attente en fin de départ");
	s.tapped = 1;
	verdict(tapped_tail_ms(&s) == TILE_TAPPED_WAIT_MS + TILE_TAPPED_LIFE_MS, "avec une tuile : 80 + 55 ms");
	s.tapped = -1; s.tapped_item = 3;
	verdict(tapped_tail_ms(&s) == TILE_TAPPED_WAIT_MS + TILE_TAPPED_LIFE_MS, "avec une ligne : 80 + 55 ms");
	/* le tourniquet (turn_at) : trois rangées, départ */
	scene();
	float base = TILE_ROW_MS * 2 + TILE_LEFT_MS + TILE_OUT_LIFE_MS;
	s.out_ms = base;	/* sans tuile retenue (start_out_ms) */
	s.start_t = 1.0f - 1e-3f;
	verdict(turn_at(&s, 2, 1, false, false, false, 0, 0) > 0.98f, "sans tuile retenue : la dernière tuile (haut gauche) finit avec le départ");
	s.start_t = (base - TILE_OUT_LIFE_MS) / base;
	verdict(turn_at(&s, 2, 1, false, false, false, 0, 0) < 0.02f && turn_at(&s, 0, 0, false, false, false, 0, 0) == 1.0f,
		"sans tuile retenue : chaque tuile part à son rang (bas droite partie, haut gauche pas encore)");
	s.tapped = 0; s.out_ms = base + tapped_tail_ms(&s);
	s.start_t = base / s.out_ms;
	verdict(turn_at(&s, 2, 1, false, false, false, 0, 0) == 1.0f && turn_at(&s, 0, 0, false, false, true, 0, 0) == 0.0f,
		"avec une tuile retenue : toutes les autres parties, elle encore en place");
	s.start_t = 0.9995f;
	verdict(turn_at(&s, 0, 0, false, false, true, 0, 0) == 1.0f, "avec une tuile retenue : elle part la dernière");
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
C
} > "$T/essai-0400.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0400" "$T/essai-0400.c" -lm 2> "$T/essai-0400.err"; then
	"$T/essai-0400" > "$T/essai-0400.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0400.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0400.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0400.out" || true)))
	check "0400 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0400.out"
else
	fail "0400 : l'essai de logique ne compile pas"; cat "$T/essai-0400.err"
fi

# ---------------------------------------------------------------------------
# 0401 : clavier remis sur les lettres à chaque nouveau champ, pavé numérique (5.1)
# ---------------------------------------------------------------------------
fn 'static void osk_show(' > "$T/osk_show.c"
fn 'static void osk_fresh(' > "$T/osk_fresh.c"
fn 'static void text_input_enable(' > "$T/ti_enable.c"
fn 'static void text_input_commit(' > "$T/ti_commit.c"
fn 'static void text_input_disable(' > "$T/ti_disable.c"
sed -n '/strncmp(line, "osk ", 4) == 0/,/strncmp(line, "ready ", 6) == 0/p' "$ZM" > "$T/tube-osk.c"
check "0401 : osk_show, le clavier rangé : osk_reset (l'ancien bloc, sorti en fonction)" bash -c \
	'grep -qF "osk_reset(server);" "$1" && ! grep -qF "server->osk_symbols = false;" "$1"' _ "$T/osk_show.c"
check "0401 : osk_show, le clavier qui monte : pavé si le champ est à chiffres, jamais hors d'un champ" bash -c \
	'grep -A4 -F "if (!osk_pad_wanted(server)) {" "$1" | grep -qF "} else if (!was) {"' _ "$T/osk_show.c"
check "0401 : osk_fresh : état remis, touches tenues lâchées, première page, redessiné" bash -c \
	'grep -qF "osk_reset(server);" "$1" && grep -qF "server->touches[i].index = -1;" "$1" &&
	 grep -qF "server->osk_numeric = osk_pad_wanted(server);" "$1" && grep -qF "osk_layout(server);" "$1" &&
	 grep -qF "draw_osk(server);" "$1"' _ "$T/osk_fresh.c"
check "0401 : tube « osk show N [new] [kind=] » : mots lus, champ neuf ou genre changé = première page ; sinon comme avant (osk_lift)" bash -c \
	'grep -qF "int kind = show ? osk_words(line + 8, &fresh) : OSK_TEXT;" "$1" &&
	 grep -A2 -F "if (kind != server->osk_kind) {" "$1" | grep -qF "fresh = true;" &&
	 grep -A2 -F "if (show && fresh) {" "$1" | grep -qF "osk_fresh(server);" &&
	 grep -qF "osk_lift(server);" "$1" && grep -qF "osk_show(server, show);" "$1"' _ "$T/tube-osk.c"
check "0401 : text-input : champ activé = son genre, première page même clavier déjà monté" bash -c \
	'grep -qF "server->osk_kind = input_kind(ti);" "$1" && grep -A2 -F "if (server->osk_visible) {" "$1" | grep -qF "osk_fresh(server);"' _ "$T/ti_enable.c"
check "0401 : text-input : genre changé sans activation = première page ; champ quitté = texte" bash -c \
	'grep -A3 -F "if (kind != server->osk_kind) {" "$1" | grep -qF "osk_fresh(server);" &&
	 grep -qF "ti->server->osk_kind = OSK_TEXT;" "$2"' _ "$T/ti_commit.c" "$T/ti_disable.c"
check "0401 : text-input : les deux retours du clavier par un toucher relisent le genre du champ" bash -c \
	'[ "$(grep -c "server->osk_kind = field ? input_kind(field) : OSK_TEXT;\|server->osk_kind = input_kind(field);" "$1")" = 2 ]' _ "$ZM"
check "0401 : une autre appli au premier plan : le genre du champ d'avant est oublié" bash -c \
	'grep -A2 -F "if (toplevel != previous) {" "$1" | grep -qF "server->osk_kind = OSK_TEXT;"' _ "$T/show_toplevel.c"
check "0401 : pas de point du mode curseur sur le pavé (ni dessiné, ni touché)" bash -c \
	'grep -B4 -F "cairo_arc(cr, osk_dot_x(server), osk_dot_y(server), 10, 0, 2 * M_PI);" "$1" | grep -qF "if (!server->osk_numeric) {" &&
	 grep -B1 -F "hypot(x - osk_dot_x(server), y - dot_y) <= 14) {" "$1" | grep -qF "!server->osk_numeric &&"' _ "$ZM"
check "0401 : buts de text-input-v3 : chiffres 2, nombre 3, téléphone 4, PIN 9 (numéros du protocole)" bash -c \
	'grep -qP "^#define TI_PURPOSE_DIGITS\t2$" "$1" && grep -qP "^#define TI_PURPOSE_NUMBER\t3$" "$1" &&
	 grep -qP "^#define TI_PURPOSE_PHONE\t4$" "$1" && grep -qP "^#define TI_PURPOSE_PIN\t\t9$" "$1"' _ "$ZM"
{
	cat <<'C'
#include <linux/input-event-codes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#define MAX_TOUCH 4
C
	sed -n '/^enum osk_kind {/p' "$ZM"
	sed -n '/^enum key_action {/,/^};/p' "$ZM"
	sed -n '/^struct osk_key {/,/^};/p' "$ZM"
	grep -E '^#define (KEY_GAP|TERM_ROW_H|OSK_TAB|OSK_TAB_H|OSK_TAB_W|MAX_KEYS)\b' "$ZM"
	cat <<'C'
/* le faux serveur : les champs du clavier */
struct zt_server {
	int width, key_height, n_keys, osk_pressed, osk_tab_key, kb_layout, osk_kind;
	struct osk_key keys[MAX_KEYS];
	bool osk_visible, osk_terminal, osk_symbols, osk_symbols2, osk_emoji, osk_numeric;
	bool osk_shift, osk_ctrl, osk_alt, osk_caps, osk_base_dirty, hyper, searching, auth_active;
	double osk_h;
	char key_prefix[32];
	void *shown;
};
enum zt_lang { ZT_EN, ZT_FR };
static enum zt_lang lang = ZT_FR;
static enum zt_lang zt_lang(void) { return lang; }
C
	fn 'static void osk_row('
	fn 'static void osk_grid_row('
	grep -E '^#define (K|KS)\(label, code\)|^#define KBACKSPACE ' "$ZM"
	grep -E '^static const (char \*const OSK_EMOJIS|unsigned OSK_EMOJI_CODES)\[\]' "$ZM"
	fn 'static void osk_layout('
	fn 'static int osk_words('
	fn 'static void osk_reset('
	fn 'static bool osk_pad_wanted('
	fn 'static bool osk_caps_shift('
	echo 'static void page_key(struct zt_server *server) {'
	echo '	switch (ACT_PAGE) {'
	# la touche « &123 » / « abc », telle quelle dans osk_activate
	sed -n '/^	case ACT_PAGE:$/,/^		break;$/p' "$ZM"
	echo '	default: break;'
	echo '	}'
	echo '}'
	cat <<'C'
static int ok, ko;
static void verdict(int good, const char *what) {
	printf("%s  0401, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static struct zt_server s;
static int count(const char *label) {
	int n = 0;
	for (int i = 0; i < s.n_keys; i++) n += s.keys[i].label && !strcmp(s.keys[i].label, label);
	return n;
}
static const struct osk_key *key(const char *label) {
	for (int i = 0; i < s.n_keys; i++) if (s.keys[i].label && !strcmp(s.keys[i].label, label)) return &s.keys[i];
	return NULL;
}
static int icons(const char *icon) {
	int n = 0;
	for (int i = 0; i < s.n_keys; i++) n += s.keys[i].icon && !strcmp(s.keys[i].icon, icon);
	return n;
}
/* toutes les touches dans l'écran, aucune sur une autre */
static bool placed(void) {
	for (int i = 0; i < s.n_keys; i++) {
		const struct osk_key *a = &s.keys[i];
		if (a->x < 0 || a->y < 0 || a->w < 40 || a->h < 30 || a->x + a->w > s.width + 0.01 || a->y + a->h > s.osk_h + 0.01) return false;
		for (int j = i + 1; j < s.n_keys; j++) {
			const struct osk_key *b = &s.keys[j];
			if (a->x < b->x + b->w - 0.01 && b->x < a->x + a->w - 0.01 && a->y < b->y + b->h - 0.01 && b->y < a->y + a->h - 0.01) return false;
		}
	}
	return true;
}
int main(void) {
	bool f;
	/* les mots du tube */
	verdict(osk_words(" 300", &f) == OSK_TEXT && !f, "« osk show 300 » (ancienne forme) : texte, pas un champ neuf");
	verdict(osk_words("", &f) == OSK_TEXT && !f, "« osk show » sans rien : texte, pas un champ neuf");
	verdict(osk_words(" 300 new", &f) == OSK_TEXT && f, "« osk show 300 new » : texte, champ neuf");
	verdict(osk_words(" 300 new kind=digits", &f) == OSK_DIGITS && f, "« osk show 300 new kind=digits » : chiffres, champ neuf");
	verdict(osk_words(" 310 kind=digits", &f) == OSK_DIGITS && !f, "« osk show 310 kind=digits » : chiffres, le même champ");
	verdict(osk_words(" 300 kind=phone new", &f) == OSK_PHONE && f, "« kind=phone new » dans l'autre ordre : téléphone, champ neuf");
	verdict(osk_words(" 300 kind=text", &f) == OSK_TEXT && !f, "« kind=text » : texte");
	verdict(osk_words(" 300 kind=digitsx newer renew", &f) == OSK_TEXT && !f, "mots voisins (« kind=digitsx », « newer », « renew ») : ignorés");
	verdict(osk_words(" 300  new   kind=phone  autre=1", &f) == OSK_PHONE && f, "espaces en trop, mot inconnu : lus quand même");
	/* les pages */
	memset(&s, 0, sizeof(s));
	s.width = 360; s.key_height = 52; s.shown = &s;
	osk_layout(&s);
	double letters_h = s.osk_h;
	int letters_n = s.n_keys;
	verdict(count("a") == 1 && count("&123") == 1 && count("1") == 0, "page par défaut : les lettres (AZERTY en français)");
	s.osk_kind = OSK_DIGITS; s.osk_numeric = true;
	osk_layout(&s);
	bool digits = true;
	for (char c = '0'; c <= '9'; c++) { char l[2] = { c, 0 }; digits = digits && count(l) == 1 && key(l)->action == ACT_CHAR && !key(l)->shift; }
	verdict(s.n_keys == 16 && digits, "pavé « chiffres » : 16 touches, chaque chiffre une fois, sans shift");
	verdict(key("1")->keycode == KEY_1 && key("0")->keycode == KEY_0 && key("9")->keycode == KEY_9, "pavé : les codes sont ceux des chiffres");
	verdict(key("1")->y < key("4")->y && key("4")->y < key("7")->y && key("7")->y < key("0")->y &&
		key("1")->x < key("2")->x && key("2")->x < key("3")->x && key("2")->x == key("0")->x,
		"pavé : 1 2 3 en haut, 0 en bas au milieu (comme un téléphone)");
	verdict(count("abc") == 1 && key("abc")->action == ACT_PAGE, "pavé : une touche « abc » (retour aux lettres)");
	verdict(icons("backspace") == 1 && icons("enter") == 1, "pavé : effacer et entrée");
	verdict(count(",") == 1 && count(".") == 1 && count("-") == 1 && count("*") == 0 && count("#") == 0 && count("+") == 0,
		"pavé « chiffres » : virgule, point, moins ; ni * ni # ni +");
	verdict(s.osk_h == letters_h, "pavé : même hauteur que les lettres (l'appli ne saute pas)");
	verdict(placed(), "pavé « chiffres » : touches dans l'écran, larges d'au moins 40 points, sans recouvrement");
	s.osk_kind = OSK_PHONE;
	osk_layout(&s);
	verdict(s.n_keys == 16 && count("*") == 1 && count("#") == 1 && count("+") == 1 && count(",") == 0 && count("-") == 0,
		"pavé « téléphone » : * # + en plus des chiffres");
	verdict(key("*")->shift && key("*")->keycode == KEY_8 && key("#")->shift && key("#")->keycode == KEY_3 &&
		key("+")->shift && key("+")->keycode == KEY_EQUAL, "pavé « téléphone » : * # + par leurs codes du clavier US");
	verdict(placed() && s.osk_h == letters_h, "pavé « téléphone » : même hauteur, touches sans recouvrement");
	/* « abc » : retour aux lettres ; « &123 » depuis les lettres : les symboles, comme avant */
	page_key(&s);
	verdict(!s.osk_numeric && !s.osk_symbols && s.n_keys == letters_n && count("a") == 1, "« abc » sur le pavé : les lettres");
	page_key(&s);
	verdict(!s.osk_numeric && s.osk_symbols && count("@") == 1, "« &123 » ensuite : les symboles, pas le pavé (personne n'est enfermé)");
	page_key(&s);
	verdict(!s.osk_numeric && !s.osk_symbols && count("a") == 1, "« abc » des symboles : les lettres");
	/* l'état remis à neuf */
	s.osk_symbols = s.osk_symbols2 = s.osk_emoji = s.osk_shift = s.osk_caps = s.osk_ctrl = s.osk_alt = s.osk_numeric = true;
	strcpy(s.key_prefix, "bon");
	osk_reset(&s);
	verdict(!s.osk_symbols && !s.osk_symbols2 && !s.osk_emoji && !s.osk_shift && !s.osk_caps && !s.osk_ctrl && !s.osk_alt &&
		!s.osk_numeric && !s.key_prefix[0], "osk_reset : lettres, rien de tenu, préfixe vidé");
	verdict(s.osk_kind == OSK_PHONE, "osk_reset garde le genre du champ (il vient du champ, pas du clavier)");
	/* quand le pavé monte */
	verdict(osk_pad_wanted(&s), "champ à chiffres d'une appli : le pavé");
	s.osk_kind = OSK_TEXT; verdict(!osk_pad_wanted(&s), "champ de texte : pas de pavé"); s.osk_kind = OSK_DIGITS;
	s.hyper = true; verdict(!osk_pad_wanted(&s), "Hyperscan par-dessus : pas de pavé"); s.hyper = false;
	s.searching = true; verdict(!osk_pad_wanted(&s), "recherche de la liste : pas de pavé"); s.searching = false;
	s.auth_active = true; verdict(!osk_pad_wanted(&s), "mot de passe demandé : pas de pavé"); s.auth_active = false;
	s.osk_terminal = true; verdict(!osk_pad_wanted(&s), "terminal : pas de pavé"); s.osk_terminal = false;
	s.shown = NULL; verdict(!osk_pad_wanted(&s), "aucune appli au premier plan : pas de pavé"); s.shown = &s;
	s.osk_caps = true; s.osk_numeric = true;
	verdict(!osk_caps_shift(&s), "sur le pavé, le verrouillage majuscule ne tient pas shift (un chiffre reste un chiffre)");
	/* QWERTY : le pavé est le même */
	lang = ZT_EN; s.osk_caps = false; s.osk_kind = OSK_DIGITS; s.osk_numeric = true;
	osk_layout(&s);
	verdict(s.n_keys == 16 && count("1") == 1, "en anglais (QWERTY) : le même pavé");
	printf("== %d OK, %d KO\n", ok, ko);
	return ko != 0;
}
C
} > "$T/essai-0401.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -o "$T/essai-0401" "$T/essai-0401.c" -lm 2> "$T/essai-0401.err"; then
	"$T/essai-0401" > "$T/essai-0401.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0401.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0401.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0401.out" || true)))
	check "0401 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0401.out"
else
	fail "0401 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0401.err"
fi

# ---------------------------------------------------------------------------
# 0402 : verrou, la lecture sous la date et les six astérisques du code (5.7)
# ---------------------------------------------------------------------------
check "0402 : ligne « 2026-12-14 (0402) »" grep -qF '2026-12-14 (0402)' "$ZM"
check "0402 : rangée de 48 points, boutons de 48, plus de bande en haut (LOCK_MEDIA_Y ôté)" bash -c \
	'grep -qxF "#define LOCK_MEDIA_H	48.0" "$1" && grep -qxF "#define LOCK_MEDIA_BW	48.0" "$1" && ! grep -q "LOCK_MEDIA_Y" "$1"' _ "$ZM"
check "0402 : rangée sans fond, titre 16 semi-léger, artiste 12 gris 0,73, glyphes à 0,8" bash -c \
	'sed -n "/^static void draw_lock_media(/,/^}/p" "$1" | grep -qF "cairo_set_source_rgba(cr, 0, 0, 0, 0);" &&
	 sed -n "/^static void lock_media_paint(/,/^}/p" "$1" > "$2" &&
	 grep -qF "FONT_SEMILIGHT, 16," "$2" && grep -qF "cairo_set_source_rgb(cr, 0.73, 0.73, 0.73);" "$2" &&
	 grep -qF "draw_media_buttons(cr, bx, LOCK_MEDIA_BW, LOCK_MEDIA_H / 2, server->media_playing, 0.8);" "$2"' _ "$ZM" "$T/lmp.c"
check "0402 : l'heure monte pour la rangée (lock_media_lift, 300 ms comme pour les notifications), à l'arrivée et au départ du lecteur" bash -c \
	'sed -n "/^static void lock_lift_sync(/,/^}/p" "$1" | grep -qF "lock_lift_to(server, &server->lock_media_lift, server->media ? 1.0f : 0.0f, animated);" &&
	 sed -n "/^static void lock_lift_to(/,/^}/p" "$1" | grep -qF "animate_wplog(server, lift, to, 300, 0, 8.0f);" &&
	 grep -qF "lock_lift_sync(server, true);	/* ztOS 0402: the clock makes room, or takes it back */" "$1"' _ "$ZM"
check "0402 : dessin et toucher au même endroit (lock_media_y), la rangée paraît avec la levée" bash -c \
	'grep -qF "if (!retro_on(server) && server->media && y >= media_y && y < media_y + LOCK_MEDIA_H) {" "$1" &&
	 grep -qF "layer_draw(server, &server->lock_media_layer, 0, server->lock_y + (float)lock_media_y(server), media_lift);" "$1" &&
	 grep -qF "server->lock_y + (float)LOCK_CLOCK_Y(server) - LOCK_LIFT * lift - (float)LOCK_MEDIA_PITCH * media_lift -" "$1"' _ "$ZM"
check "0402 : contrôles de 0046 et de 0021 du grand banc toujours vrais (lecteur seul, pavé masquant, six, envoi au sixième)" bash -c \
	'grep -qF "if (server->media && server->lock_media_layer.tex && !server->pc_pad) {" "$1" &&
	 grep -qF "} else if (!p->moved && !cancelled && p->index >= 200 && p->index <= 202) {" "$1" &&
	 grep -qF "int n = PC_PIN_LEN, typed" "$1" &&
	 grep -qF "if ((int)len + 1 == PC_PIN_LEN) {	/* the sixth digit: sent at once */" "$1"' _ "$ZM"
check "0402 : astérisques : plus de cases (pc_box_layer ôté), trois couleurs #4a4a4a, blanc, #7a2020" bash -c \
	'! grep -q "pc_box_layer" "$1" &&
	 sed -n "/^static void pc_star_paint(/,/^}/p" "$1" | grep -qF "static const uint32_t rgb[3] = { 0x4a4a4a, 0xffffff, 0x7a2020 };"' _ "$ZM"
check "0402 : astérisques : allumés d'après les chiffres sauf pendant la vérification ; gris à l'ouverture du pavé" bash -c \
	'sed -n "/^static void draw_pc(/,/^}/p" "$1" > "$2" &&
	 grep -qF "for (int i = 0; i < n && !server->pc_checking; i++) {" "$2" &&
	 grep -qF "animate(server, &server->pc_pop[i], 1.0f, PC_POP_MS, 0, true);" "$2" &&
	 grep -qF "animate(server, &server->pc_fill[i], 0.0f, PC_FADE_MS, 0, true);" "$2" &&
	 sed -n "/^static void pc_pad_open(/,/^}/p" "$1" | grep -qF "server->pc_fill[i] = server->pc_pop[i] = 0.0f;"' _ "$ZM" "$T/dpc.c"
check "0402 : les chiffres ne sont gardés nulle part de plus (pc_fill et pc_pop : des nombres de 0 à 1)" bash -c \
	'grep -qF "float pc_fill[PC_PIN_LEN];" "$1" && grep -qF "float pc_pop[PC_PIN_LEN];" "$1" &&
	 [ "$(grep -c "explicit_bzero(server->pc_typed, sizeof(server->pc_typed));" "$1")" -ge 5 ]' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <math.h>
#include "zc-pin.h"
/* NAV_H comme dans ztmetro.c : nav_h, 40 avec les boutons (NAV_BAR_H), 0 avec le trait */
static int nav_h;
#define NAV_H nav_h
struct zt_server { int width, height; float lock_lift, lock_media_lift; };
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0402, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static bool near(float a, float b) { return fabsf(a - b) < 0.005f; }
C
	grep -E '^#define (LOCK_LIFT|LOCK_MEDIA_H|LOCK_MEDIA_BW|LOCK_MEDIA_PITCH|PC_STAR|PC_STAR_GAP|PC_STAR_MAX)[[:space:]]' "$ZM"
	fn 'static double lock_media_y('
	fn 'static float pc_pop_scale('
	fn 'static float pc_pop_lift('
	fn 'static float pc_shake_dx('
	cat <<'C'
static void places(int nav) {
	char what[160];
	nav_h = nav;
	struct zt_server s = { .width = 360, .height = 760 };
	/* la date est à height - 120 au repos ; la rangée 44 dessous, cachée */
	snprintf(what, sizeof(what), "NAV_H %d, sans lecteur : la rangée attend sous la date au repos", nav);
	t(lock_media_y(&s) == 760 - 120 + LOCK_MEDIA_PITCH, what);
	s.lock_media_lift = 1;
	snprintf(what, sizeof(what), "NAV_H %d, lecteur : la rangée est où était la date, la date 44 points plus haut", nav);
	t(lock_media_y(&s) == 760 - 120, what);
	snprintf(what, sizeof(what), "NAV_H %d, lecteur : la rangée finit au-dessus de la barre du bas", nav);
	t(lock_media_y(&s) + LOCK_MEDIA_H <= 760 - NAV_H, what);
	/* 0417 : l'heure ne descend jamais pour une notification ; les marques
	 * sous la date (sa ligne de 30 points en tient 40) sans la toucher */
	snprintf(what, sizeof(what), "0417, NAV_H %d : levée des notifications %d, jamais négative", nav, (int)(LOCK_LIFT));
	t(LOCK_LIFT >= 0 && (nav != 40 || LOCK_LIFT == 13), what);
	snprintf(what, sizeof(what), "0417, NAV_H %d : les marques sous la date, sans la toucher", nav);
	t(760 - 120 - LOCK_LIFT + 64 - 13 >= 760 - 120 - LOCK_LIFT + 40, what);
	s.lock_lift = 1;
	/* les marques des notifications : centrées à height - 120 - LOCK_LIFT + 64,
	 * 26 points de haut (draw_lock_notes) */
	double date = 760 - 120 - LOCK_LIFT - LOCK_MEDIA_PITCH, notes = 760 - 120 - LOCK_LIFT + 30 + 34 - 13;
	snprintf(what, sizeof(what), "NAV_H %d, lecteur et notifications : la rangée reste 44 points sous la date", nav);
	t(lock_media_y(&s) == date + LOCK_MEDIA_PITCH, what);
	snprintf(what, sizeof(what), "NAV_H %d, lecteur et notifications : la rangée finit avant les marques", nav);
	t(lock_media_y(&s) + LOCK_MEDIA_H <= notes, what);
	snprintf(what, sizeof(what), "NAV_H %d, les marques finissent au-dessus de la barre du bas", nav);
	t(notes + 26 <= 760 - NAV_H, what);
	s.lock_media_lift = 0.5f;
	snprintf(what, sizeof(what), "NAV_H %d, en chemin : la rangée suit la date", nav);
	t(lock_media_y(&s) == date + LOCK_MEDIA_PITCH + LOCK_MEDIA_PITCH / 2, what);
	s.lock_media_lift = 7; s.lock_lift = -3;
	snprintf(what, sizeof(what), "NAV_H %d, levées hors bornes : bornées", nav);
	t(lock_media_y(&s) == 760 - 120, what);
}
int main(void) {
	places(40);	/* les boutons */
	places(0);	/* le trait */
	t(LOCK_MEDIA_BW >= 48 && LOCK_MEDIA_H >= 48, "boutons : 48 points sous le doigt");
	/* le saut */
	t(pc_pop_scale(0) == 1 && pc_pop_scale(1) == 1 && pc_pop_lift(0) == 0 && pc_pop_lift(1) == 0, "saut : au repos avant et après");
	t(near(pc_pop_scale(0.45f), 1.28f) && near(pc_pop_lift(0.45f), 0.2f), "saut : 128 % et un cinquième de sa hauteur à 90 ms");
	t(near(pc_pop_scale(0.75f), 0.96f) && pc_pop_lift(0.75f) == 0, "saut : 96 % et reposé à 150 ms");
	bool up = true, cont = true;
	float last = 1;
	for (int i = 1; i <= 200; i++) {
		float x = i / 200.0f, k = pc_pop_scale(x);
		if (x < 0.45f && k < last) up = false;
		if (fabsf(k - last) > 0.02f) cont = false;
		if (k > PC_STAR_MAX + 0.001f || k < 0.95f) cont = false;
		last = k;
	}
	t(up, "saut : ne fait que grandir jusqu'au sommet");
	t(cont, "saut : sans à-coup, jamais plus grand que son image (PC_STAR_MAX)");
	/* le tremblement */
	t(pc_shake_dx(0) == 0 && pc_shake_dx(1) == 0, "tremblement : part de sa place et y revient");
	t(near(pc_shake_dx(0.16f), -9) && near(pc_shake_dx(0.33f), 9) && near(pc_shake_dx(0.50f), -9) &&
		near(pc_shake_dx(0.66f), 9) && near(pc_shake_dx(0.83f), -9), "tremblement : 9 points à gauche, à droite, trois fois (aux instants de la maquette)");
	bool in = true;
	for (int i = 0; i <= 300; i++) if (fabsf(pc_shake_dx(i / 300.0f)) > 9.001f) in = false;
	t(in, "tremblement : jamais plus de 9 points");
	t(24 + 6 * PC_STAR + 5 * PC_STAR_GAP + 9 <= 360, "les six tiennent dans 360 points, tremblement compris");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0402.c"
# 0416 : les courbes viennent de applis/commun/zc-pin-dessin.c ; le PC du banc
# n'a pas cairo : un cairo.h qui ne dessine rien suffit aux courbes
mkdir -p "$T/cairo"
cat > "$T/cairo/cairo.h" <<'H'
typedef struct cairo cairo_t;
enum { CAIRO_LINE_CAP_ROUND = 1 };
static inline void cairo_save(cairo_t *c) { (void)c; }
static inline void cairo_restore(cairo_t *c) { (void)c; }
static inline void cairo_new_path(cairo_t *c) { (void)c; }
static inline void cairo_stroke(cairo_t *c) { (void)c; }
static inline void cairo_set_source_rgb(cairo_t *c, double r, double g, double b) { (void)c; (void)r; (void)g; (void)b; }
static inline void cairo_set_line_width(cairo_t *c, double w) { (void)c; (void)w; }
static inline void cairo_set_line_cap(cairo_t *c, int k) { (void)c; (void)k; }
static inline void cairo_move_to(cairo_t *c, double x, double y) { (void)c; (void)x; (void)y; }
static inline void cairo_line_to(cairo_t *c, double x, double y) { (void)c; (void)x; (void)y; }
H
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -I"$SRC/applis/commun" -o "$T/essai-0402" "$T/essai-0402.c" "$SRC/applis/commun/zc-pin-dessin.c" -I"$T/cairo" -lm 2> "$T/essai-0402.err"; then
	"$T/essai-0402" > "$T/essai-0402.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0402.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0402.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0402.out" || true)))
	check "0402 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0402.out"
else
	fail "0402 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0402.err"
fi

# ---------------------------------------------------------------------------
# 0403 : une ligne trop longue du tube de commande est jetée entière
# ---------------------------------------------------------------------------
check "0403 : ligne « 2026-12-14 (0403) », tampon de 1 024 octets" bash -c \
	'grep -qF "2026-12-14 (0403)" "$1" && grep -qE "^#define CTL_LINE_MAX[[:space:]]+1024" "$1" &&
	 grep -qF "char ctl_buf[CTL_LINE_MAX];" "$1"' _ "$ZM"
check "0403 : ctl_readable ne passe que par ctl_lines (plus de strchr sur le tampon)" bash -c \
	'sed -n "/^static int ctl_readable(/,/^}/p" "$1" > "$2" && grep -qF "ctl_lines(server);" "$2" &&
	 ! grep -q "strchr\|ctl_command" "$2"' _ "$ZM" "$T/ctlr.c"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#define WLR_ERROR 1
#define wlr_log(level, ...) ((void)0)
C
	grep -E '^#define CTL_LINE_MAX[[:space:]]' "$ZM"
	cat <<'C'
struct zt_server { char ctl_buf[CTL_LINE_MAX]; size_t ctl_len; bool ctl_skip; };
static char got[16][CTL_LINE_MAX];
static int n_got;
static void ctl_command(struct zt_server *server, char *line) {
	(void)server;
	if (n_got < 16) snprintf(got[n_got++], CTL_LINE_MAX, "%s", line);
}
C
	fn 'static void ctl_lines('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0403, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
/* what ctl_readable does, with reads of at most `chunk` bytes */
static void feed(struct zt_server *s, const char *data, size_t len, size_t chunk) {
	size_t at = 0;
	while (at < len) {
		size_t room = sizeof(s->ctl_buf) - 1 - s->ctl_len, n = len - at;
		n = n < room ? n : room;
		n = n < chunk ? n : chunk;
		memcpy(s->ctl_buf + s->ctl_len, data + at, n);
		s->ctl_len += n;
		at += n;
		ctl_lines(s);
	}
}
static bool any(const char *word) {
	for (int i = 0; i < n_got; i++) if (strstr(got[i], word) == got[i]) return true;
	return false;
}
int main(void) {
	static struct zt_server s;
	char line[4096];
	/* un SMS de 240 caractères (ztoscorenetworkingd) : sa fin est « launch reboot » */
	char text[241];
	memset(text, 'a', 240); text[240] = 0;
	memcpy(text + 240 - 13, "launch reboot", 13);
	int n = snprintf(line, sizeof(line), "notify Messages|+33600000000|%s\nstate\n", text);
	feed(&s, line, (size_t)n, 4096);
	t(n_got == 2 && strstr(got[0], "notify Messages|") == got[0] && strstr(got[0], "launch reboot") && !strcmp(got[1], "state"),
		"un SMS de 240 caractères : une seule notification entière, puis la commande suivante");
	t(!any("launch"), "la fin du texte n'est jamais une commande");
	/* une notification de ztnotifyd de 900 octets, lue par morceaux de 100 */
	n_got = 0;
	memset(line, 'b', 899);
	memcpy(line, "notifyh x|App|Titre|", 20);
	memcpy(line + 899 - 7, "restart", 7);
	line[899] = '\n';
	feed(&s, line, 900, 100);
	t(n_got == 1 && strlen(got[0]) == 899 && !any("restart"), "900 octets lus par morceaux : une ligne entière, rien d'autre");
	/* une ligne de 3000 octets : jetée entière, la suivante passe */
	n_got = 0;
	memset(line, 'c', 3000);
	memcpy(line + 3000 - 10, "screen off", 10);
	line[3000] = '\n';
	memcpy(line + 3001, "clock\n", 6);
	feed(&s, line, 3007, 512);
	t(n_got == 1 && !strcmp(got[0], "clock"), "3000 octets : jetée entière, fin comprise ; la ligne suivante passe");
	t(!s.ctl_skip && s.ctl_len == 0, "après elle, rien en attente");
	/* exactement 1023 octets sans saut de ligne, puis le saut seul */
	n_got = 0;
	memset(line, 'd', 1023);
	line[1023] = '\n';
	feed(&s, line, 1024, 4096);
	t(n_got == 0 && !s.ctl_skip, "1023 octets : trop long, jeté ; le saut de ligne qui suit le termine");
	/* plusieurs lignes dans une lecture, et une coupée entre deux lectures */
	n_got = 0;
	feed(&s, "tap 1 2\nhome\nvol", 16, 4096);
	feed(&s, "ume 3\n", 6, 4096);
	t(n_got == 3 && !strcmp(got[0], "tap 1 2") && !strcmp(got[1], "home") && !strcmp(got[2], "volume 3"),
		"lignes groupées ou coupées : chacune entière, dans l'ordre");
	/* un 0 dans une ligne ne cache pas son saut de ligne */
	n_got = 0;
	feed(&s, "notify a\0b\nclock\n", 17, 4096);
	t(n_got == 2 && !strcmp(got[0], "notify a") && !strcmp(got[1], "clock"), "un octet nul dans une ligne : la ligne suivante reste à part");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0403.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0403" "$T/essai-0403.c" 2> "$T/essai-0403.err"; then
	"$T/essai-0403" > "$T/essai-0403.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0403.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0403.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0403.out" || true)))
	check "0403 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0403.out"
else
	fail "0403 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0403.err"
fi

# ---------------------------------------------------------------------------
# 0404 : recherche sans accents, « Loading… » à la couleur d'accent
# ---------------------------------------------------------------------------
check "0404 : ligne « 2026-12-14 (0404) »" grep -qF '2026-12-14 (0404)' "$ZM"
check "0404 : la liste cherche par name_has (noms et texte pliés), plus par strcasestr" bash -c \
	'sed -n "/^static void list_relayout(/,/^}/p" "$1" > "$2" &&
	 grep -qF "!name_has(it->name, server->search)" "$2" && grep -qF "!name_has(zt_tr(it->name), server->search)" "$2" &&
	 ! grep -q strcasestr "$2"' _ "$ZM" "$T/lr.c"
check "0404 : Hyperscan plie le texte et la requête (fold_name), saute les espaces du début" bash -c \
	'sed -n "/^static int hyper_score(/,/^}/p" "$1" | grep -qF "fold_name(text, low, sizeof(low));" &&
	 sed -n "/^static void hyper_search(/,/^}/p" "$1" > "$2" && grep -qF "fold_name(from, q, sizeof(q));" "$2" &&
	 grep -qF "while (*from == '"'"' '"'"') {" "$2" && ! grep -q "tolower" "$2"' _ "$ZM" "$T/hs.c"
check "0404 : « Loading… » redessiné aussi quand l'accent change (reload)" \
	grep -qF 'if ((language || accent != server->accent) && server->loading_text.tex) {' "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
C
	fn 'static void fold_name(const char \*in, char \*out, size_t size) {'
	fn 'static bool name_has('
	fn 'static int hyper_score('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0404, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static int score(const char *text, const char *query) {
	char q[128];
	fold_name(query, q, sizeof(q));
	return hyper_score(text, q);
}
int main(void) {
	t(name_has("Écran", "ecran") && name_has("Réglages", "reglages") && name_has("Réglages", "glag"),
		"liste : « ecran » trouve « Écran », « reglages » et « glag » trouvent « Réglages »");
	t(name_has("Œuvres", "oeuv") && name_has("Ça va", "ca") && name_has("Noël", "noel"),
		"liste : œ, ç et ë pliés (« oeuv », « ca », « noel »)");
	t(name_has("Écran", "écr") && name_has("Paramètres", "PARAM"), "liste : la requête avec accents ou en capitales trouve aussi");
	t(!name_has("Musique", "photos") && !name_has("Écran", "ecrans"), "liste : ce qui n'y est pas n'est pas trouvé");
	t(score("réglages", "reglages") == 300 && score("date et heure", "heure") == 200 && score("réglages", "glag") == 100,
		"Hyperscan : début 300, début de mot 200, ailleurs 100, accents pliés");
	t(score("Écran", "ECRAN") == 300 && score("Wi-Fi", "fi") == 200, "Hyperscan : capitales et tiret");
	t(score("Musique", "photo") == 0, "Hyperscan : rien, 0");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0404.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0404" "$T/essai-0404.c" 2> "$T/essai-0404.err"; then
	"$T/essai-0404" > "$T/essai-0404.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0404.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0404.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0404.out" || true)))
	check "0404 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0404.out"
else
	fail "0404 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0404.err"
fi

# ---------------------------------------------------------------------------
# 0405 : ztnotifyd, rien du dehors ne finit une ligne vers le shell
# ---------------------------------------------------------------------------
ZN=$Z/notifyd/ztnotifyd.c
check "0405 : ligne « 2026-12-14 (0405) » dans ztnotifyd.c" grep -qF '2026-12-14 (0405)' "$ZN"
check "0405 : le chemin de la pochette vérifié (path_fit) avant d'entrer dans la ligne « signal »" bash -c \
	'sed -n "/^static void signal_player(/,/^}/p" "$1" | grep -qF "if (p[0] && !path_fit(p)) {"' _ "$ZN"
check "0405 : plain et clean passent par field_char (tout caractère de contrôle devient une espace)" bash -c \
	'[ "$(grep -c "field_char(\*in)" "$1")" = 2 ]' _ "$ZN"
check "0405 : la ligne « media » faite par media_out, sans champs joints puis recoupés" bash -c \
	'sed -n "/^static void media_look(/,/^}/p" "$1" > "$2" && grep -qF "media_out(out, sizeof(out), cur[0], cur[1], cur[2], cur[3]);" "$2" &&
	 ! grep -q "strchr(fields" "$2"' _ "$ZN" "$T/ml.c"
bash "$SRC/scripts/test-notifyd-0405.sh" "$ZN" apres > "$T/essai-0405.out" 2> "$T/essai-0405.err" || true
grep -E '^(OK|KO)  ' "$T/essai-0405.out" || true
ok=$((ok + $(grep -c '^OK  ' "$T/essai-0405.out" || true)))
ko=$((ko + $(grep -c '^KO  ' "$T/essai-0405.out" || true)))
check "0405 : l'essai (ztnotifyd.c inclus en entier) va au bout" grep -q '^== [0-9]* OK, 0 KO$' "$T/essai-0405.out"

# ---------------------------------------------------------------------------
# 0406 : l'écran de sonnerie de l'Horloge au-dessus du verrouillage (shell 23)
# ---------------------------------------------------------------------------
check "0406 : « ztphone » n'est plus écrit en dur que dans la liste LOCK_COVER (et le style rétro)" bash -c \
	'[ "$(grep -c "strcmp([^)]*\"ztphone\")" "$1")" = 0 ] && grep -qF "[COVER_ALARM] = { \"zthorloge\", \"zthorloge --sonnerie\" }," "$1"' _ "$ZM"
check "0406 : le rendu, le toucher et la barre d'état suivent lock_cover" bash -c \
	'[ "$(grep -c "if (lock_cover_shown(server)) {" "$1")" = 2 ] && grep -qF "double background = lock_cover(server) >= 0 ? 0.10 : 0;" "$1"' _ "$ZM"
check "0406 : la fermeture de l'appli qui couvre le verrou ôte la couverture (appel ou alarme)" bash -c \
	'sed -n "/^static void xdg_toplevel_unmap(/,/^}/p" "$1" | grep -qF "call_cover_end(server);" &&
	 sed -n "/^static void xdg_toplevel_unmap(/,/^}/p" "$1" | grep -qF "server->alarm_over_lock = false;"' _ "$ZM"
check "0406 : « tout fermer » garde l'Horloge tant qu'une alarme sonne" bash -c \
	'sed -n "/^static void switcher_close_all(/,/^}/p" "$1" | grep -qF "(server->alarm_over_lock && !strcmp(id, LOCK_COVER[COVER_ALARM].id))"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <stddef.h>
#include <unistd.h>
#define WLR_INFO 3
#define WLR_ERROR 1
#define wlr_log(level, ...) ((void)0)
struct wl_list { struct wl_list *prev, *next; };
#define wl_container_of(p, s, m) ((__typeof__(s))((char *)(p) - offsetof(__typeof__(*s), m)))
#define wl_list_for_each(pos, head, member) \
	for (pos = wl_container_of((head)->next, pos, member); &pos->member != (head); \
	     pos = wl_container_of(pos->member.next, pos, member))
struct xt { const char *app_id; };
struct zt_toplevel { bool mapped; struct xt *xdg_toplevel; struct wl_list link; };
struct zt_server {
	bool call_over_lock, alarm_over_lock, alarm_waiting, alarm_quieted, locked, screen_on;
	bool emerg_over_lock;
	uint32_t call_cover_ms;
	struct zt_toplevel *emerg_view;
	int screen_timeout;
	struct zt_toplevel *shown;
	struct wl_list toplevels;
	void *loop, *idle_timer;
};
static char launched[8][64];
static int n_launched, n_dark;
static void (*idle_cb)(void *);
static void *idle_data;
static void show_toplevel(struct zt_server *s, struct zt_toplevel *t) { s->shown = t; }
static void launch(struct zt_server *s, const char *c) { (void)s; snprintf(launched[n_launched++ & 7], 64, "%s", c); }
static void draw_status(struct zt_server *s) { (void)s; }
static void damage(struct zt_server *s) { (void)s; }
static void activity(struct zt_server *s) { (void)s; }
static const char *runtime_file(char *o, size_t n, const char *f) { snprintf(o, n, "/nonexistent/%s", f); return o; }
static void *wl_event_loop_add_idle(void *l, void (*cb)(void *), void *d) { (void)l; idle_cb = cb; idle_data = d; return d; }
static void wl_event_source_timer_update(void *t, int ms) { (void)t; (void)ms; }
static bool waydroid_keeps_screen_on(struct zt_server *s) { (void)s; return false; }
static void screen_set(struct zt_server *s, bool on) { s->screen_on = on; if (!on) n_dark++; }
static uint32_t now_ms(void) { return 1; }
C
	sed -n '/^enum { COVER_CALL, COVER_ALARM/,/^\/\* ztOS (Galaxy S10) 0127: the card has just asked/p' "$ZM" | head -n -1 |
		grep -v '^static void draw_status(struct zt_server \*server);$\|^static void activity(struct zt_server \*server);$'
	echo 'static void ctl_part(struct zt_server *server, char *line) { if (0) {'
	sed -n '/^	} else if (!strcmp(line, "call_screen")) {$/,/^	} else if (strncmp(line, "launch ", 7) == 0) {$/p' "$ZM" | head -n -1
	echo '} }'
	fn 'static int idle_fired('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0406, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static struct zt_server s;
static struct xt xphone = { "ztphone" }, xclock = { "zthorloge" };
static struct zt_toplevel phone = { false, &xphone }, clock_ = { false, &xclock };
static void say(const char *l) { char b[64]; snprintf(b, sizeof(b), "%s", l); ctl_part(&s, b); }
static void map(struct zt_toplevel *t) {
	t->mapped = true;
	t->link.next = &s.toplevels; t->link.prev = s.toplevels.prev;
	s.toplevels.prev->next = &t->link; s.toplevels.prev = &t->link;
}
int main(void) {
	s.toplevels.next = s.toplevels.prev = &s.toplevels;
	s.locked = s.screen_on = true;
	s.screen_timeout = 30;
	say("screen on");
	say("alarm_screen a3,m1");
	t(s.alarm_over_lock && lock_cover(&s) == COVER_ALARM && n_launched == 1 && !strcmp(launched[0], "zthorloge --sonnerie"),
		"verrouillé, « alarm_screen a3,m1 » : l'Horloge lancée en page de sonnerie, au-dessus du verrou");
	map(&clock_);
	say("alarm_screen a3");
	t(n_launched == 1 && s.shown == &clock_ && lock_cover_shown(&s), "redit, l'Horloge ouverte : montrée, pas relancée");
	idle_fired(&s);
	t(n_dark == 0, "page de sonnerie : l'écran ne s'éteint pas tout seul");
	s.alarm_quieted = true;
	idle_fired(&s);
	t(n_dark == 1, "alarme coupée (« quiet ») : l'écran peut s'éteindre");
	s.screen_on = true; s.alarm_quieted = false;
	say("call_screen");
	t(lock_cover(&s) == COVER_CALL && !s.alarm_over_lock && s.alarm_waiting && !strcmp(launched[1], "ztphone --call-screen"),
		"un appel arrive : il passe devant, l'alarme attend");
	t(!lock_cover_is(&s, "zthorloge") && lock_cover_is(&s, "ztphone"), "pendant l'appel, seul le Téléphone couvre le verrou");
	map(&phone);
	say("alarm_screen a3");
	t(n_launched == 2 && s.alarm_waiting && lock_cover(&s) == COVER_CALL, "une alarme pendant l'appel : rien ne passe devant lui");
	say("call_screen end");
	t(idle_cb != NULL && !s.alarm_over_lock, "fin de l'appel : l'alarme revient après l'événement, pas dedans");
	idle_cb(idle_data); idle_cb = NULL;
	t(s.alarm_over_lock && !s.alarm_waiting && s.shown == &clock_ && n_launched == 2, "puis la page de sonnerie revient (l'Horloge montrée)");
	say("alarm_screen end");
	t(lock_cover(&s) < 0 && !lock_cover_shown(&s), "« alarm_screen end » : plus rien ne couvre le verrou");
	say("alarm_screen m1");
	say("call_screen");
	say("alarm_screen end");
	say("call_screen end");
	t(idle_cb == NULL && !s.alarm_over_lock && lock_cover(&s) < 0, "alarme finie pendant l'appel : elle ne revient pas après lui");
	say("call_screen");
	say("call_screen end");
	t(idle_cb == NULL && lock_cover(&s) < 0, "un appel seul : comme avant");
	/* 0413 : le bouton « appel d'urgence » du verrou ; un Téléphone ordinaire
	 * (phone) est resté ouvert d'avant le verrou */
	s.shown = &phone;
	int before = n_launched;
	emergency_open(&s);
	t(s.emerg_over_lock && n_launched == before + 1 && !strcmp(launched[before & 7], "ztphone --urgence"),
		"0413 : le bouton lance toujours « ztphone --urgence », même un Téléphone ouvert");
	t(!lock_cover_shown(&s) && !lock_cover_has(&s, &phone), "0413 : le Téléphone ordinaire ne passe jamais par-dessus le verrou");
	static struct xt xurg = { "ztphone" };
	static struct zt_toplevel urg = { false, &xurg };
	map(&urg); s.emerg_view = &urg; s.shown = &urg;	/* ce que fait xdg_toplevel_map */
	t(lock_cover_shown(&s), "0413 : la fenêtre lancée par le bouton couvre le verrou");
	say("alarm_screen a1");
	t(!s.alarm_over_lock && s.alarm_waiting, "0413 : une alarme pendant le clavier d'urgence attend");
	say("call_screen");
	t(lock_cover(&s) == COVER_CALL && s.shown == &urg, "0413 : l'appel d'urgence reste dans sa fenêtre, pas dans l'ancienne");
	say("call_screen end");
	if (idle_cb) { idle_cb(idle_data); idle_cb = NULL; }
	t(lock_cover(&s) == COVER_EMERGENCY && !s.alarm_over_lock && s.alarm_waiting, "0413 : fin de l'appel : le clavier d'urgence, l'alarme attend toujours");
	urg.mapped = false;
	emerg_cover_end(&s);	/* ce que fait xdg_toplevel_unmap */
	if (idle_cb) { idle_cb(idle_data); idle_cb = NULL; }
	t(!s.emerg_over_lock && !s.emerg_view && s.alarm_over_lock && s.locked, "0413 : clavier fermé : toujours verrouillé, puis l'alarme");
	say("alarm_screen end");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0406.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0406" "$T/essai-0406.c" 2> "$T/essai-0406.err"; then
	"$T/essai-0406" > "$T/essai-0406.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0406.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0406.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0406.out" || true)))
	check "0406 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0406.out"
else
	fail "0406 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0406.err"
fi

# ---------------------------------------------------------------------------
# 0407 : Power et volume coupent une alarme qui sonne (shell 23)
# ---------------------------------------------------------------------------
check "0407 : alarm_key passe avant tout le reste des touches" bash -c \
	'sed -n "/^static void keyboard_handle_key(/,/^}/p" "$1" | sed -n 5p | grep -qF "if (alarm_key(server, event->keycode, event->state == WL_KEYBOARD_KEY_STATE_PRESSED)) {"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>
#define WLR_INFO 3
#define WLR_ERROR 1
#define wlr_log(level, ...) ((void)0)
#define KEY_VOLUMEDOWN 114
#define KEY_VOLUMEUP 115
#define KEY_POWER 116
#define KEY_HOMEPAGE 172
struct zt_server {
	bool alarm_over_lock, alarm_quieted, screen_on, pwr_down, pwr_ignore, volup_down, volup_first;
	int volume_repeat_by;
	void *pwr_timer, *volume_repeat_timer;
};
static int n_timer_stop, n_wake;
static void wl_event_source_timer_update(void *t, int ms) { (void)t; if (!ms) n_timer_stop++; }
static void screen_set(struct zt_server *s, bool on) { s->screen_on = on; if (on) n_wake++; }
static void activity(struct zt_server *s) { (void)s; }
C
	fn 'static const char \*runtime_file('
	fn 'static void alarm_quiet('
	fn 'static bool alarm_key('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0407, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	char dir[] = "/tmp/zt-0407.XXXXXX", path[200];
	if (!mkdtemp(dir)) return 1;
	setenv("XDG_RUNTIME_DIR", dir, 1);
	snprintf(path, sizeof(path), "%s/zalarmd.sock", dir);
	int l = socket(AF_UNIX, SOCK_STREAM, 0);
	struct sockaddr_un a = { .sun_family = AF_UNIX };
	snprintf(a.sun_path, sizeof(a.sun_path), "%s", path);
	if (bind(l, (struct sockaddr *)&a, sizeof(a)) || listen(l, 4)) return 1;
	static struct zt_server s;
	s.pwr_down = true;
	t(!alarm_key(&s, KEY_POWER, true) && s.pwr_down, "sans alarme : Power suit son chemin ordinaire");
	s.alarm_over_lock = true;
	t(!alarm_key(&s, KEY_HOMEPAGE, true), "pendant l'alarme : les autres touches suivent leur chemin");
	t(alarm_key(&s, KEY_POWER, true) && s.screen_on && n_wake == 1, "Power pendant l'alarme : pris, l'écran s'allume");
	int c = accept(l, NULL, NULL);
	char got[32] = "";
	ssize_t n = c >= 0 ? recv(c, got, sizeof(got) - 1, 0) : -1;
	t(n == 6 && !strcmp(got, "quiet\n") && s.alarm_quieted, "« quiet » arrive à zalarmd, une ligne");
	t(!s.pwr_down && n_timer_stop >= 2, "ni menu ni veille : la pression de Power est oubliée");
	t(alarm_key(&s, KEY_POWER, false) && s.screen_on, "le relâcher de Power n'éteint pas l'écran");
	close(c);
	s.volup_first = true; s.volume_repeat_by = 1;
	t(alarm_key(&s, KEY_VOLUMEDOWN, true) && !s.volup_first && s.volume_repeat_by == 0, "volume pendant l'alarme : pris, aucun pas de volume");
	c = accept(l, NULL, NULL);
	memset(got, 0, sizeof(got));
	n = c >= 0 ? recv(c, got, sizeof(got) - 1, 0) : -1;
	t(n == 6 && !strcmp(got, "quiet\n"), "volume : « quiet » aussi");
	close(c);
	close(l); unlink(path);
	s.alarm_quieted = false;
	t(alarm_key(&s, KEY_VOLUMEUP, true) && !s.alarm_quieted, "zalarmd absent : rien ne bloque, la touche reste prise");
	rmdir(dir);
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0407.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0407" "$T/essai-0407.c" 2> "$T/essai-0407.err"; then
	timeout 20 "$T/essai-0407" > "$T/essai-0407.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0407.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0407.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0407.out" || true)))
	check "0407 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0407.out"
else
	fail "0407 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0407.err"
fi

# ---------------------------------------------------------------------------
# 0408 : l'icône de l'Horloge (zthorloge.desktop, shell 23)
# ---------------------------------------------------------------------------
check "0408 : ztapps donne le glyphe d'horloge (U+E121) à zthorloge.desktop, plus à ztclock.desktop" bash -c \
	'grep -qF "{ \"zthorloge.desktop\", \"\\xee\\x84\\xa1\", 0xe121 }," "$1/apps/ztapps.c" && ! grep -q "ztclock" "$1/apps/ztapps.c"' _ "$Z"
check "0408 : la tuile nommée « Horloge » prend le même glyphe que « Clock »" bash -c \
	'sed -n "/^static const char \*app_symbol_name(/,/^}/p" "$1" | grep -qF "{ \"horloge\", \"clock\" },"' _ "$ZM"

# ---------------------------------------------------------------------------
# 0409 : la prochaine alarme sous la date du verrou (shell 23, tuile vivante)
# ---------------------------------------------------------------------------
check "0409 : live_read lit aussi le signal de l'Horloge pour le verrou, sans autre lecture" bash -c \
	'sed -n "/^static void live_read(/,/^}/p" "$1" | grep -qF "lock_alarm_read(server);	/* ztOS 0409 */" &&
	 [ "$(grep -c "lock_alarm_read(server)" "$1")" = 1 ]' _ "$ZM"
check "0409 : le bloc de l'heure monte de LOCK_ALARM_PITCH au rendu et dans l'image du banc" bash -c \
	'[ "$(grep -c "LOCK_ALARM_PITCH \* " "$1")" -ge 3 ]' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
C
	grep -E '^#define LOCK_ALARM_KEY' "$ZM"
	fn 'static void lock_alarm_parse('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0409, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static char out[96];
static void with(const char *text) {
	FILE *f = fopen("/tmp/zt-0409-signal", "w");
	fputs(text, f);
	fclose(f);
	lock_alarm_parse("/tmp/zt-0409-signal", out, sizeof(out));
}
int main(void) {
	with("title=prochaine alarme\nvalue=07:00\nline=lundi 11\nline=Réveil\nline=minuteur : fin à 14:52\nbadge=play\n");
	t(!strcmp(out, "07:00 lundi 11"), "le fichier de l'exemple du shell 23 : « 07:00 lundi 11 »");
	with("title=prochaine alarme\nvalue=06:30\n");
	t(!strcmp(out, "06:30"), "sans jour : l'heure seule");
	with("title=minuteur\nvalue=14:52\nline=fin\n");
	t(!out[0], "un minuteur seul : pas de ligne d'alarme");
	with("title=next alarm\r\nvalue=7:00 AM\r\nline=Monday 11\r\n");
	t(!strcmp(out, "7:00 AM Monday 11"), "en anglais, fins de ligne CRLF : lu aussi");
	with("title=prochaine alarme\nvalue=\nline=lundi\n");
	t(!out[0], "sans heure : rien");
	remove("/tmp/zt-0409-signal");
	lock_alarm_parse("/tmp/zt-0409-absent", out, sizeof(out));
	t(!out[0], "fichier absent : rien");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0409.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0409" "$T/essai-0409.c" 2> "$T/essai-0409.err"; then
	"$T/essai-0409" > "$T/essai-0409.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0409.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0409.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0409.out" || true)))
	check "0409 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0409.out"
else
	fail "0409 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0409.err"
fi

# ---------------------------------------------------------------------------
# 0410 : le menu marche/arrêt prévient qu'une alarme ne sonnera pas (shell 23)
# ---------------------------------------------------------------------------
check "0410 : draw_power_menu dit l'alarme prévue, sous les boutons, seulement s'il y en a une" bash -c \
	'sed -n "/^static void draw_power_menu(/,/^}/p" "$1" > "$2" && grep -qF "if (server->lock_alarm[0]) {" "$2" &&
	 grep -qF "ZT_(\"An alarm is set for %s. It won'"'"'t ring while the phone is off.\")" "$2"' _ "$ZM" "$T/pm.c"

# ---------------------------------------------------------------------------
# 0411 : le compteur de Messages du verrou, celui de sa tuile vivante (shell 2)
# ---------------------------------------------------------------------------
check "0411 : live_read lit aussi le compteur de Messages pour le verrou" bash -c \
	'sed -n "/^static void live_read(/,/^}/p" "$1" | grep -qF "lock_msgs_read(server);	/* ztOS 0411 */"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
struct note { char app[64]; bool sticky; };
struct zt_server { int n_notes; struct note notes[16]; bool msgs_live; int msgs_count; };
C
	grep -E '^#define MSGS_(APP|KEY)[[:space:]]' "$ZM"
	fn 'static int msgs_count_parse('
	fn 'static int note_apps('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0411, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static struct zt_server s;
static const char *names[5];
static int counts[5], n;
static void notes(const char *const *apps) {
	s.n_notes = 0;
	for (; *apps; apps++) snprintf(s.notes[s.n_notes++].app, 64, "%s", *apps);
	n = note_apps(&s, names, counts, 5);
}
static int of(const char *app) {
	for (int i = 0; i < n; i++) if (!strcmp(names[i], app)) return counts[i];
	return -1;
}
int main(void) {
	static const char *const three[] = { "Messages", "WhatsApp", "Messages", "Messages", NULL };
	notes(three);
	t(of("Messages") == 3 && of("WhatsApp") == 1 && !strcmp(names[0], "Messages"), "sans le signal de Messages : les notifications comptées, comme avant");
	s.msgs_live = true; s.msgs_count = 1;
	notes(three);
	t(of("Messages") == 1 && of("WhatsApp") == 1 && n == 2 && !strcmp(names[0], "Messages"),
		"avec lui : le nombre de non-lus (1), à la place des 3 notifications, à leur rang");
	s.msgs_count = 0;
	notes(three);
	t(of("Messages") == -1 && of("WhatsApp") == 1 && n == 1, "tout lu dans l'appli : l'entrée part, notifications ou pas");
	static const char *const none[] = { "WhatsApp", NULL };
	s.msgs_count = 4;
	notes(none);
	t(of("Messages") == 4 && n == 2, "4 non-lus sans aucune notification (après un redémarrage du shell) : l'entrée est là");
	static const char *const nothing[] = { NULL };
	s.msgs_count = 0;
	notes(nothing);
	t(n == 0, "rien de non lu ni de notification : pas de rangée");
	FILE *f = fopen("/tmp/zt-0411-signal", "w");
	fputs("count=7\ntitle=Messages\nline=Alice\nline=À demain\n", f);
	fclose(f);
	t(msgs_count_parse("/tmp/zt-0411-signal") == 7, "le fichier de Messages : count=7 lu, le reste ignoré");
	remove("/tmp/zt-0411-signal");
	t(msgs_count_parse("/tmp/zt-0411-absent") == 0, "fichier absent : 0");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0411.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0411" "$T/essai-0411.c" 2> "$T/essai-0411.err"; then
	"$T/essai-0411" > "$T/essai-0411.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0411.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0411.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0411.out" || true)))
	check "0411 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0411.out"
else
	fail "0411 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0411.err"
fi

# ---------------------------------------------------------------------------
# 0412 : la barre d'état et la touche rapide Bluetooth par zbt (shell 16)
# ---------------------------------------------------------------------------
check "0412 : plus de bluetoothctl ni de ztos-bt-state lancés par ztmetro.c" bash -c \
	'! grep -nE "run_detached\(\"(bluetoothctl|sh)\".*bluetoothctl|popen\(.*bluetoothctl|ztos-bt-state >/dev/null" "$1"' _ "$ZM"
check "0412 : la touche rapide passe par zbt_alimenter, l'état par le rappel « etat » de zbt" bash -c \
	'grep -qF "if (zbt_alimenter(server->zbt, server->shade_bt) != ZBT_OK) {" "$1" &&
	 grep -qF "static const struct zbt_rappels calls = { .etat = bt_state_changed };" "$1" &&
	 ! grep -q "bt_state_read" "$1"' _ "$ZM"
check "0412 : le Makefile lie zbt (ZBT_DIR, libsystemd) et s'arrête net sans lui" bash -c \
	'grep -qF "ZBT_DIR ?= zbt" "$1" && grep -qF "\$(error ztmetro needs zbt" "$1" &&
	 grep -qF "pkg-config --libs \$(PKGS) libsystemd" "$1"' _ "$Z/Makefile"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <sys/stat.h>
#include "bt.h"
C
	sed -n '/^struct bt_shown { /p' "$ZM"
	fn 'static bool bt_shown_from('
	echo '#include <stdlib.h>'
	echo '#include <unistd.h>'
	fn 'static const char \*runtime_file('
	fn 'static void bt_file_put('
	fn 'static void bt_files_keep('
	cat <<'C'
static char got[512];
static const char *read_back(const char *dir, const char *name) {
	char p[300];
	snprintf(p, sizeof(p), "%s/%s", dir, name);
	FILE *f = fopen(p, "r");
	size_t n = f ? fread(got, 1, sizeof(got) - 1, f) : 0;
	got[n] = 0;
	if (f) fclose(f);
	return f ? got : NULL;
}
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0412, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	struct bt_shown s = { false, false, "", -1 };
	struct zbt_etat e = { 0 };
	e.batterie_connecte = -1;
	t(!bt_shown_from(&e, &s) && !s.adapter && !s.on, "pas de bluetoothd : rien, rien de changé");
	e.service = e.adaptateur = true;
	t(bt_shown_from(&e, &s) && s.adapter && !s.on, "l'adaptateur paraît, éteint : la touche rapide devient active");
	e.allume = true;
	t(bt_shown_from(&e, &s) && s.on && !s.name[0] && s.battery == -1, "allumé, rien de connecté : icône grise");
	e.connectes = 1; snprintf(e.nom_connecte, sizeof(e.nom_connecte), "%s", "Casque de x13alx"); e.batterie_connecte = 80;
	t(bt_shown_from(&e, &s) && !strcmp(s.name, "Casque de x13alx") && s.battery == 80, "un casque connecté : son nom et sa batterie (icône blanche)");
	t(!bt_shown_from(&e, &s), "le même état redit : rien à redessiner");
	e.allume = false;
	t(bt_shown_from(&e, &s) && !s.on && !s.name[0] && s.battery == -1, "éteint : plus d'appareil montré, même si zbt en garde le nom");
	e.service = false;
	t(bt_shown_from(&e, &s) && !s.adapter, "bluetoothd parti : touche rapide pâle");
	/* ce que ztos-bt-state écrivait pour Paramètres et ztdevices */
	char dir[] = "/tmp/zt-0412.XXXXXX";
	if (!mkdtemp(dir)) return 1;
	setenv("XDG_RUNTIME_DIR", dir, 1);
	char live[300];
	snprintf(live, sizeof(live), "%s/ztos-live", dir);
	mkdir(live, 0700);
	struct bt_shown c = { true, true, "Casque\nbattery=99", 80 };
	bt_files_keep(&c);
	t(read_back(dir, "ztos-bt") && !strcmp(got, "on=1\nconnected=Casque battery=99\nbattery=80\nstreaming=0\n"),
		"ztos-bt au format de ztos-bt-state ; un saut de ligne dans le nom ne fait pas de ligne");
	t(read_back(dir, "ztos-live/ztsettings") && !strcmp(got, "title=Bluetooth\nline=Casque battery=99\nline=battery 80%\ncount=0\n"),
		"le dos de la tuile Paramètres : le nom et la batterie");
	struct bt_shown off = { true, false, "", -1 };
	bt_files_keep(&off);
	t(read_back(dir, "ztos-bt") && !strcmp(got, "on=0\nconnected=\nbattery=\nstreaming=0\n") && !read_back(dir, "ztos-live/ztsettings"),
		"éteint : on=0, et plus de dos Bluetooth sur la tuile Paramètres");
	char p[300];
	snprintf(p, sizeof(p), "%s/ztos-bt", dir);
	unlink(p);
	rmdir(live);
	rmdir(dir);
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0412.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -I"$SRC/applis/commun" -o "$T/essai-0412" "$T/essai-0412.c" 2> "$T/essai-0412.err"; then
	"$T/essai-0412" > "$T/essai-0412.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0412.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0412.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0412.out" || true)))
	check "0412 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0412.out"
else
	fail "0412 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0412.err"
fi

# ---------------------------------------------------------------------------
# « prox near » et « prox far » (shell 16, proximité par le tactile) : déjà
# dans ztmetro.c, sans correctif ; vérifiés ici comme le shell 16 le demande
# ---------------------------------------------------------------------------
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
struct zt_server { bool screen_on, prox_dark, locked; int n_off_ear, n_on_ear, n_lock, n_activity; };
static void screen_set_how(struct zt_server *s, bool on, bool ear) {
	if (s->screen_on == on) return;
	if (!ear) s->prox_dark = false;
	s->screen_on = on;
	if (ear) { if (on) s->n_on_ear++; else s->n_off_ear++; } else if (!on) s->n_lock++;
}
static void screen_set(struct zt_server *s, bool on) { screen_set_how(s, on, false); }
static void activity(struct zt_server *s) { s->n_activity++; }
static void ctl_part(struct zt_server *server, char *line) { if (0) {
C
	sed -n '/^	} else if (!strcmp(line, "prox near")) {$/,/^	} else if (strncmp(line, "screen off", 10) == 0) {$/p' "$ZM" | head -n -1
	cat <<'C'
} }
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  prox, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static void say(struct zt_server *s, const char *l) { char b[32]; snprintf(b, sizeof(b), "%s", l); ctl_part(s, b); }
int main(void) {
	struct zt_server s = { .screen_on = true };
	say(&s, "prox near");
	t(!s.screen_on && s.prox_dark && s.n_off_ear == 1 && s.n_lock == 0, "« prox near », écran allumé : éteint pour l'oreille, sans verrou");
	say(&s, "prox far");
	t(s.screen_on && !s.prox_dark && s.n_on_ear == 1 && s.n_activity == 1, "« prox far » : rallumé tout de suite, la veille repart de zéro");
	s.screen_on = false;
	say(&s, "prox near");
	say(&s, "prox far");
	t(!s.screen_on && s.n_on_ear == 1, "écran déjà éteint (Power) : ni « near » ni « far » ne le rallument");
	s.screen_on = true;
	say(&s, "prox near");
	screen_set(&s, true);
	screen_set(&s, false);
	say(&s, "prox far");
	t(!s.screen_on && !s.prox_dark, "Power pendant l'oreille : il reprend la main, « far » ne rallume pas");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-prox.c"
check "prox : le toucher ne fait rien tant que l'écran est éteint (touch_begin)" bash -c \
	'sed -n "/^static void touch_begin(/,/^}/p" "$1" | grep -qF "return;	/* asleep: the glass does nothing until the power key */"' _ "$ZM"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-prox" "$T/essai-prox.c" 2> "$T/essai-prox.err"; then
	"$T/essai-prox" > "$T/essai-prox.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-prox.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-prox.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-prox.out" || true)))
	check "prox : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-prox.out"
else
	fail "prox : l'essai de logique ne compile pas"; head -n 30 "$T/essai-prox.err"
fi

# ---------------------------------------------------------------------------
# 0413 : « appel d'urgence » sous le pavé du code (shell 21) ; la couverture du
# verrou est essayée avec celle de 0406, plus haut
# ---------------------------------------------------------------------------
check "0413 : la fenêtre du Téléphone qui paraît après le bouton est la seule couverture d'urgence" bash -c \
	'sed -n "/^static void xdg_toplevel_map(/,/^}/p" "$1" | grep -qF "if (server->emerg_over_lock && !server->emerg_view && app_id && !strcmp(app_id, LOCK_COVER[COVER_EMERGENCY].id)) {" &&
	 sed -n "/^static void xdg_toplevel_unmap(/,/^}/p" "$1" | grep -qF "if (toplevel == server->emerg_view) {"' _ "$ZM"
check "0413 : le bouton répond même pendant l'attente après des codes faux, et efface les chiffres tapés" bash -c \
	'sed -n "/^static void pc_touch_down(/,/^}/p" "$1" | grep -qF "(!off || k == PC_EMERG)" &&
	 sed -n "/^static void pc_touch_up(/,/^}/p" "$1" > "$2" && grep -qF "explicit_bzero(server->pc_typed, sizeof(server->pc_typed));" "$2" &&
	 [ "$(grep -n "if (k == PC_EMERG) {" "$2" | cut -d: -f1)" -lt "$(grep -n "if (pc_wait_left(server) > 0 || server->pc_checking) return;" "$2" | cut -d: -f1)" ]' _ "$ZM" "$T/pcup.c"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
struct zt_server { int width, height; };
C
	grep -E '^#define PC_(EMERG|EMERG_H)[[:space:]]' "$ZM"
	sed -n '/^struct pc_geo { /p' "$ZM"
	fn 'static struct pc_geo pc_geo('
	fn 'static double pc_emerg_y('
	fn 'static int pc_hit('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0413, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	struct zt_server s = { 360, 760 };
	double ey = pc_emerg_y(&s);
	t(ey > 600 && ey + PC_EMERG_H < 760 - 48, "le bouton sous les quatre rangées, au-dessus de la barre du bas");
	t(pc_hit(&s, 300, ey + 24) == PC_EMERG && pc_hit(&s, 190, ey + 2) == PC_EMERG, "la moitié droite sous les touches : le bouton");
	t(pc_hit(&s, 100, ey + 24) == -1, "la moitié gauche : rien");
	struct pc_geo g = pc_geo(&s);
	t(pc_hit(&s, 30, g.keys_y + 1) == 0 && pc_hit(&s, 330, g.keys_y + 3 * (g.kh + g.gap) + 1) == 11, "les touches 1 et ok à leur place");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0413.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0413" "$T/essai-0413.c" 2> "$T/essai-0413.err"; then
	"$T/essai-0413" > "$T/essai-0413.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0413.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0413.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0413.out" || true)))
	check "0413 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0413.out"
else
	fail "0413 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0413.err"
fi

# ---------------------------------------------------------------------------
# 0414 : les familles de sons système coupées par Paramètres (shell 5, 0501)
# ---------------------------------------------------------------------------
check "0414 : les quatre clés lues (cfg_on), rangées dans les clés « quiet », et ui_sound les consulte d'abord" bash -c \
	'[ "$(grep -c "= cfg_on(value);" "$1")" = 4 ] &&
	 grep -qF "\"lock_sound\", \"shutter_sound\", \"battery_sound\", \"ui_sounds\",	/* ztOS 0414 */" "$1" &&
	 sed -n "/^static void ui_sound(struct zt_server \*server, enum ui_sound sound) {/,/^}/p" "$1" | sed -n 3p | grep -qF "if (!ui_sound_family_on(server, sound)) return;"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
struct zt_server { bool lock_sound, shutter_sound, battery_sound, ui_sounds; };
C
	sed -n '/^enum ui_sound { /,/UIS_CHIME = [0-9]* };/p' "$ZM"
	fn 'static bool cfg_on('
	fn 'static bool ui_sound_family_on('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0414, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	struct zt_server s = { true, true, true, true };
	t(ui_sound_family_on(&s, UIS_LOCK) && ui_sound_family_on(&s, UIS_SHUTTER) && ui_sound_family_on(&s, UIS_PIP), "tout allumé (le défaut) : tout sonne");
	s.lock_sound = cfg_on("off");
	t(!ui_sound_family_on(&s, UIS_LOCK) && !ui_sound_family_on(&s, UIS_UNLOCK) && ui_sound_family_on(&s, UIS_SHUTTER),
		"lock_sound = off : verrouiller et déverrouiller se taisent, rien d'autre");
	s.ui_sounds = cfg_on("0");
	t(!ui_sound_family_on(&s, UIS_COPY) && !ui_sound_family_on(&s, UIS_MENU) && !ui_sound_family_on(&s, UIS_PIP),
		"ui_sounds = 0 : copier, menu, signal se taisent");
	s.battery_sound = false; s.shutter_sound = false;
	t(!ui_sound_family_on(&s, UIS_BATTERY_LOW) && !ui_sound_family_on(&s, UIS_SHUTTER), "batterie faible et déclencheur coupés");
	t(ui_sound_family_on(&s, UIS_KEY) && ui_sound_family_on(&s, UIS_CHIME) && ui_sound_family_on(&s, UIS_BOOT),
		"le clavier, le carillon et le son de démarrage ont leurs propres réglages : jamais coupés ici");
	t(cfg_on("on") && cfg_on("1") && !cfg_on("off") && !cfg_on("0"), "on, 1 : allumé ; off, 0 : éteint");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0414.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0414" "$T/essai-0414.c" 2> "$T/essai-0414.err"; then
	"$T/essai-0414" > "$T/essai-0414.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0414.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0414.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0414.out" || true)))
	check "0414 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0414.out"
else
	fail "0414 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0414.err"
fi

# ---------------------------------------------------------------------------
# 0415 : le fond d'écran, un contrat (shell 25) ; lignes longues de la config
# ---------------------------------------------------------------------------
check "0415 : contrat écrit (start_wallpaper, lock_wallpaper, same, SIGHUP, photo par défaut), chemins de 4096" bash -c \
	'grep -qF "#define WALL_PATH_MAX	4096" "$1" && grep -qF "char start_wall_path[WALL_PATH_MAX], lock_wall_path[WALL_PATH_MAX];" "$1" &&
	 grep -qF "char start[WALL_PATH_MAX], lock[WALL_PATH_MAX];" "$1" && grep -qF "read again when" "$1" &&
	 sed -n "/^static void load_config(/,/^}/p" "$1" | grep -qF "while (config_line(f, line, sizeof(line))) {"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#define WLR_ERROR 1
#define wlr_log(level, ...) ((void)0)
typedef struct { int unused; } GdkPixbuf;
static GdkPixbuf the_default, chosen;
C
	grep -E '^#define WALL_(PATH_MAX|DEFAULT)[[:space:]]' "$ZM"
	cat <<'C'
static bool default_there = true;
static GdkPixbuf *image_read(const char *path) {
	if (!strcmp(path, WALL_DEFAULT)) return default_there ? &the_default : NULL;
	if (!strcmp(path, "/home/metro/Pictures/plage.jpg")) return &chosen;
	return NULL;
}
C
	fn 'static bool config_line('
	fn 'static void config_keep_text('
	fn 'static GdkPixbuf \*wall_read('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0415, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static char big[9000];
int main(void) {
	char dir[] = "/tmp/zt-0415.XXXXXX", path[300];
	if (!mkdtemp(dir)) return 1;
	snprintf(path, sizeof(path), "%s/c", dir);
	FILE *f = fopen(path, "w");
	/* un chemin de 600 octets dont le 256e octet commence « accent = 9 » */
	char longpath[700];
	memset(longpath, 'p', 600); longpath[0] = '/'; longpath[600] = 0;
	memcpy(longpath + 256 - 18, "accent = 9", 10);
	fprintf(f, "start_wallpaper = %s\n", longpath);
	memset(big, 'z', 6000); big[6000] = 0;	/* trop long : jeté entier */
	fprintf(f, "lock_wallpaper = %s accent = 7\n", big);
	fputs("columns = 4\n", f);
	fwrite("tile = a\0accent = 3\n", 1, 20, f);	/* un 0 dans la ligne */
	fputs("scale = 4", f);	/* dernière ligne sans saut */
	fclose(f);
	static char line[WALL_PATH_MAX + 64];
	char got[6][64]; int n = 0; size_t first = 0;
	f = fopen(path, "r");
	while (config_line(f, line, sizeof(line)) && n < 6) {
		if (!n) first = strlen(line);
		snprintf(got[n++], 64, "%s", line);
	}
	fclose(f);
	t(n == 3 && first == strlen("start_wallpaper = ") + 600, "un chemin de 600 octets : une seule ligne, entière");
	t(n == 3 && !strcmp(got[1], "columns = 4"), "6 000 octets : jetée entière, sa fin (« accent = 7 ») avec");
	t(n == 3 && !strcmp(got[2], "scale = 4"), "un 0 dans une ligne : jetée entière, sa suite n'est pas une ligne ; la dernière sans saut lue");
	/* config_keep_text ne coupe plus la ligne du chemin */
	char home[300];
	snprintf(home, sizeof(home), "%s/h", dir);
	setenv("HOME", home, 1);
	char cfgdir[320];
	snprintf(cfgdir, sizeof(cfgdir), "mkdir -p %s/.config/ztmetro", home);
	if (system(cfgdir)) return 1;
	char cfg[400];
	snprintf(cfg, sizeof(cfg), "%s/.config/ztmetro/config", home);
	f = fopen(cfg, "w");
	fprintf(f, "accent = 1\nstart_wallpaper = %s\n", longpath);
	fclose(f);
	config_keep_text("accent", "5");
	f = fopen(cfg, "r");
	char back[2000] = "";
	size_t r = fread(back, 1, sizeof(back) - 1, f);
	back[r] = 0;
	fclose(f);
	char want[2000];
	snprintf(want, sizeof(want), "start_wallpaper = %s\naccent = 5\n", longpath);
	t(!strcmp(back, want), "config_keep_text : la vieille valeur part, le long chemin reste entier");
	f = fopen(cfg, "w");
	fprintf(f, "start_wallpaper = %s\nlock = on\n", longpath);
	fclose(f);
	config_keep_text("start_wallpaper", "/home/metro/Pictures/plage.jpg");
	f = fopen(cfg, "r");
	r = fread(back, 1, sizeof(back) - 1, f);
	back[r] = 0;
	fclose(f);
	t(!strcmp(back, "lock = on\nstart_wallpaper = /home/metro/Pictures/plage.jpg\n"), "une longue valeur remplacée : partie entière, toutes ses parties");
	/* la photo disparue : celle de ztOS */
	t(wall_read("/home/metro/Pictures/plage.jpg") == &chosen, "photo là : elle");
	t(wall_read("/home/metro/Pictures/jetee.jpg") == &the_default, "photo jetée ou renommée : celle de ztOS");
	t(wall_read("") == NULL, "aucune photo choisie : aucune");
	default_there = false;
	t(wall_read("/home/metro/Pictures/jetee.jpg") == NULL, "ni l'une ni l'autre : aucune, sans boucle");
	unlink(cfg); unlink(path);
	snprintf(cfgdir, sizeof(cfgdir), "%s/.config/ztmetro", home); rmdir(cfgdir);
	snprintf(cfgdir, sizeof(cfgdir), "%s/.config", home); rmdir(cfgdir);
	rmdir(home); rmdir(dir);
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0415.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0415" "$T/essai-0415.c" 2> "$T/essai-0415.err"; then
	"$T/essai-0415" > "$T/essai-0415.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0415.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0415.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0415.out" || true)))
	check "0415 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0415.out"
else
	fail "0415 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0415.err"
fi

# ---------------------------------------------------------------------------
# 0416 : un seul dessin des astérisques, celui de applis/commun (shell 6) ; ses
# courbes sont essayées par l'essai de 0402, plus haut
# ---------------------------------------------------------------------------
check "0416 : le trait et les deux courbes viennent de zc-pin-dessin.c, plus aucune copie dans ztmetro.c" bash -c \
	'sed -n "/^static void pc_star_paint(/,/^}/p" "$1" | grep -qF "zc_pin_asterisque(cr, cx, cy, size, rgb[colour]);" &&
	 sed -n "/^static float pc_pop_scale(/,/^}/p" "$1" | grep -qF "zc_pin_saut(t, &lift, &scale);" &&
	 sed -n "/^static float pc_shake_dx(/,/^}/p" "$1" | grep -qF "return (float)zc_pin_tremblement(p);" &&
	 ! grep -q "7\.6 / 24\|4\.4 / 24" "$1" && grep -qF "#include \"zc-pin.h\"" "$1"' _ "$ZM"
check "0416 : le Makefile compile zc-pin-dessin.c avec le shell (ZC_DIR) et s'arrête net sans lui" bash -c \
	'grep -qF "ZC_DIR ?= zc" "$1" && grep -qF "\$(error ztmetro needs zc-pin-dessin.c" "$1"' _ "$Z/Makefile"
check "0416 : mêmes couleurs (thème sombre, celui du verrou) et mêmes durées que le pavé des applis" bash -c \
	'grep -qF "static const uint32_t rgb[3] = { 0x4a4a4a, 0xffffff, 0x7a2020 };" "$1" &&
	 grep -qF ".fond = 0x000000, .encre = 0xffffff," "$3" && grep -qF ".vide = 0x4a4a4a," "$3" &&
	 grep -qF "zc_theme_clair() ? 0xc23a3a : 0x7a2020;" "$2" &&
	 grep -qE "^#define SAUT_MS[[:space:]]+200" "$2" && grep -qE "^#define FONDU_MS[[:space:]]+90" "$2" &&
	 grep -qE "^#define PC_POP_MS[[:space:]]+200" "$1" && grep -qE "^#define PC_FADE_MS[[:space:]]+90" "$1"' _ "$ZM" \
	"$SRC/applis/commun/zc-pin.c" "$SRC/applis/commun/zc-theme.c"

# ---------------------------------------------------------------------------
# 0419 : aucun point repris par un glyphe dessiné (demande du shell 2)
# ---------------------------------------------------------------------------
check "0419 : draw_icon_vector part d'un chemin vide (cairo_new_path après la translation)" bash -c \
	'sed -n "/^static void draw_icon_vector(/,/^}/p" "$1" | grep -A6 "cairo_translate(cr, cx, cy);" | grep -qF "cairo_new_path(cr);"' _ "$ZM"

# ---------------------------------------------------------------------------
# 0420 : tuile orpheline (retour de x13alx sur le téléphone, 0.6.0)
# ---------------------------------------------------------------------------
check "0420 : load_apps retire les tuiles orphelines à chaque liste lue" bash -c \
	'sed -n "/^static void load_apps(/,/^}/p" "$1" | grep -qF "tiles_prune(server);	/* ztOS 0420: tiles of apps no longer there */"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#define WLR_INFO 3
#define WLR_ERROR 1
#define wlr_log(level, ...) ((void)0)
typedef unsigned GLuint;
enum tile_size { TILE_SMALL, TILE_MEDIUM, TILE_WIDE };
struct zt_layer { GLuint tex; };
struct tile { enum tile_size size; char label[48], icon[72], color_name[16], command[256]; struct zt_layer layer; };
struct zt_server {
	struct tile tiles[16];
	int n_tiles, n_items, tapped, edit, width;
	bool editing;
	void *drag_touch;
};
static const char *g_dump_dir;
static int deleted, cleared;
static void tile_signal_clear(struct zt_server *s, int i) { (void)s; (void)i; cleared++; }
static void draw_tile(struct zt_server *s, int i) { (void)s; (void)i; }
static bool gl_begin(struct zt_server *s) { (void)s; return true; }
static void gl_end(struct zt_server *s) { (void)s; }
static void glDeleteTextures(int n, GLuint *t) { (void)n; (void)t; deleted++; }
static void tiles_replace(struct zt_server *s) { (void)s; }
static void damage(struct zt_server *s) { (void)s; }
C
	fn 'static bool in_path('
	fn 'static void save_tiles('
	sed -n '/^enum { TILE_KEEP, TILE_DROP, TILE_TO_BROWSER };/p; /^#define BROWSER_COMMAND/p' "$ZM"
	fn 'static int tile_fate('
	fn 'static void tiles_prune(struct zt_server \*server) {'
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0420, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static struct zt_server s;
static void pin(const char *label, const char *icon, const char *command) {
	struct tile *x = &s.tiles[s.n_tiles++];
	memset(x, 0, sizeof(*x));
	x->size = TILE_MEDIUM;
	snprintf(x->color_name, sizeof(x->color_name), "accent");
	snprintf(x->label, sizeof(x->label), "%s", label);
	snprintf(x->icon, sizeof(x->icon), "%s", icon);
	snprintf(x->command, sizeof(x->command), "%s", command);
	x->layer.tex = 7;
}
static void program(const char *dir, const char *name) {
	char p[300];
	snprintf(p, sizeof(p), "%s/%s", dir, name);
	FILE *f = fopen(p, "w"); fputs("#!/bin/sh\n", f); fclose(f);
	chmod(p, 0755);
}
int main(void) {
	char bin[] = "/tmp/zt-0420-bin.XXXXXX", home[] = "/tmp/zt-0420-home.XXXXXX";
	if (!mkdtemp(bin) || !mkdtemp(home)) return 1;
	setenv("PATH", bin, 1);
	setenv("HOME", home, 1);
	char conf[300];
	snprintf(conf, sizeof(conf), "%s/.config", home);
	mkdir(conf, 0755);	/* (là sur le téléphone ; save_tiles fait ztmetro/ dedans) */
	program(bin, "ztsettings");
	program(bin, "foot");
	/* l'accueil de la 0.5 : Paramètres, Terminal, Angelfish (plus dans l'image), une appli désinstallée */
	pin("Settings", "gear", "ztsettings");
	pin("Terminal", "terminal", "foot");
	pin("Angelfish", "globe", "angelfish");
	pin("Recorder", "@ztrecorder", "ztrecorder");
	s.n_items = 0;
	tiles_prune(&s);
	t(s.n_tiles == 4, "liste des applis pas encore lue : rien ne bouge");
	s.n_items = 12;
	g_dump_dir = "/tmp";
	tiles_prune(&s);
	t(s.n_tiles == 4, "rendu (--render) : rien ne bouge");
	g_dump_dir = NULL;
	tiles_prune(&s);
	t(s.n_tiles == 2 && !strcmp(s.tiles[0].command, "ztsettings") && !strcmp(s.tiles[1].command, "foot") && deleted == 2,
		"sans le Navigateur : Angelfish et l'appli désinstallée quittent l'accueil, les autres restent dans l'ordre");
	char path[400], back[1000] = "";
	snprintf(path, sizeof(path), "%s/.config/ztmetro/tiles", home);
	FILE *f = fopen(path, "r");
	size_t n = f ? fread(back, 1, sizeof(back) - 1, f) : 0;
	back[n] = 0;
	if (f) fclose(f);
	t(strstr(back, "ztsettings") && strstr(back, "| foot") && !strstr(back, "angelfish") && !strstr(back, "ztrecorder"),
		"le fichier des tuiles est réécrit sans elles");
	/* avec le Navigateur : la tuile d'Angelfish devient la sienne, à sa place */
	s.n_tiles = 0;
	pin("Settings", "gear", "ztsettings");
	pin("Angelfish", "globe", "angelfish");
	pin("Terminal", "terminal", "foot");
	program(bin, "ztnavigateur");
	tiles_prune(&s);
	t(s.n_tiles == 3 && !strcmp(s.tiles[1].command, "ztnavigateur") && !strcmp(s.tiles[1].label, "Browser") &&
		!strcmp(s.tiles[1].icon, "@ztnavigateur") && s.tiles[1].size == TILE_MEDIUM && cleared == 1,
		"avec le Navigateur : la tuile d'Angelfish devient la sienne, à la même place, même taille");
	int before = deleted;
	tiles_prune(&s);
	t(s.n_tiles == 3 && deleted == before, "relu : plus rien d'orphelin, rien ne bouge");
	t(tile_fate("/usr/bin/angelfish --x", false, true) == TILE_TO_BROWSER && tile_fate("angelfish", true, true) == TILE_KEEP,
		"Angelfish par son chemin entier aussi ; présent : gardé");
	/* le banc n'en garde rien */
	static const char *const progs[] = { "ztsettings", "foot", "ztnavigateur" };
	for (int k = 0; k < 3; k++) { char p[300]; snprintf(p, sizeof(p), "%s/%s", bin, progs[k]); unlink(p); }
	unlink(path);
	char d[400];
	snprintf(d, sizeof(d), "%s/.config/ztmetro", home); rmdir(d);
	rmdir(conf); rmdir(home); rmdir(bin);
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0420.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0420" "$T/essai-0420.c" 2> "$T/essai-0420.err"; then
	"$T/essai-0420" > "$T/essai-0420.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0420.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0420.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0420.out" || true)))
	check "0420 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0420.out"
else
	fail "0420 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0420.err"
fi

# ---------------------------------------------------------------------------
# 0421 : « sounds-ready » quand les haut-parleurs sont là et ouverts (son de
# démarrage absent de la 0.6.0, trouvé par le shell 1)
# ---------------------------------------------------------------------------
ZS=$Z/sounds/ztos-sounds.c
fns() { sed -n "/^$1/,/^}/p" "$ZS"; }	# comme fn, dans ztos-sounds.c
check "0421 : le flux prêt ne dit plus « sounds-ready » tout de suite, il attend les haut-parleurs" bash -c \
	'grep -qF "if(state==PA_STREAM_READY && s==stream)ready_begin();	/* ztOS 0421 */" "$1" &&
	 grep -qF "PA_SUBSCRIPTION_MASK_SINK|PA_SUBSCRIPTION_MASK_SERVER" "$1" &&
	 grep -qE "^#define BOOT_SOUND_LATE_MS[[:space:]]+20000" "$2"' _ "$ZS" "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/time.h>
#include <time.h>
/* une doublure de libpulse : ce que les fonctions ready_* touchent */
typedef struct pa_context pa_context;
typedef struct pa_stream pa_stream;
typedef struct pa_operation pa_operation;
typedef struct pa_time_event pa_time_event;
typedef struct pa_mainloop_api pa_mainloop_api;
typedef void (*pa_time_event_cb_t)(pa_mainloop_api *, pa_time_event *, const struct timeval *, void *);
struct pa_mainloop_api {
	pa_time_event *(*time_new)(pa_mainloop_api *, const struct timeval *, pa_time_event_cb_t, void *);
	void (*time_restart)(pa_time_event *, const struct timeval *);
	void (*time_free)(pa_time_event *);
};
typedef enum { PA_STREAM_UNCONNECTED, PA_STREAM_READY } pa_stream_state_t;
typedef enum { PA_CONTEXT_UNCONNECTED, PA_CONTEXT_READY } pa_context_state_t;
typedef enum { PA_SINK_RUNNING = 0, PA_SINK_IDLE = 1, PA_SINK_SUSPENDED = 2 } pa_sink_state_t;
typedef struct { const char *default_sink_name; } pa_server_info;
typedef struct { pa_sink_state_t state; } pa_sink_info;
typedef void (*pa_server_info_cb_t)(pa_context *, const pa_server_info *, void *);
typedef void (*pa_sink_info_cb_t)(pa_context *, const pa_sink_info *, int, void *);
static int fake;
static pa_context *context = (pa_context *)&fake;
static pa_stream *stream = (pa_stream *)&fake;
static bool corked = true;
static uint64_t last_tap;
static pa_time_event *idle_event;
static int uncorks, guards, server_asks, sink_asks;
static pa_time_event_cb_t guard_cb;
static pa_time_event *t_new(pa_mainloop_api *a, const struct timeval *tv, pa_time_event_cb_t cb, void *d) {
	(void)a; (void)tv; (void)d; guards++; guard_cb = cb; return (pa_time_event *)&fake;
}
static void t_restart(pa_time_event *e, const struct timeval *tv) { (void)e; (void)tv; }
static void t_free(pa_time_event *e) { (void)e; }
static pa_mainloop_api api_s = { t_new, t_restart, t_free }, *api = &api_s;
static pa_stream_state_t pa_stream_get_state(pa_stream *s) { (void)s; return PA_STREAM_READY; }
static pa_context_state_t pa_context_get_state(pa_context *c) { (void)c; return PA_CONTEXT_READY; }
static pa_operation *pa_stream_cork(pa_stream *s, int b, void *cb, void *d) { (void)s; (void)cb; (void)d; if (!b) uncorks++; return NULL; }
static void pa_operation_unref(pa_operation *o) { (void)o; }
static pa_operation *pa_context_get_server_info(pa_context *c, pa_server_info_cb_t cb, void *d) { (void)c; (void)cb; (void)d; server_asks++; return NULL; }
static pa_operation *pa_context_get_sink_info_by_name(pa_context *c, const char *n, pa_sink_info_cb_t cb, void *d) {
	(void)c; (void)cb; (void)d; if (!strcmp(n, "zrn-speakers")) sink_asks++; return NULL;
}
static void idle(pa_mainloop_api *a, pa_time_event *e, const struct timeval *tv, void *d) { (void)a; (void)e; (void)tv; (void)d; }
#define IDLE_MS 500
static uint64_t now_ms(void) { return 1; }
static struct timeval after_ms(int ms) { struct timeval tv = { ms / 1000, 0 }; return tv; }
static char ctl_path[256];
C
	fns 'static void tell_ready('
	sed -n '/^#define SPEAKERS /p; /^#define SPEAKERS_READY /p; /^#define READY_GUARD_MS /p; /^#define RETRY_MS /p;
		/^static bool ready_wanted;/p; /^static pa_time_event \*guard_event, \*retry_event;/p; /^static char ready_path\[256\];/p' "$ZS"
	fns 'static void ready_say('
	fns 'static void ready_guard('
	echo 'static void ready_try(void);'
	fns 'static void ready_retry('
	fns 'static void ready_wake('
	fns 'static void ready_sink('
	fns 'static void ready_server('
	echo 'static void follow_default(pa_context *c, const pa_server_info *i) { (void)c; (void)i; }	/* 0424 : essai à part */'
	fns 'static void server_seen('
	fns 'static void ready_try(void) {'
	fns 'static void ready_begin('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0421, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static int told(void) {	/* les « sounds-ready » écrits au tube, depuis le dernier appel */
	FILE *f = fopen(ctl_path, "r");
	int n = 0; char l[64];
	while (f && fgets(l, sizeof(l), f)) if (!strcmp(l, "sounds-ready\n")) n++;
	if (f) fclose(f);
	truncate(ctl_path, 0);
	return n;
}
int main(void) {
	snprintf(ctl_path, sizeof(ctl_path), "/tmp/zt-0421-ctl.%d", (int)getpid());
	snprintf(ready_path, sizeof(ready_path), "/tmp/zt-0421-pret.%d", (int)getpid());
	close(open(ctl_path, O_CREAT | O_WRONLY, 0600));
	ready_begin();
	t(told() == 0 && server_asks == 1 && guards == 1, "le flux prêt : rien de dit encore, le serveur interrogé, la garde de 15 s posée");
	pa_server_info other = { "auto_null" };
	ready_server(context, &other, NULL);
	t(told() == 0 && sink_asks == 0, "sortie par défaut pas encore zrn-speakers : rien");
	pa_server_info spk = { "zrn-speakers" };
	ready_server(context, &spk, NULL);
	t(sink_asks == 1, "zrn-speakers par défaut : son état demandé");
	pa_sink_info sus = { PA_SINK_SUSPENDED };
	ready_sink(context, &sus, 0, NULL);
	t(told() == 0 && uncorks == 1 && !corked, "zrn-speakers fermé : un instant de silence l'ouvre, rien de dit encore");
	pa_sink_info run = { PA_SINK_RUNNING };
	int g = guards;
	ready_sink(context, &run, 0, NULL);
	t(told() == 0 && guards == g + 1, "zrn-speakers ouvert, mais zson ne l'a pas encore dit (pas de témoin) : rien, regardé de nouveau sous peu");
	close(open(ready_path, O_CREAT | O_WRONLY, 0600));	/* zson-b1lte session : zson-haut-parleurs.pret */
	ready_retry(api, NULL, NULL, NULL);
	ready_server(context, &spk, NULL);
	ready_sink(context, &run, 0, NULL);
	t(told() == 1, "zrn-speakers ouvert et le témoin de zson là : « sounds-ready », une fois");
	ready_sink(context, &run, 0, NULL);
	ready_guard(api, NULL, NULL, NULL);
	t(told() == 0, "ni un second état, ni la garde, ne le redisent");
	ready_begin();
	ready_guard(api, NULL, NULL, NULL);
	t(told() == 1, "jamais de haut-parleurs prêts (casque par défaut, autre appareil) : dit au bout de la garde");
	pa_sink_info idl = { PA_SINK_IDLE };
	ready_begin();
	ready_sink(context, &idl, 0, NULL);
	t(told() == 1, "un shell relancé qui redemande, haut-parleurs déjà prêts : dit tout de suite");
	unlink(ctl_path);
	unlink(ready_path);
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0421.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0421" "$T/essai-0421.c" 2> "$T/essai-0421.err"; then
	"$T/essai-0421" > "$T/essai-0421.out" 2> /dev/null || true
	grep -E '^(OK|KO)  ' "$T/essai-0421.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0421.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0421.out" || true)))
	check "0421 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0421.out"
else
	fail "0421 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0421.err"
fi

# ---------------------------------------------------------------------------
# 0423 : le son de démarrage, ce que le journal dit (relevé du premier
# démarrage après une installation) ; boot_sound_ready extraite
# ---------------------------------------------------------------------------
check "0423 : ztos-sounds dit un son demandé sans échantillon, une fois" bash -c \
	'grep -qF "asked for, none loaded: not played" "$1" && grep -qF "static bool told[SOUNDS];" "$1"' _ "$ZS"
{
	cat <<'C'
#include <stdio.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdarg.h>
#include <string.h>
enum { WLR_INFO };
static char last[256];
static void wlr_log(int l, const char *f, ...) { va_list a; va_start(a, f); vsnprintf(last, sizeof last, f, a); va_end(a); (void)l; }
struct zt_server { bool boot_sound_done, boot_sound_off; uint32_t boot_done_ms; int ring_volume; };
enum ui_sound { UIS_BOOT = 24 };
static int sent;
static void ui_sound(struct zt_server *s, enum ui_sound u) { if (s->ring_volume) sent++; (void)u; }
C
	sed -n '/^#define BOOT_SOUND_LATE_MS/p; /^enum boot_did /p' "$ZM"
	fn 'static enum boot_did boot_sound_ready(struct zt_server \*server, uint32_t now) {'
	cat <<'C'
static void say(bool good, const char *what) { printf("%s  0423, journal : %s\n", good ? "OK" : "KO", what); }
int main(void) {
	struct zt_server s = { .boot_done_ms = 1000, .ring_volume = 40 };
	say(boot_sound_ready(&s, 3500) == BOOT_PLAYED && strstr(last, "(logo gone 2500 ms ago), ring volume 40") && sent == 1,
	    "logo parti : le délai et le volume de la sonnerie dits");
	struct zt_server z = { .ring_volume = 0 };
	say(boot_sound_ready(&z, 10) == BOOT_PLAYED && strstr(last, "(logo up), ring volume 0: none heard (ring at zero)") && sent == 1,
	    "sonnerie à zéro : dit, rien envoyé (comme avant)");
	struct zt_server t = { .boot_done_ms = 1000, .ring_volume = 40 };
	say(boot_sound_ready(&t, 1000 + BOOT_SOUND_LATE_MS + 1) == BOOT_TOO_LATE && strstr(last, "ms after the logo: none") && sent == 1,
	    "trop tard : inchangé");
	printf("== fin\n");
	return 0;
}
C
} > "$T/essai-0423.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0423" "$T/essai-0423.c" 2> "$T/essai-0423.err"; then
	"$T/essai-0423" > "$T/essai-0423.out" 2> /dev/null || true
	grep -E '^(OK|KO)  ' "$T/essai-0423.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0423.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0423.out" || true)))
	check "0423 : l'essai va au bout" grep -q '^== fin$' "$T/essai-0423.out"
else
	fail "0423 : l'essai ne compile pas"; head -n 30 "$T/essai-0423.err"
fi

# ---------------------------------------------------------------------------
# 0424 : sons de l'interface muets pour toute la session (constat de x13alx du
# 15 décembre) : le flux suit la sortie par défaut, il est refait après un
# échec, chaque étape est dite
# ---------------------------------------------------------------------------
check "0424 : le flux suit la sortie par défaut et dit où il joue" bash -c \
	'grep -qF "follow_default(c,info);	/* ztOS 0424 */" "$1" &&
	 grep -qF "pa_stream_set_moved_callback(stream,stream_moved,NULL);	/* ztOS 0424 */" "$1" &&
	 grep -qF "if(ours && context && pa_context_get_state(context)==PA_CONTEXT_READY)stream_again_later();" "$1" &&
	 grep -qF "ztos-sounds: stream ready on %s" "$1"' _ "$ZS"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
/* une doublure de libpulse : ce que les fonctions follow_* et stream_again* touchent */
typedef struct pa_context pa_context;
typedef struct pa_stream pa_stream;
typedef struct pa_operation pa_operation;
typedef struct pa_time_event pa_time_event;
typedef struct pa_mainloop_api pa_mainloop_api;
typedef void (*pa_time_event_cb_t)(pa_mainloop_api *, pa_time_event *, const struct timeval *, void *);
typedef void (*pa_context_success_cb_t)(pa_context *, int, void *);
struct pa_mainloop_api {
	pa_time_event *(*time_new)(pa_mainloop_api *, const struct timeval *, pa_time_event_cb_t, void *);
	void (*time_free)(pa_time_event *);
};
typedef enum { PA_STREAM_UNCONNECTED, PA_STREAM_READY } pa_stream_state_t;
typedef enum { PA_CONTEXT_UNCONNECTED, PA_CONTEXT_READY } pa_context_state_t;
typedef struct { const char *default_sink_name; } pa_server_info;
static int fake;
static pa_context *context = (pa_context *)&fake;
static pa_stream *stream = (pa_stream *)&fake;
static int timers, last_wait, moves, drops, made;
static char moved_to[128];
static pa_context_success_cb_t move_cb;
static void *move_data;
static pa_time_event *t_new(pa_mainloop_api *a, const struct timeval *tv, pa_time_event_cb_t cb, void *d) {
	(void)a; (void)cb; (void)d; timers++; last_wait = (int)tv->tv_sec; return (pa_time_event *)&fake;
}
static void t_free(pa_time_event *e) { (void)e; }
static pa_mainloop_api api_s = { t_new, t_free }, *api = &api_s;
static pa_stream_state_t pa_stream_get_state(pa_stream *s) { (void)s; return PA_STREAM_READY; }
static pa_context_state_t pa_context_get_state(pa_context *c) { (void)c; return PA_CONTEXT_READY; }
static uint32_t pa_stream_get_index(pa_stream *s) { (void)s; return 7; }
static const char *device = "zrn-ecouteur";
static const char *pa_stream_get_device_name(pa_stream *s) { (void)s; return device; }
static int pa_context_errno(pa_context *c) { (void)c; return 5; }
static const char *pa_strerror(int e) { (void)e; return "No such entity"; }
static void pa_operation_unref(pa_operation *o) { (void)o; }
static pa_operation *pa_context_move_sink_input_by_name(pa_context *c, uint32_t i, const char *to, pa_context_success_cb_t cb, void *d) {
	(void)c; (void)i; moves++; snprintf(moved_to, sizeof(moved_to), "%s", to); move_cb = cb; move_data = d; return (pa_operation *)&fake;
}
static void stream_drop(void) { drops++; }
static void create_stream(void) { made++; }
static struct timeval after_ms(int ms) { struct timeval tv = { ms / 1000, 0 }; return tv; }
C
	sed -n '/^static char stream_sink\[128\];/p; /^static char refused_sink\[128\];/,/^static bool move_pending;/p;
		/^#define AGAIN_FIRST_MS /p; /^#define AGAIN_MAX_MS /p; /^static pa_time_event \*again_event;/p; /^static int again_ms=/p' "$ZS"
	fns 'static void follow_moved('
	fns 'static void follow_default('
	fns 'static void stream_again('
	fns 'static void stream_again_later('
	fns 'static void stream_moved('
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0424, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	stream_moved(stream, NULL);
	t(!strcmp(stream_sink, "zrn-ecouteur"), "le flux dit sur quelle sortie il joue (écouteur, sortie d'avant les haut-parleurs)");
	pa_server_info spk = { "zrn-speakers" };
	follow_default(context, &spk);
	t(moves == 1 && !strcmp(moved_to, "zrn-speakers") && move_pending, "la sortie par défaut devient zrn-speakers : le flux y est déplacé");
	follow_default(context, &spk);
	t(moves == 1, "un second événement pendant le déplacement : pas de second déplacement");
	move_cb(context, 1, move_data);
	t(!strcmp(stream_sink, "zrn-speakers") && !move_pending && drops == 0, "déplacement accepté : le flux est sur zrn-speakers");
	follow_default(context, &spk);
	t(moves == 1, "déjà sur la sortie par défaut : rien");
	pa_server_info bt = { "bluez_output.casque" };
	follow_default(context, &bt);
	move_cb(context, 0, move_data);
	t(moves == 2 && drops == 1 && made == 1 && !strcmp(refused_sink, "bluez_output.casque"), "déplacement refusé : le flux est refait");
	snprintf(stream_sink, sizeof(stream_sink), "zrn-speakers");
	follow_default(context, &bt);
	t(moves == 2 && made == 1, "la même sortie refusée, toujours par défaut : pas de boucle de flux refaits");
	follow_default(context, &spk);
	t(moves == 2, "de retour sur zrn-speakers par défaut : rien à déplacer");
	pa_server_info none = { "" };
	follow_default(context, &none);
	t(moves == 2, "aucune sortie par défaut : rien");
	stream = NULL;
	stream_again_later();
	t(timers == 1 && last_wait == 1, "flux en échec : refait dans 1 s");
	stream_again(api, NULL, NULL, NULL);
	t(made == 2, "au bout du délai : flux refait");
	for (int i = 0; i < 8; i++) { stream_again_later(); again_event = NULL; }
	t(last_wait == 30, "échecs répétés : délai doublé, 30 s au plus");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0424.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0424" "$T/essai-0424.c" 2> "$T/essai-0424.err"; then
	"$T/essai-0424" > "$T/essai-0424.out" 2> /dev/null || true
	grep -E '^(OK|KO)  ' "$T/essai-0424.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0424.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0424.out" || true)))
	check "0424 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0424.out"
else
	fail "0424 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0424.err"
fi

# ---------------------------------------------------------------------------
# 0422 : la notification USB qui reste, et le choix (demande de x13alx, 21 h 15)
# ---------------------------------------------------------------------------
check "0422 : CLEAR ALL et « clearnotes » gardent la notification du shell ; pas de marque au verrou" bash -c \
	'[ "$(grep -c "notes_clear(server);	/\* ztOS 0422" "$1")" = 2 ] &&
	 sed -n "/^static int note_apps(/,/^}/p" "$1" | grep -qF "if (server->notes[i].sticky) {"' _ "$ZM"
check "0422 : le choix passe par usb_mode_set, jamais par le sh -c des actions du dialogue" bash -c \
	'sed -n "/^static void dialog_handle_action(/,/^}/p" "$1" > "$2" &&
	 [ "$(grep -n "usb_mode_set(act + 9);" "$2" | cut -d: -f1)" -lt "$(grep -n "run_detached(\"/bin/sh\", \"-c\", act, NULL);" "$2" | cut -d: -f1)" ] &&
	 grep -qF "} else if (!strcmp(line, \"usb\")) {" "$1"' _ "$ZM" "$T/dha.c"
check "0422 : le verrouillage et le déverrouillage disent au service USB (zmtp-b1lte@verrou, @deverrou)" bash -c \
	'sed -n "/^static void lock(struct zt_server \*server) {/,/^}/p" "$1" | grep -qF "usb_lock_told(true);" &&
	 sed -n "/^static void lock_open(struct zt_server \*server) {/,/^}/p" "$1" | grep -qF "usb_lock_told(false);"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#define WLR_INFO 3
#define wlr_log(level, ...) ((void)0)
#define MAX_NOTES 4
struct zt_server {
	struct { char app[32], title[48], text[200], who[96]; time_t at; bool expanded, sticky; } notes[MAX_NOTES];
	int n_notes, width, usb_state;
	bool notes_dirty, locked;
};
static char said[200], dialog[200];
static const char *g_dump_dir;
static void run_detached(const char *p, const char *a1, const char *a2, const char *a3) {
	(void)a3; snprintf(said, sizeof(said), "%s %s %s", p, a1, a2);
}
static void draw_shade(struct zt_server *s) { (void)s; }
static void damage(struct zt_server *s) { (void)s; }
static void dialog_show(struct zt_server *s, const char *t, const char *x, const char *b1, const char *a1, const char *b2, const char *a2) {
	(void)s; snprintf(dialog, sizeof(dialog), "%s|%s|%s|%s|%s|%s", t, x, b1, a1, b2, a2);
}
C
	sed -n '/^#define USB_STATE\t/p; /^#define USB_APP\t/p; /^enum { USB_NONE, /p' "$ZM"
	fn 'static void notes_clear(struct zt_server \*server) {'
	fn 'static int usb_state_parse('
	fn 'static void usb_note_sync('
	fn 'static void usb_read(struct zt_server \*server) {'
	fn 'static void usb_choose(struct zt_server \*server) {'
	fn 'static void usb_unit_start('
	fn 'static void usb_mode_set(const char \*mode) {'
	fn 'static void usb_lock_told(bool locked) {'
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0422, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
static char state[200];
static void cable(const char *text) {	/* le faux état du câble, tel que le service USB l'écrirait */
	FILE *f = fopen(state, "w"); fputs(text, f); fclose(f);
}
static void note(struct zt_server *s, const char *app) {
	memmove(&s->notes[1], &s->notes[0], sizeof(s->notes[0]) * (MAX_NOTES - 1));
	memset(&s->notes[0], 0, sizeof(s->notes[0]));
	snprintf(s->notes[0].app, sizeof(s->notes[0].app), "%s", app);
	if (s->n_notes < MAX_NOTES) s->n_notes++;
}
int main(void) {
	static struct zt_server s;
	snprintf(state, sizeof(state), "/tmp/zt-0422-etat.%d", (int)getpid());
	setenv("ZT_USB_STATE", state, 1);
	usb_read(&s);
	t(s.n_notes == 0 && s.usb_state == USB_NONE, "pas de service USB (pas d'état) : aucune notification");
	note(&s, "Messages");
	cable("charge\n");
	usb_read(&s);
	t(s.n_notes == 2 && s.notes[0].sticky && !strcmp(s.notes[0].title, "Charge only") && !strcmp(s.notes[1].app, "Messages"),
		"câble vers un ordinateur (« charge ») : « Charge only » en tête, qui reste");
	cable("transfert\n");
	usb_read(&s);
	t(s.n_notes == 2 && !strcmp(s.notes[0].title, "File transfer"), "« transfert » : la même notification, son titre change");
	cable("transfert-verrouille\n");
	usb_read(&s);
	t(!strcmp(s.notes[0].title, "File transfer: unlock the phone"), "« transfert-verrouille » : déverrouillez le téléphone");
	cable("erreur umtprd\n");
	usb_read(&s);
	t(!strcmp(s.notes[0].title, "File transfer unavailable"), "« erreur … » : transfert indisponible");
	note(&s, "WhatsApp");
	notes_clear(&s);
	t(s.n_notes == 1 && s.notes[0].sticky, "CLEAR ALL : seule la notification USB reste");
	note(&s, "Messages");
	cable("debranche\n");
	usb_read(&s);
	t(s.n_notes == 1 && !strcmp(s.notes[0].app, "Messages"), "« debranche » : la notification USB part, les autres restent");
	usb_mode_set("transfert");
	t(!strcmp(said, "systemctl start zmtp-b1lte@transfert.service"), "le choix « transfert de fichiers » : l'unité du service");
	usb_mode_set("x; reboot");
	t(!strcmp(said, "systemctl start zmtp-b1lte@charge.service"), "toute autre valeur : « charge », jamais un texte à elle");
	usb_lock_told(true);
	t(!strcmp(said, "systemctl start zmtp-b1lte@verrou.service"), "verrouillage : zmtp-b1lte@verrou");
	usb_lock_told(false);
	t(!strcmp(said, "systemctl start zmtp-b1lte@deverrou.service"), "déverrouillage : zmtp-b1lte@deverrou");
	g_dump_dir = "/tmp"; said[0] = 0;
	usb_lock_told(true);
	t(!said[0], "au rendu : aucune unité lancée");
	g_dump_dir = NULL;
	cable("charge\n");
	usb_read(&s);
	s.locked = true; dialog[0] = 0;
	usb_choose(&s);
	t(!dialog[0], "verrouillé : pas de choix proposé");
	s.locked = false;
	usb_choose(&s);
	t(strstr(dialog, "usb_mode charge") && strstr(dialog, "usb_mode transfert"), "déverrouillé : le choix, ses deux actions");
	unlink(state);
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0422.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0422" "$T/essai-0422.c" 2> "$T/essai-0422.err"; then
	"$T/essai-0422" > "$T/essai-0422.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0422.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0422.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0422.out" || true)))
	check "0422 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0422.out"
else
	fail "0422 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0422.err"
fi

# ---------------------------------------------------------------------------
# 0418 : revue croisée du shell 26 sur le verrou : R1 le code n'échoue plus
# ouvert, R2 l'appel ne reste plus par-dessus le verrou, R3 textes tels quels
# ---------------------------------------------------------------------------
check "0422 (MTP) : zrn-passcoded touche /run/zrn-passcode/deverrouille à chaque code accepté, seulement là" bash -c \
	'v=$(sed -n "/^static void cmd_verify(/,/^}/p" "$1") && grep -qF "proof_post();" <<<"$v" &&
	 [ "$(grep -c "proof_post();" "$1")" = 1 ] && grep -qF "#define PROOF_FILE	PROOF_DIR \"/deverrouille\"" "$1" &&
	 grep -qF "O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0644" "$1"' _ "$SRC/devices/samsung-beyond1lte/passcoded/zrn-passcoded.c"
check "0418 : R1, le démon pose et retire le témoin à chaque état enregistré et à son départ" bash -c \
	'grep -qF "mark_sync(st.enabled);	/* ztOS (shell 4, R1) */" "$1" &&
	 grep -qF "mark_sync(st.enabled);	/* ztOS (shell 4, R1): the mark as the state says */" "$1" &&
	 grep -qF "path_of(path, sizeof(path), \"set\");" "$1" && grep -qF "#define PC_SET_MARK	\"/var/lib/zrn-passcode/set\"" "$2" && grep -qx "StateDirectoryMode=0711" "$3"' _ \
	"$SRC/devices/samsung-beyond1lte/passcoded/zrn-passcoded.c" "$ZM" "$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zrn-passcoded.service"
check "0418 : R2, le rapport du modem sans appel (ou absent, R2b) ôte la couverture du Téléphone, 5 s après call_screen" bash -c \
	'sed -n "/^static void modem_read(/,/^}/p" "$1" | grep -qF "if (!any_call && server->call_over_lock && now_ms() - server->call_cover_ms > CALL_COVER_SETTLE_MS) {" &&
	 grep -qF "server->call_cover_ms = now_ms();	/* 0418 */" "$1"' _ "$ZM"
check "0418 : R3, titre, artiste et prochaine alarme du verrou dessinés tels quels (draw_text_as_is)" bash -c \
	'sed -n "/^static void lock_media_paint(/,/^}/p" "$1" | grep -c "draw_text_as_is(cr, server->media_" | grep -qx 2 &&
	 sed -n "/^static void lock_clock_paint(/,/^}/p" "$1" | grep -qF "draw_text_as_is(cr, server->lock_alarm,"' _ "$ZM"
{
	cat <<'C'
#include <stdio.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#define WLR_ERROR 1
#define WLR_INFO 3
#define wlr_log(level, ...) ((void)0)
#define ZT_(s) (s)
#define HAP_HEAVY 0
#define HG_SYSTEM 0
#define PC_STALE_MS 10000
struct zt_server {
	bool pc_required, pc_checking, pc_note_err;
	uint32_t pc_status_ms;
	int pc_failures;
	long pc_locked_until;
	float pc_shake;
	char pc_note[96];
};
static uint32_t now;
static int opened, asked;
static uint32_t now_ms(void) { return now; }
static void lock_open(struct zt_server *s) { (void)s; opened++; }
static bool pc_ok(const char *r) { return !strncmp(r, "ok", 2); }
static void pc_get(const char *r, const char *k, char *out, size_t n) {
	const char *p = strstr(r, k);
	out[0] = 0;
	if (p) { p += strlen(k) + 1; size_t l = strcspn(p, "\n"); snprintf(out, n, "%.*s", (int)l, p); }
}
static void pc_take_wait(struct zt_server *s, const char *r) { (void)s; (void)r; }
static void animate(struct zt_server *s, float *v, float to, int ms, int d, bool e) { (void)s; *v = to; (void)ms; (void)d; (void)e; }
static void hap(struct zt_server *s, int a, int b) { (void)s; (void)a; (void)b; }
static long pc_wait_left(struct zt_server *s) { (void)s; return 0; }
static void pc_note_wait(struct zt_server *s) { (void)s; }
static void draw_pc(struct zt_server *s) { (void)s; }
static void pc_status_refresh(struct zt_server *s) { (void)s; asked++; }
C
	sed -n '/^#define PC_SET_MARK/p; /^static bool pc_mark(void) {/,/^}/p; /^static bool pc_needed(/,/^}/p; /^static void pc_verdict(/,/^}/p' "$ZM" |
		sed "s|/var/lib/zrn-passcode/set|$T/zrn-passcode-set|"
	cat <<'C'
static int ok, ko;
static void t(bool good, const char *what) {
	printf("%s  0418, logique : %s\n", good ? "OK" : "KO", what);
	if (good) ok++; else ko++;
}
int main(void) {
	static struct zt_server s;
	now = 100000;
	unlink(PC_SET_MARK);
	t(!pc_needed(&s), "aucun code posé, démon muet : le balayage ouvre (comme avant)");
	FILE *f = fopen(PC_SET_MARK, "w"); fputs("1\n", f); fclose(f);
	t(pc_needed(&s), "R1 : code posé (témoin), démon muet ou en retard : le pavé est demandé");
	s.pc_required = true; s.pc_status_ms = 1;
	t(pc_needed(&s), "R1 : code posé, réponse du démon vieillie : le pavé quand même");
	opened = 0;
	pc_verdict(&s, NULL);
	t(opened == 0 && s.pc_note_err && asked == 1, "R1 : chiffres envoyés, pas de réponse : le verrou reste, le démon redemandé");
	pc_verdict(&s, "err\ncode=io\n");
	t(opened == 0, "R1 : réponse fautive : le verrou reste");
	pc_verdict(&s, "err\ncode=not-set\n");
	t(opened == 1, "le démon dit lui-même qu'aucun code n'est posé : ouvert");
	pc_verdict(&s, "ok\n");
	t(opened == 2, "le bon code : ouvert");
	unlink(PC_SET_MARK);
	s.pc_required = false;
	pc_verdict(&s, NULL);
	t(opened == 3, "aucun code posé, démon muet : ouvert (comme avant, jamais enfermé)");
	printf("== %d OK, %d KO\n", ok, ko);
	return 0;
}
C
} > "$T/essai-0418.c"
if gcc $SANFLAGS -std=gnu11 -Wall -Wno-unused-function -o "$T/essai-0418" "$T/essai-0418.c" 2> "$T/essai-0418.err"; then
	"$T/essai-0418" > "$T/essai-0418.out" || true
	grep -E '^(OK|KO)  ' "$T/essai-0418.out" || true
	ok=$((ok + $(grep -c '^OK  ' "$T/essai-0418.out" || true)))
	ko=$((ko + $(grep -c '^KO  ' "$T/essai-0418.out" || true)))
	check "0418 : l'essai de logique va au bout" grep -q '^== [0-9]* OK, [0-9]* KO$' "$T/essai-0418.out"
else
	fail "0418 : l'essai de logique ne compile pas"; head -n 30 "$T/essai-0418.err"
fi

# ---------------------------------------------------------------------------
# --compile : ztmetro dans la racine arm64, puis ses rendus
# ---------------------------------------------------------------------------
if [ "$COMPILE" = 1 ]; then
	[ -x "$ROOTFS/usr/bin/gcc" ] && [ -x "$ROOTFS/usr/bin/make" ] || die "pas de gcc ni de make dans $ROOTFS"
	[ -r /proc/sys/fs/binfmt_misc/qemu-aarch64 ] || die "pas de binfmt qemu-aarch64"
	mkdir -p "$T/home/.config/ztmetro" "$T/shell" "$T/run"
	git -C "$BX" show b05e159:os/overlay/etc/skel/.config/ztmetro/config > "$T/home/.config/ztmetro/config"
	printf 'scale = 4\nlanguage = fr\n' >> "$T/home/.config/ztmetro/config"
	# 0412 : zbt (applis/commun du dépôt, shell 16) copié dans l'arbre, comme
	# dans l'image (ZBT_DIR par défaut : zbt, la copie de 0503 aussi)
	mkdir -p "$T/src/zbt"
	cp "$SRC/applis/commun/bt.c" "$SRC/applis/commun/bt.h" "$T/src/zbt/"
	# 0416 : le dessin des astérisques (applis/commun, shell 6), de même dans zc/
	mkdir -p "$T/src/zc"
	cp "$SRC/applis/commun/zc-pin-dessin.c" "$SRC/applis/commun/zc-pin.h" "$T/src/zc/"
	cp "$SRC/devices/samsung-beyond1lte/passcoded/zrn-passcoded.c" "$T/zrn-passcoded.c"	# 0418
	cat > "$T/inner.sh" <<'INNER'
set -eu
cd /tmp/zt/src
make -j"$(nproc)" --output-sync=target ztmetro notifyd/ztnotifyd apps/ztapps sounds/ztos-sounds > /tmp/zt/build.log 2>&1 || { tail -n 40 /tmp/zt/build.log; exit 1; }
# 0418 : zrn-passcoded (le témoin du code) compilé comme dans l'image, sans avertissement admis
cc -O2 -g -std=c11 -Wall -Wno-unused-parameter -I/tmp/zt/src/passcoded -I/tmp/zt/src -o /tmp/zt/zrn-passcoded /tmp/zt/zrn-passcoded.c -lcryptsetup -lcrypto -lpthread > /tmp/zt/passcoded.log 2>&1 || { cat /tmp/zt/passcoded.log; exit 1; }
export HOME=/tmp/zt/home XDG_RUNTIME_DIR=/tmp/zt/run
ZTMETRO_MEDIA='Playing|Gymnopédie n° 1, lent et douloureux, pour piano seul|Erik Satie|fauxlecteur' \
ZTMETRO_RENDER_SIZE=360x760 timeout 300 ./ztmetro --render /tmp/zt/shell > /tmp/zt/render.log 2>&1 || true
INNER
	debut=$SECONDS
	if unshare -r -m --propagation private bash -s "$ROOTFS" "$T" <<'NS'
set -eu
R=$1 T=$2
mount --bind "$R" "$R"
mount -o remount,bind,ro "$R"
mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/zt"
mount --bind "$T" "$R/tmp/zt"
mount --rbind /dev "$R/dev"
mount --rbind /proc "$R/proc"
chroot "$R" /usr/bin/env -i PATH=/usr/bin:/usr/local/bin /bin/sh /tmp/zt/inner.sh
NS
	then pass "ztmetro compilé dans la racine arm64 ($((SECONDS - debut)) s avec les rendus)"
	else fail "ztmetro ne compile pas"; fi
	# les avertissements de ztmetro.c, numéros de ligne ôtés, contre ceux de
	# 0001 à 0132 (relevés le 2026-12-14 avec 0400 : aucun n'est dans une
	# fonction touchée par les correctifs 04xx) : aucun nouveau
	grep -E '^ztmetro\.c:[0-9]+:[0-9]+: (warning|error):' "$T/build.log" | sed -E 's/:[0-9]+:[0-9]+:/:/' | sort > "$T/w-new" || true
	sort > "$T/w-ref" <<'W'
ztmetro.c: warning: '%s' directive output may be truncated writing up to 149 bytes into a region of size 64 [-Wformat-truncation=]
ztmetro.c: warning: '%s' directive output may be truncated writing up to 159 bytes into a region of size 128 [-Wformat-truncation=]
ztmetro.c: warning: '%s' directive output may be truncated writing up to 255 bytes into a region of size 128 [-Wformat-truncation=]
ztmetro.c: warning: '%s' directive output may be truncated writing up to 255 bytes into a region of size 64 [-Wformat-truncation=]
ztmetro.c: warning: '%s' directive output may be truncated writing up to 63 bytes into a region of size 48 [-Wformat-truncation=]
ztmetro.c: warning: '/*' within comment [-Wcomment]
ztmetro.c: warning: 'wp_exp' defined but not used [-Wunused-function]
ztmetro.c: warning: unused variable 'nub_h' [-Wunused-variable]
W
	if comm -13 "$T/w-ref" "$T/w-new" | grep -q .; then
		fail "ztmetro.c : avertissements nouveaux :"; comm -13 "$T/w-ref" "$T/w-new"
	else
		pass "ztmetro.c : aucun avertissement nouveau ($(wc -l < "$T/w-new"), les $(wc -l < "$T/w-ref") d'avant les correctifs 04xx)"
	fi
	check "rendu : start-full.png" test -s "$T/shell/start-full.png"
	# 0405 : ztnotifyd compilé avec le vrai sd-bus, sans avertissement
	check "0405 : ztnotifyd compilé dans la racine arm64 (libsystemd), aucun avertissement" bash -c \
		'test -x "$1/src/notifyd/ztnotifyd" && ! grep -qE "^notifyd/ztnotifyd\.c:[0-9]+:[0-9]+: (warning|error):" "$1/build.log"' _ "$T"
	check "0408 : ztapps compilé dans la racine arm64, aucun avertissement" bash -c \
		'test -x "$1/src/apps/ztapps" && ! grep -qE "^apps/ztapps\.c:[0-9]+:[0-9]+: (warning|error):" "$1/build.log"' _ "$T"
	check "0418 : zrn-passcoded compilé dans la racine arm64 (libcryptsetup, OpenSSL), aucun avertissement" bash -c \
		'test -x "$1/zrn-passcoded" && ! grep -qE "(warning|error):" "$1/passcoded.log"' _ "$T"
	check "0421 : ztos-sounds compilé dans la racine arm64 (libpulse), aucun avertissement" bash -c \
		'test -x "$1/src/sounds/ztos-sounds" && ! grep -qE "^sounds/ztos-sounds\.c:[0-9]+:[0-9]+: (warning|error):" "$1/build.log"' _ "$T"
	# 0401 : les deux pavés dessinés ; mots du tube, 16 touches, même hauteur
	check "0401 : rendus keyboard-digits.png et keyboard-phone.png" bash -c \
		'test -s "$1/keyboard-digits.png" && test -s "$1/keyboard-phone.png"' _ "$T/shell"
	check "0401 : rendu : mots du tube (texte, neuf, chiffres neuf, téléphone), 16 touches, hauteur des lettres" bash -c \
		'grep -qE "render: pad: words 00 01 11 20; keys 16 16; height ([0-9]+) \1 \1$" "$1"' _ "$T/render.log"
	# 0402 : la rangée sous la date (sans notification : où était la date,
	# 640 sur 760 ; la date 44 plus haut), le pavé du code et ses astérisques
	check "0402 : rendus lock-playing.png, lock-media.png, passcode-pad.png, passcode-stars.png" bash -c \
		'for f in lock-playing lock-media passcode-pad passcode-stars; do test -s "$1/$f.png" || exit 1; done' _ "$T/shell"
	check "0402 : rendu : rangée de 48 sous la date (44 dessous), boutons de 48 à droite" bash -c \
		'grep -qE "render: lock row: lifts ([01]) 1, top ([0-9]+) of 760, date at ([0-9]+), row 48 high, buttons from 206, 48 wide$" "$1" &&
		 set -- $(sed -nE "s/.*render: lock row: lifts [01] 1, top ([0-9]+) of 760, date at ([0-9]+),.*/\1 \2/p" "$1") &&
		 [ "$(($1 - $2))" = 44 ]' _ "$T/render.log"
	check "0402 : rendu : le lecteur parti, l'heure redescend (levée 0)" \
		grep -qE 'render: lock row gone: lift 0$' "$T/render.log"
	# (la hauteur de la carte du centre, « notes from », est celle de 2401, shell 24)
	check "0402 : rendu : les boutons du verrou répondent toujours 0 1 2 (ligne de 0046)" \
		grep -qE 'render: media ".*" "Erik Satie" player fauxlecteur playing 1; shade -1 11 12 13, notes from [0-9]+; lock 0 1 2$' "$T/render.log"
	check "0402 : rendu : six astérisques de 34 tous les 44 ; saut 1,00 1,28 0,96 1,00 ; tremblement ±9 ; trois allumés pour trois chiffres" \
		grep -qF 'render: stars: 6 of 34 every 44; hop 1.00 1.28 0.96 1.00 1.00, up 0.00 0.20 0.00; shake 0 -9 9 -9 9 -9 0; lit 111000' "$T/render.log"
	# 0409 : la prochaine alarme sous la date, la rangée du lecteur sous elle
	check "0409 : rendu lock-alarm.png" test -s "$T/shell/lock-alarm.png"
	check "0409 : rendu : ligne de l'alarme 40 sous la date, la rangée du lecteur 70 sous la date (44 + 26)" bash -c \
		'set -- $(sed -nE "s/.*render: lock alarm: lift 1, date at ([0-9]+), its line at ([0-9]+), row at ([0-9]+)$/\1 \2 \3/p" "$1") &&
		 [ "$#" = 3 ] && [ "$(($2 - $1))" = 40 ] && [ "$(($3 - $1))" = 70 ]' _ "$T/render.log"
	check "0409 : rendu : sans alarme, l'heure redescend (levée 0)" \
		grep -qE 'render: lock alarm gone: lift 0$' "$T/render.log"
	# 0419 : la rangée des marques avec une notification « Phone »
	check "0419 : rendu lock-notes-phone.png, deux marques (Phone, Messages)" bash -c \
		'test -s "$1/shell/lock-notes-phone.png" && grep -qE "render: lock notes: 2 marks drawn$" "$1/render.log"' _ "$T"
	check "0422 : rendu shade-usb.png, « Charge only » en tête et qui reste, puis partie" bash -c \
		'test -s "$1/shell/shade-usb.png" && grep -qE "render: usb note \"Charge only\", sticky 1, first of [0-9]+$" "$1/render.log" &&
		 grep -qE "render: usb note gone: [0-9]+ notes as before$" "$1/render.log"' _ "$T"
	# 0410 : l'avertissement d'alarme sous les boutons du menu marche/arrêt
	check "0410 : rendu power-menu-alarm.png, avertissement sous les noms des boutons (à 668 sur 760)" bash -c \
		'test -s "$1/shell/power-menu-alarm.png" && grep -qF "render: power menu: alarm warning drawn under the buttons, from 668 of 760" "$1/render.log"' _ "$T"
	mkdir -p "$OUT"
	cp "$T"/shell/*.png "$OUT/" 2> /dev/null || true
	cp "$T/build.log" "$OUT/build.log"; cp "$T/render.log" "$OUT/render.log" 2> /dev/null || true
	echo "rendus : $OUT ($(ls "$OUT"/*.png 2> /dev/null | wc -l) images)"
fi
echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]
