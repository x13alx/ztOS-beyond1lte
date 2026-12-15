// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le pavé à astérisques (voir zc-pin.h, maquette B5).
 * La saisie, le dessin de la rangée et du pavé, et l'animation selon le
 * modèle du cœur : pendant un saut ou un tremblement la page n'est pas
 * redessinée, les astérisques sont collés par le GPU dans .overlay depuis
 * une seule petite texture ; puis une seule fois la page, à l'arrêt.
 * Le code ne passe jamais par un journal ; il est écrasé par explicit_bzero.
 * Limites : un seul pavé animé à la fois ; le rappel zmc_on_frame de l'appli
 * est pris pendant l'animation ; le fond sous les astérisques est noir.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <string.h>
#include <pango/pangocairo.h>
#include "zrnmetrocore.h"
#include "zc-pin.h"
#include "zc-theme.h"


/* mesures du prototype à 360 points de large */
#define COTE            34.0    /* côté d'un astérisque */
#define ECART           10.0    /* entre deux astérisques */
#define AU_REPOS        6       /* longueur prise quand max n'est pas donné */
#define SOUS_LA_RANGEE  18.0
#define TOUCHE_H        64.0
#define TOUCHE_ECART    5.0
#define CHIFFRE_CORPS   28.0
#define LETTRES_CORPS   9.0
#define PICTO_COTE      30.0
#define ACCENT_DEFAUT   0x0050EF
#define SAUT_MS         200
#define FONDU_MS        90
#define TREMBLE_MS      300

enum { GRIS, BLANC, ROUGE };                    /* vide, rempli, erreur */

/* les trois couleurs des astérisques, selon le thème (zc-theme.h) : vide,
 * rempli (l'encre), erreur */
static uint32_t teinte(int i)
{
	const struct zc_palette *p = zc_palette();
	return i == GRIS ? p->vide : i == BLANC ? p->encre : zc_theme_clair() ? 0xc23a3a : 0x7a2020;
}

/* p->anim : 0 rien, 1 saut, 2 tremblement (zc-pin.h), et deux fondus sans
 * mouvement */
enum { RIEN, SAUT, TREMBLE, FONDU_UN, FONDU_TOUS };

/* un astérisque dessiné à sa plus grande taille (le sommet du saut), plus une
 * marge : la texture n'est jamais agrandie par le GPU */
#define GROS  1.28
#define CASE  (COTE * GROS + 2.0)

static struct zc_pin *anime;                    /* le pavé en mouvement, ou NULL */
static cairo_surface_t *planche;                /* trois cases : gris, blanc, rouge */
static int planche_echelle;
static uint32_t planche_fond;           /* le thème pour lequel la planche est faite */
static unsigned planche_revision;

void zc_pin_init(struct zc_pin *p, int min, int max, bool valider_seul, int action)
{
	memset(p, 0, sizeof(*p));
	p->max = max < 1 ? AU_REPOS : max > ZC_PIN_MAX ? ZC_PIN_MAX : max;
	p->min = min < 1 ? 1 : min > p->max ? p->max : min;
	p->valider_seul = valider_seul;
	p->action = action;
}

/* Au repos, `min` emplacements ; un de plus à chaque chiffre tapé au-delà,
 * jusqu'à `max` (décision de x13alx du 2026-12-14 : code de la carte, 4 à 8 :
 * quatre gris, puis un par chiffre du 5e au 8e ; PUK 8, 8 : huit fixes ;
 * verrouillage 6, 6 : six). Avant : six au repos (étude du PIN, question 1). */
static int montres(const struct zc_pin *p)
{
	return p->n > p->min ? p->n : p->min;
}

/* Met l'animation à l'heure : ce qui est fini s'arrête. Vrai tant que
 * quelque chose bouge. */
static bool regler(struct zc_pin *p, uint32_t ms)
{
	uint32_t depuis = ms - p->anim_debut;
	if (p->anim == TREMBLE && depuis >= TREMBLE_MS) {
		/* fin du tremblement : le code disparaît, de la mémoire aussi */
		explicit_bzero(p->code, sizeof(p->code));
		p->n = 0;
		p->anim = FONDU_TOUS;
		p->anim_debut += TREMBLE_MS;
		depuis -= TREMBLE_MS;
	}
	if ((p->anim == SAUT && depuis >= SAUT_MS) ||
	    ((p->anim == FONDU_UN || p->anim == FONDU_TOUS) && depuis >= FONDU_MS))
		p->anim = RIEN;
	return p->anim != RIEN;
}

