// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/telephone : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier. Même nom et mêmes options que l'appli de l'amont, que
 * le shell lance (ztmetro.c, call_screen) et que les autres appellent :
 *	ztphone				le clavier
 *	ztphone NUMÉRO			le clavier, ce numéro tapé
 *	ztphone --call NUMÉRO		compose tout de suite
 *	ztphone --call-screen		lancé par le shell pour un appel entrant
 *	ztphone --urgence		le clavier des seuls numéros d'urgence
 *	ztphone --render PAGE FICHIER	une page en PNG (journal, rapide, clavier, appel, entrant, numero, reponses)
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "telephone.h"

static void fin(void)
{
	appel_son_arreter();
	explicit_bzero(tel.note_brute, sizeof(tel.note_brute));	/* l'IMEI ne reste pas */
}

int main(int argc, char **argv)
{
	atexit(fin);
	tel.ecran_appel_seul = argc == 2 && !strcmp(argv[1], "--call-screen");
	tel.urgence_seule = argc == 2 && !strcmp(argv[1], "--urgence");
	if (!telephone_init(NULL)) {
		fprintf(stderr, "ztphone : la base de téléphonie ne s'ouvre pas\n");
		return 1;
	}
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		const char *p = argv[2];
		int page = !strcmp(p, "rapide") ? P_RAPIDE : !strcmp(p, "clavier") ? P_CLAVIER :
			!strcmp(p, "appel") || !strcmp(p, "entrant") ? P_APPEL : !strcmp(p, "numero") ? P_NUMERO :
			!strcmp(p, "reponses") ? P_REPONSES : P_JOURNAL;
		tel.rendu = true;
		return zmc_render_png(&telephone_appli, page, 760, argv[3]);
	}
	int premiere = P_CLAVIER;
	if (argc == 3 && !strcmp(argv[1], "--call")) {
		snprintf(tel.chiffres, sizeof(tel.chiffres), "%.38s", argv[2]);
		if (!appel_en_cours() && telephone_composer(argv[2]))
			premiere = P_APPEL;
	} else if (argc == 2 && argv[1][0] != '-') {
		snprintf(tel.chiffres, sizeof(tel.chiffres), "%.38s", argv[1]);
	}
	if (tel.ecran_appel_seul && !appel_en_cours())
		return 0;	/* plus d'appel : rien à montrer */
	if (appel_en_cours())
		premiere = P_APPEL;
	telephone_suivre();
	return zmc_run(&telephone_appli, premiere);
}
