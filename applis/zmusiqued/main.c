// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : main() seul (les tests se lient à tout le dossier
 * sauf à ce fichier).
 *	zmusiqued		le démon de lecture de Musique
 *	zmusiqued --balayage	un passage sur la bibliothèque, une ligne par dossier, puis sort
 *	zmusiqued --version
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <string.h>
#include "demon.h"

#define VERSION "0.6-1"

int main(int argc, char **argv)
{
	if (argc == 2 && !strcmp(argv[1], "--version")) {
		puts("zmusiqued " VERSION);
		return 0;
	}
	if (argc == 2 && !strcmp(argv[1], "--balayage"))
		return zmusiqued_balayage();
	if (argc > 1) {
		fprintf(stderr, "usage : zmusiqued [--balayage | --version]\n");
		return 2;
	}
	return zmusiqued_serveur();
}
