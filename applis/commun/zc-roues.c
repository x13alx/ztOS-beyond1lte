// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le sélecteur d'heure et de durée à roues (voir
 * zc-roues.h).
 * Au repos, la page est un dessin cairo ordinaire. Dès qu'un doigt tient
 * une colonne, et tant qu'elle glisse, la page n'est plus redessinée : les
 * colonnes sont recomposées par le GPU dans .overlay (rectangles pleins pour
 * les cases, et chiffres collés depuis un petit atlas), puis la page est
 * redessinée une fois, à l'arrêt. L'atlas est opaque (chiffres sur l'accent,
 * chiffres gris sur le noir) : aucun mélange alpha n'est demandé au GPU.
 * Chiffres posés un par un, à leur avance, au repos comme en mouvement :
 * les deux dessins se superposent exactement.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <pango/pangocairo.h>
#include "zrnmetrocore.h"
#include "zc-cercles.h"
#include "zc-roues.h"
#include "zc-theme.h"

#define ECART_COL       10.0    /* entre deux colonnes */
#define ECART_CASE      8.0     /* entre deux cases d'une colonne */
#define COTE_MAX        104.0
#define CHIFFRE_PART    0.42    /* corps des chiffres / côté */
#define MARGE_PART      0.09    /* retrait des chiffres dans la case */
#define BORD            2.0
#define GRIS_TEXTE      0x8a8a8a        /* lisible sur les deux fonds */
#define TAPE_MS         250
#define ARRET_MS        200
#define SEUIL_GLISSE    6.0
#define LANCER_S        0.3     /* un lancer avance de vitesse × 0,3 s */
#define LANCER_MAX      25.0

static struct zc_roues *anime;

/* ---- valeurs ---- */

static int modulo(long long a, int n)
{
	long long m = a % n;
	return (int)(m < 0 ? m + n : m);
}

static int rang_de(const struct zc_roue *c, double p)
{
	long long j = llround(p);
	if (c->boucle)
		return modulo(j, c->n);
	return j < 0 ? 0 : j >= c->n ? c->n - 1 : (int)j;
}

static bool douze_heures(const struct zc_roues *r)
{
	return r->du_jour && !zt_clock24();
}

void zc_roue_texte(const struct zc_roues *r, int col, int i, char *sortie, int n)
{
	if (!r || col < 0 || col >= r->n || n <= 0)
		return;
	const struct zc_roue *c = &r->roue[col];
	i = modulo(i, c->n);
	if (c->sorte == 3) {
		struct tm tm = { .tm_hour = i ? 12 : 0 };
		const char *a = zt_ampm_of(&tm);
		snprintf(sortie, (size_t)n, "%s", a && a[0] ? a : (i ? "PM" : "AM"));
	} else if (c->sorte == 0 && douze_heures(r)) {
		snprintf(sortie, (size_t)n, "%d", i ? i : 12);
	} else {
		snprintf(sortie, (size_t)n, "%02d", i);
	}
}

void zc_roues_ouvrir(struct zc_roues *r, int secondes)
{
	if (!r)
		return;
	zt_lang_reload();               /* la règle 12/24 h a pu changer */
	if (anime == r)
		zc_roues_fermer(r);
	if (secondes < 0)
		secondes = 0;
	int h = secondes / 3600, m = secondes / 60 % 60, s = secondes % 60;
	memset(r->roue, 0, sizeof(r->roue));
	r->n = 0;
	r->doigt = -1;
	bool douze = douze_heures(r);
	if (r->du_jour)
		h %= 24;
	if (r->colonnes & ZC_ROUE_H) {
		int max = r->heures_max > 0 ? r->heures_max : 23;
		int n = r->du_jour ? (douze ? 12 : 24) : max + 1;
		r->roue[r->n++] = (struct zc_roue){ .sorte = 0, .n = n, .boucle = true,
			.p = douze ? h % 12 : (h > max && !r->du_jour ? max : h) };
	}
	if (r->colonnes & ZC_ROUE_M)
		r->roue[r->n++] = (struct zc_roue){ .sorte = 1, .n = 60, .boucle = true, .p = m };
	if (r->colonnes & ZC_ROUE_S)
		r->roue[r->n++] = (struct zc_roue){ .sorte = 2, .n = 60, .boucle = true, .p = s };
	if (douze && (r->colonnes & ZC_ROUE_H))
		r->roue[r->n++] = (struct zc_roue){ .sorte = 3, .n = 2, .boucle = false, .p = h >= 12 };
}

