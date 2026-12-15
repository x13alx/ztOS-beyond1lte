// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les onglets du bas, à butée (zc-onglets.h).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Maquette B18 (gen6.py, .tbar) : une rangée de 26 px dans un téléphone de
 * 228 px (× 1,58 : 41 points ; ZC_ONGLETS_H_PT 44 garde la zone de toucher
 * pleine), fond #1a1a1a, titres de 11 px (17 points) espacés de 12 px (19
 * points), marge de 12 px ; l'actif en blanc, les autres #777. Quand ils ne
 * tiennent pas tous, la rangée commence assez loin pour que l'actif soit le
 * dernier visible (la maquette : « tabs[max(0, actif - 3):] »).
 * Se dessine dans le pied fixe du cœur (.footer, correctif 0302) : ses
 * zmc_add_hit y répondent au toucher.
 */
#include "zc-onglets.h"
#include "zrnmetrocore.h"

#define FOND	0x1a1a1a
#define ACTIF	0xffffff
#define AUTRE	0x777777
#define CORPS	17.0
#define ECART	19.0
#define BORD	19.0

double zc_onglets(cairo_t *cr, const char *const *titres, int n, int actif, double y, int action) {
	double largeur = zmc.width;
	cairo_save(cr);
	zmc_set_rgb(cr, FOND);
	cairo_rectangle(cr, 0, y, largeur, ZC_ONGLETS_H_PT);
	cairo_fill(cr);
	if (n <= 0 || !titres) {
		cairo_restore(cr);
		return ZC_ONGLETS_H_PT;
	}
	if (actif < 0) actif = 0;
	if (actif >= n) actif = n - 1;
	/* le premier titre montré : le plus petit qui laisse l'actif entier */
	double l[n];
	for (int i = 0; i < n; i++) {
		l[i] = zmc_text_width(titres[i] ? titres[i] : "", FONT_REGULAR, CORPS);
	}
	int debut = 0;
	for (;;) {
		double x = BORD;
		for (int i = debut; i < actif; i++) x += l[i] + ECART;
		if (x + l[actif] <= largeur - BORD || debut == actif) break;
		debut++;
	}
	double x = BORD, ty = y + (ZC_ONGLETS_H_PT - CORPS * 1.3) / 2;
	for (int i = debut; i < n && x < largeur; i++) {
		zmc_set_rgb(cr, i == actif ? ACTIF : AUTRE);
		zmc_text(cr, titres[i] ? titres[i] : "", FONT_REGULAR, CORPS, x, ty, 0);
		/* la zone de toucher : le titre et la moitié des écarts, toute la hauteur */
		double gauche = i == debut ? 0 : x - ECART / 2;
		double droite = x + l[i] + ECART / 2;
		if (droite > largeur) droite = largeur;
		zmc_add_hit(gauche, y, droite - gauche, ZC_ONGLETS_H_PT, action, i);
		x += l[i] + ECART;
	}
	cairo_restore(cr);
	return ZC_ONGLETS_H_PT;
}

int zc_onglet_voisin(int n, int actif, int dir) {
	int v = actif + (dir < 0 ? -1 : dir > 0 ? 1 : 0);
	return v < 0 || v >= n ? actif : v;
}
