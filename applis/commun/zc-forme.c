// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la mise en page selon la largeur (zc-forme.h).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Seuils et largeurs : la proposition de l'étude des pièces communes
 * (section h), pas une mesure : moins de 600 points, téléphone ; jusqu'à
 * 1 000, tablette ; au-delà, bureau. Deux colonnes : la liste fait de 320 à
 * 360 points, le détail le reste, plafonné à 720 points en bureau (largeur
 * de lecture) et centré dans son espace.
 */
#include "zc-forme.h"
#include "zrnmetrocore.h"

#include <math.h>

#define LISTE_MIN	320.0
#define LISTE_MAX	360.0
#define LISTE_PART	0.4	/* de la largeur, entre les deux bornes */
#define LECTURE_MAX	720.0

enum zc_forme zc_forme_pour(double largeur) {
	if (largeur < ZC_SEUIL_TABLETTE) return ZC_TELEPHONE;
	if (largeur < ZC_SEUIL_BUREAU) return ZC_TABLETTE;
	return ZC_BUREAU;
}

enum zc_forme zc_forme(void) {
	return zc_forme_pour(zmc.width);
}

void zc_colonnes_pour(struct zc_colonnes *c, double largeur) {
	if (zc_forme_pour(largeur) == ZC_TELEPHONE) {
		/* une colonne : la liste, puis le détail sur sa propre page, chacun
		 * sur toute la largeur */
		*c = (struct zc_colonnes){ 0, largeur, 0, largeur, false };
		return;
	}
	double l1 = fmin(LISTE_MAX, fmax(LISTE_MIN, largeur * LISTE_PART));
	double reste = largeur - l1, l2 = reste;
	if (zc_forme_pour(largeur) == ZC_BUREAU && l2 > LECTURE_MAX) {
		l2 = LECTURE_MAX;
	}
	*c = (struct zc_colonnes){ 0, l1, l1 + (reste - l2) / 2, l2, true };
}

void zc_colonnes(struct zc_colonnes *c) {
	zc_colonnes_pour(c, zmc.width);
}

int zc_colonnes_de(double largeur, double module) {
	if (!(module > 0) || !(largeur > 0)) return 1;
	int n = (int)floor(largeur / module);
	return n < 1 ? 1 : n;
}