double zc_roue_position(const struct zc_roue *c, uint32_t ms)
{
	if (!c->duree)
		return c->p;
	double u = (double)(uint32_t)(ms - c->debut) / c->duree;
	if (u >= 1)
		return c->vers;
	double e = 1 - (1 - u) * (1 - u) * (1 - u);    /* sortie douce */
	return c->de + (c->vers - c->de) * e;
}

int zc_roues_valeur(const struct zc_roues *r)
{
	if (!r)
		return 0;
	int h = 0, m = 0, s = 0, pm = 0;
	uint32_t ms = zmc_now_ms();
	for (int k = 0; k < r->n; k++) {
		const struct zc_roue *c = &r->roue[k];
		int v = rang_de(c, c->duree ? c->vers : (r->doigt >= 0 && r->doigt_roue == k ? zc_roue_position(c, ms) : c->p));
		switch (c->sorte) {
		case 0: h = v; break;
		case 1: m = v; break;
		case 2: s = v; break;
		case 3: pm = v; break;
		}
	}
	if (douze_heures(r) && (r->colonnes & ZC_ROUE_H))
		h = h % 12 + 12 * pm;
	return h * 3600 + m * 60 + s;
}

/* ---- dessin ---- */

static void couleur(cairo_t *cr, uint32_t rgb)
{
	cairo_set_source_rgb(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0);
}

static uint32_t accent(void)
{
	return zmc.accent ? zmc.accent : 0x0050EF;
}

/* le bord des cases non choisies : discret sur le fond du thème */
static uint32_t gris_bord(void)
{
	return zc_theme_clair() ? 0xcccccc : 0x3a3a3a;
}

/* Les morceaux d'un texte de case : chaque chiffre seul, ou le mot entier
 * (AM, PM). Rend leur nombre. */
static int morceaux(const char *t, char m[][8], int max)
{
	int n = 0;
	bool chiffres = true;
	for (const char *p = t; *p; p++)
		chiffres &= *p >= '0' && *p <= '9';
	if (!chiffres) {
		snprintf(m[0], 8, "%s", t);
		return 1;
	}
	for (; *t && n < max; t++, n++) {
		m[n][0] = *t;
		m[n][1] = '\0';
	}
	return n;
}

static PangoLayout *mise_en_page(cairo_t *cr, const char *t, double corps)
{
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(FONT_LIGHT);
	pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, t, -1);
	return pl;
}

/* hauteur d'une ligne de chiffres, pour placer le texte en bas de la case */
static double ligne_h(double corps)
{
	static double dernier_corps = -1, dernier_h;   /* appelée par case, à chaque image */
	if (corps == dernier_corps)
		return dernier_h;
	dernier_corps = corps;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
	cairo_t *cr = cairo_create(s);
	PangoLayout *pl = mise_en_page(cr, "0", corps);
	int l, h;
	pango_layout_get_size(pl, &l, &h);
	g_object_unref(pl);
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	dernier_h = h / (double)PANGO_SCALE;
	return dernier_h;
}

