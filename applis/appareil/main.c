// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/appareil : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier.
 *	ztcamera			l'appli (fausse source d'images pour l'instant)
 *	ztcamera --render PAGE FICHIER	une page dans un PNG, sans écran
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>
#include "appareil.h"

int main(int argc, char **argv) {
	int r;
	appareil_init(&source_fausse);
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		r = zmc_render_png(&appareil_appli, atoi(argv[2]), 664, argv[3]);
	} else {
		r = zmc_run(&appareil_appli, PAGE_VISEE);
	}
	appareil_fin();
	return r;
}