static void pas(void)
{
	if (anime && regler(anime, zmc_now_ms()))
		return;
	anime = NULL;
	zmc_on_frame(NULL);        /* plus rien ne bouge : plus aucune image demandée */
	zmc_redraw();              /* la page prend l'état final */
}

static void lancer(struct zc_pin *p, int anim, int rang)
{
	p->anim = anim;
	p->anim_rang = rang;
	p->anim_debut = zmc_now_ms();
	anime = p;
	zmc_on_frame(pas);
}

bool zc_pin_touche(struct zc_pin *p, int arg)
{
	regler(p, zmc_now_ms());
	if (p->anim == TREMBLE)
		return false;              /* rien pendant le tremblement */
	if (arg >= 0 && arg <= 9) {
		if (p->n >= p->max)
			return false;
		p->code[p->n++] = (char)('0' + arg);
		p->code[p->n] = '\0';
		lancer(p, SAUT, p->n - 1);
		return p->valider_seul && p->n == p->max;
	}
	if (arg == ZC_PIN_EFFACER) {
		if (p->n == 0)
			return false;
		p->code[--p->n] = '\0';
		lancer(p, FONDU_UN, p->n);  /* repasse gris, sans mouvement */
		return false;
	}
	if (arg == ZC_PIN_VALIDER)
		return p->n >= p->min;
	return false;
}

bool zc_pin_texte(struct zc_pin *p, const char *typed)
{
	for (; typed && *typed; typed++) {
		int arg = -1;
		if (*typed >= '0' && *typed <= '9')
			arg = *typed - '0';
		else if (*typed == '\b' || *typed == 0x7f)
			arg = ZC_PIN_EFFACER;
		else if (*typed == '\n' || *typed == '\r')
			arg = ZC_PIN_VALIDER;
		if (arg >= 0 && zc_pin_touche(p, arg))
			return true;
	}
	return false;
}

void zc_pin_refuser(struct zc_pin *p)
{
	lancer(p, TREMBLE, 0);
}

void zc_pin_effacer(struct zc_pin *p)
{
	explicit_bzero(p->code, sizeof(p->code));
	p->n = 0;
	if (p->anim == TREMBLE || p->anim == FONDU_TOUS)
		return;                    /* le refus finit de se montrer */
	p->anim = RIEN;
	if (anime == p) {
		anime = NULL;
		zmc_on_frame(NULL);
	}
}

/* Où est l'astérisque de ce rang à l'instant ms : échelle, décalage en
 * points, et sa couleur comme un fondu entre deux des trois couleurs. */
struct pose { double echelle, dx, dy; int de, vers; double fondu; };

static void poser(const struct zc_pin *p, int rang, uint32_t ms, struct pose *q)
{
	uint32_t depuis = ms - p->anim_debut;
	double f = depuis / (double)FONDU_MS;
	int naturelle = rang < p->n ? BLANC : GRIS;

	*q = (struct pose){ 1, 0, 0, naturelle, naturelle, 1 };
	if (f > 1)
		f = 1;
	switch (p->anim) {
	case SAUT:
		if (rang == p->anim_rang) {
			double montee;
			zc_pin_saut(depuis / (double)SAUT_MS, &montee, &q->echelle);
			q->dy = -montee * COTE;
			q->de = GRIS;
			q->fondu = f;
		}
		break;
	case TREMBLE:
		q->dx = zc_pin_tremblement(depuis / (double)TREMBLE_MS);
		q->vers = ROUGE;
		q->fondu = f;
		break;
	case FONDU_UN:
		if (rang == p->anim_rang) {
			q->de = BLANC;
			q->fondu = f;
		}
		break;
	case FONDU_TOUS:
		q->de = ROUGE;
		q->fondu = f;
		break;
	}
}