static void case_cairo(cairo_t *cr, const struct zc_roues *r, int col, long long j, double x, double y, bool choisie)
{
	double cote = r->cote;
	char t[16], m[4][8];
	if (choisie) {
		couleur(cr, accent());
		cairo_rectangle(cr, x, y, cote, cote);
		cairo_fill(cr);
	} else {
		couleur(cr, gris_bord());
		cairo_set_line_width(cr, BORD);
		cairo_rectangle(cr, x + BORD / 2, y + BORD / 2, cote - BORD, cote - BORD);
		cairo_stroke(cr);
	}
	zc_roue_texte(r, col, (int)modulo(j, r->roue[col].n), t, sizeof(t));
	double corps = cote * CHIFFRE_PART, tx = x + cote * MARGE_PART;
	double ty = y + cote - cote * MARGE_PART - ligne_h(corps) * 0.92;
	couleur(cr, choisie ? 0xffffff : GRIS_TEXTE);
	int n = morceaux(t, m, 4);
	for (int k = 0; k < n; k++) {
		PangoLayout *pl = mise_en_page(cr, m[k], corps);
		int l, h;
		pango_layout_get_size(pl, &l, &h);
		cairo_move_to(cr, tx, ty);
		pango_cairo_show_layout(cr, pl);
		tx += l / (double)PANGO_SCALE;
		g_object_unref(pl);
	}
}

static void geometrie(struct zc_roues *r)
{
	double l = zmc.width - 2 * ZMC_MARGIN;
	int n = r->n > 0 ? r->n : 1;
	r->cote = (l - (n - 1) * ECART_COL) / n;
	if (r->cote > COTE_MAX)
		r->cote = COTE_MAX;
	r->pas = r->cote + ECART_CASE;
	r->haut = r->du_jour ? 64 : 84;
	r->bas = zmc.height - zmc.safe_bottom - ZC_RANGEE_H - 20;
	r->centre = (r->haut + r->bas) / 2;
	for (int k = 0; k < r->n; k++)
		r->roue[k].x = ZMC_MARGIN + k * (r->cote + ECART_COL);
}

static const char *const legendes[4] = { "hours", "minutes", "seconds", "" };

double zc_roues_dessiner(cairo_t *cr, struct zc_roues *r)
{
	if (!r)
		return zmc.height;
	geometrie(r);
	uint32_t ms = zmc_now_ms();

	couleur(cr, zc_palette()->fond);        /* la page entière est à la pièce */
	cairo_paint(cr);
	/* le titre, en petites capitales */
	if (r->titre) {
		char *maj = g_utf8_strup(ZT_(r->titre), -1);
		couleur(cr, zc_palette()->encre);
		zmc_text_raw(cr, maj, FONT_SEMIBOLD, 15, ZMC_MARGIN, 22, 0);
		g_free(maj);
	}
	for (int k = 0; k < r->n; k++) {
		struct zc_roue *c = &r->roue[k];
		if (!r->du_jour && c->sorte < 3) {
			couleur(cr, zc_palette()->secondaire);
			zmc_text(cr, legendes[c->sorte], FONT_REGULAR, 13, c->x, r->haut - 26, 0);
		}
		cairo_save(cr);
		cairo_rectangle(cr, c->x - BORD, r->haut, r->cote + 2 * BORD, r->bas - r->haut);
		cairo_clip(cr);
		double p = r->doigt >= 0 && r->doigt_roue == k ? c->p : zc_roue_position(c, ms);
		long long choisie = llround(p);
		int demi = (int)ceil((r->bas - r->haut) / 2 / r->pas) + 1;
		for (long long j = choisie - demi; j <= choisie + demi; j++) {
			if (!c->boucle && (j < 0 || j >= c->n))
				continue;
			double y = r->centre - r->cote / 2 + (j - p) * r->pas;
			case_cairo(cr, r, k, j, c->x, y, j == choisie);
		}
		cairo_restore(cr);
	}
	struct zc_cercle boutons[2] = {
		{ "valider", "done", r->action_valider, 0 },
		{ "annuler", "cancel", r->action_annuler, 0 },
	};
	zc_cercles(cr, boutons, 2, zmc.width - ZMC_MARGIN, r->bas + 20);
	return zmc.height;
}

/* ---- l'atlas des chiffres, pour le GPU ---- */

#define N_GLYPHES 12            /* 0 à 9, AM, PM */
static cairo_surface_t *atlas;
static unsigned atlas_revision;
static double atlas_corps, atlas_h;     /* points */
static int atlas_echelle;
static uint32_t atlas_accent, atlas_fond;
static char atlas_mots[2][8];
static double glyphe_x[N_GLYPHES], glyphe_l[N_GLYPHES];   /* points, dans une rangée */

