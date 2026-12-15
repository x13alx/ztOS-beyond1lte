// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/contacts : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier.
 *	ztcontacts			la liste
 *	ztcontacts --add NUMÉRO		une fiche neuve, ce numéro déjà tapé
 *	ztcontacts --google		la page de Google
 *	ztcontacts --photo ID IMAGE	pose la photo d'une fiche (partage depuis la Galerie)
 *	ztcontacts --render PAGE FICHIER	une page dans un PNG (liste, fiche, modifier, chercher, google)
 * Même nom que l'appli de l'amont qu'elle remplace : le shell et les autres
 * applis la connaissent ainsi.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "contacts.h"

int main(int argc, char **argv)
{
	if (!contacts_init(NULL)) {
		fprintf(stderr, "ztcontacts : la base de téléphonie ne s'ouvre pas\n");
		return 1;
	}
	if (argc == 4 && !strcmp(argv[1], "--photo"))
		return photo_contact_poser(ct.t, atoll(argv[2]), argv[3]) == ZCT_OK ? 0 : 1;
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		const char *p = argv[2];
		int page = !strcmp(p, "fiche") ? P_FICHE : !strcmp(p, "modifier") ? P_MODIF :
			!strcmp(p, "chercher") ? P_RECHERCHE : !strcmp(p, "google") ? P_GOOGLE : P_LISTE;
		ct.rendu = true;
		if (ct.n_lignes && (page == P_FICHE || page == P_MODIF)) {
			contacts_ouvrir_fiche(ct.lignes[0].id, P_LISTE);
			if (page == P_MODIF)
				edition_commencer(&ct.fiche, NULL);
		}
		return zmc_render_png(&contacts_appli, page, 760, argv[3]);
	}
	int premiere = P_LISTE;
	if (argc == 3 && !strcmp(argv[1], "--add")) {
		contacts_nouveau(argv[2]);
		premiere = P_MODIF;
	} else if (argc == 2 && !strcmp(argv[1], "--google")) {
		premiere = P_GOOGLE;
	}
	contacts_suivre();
	return zmc_run(&contacts_appli, premiere);
}