static uint32_t meler(uint32_t a, uint32_t b, double f)
{
	uint32_t s = 0;
	for (int d = 16; d >= 0; d -= 8) {
		double ca = (a >> d) & 0xff, cb = (b >> d) & 0xff;
		s |= (uint32_t)(ca + (cb - ca) * f + 0.5) << d;
	}
	return s;
}

static void source_rgb(cairo_t *cr, uint32_t rgb)
{
	cairo_set_source_rgb(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0,
		(rgb & 0xff) / 255.0);
}

/* un texte centré sur cx, dans une ligne de hauteur « corps » qui commence à y */
static void texte(cairo_t *cr, const char *s, double corps, double cx, double y, double alpha)
{
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(FONT_REGULAR);
	pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, s, -1);
	int l, h;
	pango_layout_get_size(pl, &l, &h);
	uint32_t e = zc_palette()->encre;
	cairo_set_source_rgba(cr, ((e >> 16) & 0xff) / 255.0, ((e >> 8) & 0xff) / 255.0, (e & 0xff) / 255.0, alpha);
	cairo_move_to(cr, cx - l / (2.0 * PANGO_SCALE), y + (corps - h / (double)PANGO_SCALE) / 2);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}

/* les deux pictogrammes du pavé, dessinés dans un carré de 24 (gen6.py) */
static void picto(cairo_t *cr, bool valider, double cx, double cy, uint32_t rgb)
{
	cairo_save(cr);
	cairo_translate(cr, cx - PICTO_COTE / 2, cy - PICTO_COTE / 2);
	cairo_scale(cr, PICTO_COTE / 24.0, PICTO_COTE / 24.0);
	cairo_new_path(cr);
	source_rgb(cr, rgb);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
	if (valider) {
		cairo_set_line_width(cr, 1.8);
		cairo_move_to(cr, 5, 12.5);
		cairo_line_to(cr, 9.5, 17);
		cairo_line_to(cr, 19, 7);
	} else {
		cairo_set_line_width(cr, 1.6);
		cairo_move_to(cr, 9, 6);
		cairo_line_to(cr, 20, 6);
		cairo_line_to(cr, 20, 18);
		cairo_line_to(cr, 9, 18);
		cairo_line_to(cr, 3, 12);
		cairo_close_path(cr);
		cairo_move_to(cr, 12, 9.5);
		cairo_line_to(cr, 17, 14.5);
		cairo_move_to(cr, 17, 9.5);
		cairo_line_to(cr, 12, 14.5);
	}
	cairo_stroke(cr);
	cairo_restore(cr);
}

double zc_pin_dessiner(cairo_t *cr, struct zc_pin *p, double y)
{
	static const char *const lettres[10] = {
		" ", "", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"
	};
	uint32_t ms = zmc_now_ms();
	double x = ZMC_MARGIN, l = zmc.width - 2 * ZMC_MARGIN;
	int n = montres(p);

	regler(p, ms);
	p->asterisques_y = y;
	for (int i = 0; i < n; i++) {
		struct pose q;
		poser(p, i, ms, &q);
		zc_pin_asterisque(cr, x + i * (COTE + ECART) + COTE / 2 + q.dx, y + COTE / 2 + q.dy,
			COTE * q.echelle, meler(teinte(q.de), teinte(q.vers), q.fondu));
	}

	uint32_t accent = zmc.accent ? zmc.accent : ACCENT_DEFAUT;
	double tl = (l - 2 * TOUCHE_ECART) / 3;
	y += COTE + SOUS_LA_RANGEE;
	for (int k = 0; k < 12; k++) {
		int id = k < 9 ? k + 1 : k == 9 ? ZC_PIN_EFFACER : k == 10 ? 0 : ZC_PIN_VALIDER;
		double tx = x + (k % 3) * (tl + TOUCHE_ECART);
		double ty = y + (k / 3) * (TOUCHE_H + TOUCHE_ECART);
		uint32_t touche = zc_palette()->panneau, fond = touche;
		if (id == ZC_PIN_VALIDER)   /* éteinte tant que le code est trop court */
			fond = p->n >= p->min ? accent : meler(touche, accent, 0.35);
		source_rgb(cr, fond);
		cairo_rectangle(cr, tx, ty, tl, TOUCHE_H);
		cairo_fill(cr);
		zmc_add_hit(tx, ty, tl, TOUCHE_H, p->action, id);

		if (id == ZC_PIN_EFFACER || id == ZC_PIN_VALIDER) {
			/* « valider » : blanc sur l'accent, dans les deux thèmes */
			picto(cr, id == ZC_PIN_VALIDER, tx + tl / 2, ty + TOUCHE_H / 2,
				id == ZC_PIN_VALIDER ? 0xffffff : zc_palette()->encre);
			continue;
		}
		char chiffre[2] = { (char)('0' + id), '\0' };
		bool seul = lettres[id][0] == '\0';     /* le 1 : pas de ligne de lettres */
		double pile = CHIFFRE_CORPS + (seul ? 0 : LETTRES_CORPS + 3);
		double haut = ty + (TOUCHE_H - pile) / 2;
		texte(cr, chiffre, CHIFFRE_CORPS, tx + tl / 2, haut, 1);
		if (!seul && lettres[id][0] != ' ')
			texte(cr, lettres[id], LETTRES_CORPS, tx + tl / 2, haut + CHIFFRE_CORPS + 1.5, 0.6);
	}
	return y + 4 * TOUCHE_H + 3 * TOUCHE_ECART;
}