static int glyphe_de(const char *m)
{
	if (m[0] >= '0' && m[0] <= '9' && !m[1])
		return m[0] - '0';
	return strcmp(m, atlas_mots[1]) == 0 ? 11 : 10;
}

static bool atlas_pret(const struct zc_roues *r)
{
	int e = zmc.scale > 0 ? zmc.scale : 1;
	double corps = r->cote * CHIFFRE_PART;
	char mots[2][8];
	for (int i = 0; i < 2; i++) {
		struct tm tm = { .tm_hour = i * 12 };
		const char *a = zt_ampm_of(&tm);
		snprintf(mots[i], 8, "%s", a && a[0] ? a : (i ? "PM" : "AM"));
	}
	if (atlas && atlas_echelle == e && atlas_corps == corps && atlas_accent == accent() &&
	    atlas_fond == zc_palette()->fond &&
	    !strcmp(mots[0], atlas_mots[0]) && !strcmp(mots[1], atlas_mots[1]))
		return true;
	/* gardée pour la vie du programme une fois faite : le GPU reconnaît une
	 * texture à son adresse ; elle n'est refaite que si quelque chose change */
	if (atlas)
		cairo_surface_destroy(atlas);
	memcpy(atlas_mots, mots, sizeof(mots));
	atlas_corps = corps;
	atlas_h = ceil(ligne_h(corps)) + 2;
	atlas_echelle = e;
	atlas_accent = accent();
	atlas_fond = zc_palette()->fond;
	/* mesurer, puis poser côte à côte, deux rangées : sur l'accent, sur le fond */
	cairo_surface_t *m = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
	cairo_t *mc = cairo_create(m);
	double x = 0;
	for (int g = 0; g < N_GLYPHES; g++) {
		char t[8];
		if (g < 10)
			snprintf(t, sizeof(t), "%d", g);
		else
			snprintf(t, sizeof(t), "%s", atlas_mots[g - 10]);
		PangoLayout *pl = mise_en_page(mc, t, corps);
		int l, h;
		pango_layout_get_size(pl, &l, &h);
		g_object_unref(pl);
		glyphe_x[g] = x;
		glyphe_l[g] = l / (double)PANGO_SCALE;
		x += ceil(glyphe_l[g]) + 2;
	}
	cairo_destroy(mc);
	cairo_surface_destroy(m);
	atlas = cairo_image_surface_create(CAIRO_FORMAT_RGB24, (int)ceil(x * e), (int)ceil(2 * atlas_h * e));
	if (cairo_surface_status(atlas) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(atlas);
		atlas = NULL;
		return false;
	}
	cairo_t *cr = cairo_create(atlas);
	cairo_scale(cr, e, e);
	couleur(cr, accent());
	cairo_rectangle(cr, 0, 0, x, atlas_h);
	cairo_fill(cr);
	couleur(cr, atlas_fond);
	cairo_rectangle(cr, 0, atlas_h, x, atlas_h);
	cairo_fill(cr);
	for (int rangee = 0; rangee < 2; rangee++)
		for (int g = 0; g < N_GLYPHES; g++) {
			char t[8];
			if (g < 10)
				snprintf(t, sizeof(t), "%d", g);
			else
				snprintf(t, sizeof(t), "%s", atlas_mots[g - 10]);
			PangoLayout *pl = mise_en_page(cr, t, corps);
			couleur(cr, rangee ? GRIS_TEXTE : 0xffffff);
			cairo_move_to(cr, glyphe_x[g], rangee * atlas_h);
			pango_cairo_show_layout(cr, pl);
			g_object_unref(pl);
		}
	cairo_destroy(cr);
	cairo_surface_flush(atlas);
	atlas_revision++;
	return true;
}

