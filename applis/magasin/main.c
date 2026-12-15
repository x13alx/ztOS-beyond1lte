// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/magasin : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier.
 *	ztstore					l'appli
 *	ztstore --render PAGE FICHIER		une page dans un PNG, sans écran
 *	ztstore --render PAGE FICHIER --exemple	la même, sur un catalogue
 *						inventé (visuels de la vitrine) :
 *						aucun dépôt, aucun Flatpak, aucun
 *						téléchargement
 *	ztstore autoriser ID | retirer ID | depot ajouter NOM ADRESSE |
 *	        depot retirer NOM | liste	depuis le Terminal (commande.c)
 * Pages : 0 catalogue, 1 installées, 2 recherche, 3 fiche d'une appli.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>
#include "magasin.h"

int main(int argc, char **argv) {
	int c = magasin_commande(argc, argv);
	if (c >= 0) return c;
	bool rendu = (argc == 4 || argc == 5) && !strcmp(argv[1], "--render");
	bool exemple = rendu && argc == 5 && !strcmp(argv[4], "--exemple");
	if (exemple) {
		/* rien ne touche à une installation : pas de dépôt livré, pas de réseau */
		setenv("ZM_PARTAGE", "/nulle/part", 1);
		setenv("ZM_SANS_RESEAU", "1", 1);
	}
	magasin_init();
	if (exemple) {
		magasin_exemple();
		magasin_page(atoi(argv[2]) < P_DETAIL ? atoi(argv[2]) : P_CATALOGUE);
	}
	int r = rendu ? zmc_render_png(&magasin_appli, atoi(argv[2]), 664, argv[3])
		: zmc_run(&magasin_appli, P_CATALOGUE);
	magasin_fin();
	return r;
}
