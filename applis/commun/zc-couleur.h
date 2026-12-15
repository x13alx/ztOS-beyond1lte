// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le moteur de couleur (maquette B4, gen6.py : nuance,
 * couleur_vivante). Une ou deux couleurs vives nuancées, une sombre, en
 * dégradé, et une brillance par-dessus.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Le tirage est reproductible : même graine, même couleur, sur arm64 comme
 * sur x86-64 (générateur à nous, jamais rand()). Décision prise : couleur
 * stable par contact (graine = identifiant ou nom), pas un hasard par appel.
 */
#ifndef ZC_COULEUR_H
#define ZC_COULEUR_H

#include <stdint.h>
#include <cairo.h>

/* Tout ce qu'un tirage décide ; rien de caché. */
struct zc_couleur {
	uint32_t arret[3];	/* 0xRRGGBB, dans l'ordre du dégradé */
	int n;			/* 2 ou 3 arrêts */
	double angle;		/* du dégradé, en degrés (110 à 170) */
	double milieu;		/* place de l'arrêt central, 0..1 (0,40 à 0,58) */
	double bx, by;		/* centre de la brillance, 0..1 du cadre */
};

/* Le générateur commun (splitmix64) : l'état avance à chaque appel. */
uint64_t zc_alea(uint64_t *etat);
double zc_alea_entre(uint64_t *etat, double a, double b);	/* dans [a, b[ */

uint64_t zc_graine_texte(const char *s);	/* FNV-1a 64 ; NULL ou "" : une graine fixe */
uint64_t zc_graine_hasard(void);		/* du noyau (getrandom) : un vrai hasard */

void zc_couleur_tirer(struct zc_couleur *c, uint64_t graine);
/* Le dégradé puis la brillance, dans le rectangle x, y, l, h. */
void zc_couleur_peindre(cairo_t *cr, const struct zc_couleur *c,
		double x, double y, double l, double h);
/* La couleur vive dominante du tirage, pour un trait ou un texte assorti. */
uint32_t zc_couleur_vive(const struct zc_couleur *c);

#endif
