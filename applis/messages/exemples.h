// SPDX-License-Identifier: GPL-2.0-or-later
/* ztOS, applis/messages : conversations inventées pour les rendus et les tests (exemples.c). */
#ifndef EXEMPLES_H
#define EXEMPLES_H

#include "messages.h"

/* Les options de zct pour une base dans `dossier` (tampons : à garder vivants). */
void exemples_options(struct zct_options *o, const char *dossier, char tampons[4][512]);
/* Crée la base d'exemple et ses faux dépôts dans `dossier`, et pose
 * ZT_CELL_CTL sur un faux tube (un fichier du dossier). */
bool exemples_creer(const char *dossier, bool avec_brouillon);
int64_t exemples_fil(const char *dossier, const char *adresse);
const char *exemples_lea(void);
int exemples_nombre(void);
void exemples_effacer(const char *dossier);

#endif
