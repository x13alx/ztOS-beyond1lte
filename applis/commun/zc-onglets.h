// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les onglets du bas, à butée (Fichiers, Galerie,
 * Musique). Le pivot du cœur se dessine en haut et tourne en rond ; ceux-ci
 * sont une rangée de titres dans le pied fixe, sans retour du dernier au
 * premier.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZC_ONGLETS_H
#define ZC_ONGLETS_H

#include <cairo.h>

#define ZC_ONGLETS_H_PT	44.0	/* hauteur de la rangée */

/* Les titres (clés de langue) sur une ligne, celui de rang `actif` en blanc,
 * les autres gris ; la ligne glisse pour garder l'actif visible. Un toucher
 * sur un titre donne (action, son rang). Rend la hauteur occupée. */
double zc_onglets(cairo_t *cr, const char *const *titres, int n, int actif,
		double y, int action);
/* Le rang voisin pour un glissement latéral : dir < 0 à gauche, > 0 à
 * droite ; rend `actif` lui-même à la butée. */
int zc_onglet_voisin(int n, int actif, int dir);

#endif
