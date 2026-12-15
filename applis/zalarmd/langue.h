// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, les mots montrés à l'utilisateur dans la langue du système
 * (langue.c).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZALARMD_LANGUE_H
#define ZALARMD_LANGUE_H

#include <stddef.h>

enum za_langue { ZL_EN, ZL_FR, ZL_DE, ZL_LANGUES };

enum za_mot {
	ZM_APPLI, ZM_PROCHAINE, ZM_MINUTEUR, ZM_MINUTEUR_FIN,
	ZM_LUNDI, ZM_MARDI, ZM_MERCREDI, ZM_JEUDI, ZM_VENDREDI, ZM_SAMEDI, ZM_DIMANCHE,
	ZM_MANQUEE, ZM_MANQUEE_T, ZM_FINI, ZM_FINI_T, ZM_SANS_SON, ZM_SANS_SON_T,
	ZM_BASE, ZM_BASE_T, ZM_BASE_KO,
	ZM_NOMBRE
};

enum za_langue za_langue(void);
const char *za_mot(enum za_mot m);
const char *za_jour(int lundi0);	/* 0 = lundi */
void za_remplit(char *out, size_t n, const char *modele, const char *valeur);
/* « 07:00 », « 7:00 AM », « 7:00 » selon la langue et les Paramètres */
void za_heure(char *out, size_t n, int h, int m);

#endif
