// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, ce qui sort du service : journal, tube de ztMETRO, tuile, son.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZALARMD_SORTIE_H
#define ZALARMD_SORTIE_H

#include <stdbool.h>
#include <sys/types.h>

void za_dit(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void za_ctl(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
void za_notifie(const char *appli, const char *titre, const char *texte);
void za_tuile(const char *cle, const char *contenu);
void za_publie(const char *nom, const char *contenu);	/* un seul fichier ainsi : zalarmd-prochaine */
bool za_son_demarre(const char *son);
void za_son_arrete(void);
bool za_son_joue(void);
bool za_son_enfant(void);
/* vibreur.c */
bool za_vib_demarre(void);
void za_vib_arrete(void);
bool za_vib_marche(void);
void za_vib_enfant(pid_t p);

#endif
