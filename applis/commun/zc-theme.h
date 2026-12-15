// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le thème des pièces communes, sombre ou clair, comme
 * Windows Phone. En-tête du shell 6 (suite 1, planche « clair et sombre »
 * demandée pour x13alx).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Le système n'a aujourd'hui que le sombre : le clair ne s'active que par une
 * ligne « theme = light » dans ~/.config/ztmetro/config (que les Paramètres
 * n'écrivent pas encore), ou par zc_theme_poser (essais, planches). Les
 * pièces dont les couleurs sont le sujet (moteur de couleur, monogramme,
 * icônes des types, voile) ne changent pas ; les autres prennent leurs
 * couleurs d'encre et de fond ici.
 */
#ifndef ZC_THEME_H
#define ZC_THEME_H

#include <stdbool.h>
#include <stdint.h>

struct zc_palette {
	uint32_t fond;		/* la page : noir, ou blanc */
	uint32_t encre;		/* texte, traits, pictogrammes : blanc, ou noir */
	uint32_t secondaire;	/* texte gris */
	uint32_t panneau;	/* menu « ... », touches du pavé */
	uint32_t bord;		/* bords des cases et des cases à cocher */
	uint32_t vide;		/* astérisque vide du pavé */
};

bool zc_theme_clair(void);			/* lu une fois, puis gardé */
const struct zc_palette *zc_palette(void);
void zc_theme_relire(void);			/* après un changement de réglage */
void zc_theme_poser(bool clair);		/* essais et planches */

#endif
