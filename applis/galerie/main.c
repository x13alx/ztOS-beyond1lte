// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : main() seul. Les tests se lient à tout le dossier sauf
 * à ce fichier.
 *	ztgalerie			l'appli
 *	ztgalerie --render PAGE FICHIER	une page dans un PNG, sans écran, une fois
 *					le balayage et les vignettes faits
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>
#include "ecran.h"

int main(int argc, char **argv) {
	int r;
	galerie_init();
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		travail_attendre();
		galerie_recharger();
		/* un premier dessin demande les vignettes, le second les montre */
		zmc_render_png(&galerie_appli, atoi(argv[2]), 664, argv[3]);
		vig_attendre();
		r = zmc_render_png(&galerie_appli, atoi(argv[2]), 664, argv[3]);
	} else {
		r = zmc_run(&galerie_appli, P_CHRONO);
	}
	galerie_fin();
	return r;
}
