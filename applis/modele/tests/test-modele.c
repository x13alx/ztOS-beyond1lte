// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/modele/tests : les deux pages rendues en PNG sans écran, et
 * les phrases de l'appli traduites.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "modele.h"

static int ko;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static bool rendu(int page, const char *nom, int largeur_px) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&modele_appli, page, 664, chemin) != 0) {
		return false;
	}
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS &&
		cairo_image_surface_get_width(s) == largeur_px && cairo_image_surface_get_height(s) > 0;
	cairo_surface_destroy(s);
	return bon;
}

int main(void) {
	modele_init();
	verifie(!strcmp(zc_appli(), "modele"), "zc_init fait");
	verifie(!strcmp(ZT_("first row"), "première ligne"), "une phrase de l'appli est traduite");
	verifie(rendu(PAGE_ACCUEIL, "modele-accueil.png", 1440), "page d'accueil rendue (360 points, 1440 px)");
	verifie(rendu(PAGE_DETAIL, "modele-detail.png", 1440), "page de détail rendue");
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	verifie(rendu(PAGE_ACCUEIL, "modele-accueil-600.png", 2400), "page d'accueil à 600 points (tablette)");
	/* deux volets : un toucher sur une ligne de gauche la choisit, sans changer de page */
	int vu = -1;
	for (double y = 120; y < 500 && vu < 1; y += 4) {
		zmc_test_touch(0, 1, 60, y, 1000);
		zmc_test_touch(2, 1, 0, 0, 1040);
		vu = modele_choisi();
	}
	verifie(vu == 1 && !zmc.anim_active, "600 points : la deuxième ligne choisie, le détail reste à côté (pas de page)");
	int avant = modele_choisi();
	for (double y = 120; y < 500; y += 20) {
		zmc_test_touch(0, 1, 500, y, 2000);
		zmc_test_touch(2, 1, 0, 0, 2040);
	}
	verifie(modele_choisi() == avant, "un toucher dans le volet de détail ne choisit rien");
	verifie(rendu(PAGE_ACCUEIL, "modele-accueil-600.png", 2400), "rendu à 600 points, deuxième ligne choisie");
	setenv("ZMC_RENDER_WIDTH", "1000", 1);
	setenv("ZMC_RENDER_SCALE", "2", 1);
	verifie(rendu(PAGE_ACCUEIL, "modele-accueil-1000.png", 2000), "rendu à 1000 points (bureau), échelle 2");
	unsetenv("ZMC_RENDER_WIDTH");
	unsetenv("ZMC_RENDER_SCALE");
	printf("%s test-modele (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
