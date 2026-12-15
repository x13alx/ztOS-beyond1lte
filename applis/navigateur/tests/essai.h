/* SPDX-License-Identifier: GPL-2.0-or-later */
/* ztOS, applis/navigateur/tests : l'aide commune des essais (un compteur). */
#ifndef NAV_ESSAI_H
#define NAV_ESSAI_H
#include <stdio.h>
static int essai_ok, essai_ko;
static void verifie(int vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	if (vrai)
		essai_ok++;
	else
		essai_ko++;
}
static int essai_fin(const char *nom)
{
	printf("== %s : %d OK, %d KO\n", nom, essai_ok, essai_ko);
	return essai_ko != 0;
}
#endif
