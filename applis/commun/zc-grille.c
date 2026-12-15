// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la grille de vignettes à colonnes variables (voir
 * zc-grille.h ; maquette B9), avec ou sans en-têtes de section
 * (zc-sections.h), et son réarrangement en 250 ms (zc-mouvements.h).
 * Une ligne de la liste virtuelle du cœur porte une rangée de vignettes
 * (sans sections) ou une tranche (avec : voir zc-sections.h) ; un toucher
 * trouve sa vignette par le calcul. La grille tient toute la largeur moins
 * la marge du cœur de chaque côté, comme dans la maquette.
 * Les lignes sont aussi dessinées d'avance sur un fil du cœur, qui tient
 * zmc_list_lock (vl_lock de zrnmetrocore.c, l. 1033-1041 : il garde l'état de
 * Pango) : le texte du cœur y est permis dans `dessiner` et `titre`, comme
 * dans tout draw_row ; rien qui prenne zmc_list_lock. Le texte est interdit
 * sur le fil de travail (zc-travail.h), qui ne tient pas ce verrou.
 * (Corrigé à la veille 6 sur la remarque du shell 24.)
 * Modèle lu : la chronologie de la Galerie (shell 25, ecran-pages.c).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdlib.h>
#include "zrnmetrocore.h"
#include "zc-grille.h"
#include "zc-sections.h"
#include "zc-mouvements.h"

#define SEUIL_MOINS 1.25        /* écarter les doigts : moins de colonnes, plus grand */
#define SEUIL_PLUS  0.80
#define TRANCHE_VISEE 34.0      /* hauteur visée d'une tranche (et d'un en-tête) */

/* ---- la disposition ---- */

struct dispo {
	int c;                  /* colonnes */
	double cote, pas;       /* une vignette, une rangée */
	int k;                  /* tranches par rangée (1 sans sections) */
	double u;               /* hauteur d'une tranche */
	double titre;           /* hauteur d'un en-tête (0 sans sections) */
};

static int colonnes(const struct zc_grille *g)
{
	int c = g->colonnes;
	return c < ZC_GRILLE_MIN ? ZC_GRILLE_MIN : c > ZC_GRILLE_MAX ? ZC_GRILLE_MAX : c;
}

double zc_grille_cote(const struct zc_grille *g, double largeur)
{
	if (!g)
		return 0;
	int c = colonnes(g);
	double e = g->ecart > 0 ? g->ecart : 0;
	double cote = (largeur - (c - 1) * e) / c;
	return cote > 0 ? cote : 0;
}

static void disposer(const struct zc_grille *g, int c, bool sections, struct dispo *d)
{
	struct zc_grille h = *g;
	h.colonnes = c;
	d->c = colonnes(&h);
	d->cote = zc_grille_cote(&h, zmc.width - 2 * ZMC_MARGIN);
	d->pas = d->cote + (g->ecart > 0 ? g->ecart : 0);
	d->k = sections ? (int)lround(d->pas / TRANCHE_VISEE) : 1;
	if (d->k < 1)
		d->k = 1;
	d->u = d->pas / d->k;
	d->titre = sections ? d->u : 0;
}

double zc_grille_sections_titre_h(const struct zc_grille *g, double largeur)
{
	(void)largeur;
	struct dispo d;
	if (!g)
		return 0;
	disposer(g, colonnes(g), true, &d);
	return d.titre;
}

static int n_sections(const struct zc_sections *s)
{
	return s && s->n > 0 && s->premier ? s->n : 1;
}

/* première vignette de la section k ; k = n : la fin */
static int debut_de(const struct zc_grille *g, const struct zc_sections *s, int k)
{
	if (!s || s->n <= 0 || !s->premier)
		return k <= 0 ? 0 : g->n;
	if (k >= s->n)
		return g->n;
	int p = s->premier(k);
	return p < 0 ? 0 : p > g->n ? g->n : p;
}

static int rangees(int nombre, int c)
{
	return nombre > 0 ? (nombre + c - 1) / c : 0;
}

