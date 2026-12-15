// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la mise en page selon la largeur (téléphone,
 * tablette, bureau). Tout part de zmc.width, en points.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Aujourd'hui le shell donne 360 points à tout écran : ces fonctions rendent
 * donc « téléphone » partout, sauf au banc (ZMC_RENDER_WIDTH=600 ou 900).
 */
#ifndef ZC_FORME_H
#define ZC_FORME_H

#include <stdbool.h>

enum zc_forme { ZC_TELEPHONE, ZC_TABLETTE, ZC_BUREAU };
#define ZC_SEUIL_TABLETTE	600.0	/* points */
#define ZC_SEUIL_BUREAU		1000.0

enum zc_forme zc_forme(void);			/* d'après zmc.width */
enum zc_forme zc_forme_pour(double largeur);

/* Liste à gauche, détail à droite. Une colonne au téléphone (deux == faux,
 * x1 = 0, l1 = la largeur) ; deux au-delà, la liste de 320 à 360 points, le
 * détail sur le reste (plafonné à 720 en bureau, centré dans son espace). */
struct zc_colonnes { double x1, l1, x2, l2; bool deux; };
void zc_colonnes(struct zc_colonnes *c);
void zc_colonnes_pour(struct zc_colonnes *c, double largeur);
/* Combien de colonnes de `module` points tiennent dans `largeur` (1 au moins). */
int zc_colonnes_de(double largeur, double module);

#endif
