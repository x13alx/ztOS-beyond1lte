// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : outils minimes des essais des pièces communes
 * du shell 6 : un compteur, une vérification qui dit sa ligne, un bilan.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef S06_ESSAI_H
#define S06_ESSAI_H

#include <stdio.h>
#include <string.h>

static int essais_faits, essais_rates;

#define VRAI(cond, ...) do { \
	essais_faits++; \
	if (!(cond)) { \
		essais_rates++; \
		printf("ÉCHEC %s:%d : ", __FILE__, __LINE__); \
		printf(__VA_ARGS__); \
		printf("\n"); \
	} \
} while (0)

#define BILAN(nom) do { \
	printf("%s : %d vérifications, %d échec(s)\n", nom, essais_faits, essais_rates); \
	return essais_rates ? 1 : 0; \
} while (0)

#endif