/* la section de la vignette i (par dichotomie) */
static int section_de(const struct zc_grille *g, const struct zc_sections *s, int i)
{
	int bas = 0, haut = n_sections(s) - 1;
	while (bas < haut) {
		int m = (bas + haut + 1) / 2;
		if (debut_de(g, s, m) <= i)
			bas = m;
		else
			haut = m - 1;
	}
	return bas;
}

/* haut de la vignette i, depuis le haut de la grille */
static double y_de(const struct zc_grille *g, const struct zc_sections *s, const struct dispo *d, int i)
{
	int sec = section_de(g, s, i);
	double y = 0;
	for (int k = 0; k < sec; k++)
		y += d->titre + rangees(debut_de(g, s, k + 1) - debut_de(g, s, k), d->c) * d->pas;
	return y + d->titre + ((i - debut_de(g, s, sec)) / d->c) * d->pas;
}

static double x_de(const struct zc_grille *g, const struct zc_sections *s, const struct dispo *d, int i)
{
	return ZMC_MARGIN + ((i - debut_de(g, s, section_de(g, s, i))) % d->c) * d->pas;
}

/* ---- l'état du dernier dessin (une grille par page) ---- */

static const struct zc_grille *courante;
static const struct zc_sections *sections_courantes;
static struct dispo dispo_courante;
static double grille_haut;              /* sur la page */
static int *lignes_de;                  /* première ligne de liste de chaque section */
static int n_lignes_de, capacite_lignes;

static void ligne_simple(cairo_t *cr, int rang)
{
	const struct zc_grille *g = courante;
	const struct dispo *d = &dispo_courante;
	if (!g || !g->dessiner)
		return;
	for (int k = 0; k < d->c; k++) {
		int i = rang * d->c + k;
		if (i >= g->n)
			break;
		cairo_save(cr);
		cairo_translate(cr, ZMC_MARGIN + k * d->pas, 0);
		cairo_rectangle(cr, 0, 0, d->cote, d->cote);
		cairo_clip(cr);
		g->dessiner(cr, i, d->cote);
		cairo_restore(cr);
	}
}

static bool toucher_simple(int rang, double x, double y, struct zmc_hit *hit)
{
	const struct zc_grille *g = courante;
	const struct dispo *d = &dispo_courante;
	if (!g || y >= d->cote)
		return false;                   /* dans l'écart sous la ligne */
	double dx = x - ZMC_MARGIN;
	if (dx < 0)
		return false;
	int k = (int)(dx / d->pas);
	if (k >= d->c || dx - k * d->pas >= d->cote)
		return false;                   /* hors de la grille, ou dans un écart */
	int i = rang * d->c + k;
	if (i >= g->n)
		return false;
	*hit = (struct zmc_hit){ ZMC_MARGIN + k * d->pas, 0, d->cote, d->cote, g->action, i, false, false };
	return true;
}

double zc_grille(cairo_t *cr, double y, const struct zc_grille *g)
{
	if (!g || g->n <= 0)
		return y;
	courante = g;
	sections_courantes = NULL;
	grille_haut = y;
	disposer(g, colonnes(g), false, &dispo_courante);
	struct zmc_list l = {
		.count = rangees(g->n, dispo_courante.c),
		.row_h = dispo_courante.pas,
		/* le nombre de colonnes et la largeur changent le dessin de chaque ligne */
		.revision = (g->revision * 31 + (uint64_t)dispo_courante.c) * 1000003 + (uint64_t)zmc.width,
		.draw_row = ligne_simple,
		.row_hit = toucher_simple,
	};
	return zmc_list(cr, y, &l);
}

/* ---- avec sections ---- */

/* la section d'une ligne de liste */
static int section_de_ligne(int ligne)
{
	int bas = 0, haut = n_lignes_de - 1;
	while (bas < haut) {
		int m = (bas + haut + 1) / 2;
		if (lignes_de[m] <= ligne)
			bas = m;
		else
			haut = m - 1;
	}
	return bas;
}

