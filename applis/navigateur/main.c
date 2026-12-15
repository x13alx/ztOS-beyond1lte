// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : main() seul (les tests se lient au reste).
 *	ztnavigateur [ADRESSE]			l'appli ; ADRESSE dans un onglet neuf
 *	ztnavigateur --render PAGE FICHIER	une page dans un PNG, données
 *						d'exemple, dans une base jetable
 * PAGE : page, saisie, menu, onglets, prives, reglages, moteurs, favoris,
 * historique, telechargements.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "nav-ui.h"

int main(int argc, char **argv)
{
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		char base[64];
		bool saisie = !strcmp(argv[2], "saisie"), menu = !strcmp(argv[2], "menu");
		int page = saisie || menu ? P_PAGE : nav_page_par_nom(argv[2]);
		if (page < 0) {
			fprintf(stderr, "ztnavigateur : page inconnue : %s\n", argv[2]);
			return 2;
		}
		/* une base jetable : un rendu n'écrit jamais dans la vraie */
		snprintf(base, sizeof(base), "/tmp/ztnavigateur-rendu-%d.db", (int)getpid());
		nav.rendu = true;
		nav_init(base);
		nav_exemple();
		if (saisie) {
			nav_saisie_debut();
			snprintf(nav.texte, sizeof(nav.texte), "wiki");
			nav.tout_choisi = false;
			nav_suggestions();
		}
		if (menu)
			nav.menu = M_PAGE;
		zmc.page = page;
		int r = zmc_render_png(&nav_appli, page, 760, argv[3]);
		nav_fin();
		unlink(base);
		char wal[80];
		snprintf(wal, sizeof(wal), "%s-wal", base);
		unlink(wal);
		snprintf(wal, sizeof(wal), "%s-shm", base);
		unlink(wal);
		return r;
	}
	nav_init(NULL);
	nav_demarrer(argc >= 2 ? argv[argc - 1] : NULL);
	int r = zmc_run(&nav_appli, P_PAGE);
	nav_fin();
	return r;
}
