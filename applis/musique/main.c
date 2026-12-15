// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : main() seul (les tests se lient au reste).
 *	ztmusique			l'appli, sur la bibliothèque
 *	ztmusique FICHIER…		ces fichiers joués (Fichiers, xdg-open : Exec=ztmusique %F)
 *	ztmusique --render PAGE PNG	une page dans un PNG, données d'exemple, sans écran ni démon
 * PAGE : albums, artistes, morceaux, listes, album, artiste, liste, lecteur,
 * file, recherche, reglages, nouvelle-liste.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <string.h>

#include "musique.h"

int m_page_par_nom(const char *nom);

int main(int argc, char **argv)
{
	m_init();
	if (argc == 4 && !strcmp(argv[1], "--render")) {
		int page = m_page_par_nom(argv[2]);
		if (page < 0) {
			fprintf(stderr, "ztmusique : page inconnue : %s\n", argv[2]);
			return 2;
		}
		m_rendu = true;
		zmc.page = page;
		m_exemple();		/* selon la page : un album, la file, une recherche… */
		return zmc_render_png(&m_appli, page, 760, argv[3]);
	}
	if (!m_base_ouvrir())
		fprintf(stderr, "ztmusique : la base de la bibliothèque ne s'ouvre pas\n");
	zc_travail_init();
	/* 384 px : une vignette de la grille à trois colonnes (103 points) sans flou visible ;
	 * 36 en mémoire, soit 21 Mo au plus */
	zc_vignettes_init(384, 36, m_vignette_prete);
	m_lien_init();
	m_biblio_charger();
	m_balayer();		/* à l'ouverture, comme l'étude le veut : jamais en tâche de fond */
	int premiere = P_ALBUMS;
	if (argc > 1) {
		m_ouvrir_fichiers(argc - 1, argv + 1);
		if (m_lec.joint)
			premiere = P_LECTEUR;
	}
	return zmc_run(&m_appli, premiere);
}