static void ligne_sections(cairo_t *cr, int ligne)
{
	const struct zc_grille *g = courante;
	const struct zc_sections *s = sections_courantes;
	const struct dispo *d = &dispo_courante;
	if (!g || !s || n_lignes_de == 0)
		return;
	int sec = section_de_ligne(ligne), dedans = ligne - lignes_de[sec];
	if (dedans == 0) {
		if (s->titre) {
			cairo_save(cr);
			cairo_rectangle(cr, 0, 0, zmc.width, d->u);
			cairo_clip(cr);
			s->titre(cr, sec, zmc.width, d->u);
			cairo_restore(cr);
		}
		return;
	}
	if (!g->dessiner)
		return;
	int r = (dedans - 1) / d->k, j = (dedans - 1) % d->k;
	int debut = debut_de(g, s, sec), fin = debut_de(g, s, sec + 1);
	/* la part de la tuile dans cette tranche, élargie d'un point : pas de
	 * couture d'anticrénelage entre deux tranches (relevé par la Galerie) */
	double haut = j * d->u - 1 < 0 ? 0 : j * d->u - 1;
	double bas = (j + 1) * d->u + 1 > d->cote ? d->cote : (j + 1) * d->u + 1;
	if (bas <= haut)
		return;                         /* la tranche n'est que l'écart */
	for (int k = 0; k < d->c; k++) {
		int i = debut + r * d->c + k;
		if (i >= fin)
			break;
		cairo_save(cr);
		cairo_translate(cr, ZMC_MARGIN + k * d->pas, -j * d->u);
		cairo_rectangle(cr, 0, haut, d->cote, bas - haut);
		cairo_clip(cr);
		g->dessiner(cr, i, d->cote);
		cairo_restore(cr);
	}
}

static bool toucher_sections(int ligne, double x, double y, struct zmc_hit *hit)
{
	const struct zc_grille *g = courante;
	const struct zc_sections *s = sections_courantes;
	const struct dispo *d = &dispo_courante;
	if (!g || !s || n_lignes_de == 0)
		return false;
	int sec = section_de_ligne(ligne), dedans = ligne - lignes_de[sec];
	if (dedans == 0)
		return false;                   /* un en-tête */
	int r = (dedans - 1) / d->k, j = (dedans - 1) % d->k;
	double yt = j * d->u + y;               /* dans la tuile */
	double dx = x - ZMC_MARGIN;
	if (yt >= d->cote || dx < 0)
		return false;
	int k = (int)(dx / d->pas);
	if (k >= d->c || dx - k * d->pas >= d->cote)
		return false;
	int i = debut_de(g, s, sec) + r * d->c + k;
	if (i >= debut_de(g, s, sec + 1))
		return false;
	/* la boîte pressée : la part de la tuile dans cette tranche */
	*hit = (struct zmc_hit){ ZMC_MARGIN + k * d->pas, 0, d->cote, d->u, g->action, i, false, false };
	return true;
}

static bool tete(int ligne)
{
	return n_lignes_de > 0 && lignes_de[section_de_ligne(ligne)] == ligne;
}

double zc_grille_sections(cairo_t *cr, double y, const struct zc_grille *g, const struct zc_sections *s)
{
	if (!g || g->n <= 0)
		return y;
	if (!s || s->n <= 0 || !s->premier)
		return zc_grille(cr, y, g);
	if (capacite_lignes < s->n + 1) {
		int *t = realloc(lignes_de, sizeof(int) * (size_t)(s->n + 1));
		if (!t)
			return y;
		lignes_de = t;
		capacite_lignes = s->n + 1;
	}
	courante = g;
	sections_courantes = s;
	grille_haut = y;
	disposer(g, colonnes(g), true, &dispo_courante);
	const struct dispo *d = &dispo_courante;
	n_lignes_de = s->n;
	int total = 0;
	for (int k = 0; k < s->n; k++) {
		lignes_de[k] = total;
		total += 1 + rangees(debut_de(g, s, k + 1) - debut_de(g, s, k), d->c) * d->k;
	}
	lignes_de[s->n] = total;
	struct zmc_list l = {
		.count = total,
		.row_h = d->u,
		.revision = ((g->revision * 31 + (uint64_t)d->c) * 1000003 + (uint64_t)zmc.width) * 7 + 5,
		.draw_row = ligne_sections,
		.row_hit = toucher_sections,
		.is_head = tete,
		.pin_x = 0, .pin_y = 0, .pin_w = zmc.width, .pin_h = d->u,
	};
	return zmc_list(cr, y, &l);
}