/* La planche est gardée pour la vie du programme : le GPU reconnaît une
 * texture à l'adresse de sa surface, la libérer inviterait une autre surface
 * à prendre sa place. Une seule surface pour les trois couleurs : le cache du
 * GPU n'a que six places, trois de plus en chasseraient des pages. */
static bool planche_prete(void)
{
	int e = zmc.scale > 0 ? zmc.scale : 1;
	if (planche && planche_echelle == e && planche_fond == zc_palette()->fond)
		return true;
	if (planche)
		cairo_surface_destroy(planche);
	int px = (int)ceil(CASE * e);
	planche = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * px, px);
	if (cairo_surface_status(planche) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(planche);
		planche = NULL;
		return false;
	}
	cairo_t *cr = cairo_create(planche);
	planche_fond = zc_palette()->fond;
	source_rgb(cr, planche_fond);
	cairo_paint(cr);
	for (int i = 0; i < 3; i++)
		zc_pin_asterisque(cr, i * px + px / 2.0, px / 2.0, COTE * GROS * e, teinte(i));
	cairo_destroy(cr);
	cairo_surface_flush(planche);
	planche_echelle = e;
	planche_revision++;
	return true;
}

static void coller(int couleur, double cx, double cy, double cote, double alpha)
{
	int px = cairo_image_surface_get_height(planche);
	double d = cote / 2;
	const double coins[4][3] = {
		{ cx - d, cy - d, 0 }, { cx + d, cy - d, 0 },
		{ cx - d, cy + d, 0 }, { cx + d, cy + d, 0 },
	};
	zmc_gpu_quad_region(planche, planche_revision, couleur * px, 0, px, px, coins, alpha);
}

void zc_pin_overlay(struct zc_pin *p)
{
	uint32_t ms = zmc_now_ms();
	if (p->anim == RIEN || !regler(p, ms) || !planche_prete())
		return;
	int n = montres(p);
	double x = ZMC_MARGIN, y = p->asterisques_y - zmc.scroll;   /* de la page à la fenêtre */
	/* cache les astérisques figés de la page */
	uint32_t f = zc_palette()->fond;
	zmc_gpu_rect(x - COTE, y - COTE / 2, n * (COTE + ECART) + 2 * COTE, COTE * 1.7,
		((f >> 16) & 0xff) / 255.0, ((f >> 8) & 0xff) / 255.0, (f & 0xff) / 255.0);
	for (int i = 0; i < n; i++) {
		struct pose q;
		poser(p, i, ms, &q);
		double cx = x + i * (COTE + ECART) + COTE / 2 + q.dx;
		double cy = y + COTE / 2 + q.dy;
		double cote = CASE * q.echelle / GROS;
		coller(q.de, cx, cy, cote, 1);
		if (q.vers != q.de && q.fondu > 0)
			coller(q.vers, cx, cy, cote, q.fondu);
	}
}
