// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le monogramme (maquette B4 v5, gen6.py : monogramme).
 * Deux ou trois grandes lettres légères posées en bas d'une zone de couleur,
 * qui dépassent à droite ; et la pastille, sa petite forme pour les listes.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZC_MONOGRAMME_H
#define ZC_MONOGRAMME_H

#include <stddef.h>
#include <cairo.h>
#include "zc-couleur.h"

/* Les initiales en majuscules, UTF-8, dans `sortie` (16 octets suffisent).
 * Découpage sur l'espace et le trait d'union ; prénom composé ou deux
 * prénoms : trois lettres ; les particules (de, du, van, von...) sont
 * ignorées. Rend le nombre de lettres (0 : rien à tirer des deux noms). */
int zc_initiales(char *sortie, size_t n, const char *prenom, const char *nom);

/* La grande zone : couleur peinte, lettres rognées au cadre. */
void zc_monogramme(cairo_t *cr, const char *lettres, const struct zc_couleur *c,
		double x, double y, double l, double h);
/* La pastille carrée des listes : couleur et lettres centrées, côté `cote`. */
void zc_pastille(cairo_t *cr, const char *lettres, const struct zc_couleur *c,
		double x, double y, double cote);

#endif