int zc_grille_sections_ligne(const struct zc_grille *g, const struct zc_sections *s, int i)
{
	if (!g || !s || s->n <= 0 || !s->premier || g->n <= 0)
		return zc_grille_ligne(g, i);
	struct dispo d;
	disposer(g, colonnes(g), true, &d);
	if (i < 0)
		i = 0;
	if (i >= g->n)
		i = g->n - 1;
	int sec = section_de(g, s, i), ligne = 0;
	for (int k = 0; k < sec; k++)
		ligne += 1 + rangees(debut_de(g, s, k + 1) - debut_de(g, s, k), d.c) * d.k;
	return ligne + 1 + ((i - debut_de(g, s, sec)) / d.c) * d.k;
}

/* ---- le pincement ---- */

/* Un cran par seuil franchi, puis la référence repart du rapport où le cran
 * a eu lieu : un long écartement passe 3 -> 4 -> 5, au plus un cran par
 * seuil. Annulation (phase 3) : rien. */
bool zc_grille_pincer(struct zc_grille *g, int phase, double rapport)
{
	static double reference = 1;
	if (!g || rapport <= 0)
		return false;
	if (phase == 0) {
		reference = rapport;
		return false;
	}
	if (phase != 1 && phase != 2)
		return false;
	double r = rapport / reference;
	int avant = colonnes(g), apres = avant;
	if (r >= SEUIL_MOINS && avant > ZC_GRILLE_MIN)
		apres = avant - 1;
	else if (r <= SEUIL_PLUS && avant < ZC_GRILLE_MAX)
		apres = avant + 1;
	if (apres == avant)
		return false;
	reference = rapport;
	return zc_grille_changer(g, apres);
}

int zc_grille_ligne(const struct zc_grille *g, int i)
{
	if (!g || i <= 0)
		return 0;
	if (i >= g->n)
		i = g->n - 1;
	return i / colonnes(g);
}

/* ---- le réarrangement en 250 ms (zc-grille.h 1.1) ----
 * Au changement, une image des vignettes et des en-têtes visibles est faite
 * (une fois, par `dessiner` et `titre`, à l'ancienne disposition), et une
 * seconde des en-têtes qui entrent à l'écran avec la nouvelle. Pendant
 * 250 ms, .overlay couvre la grille de noir et colle chaque vignette et
 * chaque en-tête de la première image de son ancienne place à la nouvelle,
 * en changeant de taille ; les vignettes qui n'étaient pas à l'écran
 * paraissent en gris sombre à leur place, les en-têtes nouveaux à la leur
 * (demande du shell 25). Puis la page est redessinée une fois. */
#define REARRANGE_MS 250
#define GRIS_ATTENTE 0x1a1a1a

static cairo_surface_t *image;          /* gardée : adresse stable pour le GPU */
static unsigned image_revision;
static uint32_t debut;
static bool en_cours;
static int premier, dernier;            /* vignettes dans l'image */
static struct dispo ancienne;
static double ancien_scroll;

/* les en-têtes de section : ceux de l'image (à l'ancienne disposition), et ceux
 * qui entrent à l'écran avec la nouvelle (une seconde image, à leur place finale) */
#define TETES_MAX 32
static int tetes[TETES_MAX], n_tetes;           /* sections dont l'en-tête est dans l'image */
static cairo_surface_t *image_tetes;            /* les en-têtes nouveaux, à leur place */
static unsigned image_tetes_revision;
static int tetes_neuves[TETES_MAX], n_tetes_neuves;

