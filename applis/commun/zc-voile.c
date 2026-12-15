// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le dégradé gris chaud du haut de la visionneuse et
 * le bandeau des albums (voir zc-voile.h ; maquette « B10 gris », gen6.py :
 * .vhead, .band).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stddef.h>
#include "zc-voile.h"

#define GRIS_R ((ZC_GRIS_CHAUD >> 16) & 0xff) / 255.0
#define GRIS_V ((ZC_GRIS_CHAUD >> 8) & 0xff) / 255.0
#define GRIS_B (ZC_GRIS_CHAUD & 0xff) / 255.0

void zc_voile_haut(cairo_t *cr, double l, double h)
{
	if (l <= 0 || h <= 0)
		return;
	cairo_pattern_t *p = cairo_pattern_create_linear(0, 0, 0, h);
	cairo_pattern_add_color_stop_rgba(p, 0, GRIS_R, GRIS_V, GRIS_B, 0.94);
	cairo_pattern_add_color_stop_rgba(p, 0.45, GRIS_R, GRIS_V, GRIS_B, 0.72);
	cairo_pattern_add_color_stop_rgba(p, 1, GRIS_R, GRIS_V, GRIS_B, 0);
	cairo_save(cr);
	cairo_new_path(cr);
	cairo_rectangle(cr, 0, 0, l, h);
	cairo_set_source(cr, p);
	cairo_fill(cr);
	cairo_restore(cr);
	cairo_pattern_destroy(p);
}

cairo_surface_t *zc_voile_surface(double l, double h, int echelle)
{
	if (l <= 0 || h <= 0)
		return NULL;
	if (echelle < 1)
		echelle = 1;
	int lp = (int)ceil(l * echelle), hp = (int)ceil(h * echelle);
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, lp, hp);
	if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(s);
		return NULL;
	}
	cairo_t *cr = cairo_create(s);
	cairo_scale(cr, echelle, echelle);
	zc_voile_haut(cr, l, h);
	cairo_destroy(cr);
	cairo_surface_flush(s);
	return s;
}

void zc_bandeau(cairo_t *cr, double x, double y, double l, double h)
{
	if (l <= 0 || h <= 0)
		return;
	cairo_save(cr);
	cairo_new_path(cr);
	cairo_rectangle(cr, x, y, l, h);
	cairo_set_source_rgba(cr, 0, 0, 0, 0.4);
	cairo_fill(cr);
	cairo_restore(cr);
}
