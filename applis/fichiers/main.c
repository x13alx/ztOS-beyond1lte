// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/fichiers : main() seul. Les tests se lient à tout le dossier
 * sauf à ce fichier.
 *	ztfiles [dossier]		l'appli ; si elle tourne déjà, le dossier lui est
 *					remis et ce processus s'arrête
 *	ztfiles --render PAGE FICHIER [DOSSIER]
 *					une page dans un PNG, sans écran ; le dossier
 *					est lu avant le dessin (DOSSIER : celui de
 *					l'explorateur, sinon le dossier personnel)
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "fichiers.h"

int main(int argc, char **argv) {
	if ((argc == 4 || argc == 5) && !strcmp(argv[1], "--render")) {
		char dossier[PATH_MAX];
		fichiers_init(argc == 5 && realpath(argv[4], dossier) ? dossier : NULL);
		int page = atoi(argv[2]);
		if (page >= 0 && page < ZF_N_PAGES && zf_va_page(&fi.v, (enum zf_page)page)) {
			zmc.page = page;
			fi_recharge();
			fichiers_attend_lecture(3000);
		}
		int r = zmc_render_png(&fichiers_appli, page, 664, argv[3]);
		fichiers_fin();
		return r;
	}
	/* « ztfiles <chemin> » : le chemin, absolu ; un fichier ouvre son dossier */
	char depart[PATH_MAX] = "";
	if (argc > 1 && argv[1][0] && realpath(argv[1], depart)) {
		struct stat st;
		if (stat(depart, &st) == 0 && !S_ISDIR(st.st_mode)) {
			char *fin = strrchr(depart, '/');
			if (fin && fin != depart) *fin = 0;
			else depart[1] = 0;
		}
	}
	int instance = zf_instance_prend("ztfiles.sock", depart);
	if (instance == ZF_INSTANCE_REMISE) return 0;	/* l'instance vivante l'ouvre */
	fichiers_init(depart[0] ? depart : NULL);
	fichiers_instance(instance >= 0 ? instance : -1);
	int r = zmc_run(&fichiers_appli, P_EXPLORER);
	fichiers_fin();
	return r;
}