/* un rectangle plein, rogné à la bande [haut, bas] */
static void rect(const struct zc_roues *r, double x, double y, double l, double h, uint32_t rgb)
{
	double y0 = y < r->haut ? r->haut : y, y1 = y + h > r->bas ? r->bas : y + h;
	if (y1 <= y0 || l <= 0)
		return;
	zmc_gpu_rect(x, y0, l, y1 - y0, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0);
}

/* un glyphe de l'atlas, rogné à la bande */
static void glyphe(const struct zc_roues *r, int g, int rangee, double x, double y)
{
	double l = glyphe_l[g], h = atlas_h, e = atlas_echelle;
	double y0 = y < r->haut ? r->haut : y, y1 = y + h > r->bas ? r->bas : y + h;
	if (y1 <= y0)
		return;
	double sx = glyphe_x[g] * e, sy = (rangee * atlas_h + (y0 - y)) * e;
	const double coins[4][3] = { { x, y0, 0 }, { x + l, y0, 0 }, { x, y1, 0 }, { x + l, y1, 0 } };
	zmc_gpu_quad_region(atlas, atlas_revision, sx, sy, l * e, (y1 - y0) * e, coins, 1);
}

static void case_gpu(const struct zc_roues *r, int col, long long j, double x, double y, bool choisie)
{
	double cote = r->cote;
	char t[16], m[4][8];
	if (choisie) {
		rect(r, x, y, cote, cote, accent());
	} else {
		uint32_t b = gris_bord();
		rect(r, x, y, cote, BORD, b);
		rect(r, x, y + cote - BORD, cote, BORD, b);
		rect(r, x, y, BORD, cote, b);
		rect(r, x + cote - BORD, y, BORD, cote, b);
	}
	zc_roue_texte(r, col, (int)modulo(j, r->roue[col].n), t, sizeof(t));
	double corps = cote * CHIFFRE_PART, tx = x + cote * MARGE_PART;
	double ty = y + cote - cote * MARGE_PART - ligne_h(corps) * 0.92;
	int n = morceaux(t, m, 4);
	for (int k = 0; k < n; k++) {
		int g = glyphe_de(m[k]);
		glyphe(r, g, choisie ? 0 : 1, tx, ty);
		tx += glyphe_l[g];
	}
}

static bool en_mouvement(const struct zc_roues *r)
{
	if (r->doigt >= 0)
		return true;
	for (int k = 0; k < r->n; k++)
		if (r->roue[k].duree)
			return true;
	return false;
}

void zc_roues_overlay(struct zc_roues *r)
{
	if (!r || !en_mouvement(r) || r->cote <= 0 || !atlas_pret(r))
		return;
	uint32_t ms = zmc_now_ms();
	for (int k = 0; k < r->n; k++) {
		const struct zc_roue *c = &r->roue[k];
		rect(r, c->x - BORD, r->haut, r->cote + 2 * BORD, r->bas - r->haut, zc_palette()->fond);
		double p = r->doigt >= 0 && r->doigt_roue == k ? c->p : zc_roue_position(c, ms);
		long long choisie = llround(p);
		int demi = (int)ceil((r->bas - r->haut) / 2 / r->pas) + 1;
		for (long long j = choisie - demi; j <= choisie + demi; j++) {
			if (!c->boucle && (j < 0 || j >= c->n))
				continue;
			case_gpu(r, k, j, c->x, r->centre - r->cote / 2 + (j - p) * r->pas, j == choisie);
		}
	}
}

/* ---- mouvement ---- */

static void pas_image(void)
{
	struct zc_roues *r = anime;
	if (!r) {
		zmc_on_frame(NULL);
		return;
	}
	uint32_t ms = zmc_now_ms();
	for (int k = 0; k < r->n; k++) {
		struct zc_roue *c = &r->roue[k];
		if (c->duree && (uint32_t)(ms - c->debut) >= c->duree) {
			c->p = c->boucle ? modulo(llround(c->vers), c->n) : c->vers;
			c->duree = 0;
		}
	}
	if (en_mouvement(r))
		return;
	anime = NULL;
	zmc_on_frame(NULL);             /* au repos : plus aucune image demandée */
	zmc_redraw();                   /* la page prend l'état final */
}