static void pas_rearrange(void)
{
	if (en_cours && (uint32_t)(zmc_now_ms() - debut) < REARRANGE_MS)
		return;
	en_cours = false;
	zmc_on_frame(NULL);
	zmc_redraw();
}

static double bas_visible(void)
{
	double pied = zmc.app && zmc.app->footer ? zmc.app->footer(NULL, zmc.page) : 0;
	return zmc.height - zmc.safe_bottom - pied;
}

/* les vignettes dont la tuile croise la fenêtre, à la disposition d (en
 * ordre de haut croissant : un intervalle) */
static void visibles(const struct zc_grille *g, const struct zc_sections *s, const struct dispo *d,
                     double scroll, int *de, int *a)
{
	double haut = scroll - grille_haut, bas = haut + zmc.height;
	*de = g->n;
	*a = -1;
	double y = 0;
	for (int k = 0; k < n_sections(s); k++) {
		int d0 = debut_de(g, s, k), d1 = debut_de(g, s, k + 1);
		double ys = y + d->titre, fin = ys + rangees(d1 - d0, d->c) * d->pas;
		if (fin > haut && ys < bas && d1 > d0) {
			int r0 = ys >= haut ? 0 : (int)floor((haut - ys) / d->pas);
			int r1 = (int)ceil((bas - ys) / d->pas);
			int i0 = d0 + r0 * d->c, i1 = d0 + (r1 + 1) * d->c - 1;
			if (i1 >= d1)
				i1 = d1 - 1;
			if (i0 < *de)
				*de = i0;
			if (i1 > *a)
				*a = i1;
		}
		y = fin;
		if (y > bas)
			break;
	}
}

/* haut de l'en-tête de la section k, depuis le haut de la grille */
static double y_titre(const struct zc_grille *g, const struct zc_sections *s, const struct dispo *d, int k)
{
	double y = 0;
	for (int j = 0; j < k; j++)
		y += d->titre + rangees(debut_de(g, s, j + 1) - debut_de(g, s, j), d->c) * d->pas;
	return y;
}

/* les sections dont l'en-tête croise la fenêtre, à la disposition d */
static int tetes_visibles(const struct zc_grille *g, const struct zc_sections *s, const struct dispo *d,
                          double scroll, int *v, int max)
{
	int n = 0;
	double haut = scroll - grille_haut, bas = haut + zmc.height, y = 0;
	for (int k = 0; k < n_sections(s) && n < max; k++) {
		if (y + d->titre > haut && y < bas)
			v[n++] = k;
		y += d->titre + rangees(debut_de(g, s, k + 1) - debut_de(g, s, k), d->c) * d->pas;
		if (y > bas)
			break;
	}
	return n;
}

/* les en-têtes `v` dessinés dans `cr` (repère de la fenêtre) à la disposition d */
static void tetes_dessiner(cairo_t *cr, const struct zc_grille *g, const struct zc_sections *s,
                           const struct dispo *d, const int *v, int n)
{
	for (int i = 0; i < n; i++) {
		cairo_save(cr);
		cairo_translate(cr, 0, grille_haut - zmc.scroll + y_titre(g, s, d, v[i]));
		cairo_rectangle(cr, 0, 0, zmc.width, d->u);
		cairo_clip(cr);
		s->titre(cr, v[i], zmc.width, d->u);
		cairo_restore(cr);
	}
}

