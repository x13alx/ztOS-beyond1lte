// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : la mise en page selon la largeur (zc-forme) et
 * les onglets du bas (zc-onglets), posés dans le pied fixe du cœur (0302).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "zc.h"
#include "zrnmetrocore.h"

static int ko;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static bool proche(double a, double b) {
	return fabs(a - b) < 0.01;
}

static void essais_forme(void) {
	verifie(zc_forme_pour(360) == ZC_TELEPHONE && zc_forme_pour(599) == ZC_TELEPHONE, "moins de 600 points : téléphone");
	verifie(zc_forme_pour(600) == ZC_TABLETTE && zc_forme_pour(999) == ZC_TABLETTE, "600 à 999 : tablette");
	verifie(zc_forme_pour(1000) == ZC_BUREAU && zc_forme_pour(2560) == ZC_BUREAU, "1000 et plus : bureau");
	verifie(zc_forme() == ZC_TELEPHONE, "zc_forme d'après zmc.width (360 par défaut)");

	struct zc_colonnes c;
	zc_colonnes_pour(&c, 360);
	verifie(!c.deux && proche(c.x1, 0) && proche(c.l1, 360) && proche(c.l2, 360), "téléphone : une colonne, toute la largeur");
	zc_colonnes_pour(&c, 600);
	verifie(c.deux && proche(c.l1, 320) && proche(c.x2, 320) && proche(c.l2, 280), "600 : liste 320 (plancher), détail 280");
	zc_colonnes_pour(&c, 860);
	verifie(c.deux && proche(c.l1, 344) && proche(c.x2, 344) && proche(c.l2, 516), "860 : liste 40 % (344), détail le reste");
	zc_colonnes_pour(&c, 1920);
	verifie(c.deux && proche(c.l1, 360) && proche(c.l2, 720) && proche(c.x2, 360 + (1560 - 720) / 2.0),
		"1920 : liste 360 (plafond), détail 720 centré dans son espace");

	verifie(zc_colonnes_de(360, 120) == 3 && zc_colonnes_de(359, 120) == 2, "colonnes de 120 dans 360 : 3 ; dans 359 : 2");
	verifie(zc_colonnes_de(50, 120) == 1 && zc_colonnes_de(100, 0) == 1, "toujours une colonne au moins");
}

/* ---- les onglets dans le pied ---- */
enum { ACT_ONGLET = 3 };
static const char *const titres[] = { "favorites", "recent", "explore", "search", "root" };
static int n_titres = 4, actif = 0, touche = -1;

static double rendre(cairo_t *cr, int page) {
	(void)page;
	return zmc_header(cr, "files");
}

static double pied(cairo_t *cr, int page) {
	(void)page;
	if (cr) zc_onglets(cr, titres, n_titres, actif, 0, ACT_ONGLET);
	return ZC_ONGLETS_H_PT;
}

static void activer(int action, int arg) {
	if (action == ACT_ONGLET) touche = arg;
}

static const struct zmc_app appli = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
	.footer = pied,
};

static int toucher(double x) {
	static uint32_t t = 1000;
	touche = -1;
	zmc_test_touch(0, 1, x, 664 - ZC_ONGLETS_H_PT / 2, t);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	t += 100;
	return touche;
}

static bool poser(const char *nom) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	return zmc_render_png(&appli, 0, 664, chemin) == 0;
}

static void essais_onglets(void) {
	verifie(zc_onglet_voisin(4, 0, -1) == 0 && zc_onglet_voisin(4, 3, 1) == 3, "voisin : butée aux deux bouts");
	verifie(zc_onglet_voisin(4, 1, -1) == 0 && zc_onglet_voisin(4, 1, 1) == 2 && zc_onglet_voisin(4, 2, 0) == 2,
		"voisin : un cran de chaque côté, rien sans direction");

	actif = 2;
	verifie(poser("forme-onglets.png"), "quatre onglets rendus dans le pied");
	verifie(toucher(5) == 0, "un toucher au bord gauche : le premier onglet");
	verifie(toucher(355) == -1 || toucher(355) == 3, "au bord droit : le dernier, ou rien s'il ne va pas si loin");
	int vus = 0;
	for (double x = 2; x < 360; x += 4) {
		int r = toucher(x);
		if (r >= 0 && r == vus) vus++;
	}
	verifie(vus == 4, "de gauche à droite, les quatre onglets dans l'ordre");

	n_titres = 5;
	actif = 4;
	verifie(poser("forme-onglets-racine.png"), "cinq onglets (« racine » en plus), le dernier actif");
	int premier = toucher(5);
	verifie(premier > 0, "ils ne tiennent pas tous : la rangée commence plus loin");
	int dernier = -1;
	for (double x = 2; x < 360; x += 4) {
		int r = toucher(x);
		if (r >= 0) dernier = r;
	}
	verifie(dernier == 4, "l'onglet actif (le cinquième) est visible et répond");

	actif = 0;
	poser("forme-onglets-premier.png");
	verifie(toucher(5) == 0, "le premier actif : la rangée part du premier");
}

int main(void) {
	zc_init("test");
	essais_forme();
	essais_onglets();
	printf("%s test-forme (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
