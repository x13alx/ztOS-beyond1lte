// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/modele : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier.
 *	ztmodele			l'appli
 *	ztmodele --render PAGE FICHIER	une page dans un PNG, sans écran
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>
#include "modele.h"

int main(int argc, char **argv) {
	modele_init();
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		return zmc_render_png(&modele_appli, atoi(argv[2]), 664, argv[3]);
	}
	return zmc_run(&modele_appli, PAGE_ACCUEIL);
}