static bool instantane(const struct zc_grille *g)
{
	const struct zc_sections *s = sections_courantes;
	if (!g->dessiner || g->n <= 0 || zmc.width <= 0 || zmc.height <= 0)
		return false;
	struct dispo d;
	disposer(g, colonnes(g), s != NULL, &d);
	if (d.cote <= 0)
		return false;
	int e = zmc.scale > 0 ? zmc.scale : 1;
	int lp = (int)ceil(zmc.width * e), hp = (int)ceil(zmc.height * e);
	if (!image || cairo_image_surface_get_width(image) != lp || cairo_image_surface_get_height(image) != hp) {
		if (image)
			cairo_surface_destroy(image);
		image = cairo_image_surface_create(CAIRO_FORMAT_RGB24, lp, hp);
		if (cairo_surface_status(image) != CAIRO_STATUS_SUCCESS) {
			cairo_surface_destroy(image);
			image = NULL;
			return false;
		}
	}
	visibles(g, s, &d, zmc.scroll, &premier, &dernier);
	cairo_t *cr = cairo_create(image);
	cairo_scale(cr, e, e);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	for (int i = premier; i <= dernier; i++) {
		cairo_save(cr);
		cairo_translate(cr, x_de(g, s, &d, i), grille_haut - zmc.scroll + y_de(g, s, &d, i));
		cairo_rectangle(cr, 0, 0, d.cote, d.cote);
		cairo_clip(cr);
		g->dessiner(cr, i, d.cote);
		cairo_restore(cr);
	}
	n_tetes = s && s->titre ? tetes_visibles(g, s, &d, zmc.scroll, tetes, TETES_MAX) : 0;
	if (n_tetes)
		tetes_dessiner(cr, g, s, &d, tetes, n_tetes);
	cairo_destroy(cr);
	cairo_surface_flush(image);
	image_revision++;
	ancienne = d;
	ancien_scroll = zmc.scroll;
	return true;
}

/* après le changement : l'image des en-têtes visibles à la nouvelle
 * disposition qui n'étaient pas dans l'ancienne */
static void tetes_neuves_faire(const struct zc_grille *g)
{
	const struct zc_sections *s = sections_courantes;
	n_tetes_neuves = 0;
	if (!s || !s->titre || !image)
		return;
	struct dispo d;
	disposer(g, colonnes(g), true, &d);
	int v[TETES_MAX], n = tetes_visibles(g, s, &d, zmc.scroll, v, TETES_MAX);
	for (int i = 0; i < n; i++) {
		bool deja = false;
		for (int j = 0; j < n_tetes; j++)
			deja |= tetes[j] == v[i];
		if (!deja)
			tetes_neuves[n_tetes_neuves++] = v[i];
	}
	if (!n_tetes_neuves)
		return;
	int lp = cairo_image_surface_get_width(image), hp = cairo_image_surface_get_height(image);
	if (!image_tetes || cairo_image_surface_get_width(image_tetes) != lp ||
	    cairo_image_surface_get_height(image_tetes) != hp) {
		if (image_tetes)
			cairo_surface_destroy(image_tetes);
		image_tetes = cairo_image_surface_create(CAIRO_FORMAT_RGB24, lp, hp);
	}
	int e = zmc.scale > 0 ? zmc.scale : 1;
	cairo_t *cr = cairo_create(image_tetes);
	cairo_scale(cr, e, e);
	tetes_dessiner(cr, g, s, &d, tetes_neuves, n_tetes_neuves);
	cairo_destroy(cr);
	cairo_surface_flush(image_tetes);
	image_tetes_revision++;
}

bool zc_grille_changer(struct zc_grille *g, int nouvelles)
{
	if (!g)
		return false;
	nouvelles = nouvelles < ZC_GRILLE_MIN ? ZC_GRILLE_MIN : nouvelles > ZC_GRILLE_MAX ? ZC_GRILLE_MAX : nouvelles;
	if (nouvelles == colonnes(g))
		return false;
	/* l'image n'a de sens que si la grille a déjà été dessinée */
	bool image_faite = courante == g && instantane(g);
	g->colonnes = nouvelles;
	if (image_faite) {
		tetes_neuves_faire(g);
		en_cours = true;
		debut = zmc_now_ms();
		zmc_on_frame(pas_rearrange);
	}
	return true;
}

static void gris(double x, double y, double l, double h, double haut, double bas)
{
	double y0 = y < haut ? haut : y, y1 = y + h > bas ? bas : y + h;
	if (y1 > y0)
		zmc_gpu_rect(x, y0, l, y1 - y0, ((GRIS_ATTENTE >> 16) & 0xff) / 255.0,
			((GRIS_ATTENTE >> 8) & 0xff) / 255.0, (GRIS_ATTENTE & 0xff) / 255.0);
}

