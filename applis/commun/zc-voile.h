// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le dégradé gris chaud du haut de la visionneuse
 * (maquette « B10 gris », gen6.py : .vhead) et le bandeau des albums.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZC_VOILE_H
#define ZC_VOILE_H

#include <cairo.h>

#define ZC_GRIS_CHAUD	0x2A2623	/* retenu par x13alx */

/* De y = 0 à h, sur la largeur l : opacité 0,94 en haut, 0,72 à 45 %, 0 en bas. */
void zc_voile_haut(cairo_t *cr, double l, double h);
/* Le même dans une surface ARGB32 à elle (l × h points à `echelle` pixels par
 * point), pour le coller au GPU sur une photo depuis .overlay (zmc_gpu_quad).
 * À détruire par cairo_surface_destroy. */
cairo_surface_t *zc_voile_surface(double l, double h, int echelle);
/* Le bandeau des albums : noir à 40 %. */
void zc_bandeau(cairo_t *cr, double x, double y, double l, double h);

#endif
