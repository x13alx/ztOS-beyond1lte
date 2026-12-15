// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/appareil : l'Appareil photo, une page (la visée) et son pied.
 * Proposition du shell 12 (0.6, vague 2, lot 3 ; docs/versions/
 * 06-journal-s12-camera.md), sans maquette : la visée prend tout l'écran
 * (image 4:3 du capteur tournée en 3:4, le téléphone tenu droit) ; en bas,
 * sur noir comme le pied de Windows Phone : la dernière photo à gauche (un
 * toucher l'ouvre dans la Galerie), le déclencheur au milieu, la bascule
 * des deux capteurs arrière à droite (1× le grand-angle principal, par
 * défaut ; 0,5× l'ultra grand-angle).
 * Rien ne tourne quand rien ne bouge : la visée n'avance (minuterie de
 * 100 ms pour la fausse source ; les images de libcamera arriveront par
 * zmc_watch_fd) que tant que l'appli est devant ; elle s'arrête sinon et
 * reprend au dessin suivant.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include "appareil.h"
#include "zc-forme.h"
#include "zc-travail.h"
#include "zc-vignettes.h"

enum { ACT_DECLENCHER = 1, ACT_BASCULER, ACT_GALERIE };

#define PIED_H		112
#define VIGNETTE	56
#define DECL_R		36
#define ECART_LARGE	150	/* tablette et bureau : les boutons autour du déclencheur */

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

static const struct source *src;
static int capteur = CAPTEUR_PRINCIPAL;
static bool ouverte, minuterie, en_attente;
static char derniere[1200];
static int64_t derniere_le;	/* secondes Unix du fichier : périme la vignette */

bool (*appareil_ouvrir)(const char *chemin) = zc_ouvrir;

int appareil_capteur(void) { return capteur; }
const char *appareil_derniere(void) { return derniere; }

static void noter_derniere(const char *chemin) {
	struct stat st;
	snprintf(derniere, sizeof(derniere), "%s", chemin);
	derniere_le = stat(chemin, &st) == 0 ? (int64_t)st.st_mtime : 0;
}

/* la vignette de la dernière photo est arrivée du fil de travail */
static void vignette_prete(const char *chemin) {
	(void)chemin;
	zmc_redraw();
}

void appareil_init(const struct source *s) {
	char chemin[sizeof(derniere)];
	zc_init("appareil");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	/* la dernière photo, même d'une séance d'avant : le cache commun de
	 * vignettes (décodage sur le fil de travail, gardé sur disque) */
	zc_travail_init();
	zc_vignettes_init(VIGNETTE * 4, 4, vignette_prete);
	derniere[0] = 0;
	derniere_le = 0;
	if (photo_derniere(chemin, sizeof(chemin))) noter_derniere(chemin);
	src = s;
	ouverte = src && src->ouvrir(capteur);
}

static void arreter(void) {
	if (minuterie) zmc_every(0, NULL);
	minuterie = false;
}

void appareil_fin(void) {
	arreter();
	zc_vignettes_oublier();
	if (src) src->fermer();
	ouverte = false;
}

/* une image de plus, seulement l'appli devant ; sinon, tout s'arrête */
static void tic(void) {
	if (!zmc.active) {
		arreter();
		en_attente = true;
		return;
	}
	if (ouverte) src->avancer();
	zmc_redraw();
}

static void armer(void) {
	if (!minuterie && ouverte && src->avancer) {
		zmc_every(100, tic);
		minuterie = true;
	}
	en_attente = false;
}

static void arrived(int page) {
	if (page == PAGE_VISEE) armer();
}

/* l'image 4:3 tournée d'un quart de tour, posée dans (x, y, l, h) */
static void visee(cairo_t *cr, cairo_surface_t *im, double x, double y, double l, double h) {
	double iw = cairo_image_surface_get_width(im), ih = cairo_image_surface_get_height(im);
	/* tournée : largeur ih, hauteur iw ; la plus grande taille qui tient */
	double e = fmin(l / ih, h / iw);
	double w = ih * e, hh = iw * e;
	cairo_save(cr);
	cairo_translate(cr, x + (l - w) / 2, y + (h - hh) / 2);
	cairo_rectangle(cr, 0, 0, w, hh);
	cairo_clip(cr);
	cairo_translate(cr, w, 0);
	cairo_rotate(cr, M_PI / 2);
	cairo_scale(cr, e, e);
	cairo_set_source_surface(cr, im, 0, 0);
	cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
	cairo_paint(cr);
	cairo_restore(cr);
}

static double render(cairo_t *cr, int page) {
	(void)page;
	double h = zmc.height - PIED_H - zmc.safe_bottom;
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	if (en_attente) armer();
	cairo_surface_t *im = ouverte ? src->image() : NULL;
	if (im) {
		visee(cr, im, 0, 0, zmc.width, h);
	} else {
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_centred(cr, "no camera", FONT_SEMILIGHT, 20, zmc.width / 2.0, h / 2.0 - 12);
	}
	return h;
}

/* l'image du capteur redressée (debout), comme la visée la montre : ce qui
 * est enregistré */
static cairo_surface_t *redresser(cairo_surface_t *im) {
	int iw = cairo_image_surface_get_width(im), ih = cairo_image_surface_get_height(im);
	cairo_surface_t *d = cairo_image_surface_create(CAIRO_FORMAT_RGB24, ih, iw);
	cairo_t *cr = cairo_create(d);
	cairo_translate(cr, ih, 0);
	cairo_rotate(cr, M_PI / 2);
	cairo_set_source_surface(cr, im, 0, 0);
	cairo_paint(cr);
	cairo_destroy(cr);
	return d;
}

static double footer(cairo_t *cr, int page) {
	(void)page;
	if (!cr) return PIED_H;
	double cy = PIED_H / 2.0, l = zmc.width;
	/* téléphone : aux bords ; tablette et bureau : autour du déclencheur */
	bool large = zc_forme() != ZC_TELEPHONE;
	/* la dernière photo, à gauche (vignette du cache commun, carrée) */
	double vx = large ? l / 2 - ECART_LARGE - VIGNETTE / 2.0 : ZMC_MARGIN + 8, vy = cy - VIGNETTE / 2.0;
	cairo_surface_t *v = derniere[0] ? zc_vignette(derniere, derniere_le) : NULL;
	if (v) {
		double e = (double)VIGNETTE / cairo_image_surface_get_width(v);
		cairo_save(cr);
		cairo_rectangle(cr, vx, vy, VIGNETTE, VIGNETTE);
		cairo_clip(cr);
		cairo_translate(cr, vx, vy);
		cairo_scale(cr, e, e);
		cairo_set_source_surface(cr, v, 0, 0);
		cairo_paint(cr);
		cairo_restore(cr);
		zmc_add_hit(vx, vy, VIGNETTE, VIGNETTE, ACT_GALERIE, 0);
	} else {
		cairo_set_source_rgb(cr, 0.35, 0.35, 0.35);
		cairo_set_line_width(cr, 2);
		cairo_rectangle(cr, vx + 1, vy + 1, VIGNETTE - 2, VIGNETTE - 2);
		cairo_stroke(cr);
	}
	/* le déclencheur : un anneau blanc, l'accent dedans */
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_set_line_width(cr, 4);
	cairo_arc(cr, l / 2, cy, DECL_R, 0, 2 * M_PI);
	cairo_stroke(cr);
	zmc_accent(cr);
	cairo_arc(cr, l / 2, cy, DECL_R - 8, 0, 2 * M_PI);
	cairo_fill(cr);
	zmc_add_hit(l / 2 - DECL_R, cy - DECL_R, 2 * DECL_R, 2 * DECL_R, ACT_DECLENCHER, 0);
	/* la bascule des capteurs, à droite */
	double bx = large ? l / 2 + ECART_LARGE : l - ZMC_MARGIN - 8 - VIGNETTE / 2.0;
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_set_line_width(cr, 2);
	cairo_arc(cr, bx, cy - 8, 22, 0, 2 * M_PI);
	cairo_stroke(cr);
	zmc_text_centred(cr, capteur == CAPTEUR_ULTRA ? "0,5×" : "1×", FONT_SEMIBOLD, 15, bx, cy - 19);
	cairo_set_source_rgb(cr, 0.75, 0.75, 0.75);
	zmc_text_centred(cr, capteur == CAPTEUR_ULTRA ? "ultra-wide" : "wide", FONT_REGULAR, 11, bx, cy + 18);
	zmc_add_hit(bx - VIGNETTE / 2.0, 0, VIGNETTE, PIED_H, ACT_BASCULER, 0);
	return PIED_H;
}

bool appareil_declencher(void) {
	cairo_surface_t *im = ouverte ? src->image() : NULL;
	char chemin[sizeof(derniere)];
	cairo_surface_t *photo = im ? redresser(im) : NULL;
	if (!photo || !photo_enregistrer(photo, chemin, sizeof(chemin))) {
		if (photo) cairo_surface_destroy(photo);
		zmc_haptic("error");
		return false;
	}
	cairo_surface_destroy(photo);
	noter_derniere(chemin);	/* sa vignette viendra du cache commun */
	zmc_haptic("click");
	return true;
}

void appareil_basculer(void) {
	int autre = capteur == CAPTEUR_PRINCIPAL ? CAPTEUR_ULTRA : CAPTEUR_PRINCIPAL;
	if (src && src->ouvrir(autre)) {
		capteur = autre;
		ouverte = true;
	}
}

static void activate(int action, int arg) {
	(void)arg;
	switch (action) {
	case ACT_DECLENCHER: appareil_declencher(); break;
	case ACT_BASCULER: appareil_basculer(); break;
	case ACT_GALERIE:
		if (derniere[0]) appareil_ouvrir(derniere);
		break;
	}
	zmc_redraw();
}

static bool back(void) {
	arreter();
	return false;	/* une seule page : retour = fermer */
}

const struct zmc_app appareil_appli = {
	.app_id = "ztcamera", .title = "Camera", .caps = "CAMERA",
	.render = render, .activate = activate, .back = back, .arrived = arrived,
	.footer = footer, .fixed = true, .safe_area = true,
};