void zc_grille_overlay(void)
{
	const struct zc_grille *g = courante;
	const struct zc_sections *s = sections_courantes;
	if (!en_cours || !g || !image)
		return;
	double u = (double)(uint32_t)(zmc_now_ms() - debut) / REARRANGE_MS;
	if (u > 1)
		u = 1;
	double k = 1 - (1 - u) * (1 - u) * (1 - u);
	int e = zmc.scale > 0 ? zmc.scale : 1;
	struct dispo d;
	disposer(g, colonnes(g), s != NULL, &d);
	double haut = grille_haut - zmc.scroll, bas = bas_visible();
	if (haut < 0)
		haut = 0;
	if (bas <= haut)
		return;
	zmc_gpu_rect(0, haut, zmc.width, bas - haut, 0, 0, 0);
	int n0, n1;
	visibles(g, s, &d, zmc.scroll, &n0, &n1);
	int de = n0 < premier ? n0 : premier, a = n1 > dernier ? n1 : dernier;
	for (int i = de; i <= a && i < g->n; i++) {
		double nx = x_de(g, s, &d, i), ny = grille_haut - zmc.scroll + y_de(g, s, &d, i);
		if (i < premier || i > dernier) {
			gris(nx, ny, d.cote, d.cote, haut, bas);
			continue;
		}
		double ox = x_de(g, s, &ancienne, i), oy = grille_haut - ancien_scroll + y_de(g, s, &ancienne, i);
		double x = ox + (nx - ox) * k, y = oy + (ny - oy) * k, c = ancienne.cote + (d.cote - ancienne.cote) * k;
		/* rogné à la bande visible de la grille : la source suit la même part */
		double y0 = y < haut ? haut : y, y1 = y + c > bas ? bas : y + c;
		if (y1 <= y0 || x >= zmc.width || x + c <= 0)
			continue;
		double f = ancienne.cote / c;   /* points de l'image par point affiché */
		const double coins[4][3] = { { x, y0, 0 }, { x + c, y0, 0 }, { x, y1, 0 }, { x + c, y1, 0 } };
		zmc_gpu_quad_region(image, image_revision, ox * e, (oy + (y0 - y) * f) * e,
			ancienne.cote * e, (y1 - y0) * f * e, coins, 1);
	}
	/* les en-têtes, par-dessus : ceux de l'image glissent de leur ancienne
	 * place à la nouvelle (leur hauteur suit) ; ceux qui entrent sont posés */
	for (int i = 0; s && i < n_tetes; i++) {
		double oy = grille_haut - ancien_scroll + y_titre(g, s, &ancienne, tetes[i]);
		double ny = grille_haut - zmc.scroll + y_titre(g, s, &d, tetes[i]);
		double y = oy + (ny - oy) * k, h = ancienne.u + (d.u - ancienne.u) * k;
		double y0 = y < haut ? haut : y, y1 = y + h > bas ? bas : y + h;
		if (y1 <= y0)
			continue;
		double f = ancienne.u / h;
		const double coins[4][3] = { { 0, y0, 0 }, { zmc.width, y0, 0 }, { 0, y1, 0 }, { zmc.width, y1, 0 } };
		zmc_gpu_quad_region(image, image_revision, 0, (oy + (y0 - y) * f) * e, zmc.width * e, (y1 - y0) * f * e, coins, 1);
	}
	for (int i = 0; s && image_tetes && i < n_tetes_neuves; i++) {
		double ny = grille_haut - zmc.scroll + y_titre(g, s, &d, tetes_neuves[i]);
		double y0 = ny < haut ? haut : ny, y1 = ny + d.u > bas ? bas : ny + d.u;
		if (y1 <= y0)
			continue;
		const double coins[4][3] = { { 0, y0, 0 }, { zmc.width, y0, 0 }, { 0, y1, 0 }, { zmc.width, y1, 0 } };
		zmc_gpu_quad_region(image_tetes, image_tetes_revision, 0, y0 * e, zmc.width * e, (y1 - y0) * e, coins, 1);
	}
}
