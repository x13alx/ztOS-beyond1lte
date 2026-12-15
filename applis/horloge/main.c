// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : main() seul (les tests se lient au reste).
 *	zthorloge				l'appli, sur les alarmes
 *	zthorloge --sonnerie			la page de sonnerie (lancée par ztMETRO)
 *	zthorloge --render PAGE FICHIER		une page dans un PNG, données d'exemple
 * PAGE : alarmes, alarme, monde, ville, minuteurs, minuteur, chrono, sonnerie.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "horloge.h"

int main(int argc, char **argv)
{
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		int page = h_page_par_nom(argv[2]);

		if (page < 0) {
			fprintf(stderr, "zthorloge : page inconnue : %s\n", argv[2]);
			return 2;
		}
		h_langue();
		h_exemple_remplit(time(NULL));
		h_rendu = true;
		h_prepare_rendu(page);
		return zmc_render_png(&h_appli, page, 664, argv[3]);
	}
	h_sonnerie_seule = argc == 2 && !strcmp(argv[1], "--sonnerie");
	h_init();
	if (h_sonnerie_seule && !strcmp(h_etat.sonne, "0"))
		return 0;	/* plus rien ne sonne déjà */
	return zmc_run(&h_appli, h_sonnerie_seule ? P_SONNERIE : P_ALARMES);
}
