// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/appareil : une fausse source d'images, pour essayer l'appli
 * sans capteur. Une scène dessinée par cairo (ciel, soleil, collines, une
 * maison), à la taille d'une image de l'ISP logiciel réduite (4:3), qui bouge
 * un peu à chaque image (le soleil) ; l'ultra grand-angle voit la même scène
 * de plus loin. Comme un vrai capteur du téléphone (monté couché), l'image
 * sort couchée : la scène debout, tournée d'un quart de tour à gauche ; la
 * visée la redresse. Toujours la même suite d'images : les rendus des tests sont
 * stables.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include "appareil.h"

#define FL 1024		/* largeur de l'image (4:3) */
#define FH 768

static cairo_surface_t *surf;
static int capteur = -1, rang;

static void dessiner(void) {
	cairo_t *cr = cairo_create(surf);
	/* la scène debout, W x H, couchée dans l'image (quart de tour à gauche) */
	const double W = FH, H = FL;
	cairo_translate(cr, 0, FH);
	cairo_rotate(cr, -M_PI / 2);
	/* l'ultra grand-angle : la scène vue de deux fois plus loin, centrée */
	double z = capteur == CAPTEUR_ULTRA ? 0.55 : 1.0;
	cairo_pattern_t *ciel = cairo_pattern_create_linear(0, 0, 0, H);
	cairo_pattern_add_color_stop_rgb(ciel, 0, 0.16, 0.38, 0.72);
	cairo_pattern_add_color_stop_rgb(ciel, 0.6, 0.62, 0.78, 0.92);
	cairo_set_source(cr, ciel);
	cairo_rectangle(cr, 0, 0, W, H);
	cairo_fill(cr);
	cairo_pattern_destroy(ciel);
	cairo_translate(cr, W / 2, H / 2);
	cairo_scale(cr, z, z);
	cairo_translate(cr, -W / 2, -H / 2);
	/* le soleil avance d'une image à l'autre */
	double sx = 120 + (rang % 120) * 4;
	cairo_set_source_rgb(cr, 1.0, 0.86, 0.35);
	cairo_arc(cr, sx, 200, 58, 0, 2 * M_PI);
	cairo_fill(cr);
	/* le sol jusqu'au bas, même vu de loin (ultra grand-angle) */
	cairo_set_source_rgb(cr, 0.20, 0.42, 0.18);
	cairo_rectangle(cr, -W, 760, 3 * W, 2 * H);
	cairo_fill(cr);
	/* deux collines */
	cairo_set_source_rgb(cr, 0.27, 0.52, 0.22);
	cairo_move_to(cr, -W, H);
	cairo_curve_to(cr, 0, 560, 300, 580, 500, 680);
	cairo_curve_to(cr, 650, 760, 1000, 620, 2 * W, H);
	cairo_close_path(cr);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 0.20, 0.42, 0.18);
	cairo_move_to(cr, -W, H);
	cairo_curve_to(cr, 150, 800, 450, 760, 2 * W, 2 * H);
	cairo_close_path(cr);
	cairo_fill(cr);
	/* une maison : mur, toit, porte */
	cairo_set_source_rgb(cr, 0.93, 0.90, 0.84);
	cairo_rectangle(cr, 300, 600, 200, 150);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 0.70, 0.22, 0.18);
	cairo_move_to(cr, 280, 610);
	cairo_line_to(cr, 400, 520);
	cairo_line_to(cr, 520, 610);
	cairo_close_path(cr);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 0.35, 0.24, 0.16);
	cairo_rectangle(cr, 380, 670, 40, 80);
	cairo_fill(cr);
	cairo_destroy(cr);
	cairo_surface_mark_dirty(surf);
}

static bool ouvrir(int c) {
	if (c < 0 || c >= N_CAPTEURS) return false;
	if (!surf) {
		surf = cairo_image_surface_create(CAIRO_FORMAT_RGB24, FL, FH);
		if (cairo_surface_status(surf) != CAIRO_STATUS_SUCCESS) {
			cairo_surface_destroy(surf);
			surf = NULL;
			return false;
		}
	}
	capteur = c;
	dessiner();
	return true;
}

static cairo_surface_t *image(void) {
	return capteur < 0 ? NULL : surf;
}

static void avancer(void) {
	if (capteur < 0) return;
	rang++;
	dessiner();
}

static void fermer(void) {
	if (surf) cairo_surface_destroy(surf);
	surf = NULL;
	capteur = -1;
}

const struct source source_fausse = {
	.nom = "fausse", .ouvrir = ouvrir, .image = image, .avancer = avancer, .fermer = fermer,
};
