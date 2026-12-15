// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le thème des pièces communes (voir zc-theme.h).
 * Sombre : les valeurs des maquettes v6. Clair : celles du thème clair de
 * Windows Phone (fond blanc, encre noire, panneau gris très clair).
 * Ni le cœur ni cairo : un démon peut s'y lier.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "zc-theme.h"

static const struct zc_palette sombre = {
	.fond = 0x000000, .encre = 0xffffff, .secondaire = 0x999999,
	.panneau = 0x1f1f1f, .bord = 0x888888, .vide = 0x4a4a4a,
};
static const struct zc_palette clair = {
	.fond = 0xffffff, .encre = 0x000000, .secondaire = 0x666666,
	.panneau = 0xe6e6e6, .bord = 0x888888, .vide = 0xbdbdbd,
};

static int etat = -1;           /* -1 : pas encore lu */

static bool lire(void)
{
	char chemin[512], ligne[256], valeur[32];
	const char *maison = getenv("HOME");
	snprintf(chemin, sizeof(chemin), "%s/.config/ztmetro/config", maison ? maison : "");
	FILE *f = fopen(chemin, "r");
	bool oui = false;
	while (f && fgets(ligne, sizeof(ligne), f))
		if (sscanf(ligne, " theme = %31s", valeur) == 1)
			oui = strcmp(valeur, "light") == 0;
	if (f)
		fclose(f);
	return oui;
}

bool zc_theme_clair(void)
{
	if (etat < 0)
		etat = lire();
	return etat == 1;
}

const struct zc_palette *zc_palette(void)
{
	return zc_theme_clair() ? &clair : &sombre;
}

void zc_theme_relire(void)
{
	etat = lire();
}

void zc_theme_poser(bool oui)
{
	etat = oui;
}