static void glisser(struct zc_roues *r, struct zc_roue *c, double vers, uint32_t duree)
{
	uint32_t ms = zmc_now_ms();
	c->de = c->duree ? zc_roue_position(c, ms) : c->p;
	if (!c->boucle)
		vers = vers < 0 ? 0 : vers > c->n - 1 ? c->n - 1 : vers;
	c->vers = vers;
	c->p = vers;
	c->debut = ms;
	c->duree = duree ? duree : 1;
	anime = r;
	zmc_on_frame(pas_image);
}

bool zc_roues_toucher(struct zc_roues *r, int phase, int id, double x, double y, uint32_t t)
{
	if (!r)
		return false;
	if (phase == 0) {
		if (r->doigt >= 0 || r->cote <= 0 || y < r->haut || y >= r->bas)
			return false;
		for (int k = 0; k < r->n; k++) {
			struct zc_roue *c = &r->roue[k];
			if (x < c->x || x >= c->x + r->cote)
				continue;
			uint32_t ms = zmc_now_ms();
			c->p = zc_roue_position(c, ms);     /* un doigt arrête la colonne */
			c->duree = 0;
			r->doigt = id;
			r->doigt_roue = k;
			r->doigt_y0 = r->doigt_y = y;
			r->doigt_p0 = c->p;
			r->doigt_t0 = r->doigt_t = t;
			r->vitesse = 0;
			r->doigt_bouge = false;
			anime = r;
			zmc_on_frame(pas_image);
			return true;
		}
		return false;
	}
	if (id != r->doigt && phase != 3)
		return false;
	if (r->doigt < 0)
		return false;
	struct zc_roue *c = &r->roue[r->doigt_roue];
	if (phase == 1) {
		double dy = y - r->doigt_y0;
		if (fabs(dy) > SEUIL_GLISSE)
			r->doigt_bouge = true;
		double p = r->doigt_p0 - dy / r->pas;
		if (!c->boucle) {               /* au-delà des bouts : résistance */
			if (p < 0)
				p /= 3;
			else if (p > c->n - 1)
				p = c->n - 1 + (p - (c->n - 1)) / 3;
		}
		c->p = p;
		uint32_t dt = t - r->doigt_t;
		if (dt > 0) {
			double v = -(y - r->doigt_y) / r->pas / (dt / 1000.0);
			r->vitesse = 0.6 * v + 0.4 * r->vitesse;
		}
		r->doigt_y = y;
		r->doigt_t = t;
		return true;
	}
	r->doigt = -1;
	if (phase == 2 && !r->doigt_bouge) {
		/* un toucher : la case touchée vient au centre */
		double cible = llround(c->p + (r->doigt_y0 - r->centre) / r->pas);
		glisser(r, c, cible, TAPE_MS);
	} else if (phase == 2) {
		/* un lancer : la colonne file puis se pose sur une case */
		double v = (uint32_t)(t - r->doigt_t) > 80 ? 0 : r->vitesse;
		double avance = v * LANCER_S;
		if (avance > LANCER_MAX)
			avance = LANCER_MAX;
		if (avance < -LANCER_MAX)
			avance = -LANCER_MAX;
		double cible = llround(c->p + avance);
		double d = fabs(cible - c->p);
		glisser(r, c, cible, 220 + (uint32_t)(d * 35 > 500 ? 500 : d * 35));
	} else {
		glisser(r, c, llround(c->p), ARRET_MS);   /* annulé : la case la plus proche */
	}
	return true;
}

void zc_roues_fermer(struct zc_roues *r)
{
	if (!r)
		return;
	for (int k = 0; k < r->n; k++) {
		struct zc_roue *c = &r->roue[k];
		if (c->duree)
			c->p = c->boucle ? modulo(llround(c->vers), c->n) : c->vers;
		else
			c->p = c->boucle ? modulo(llround(c->p), c->n) : llround(c->p);
		c->duree = 0;
	}
	r->doigt = -1;
	if (anime == r) {
		anime = NULL;
		zmc_on_frame(NULL);
	}
}
