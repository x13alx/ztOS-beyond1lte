// SPDX-License-Identifier: GPL-2.0-or-later
/* ztOS, applis/modele : ce que main.c et les tests partagent. */
#ifndef MODELE_H
#define MODELE_H

#include "zc.h"

enum { PAGE_ACCUEIL, PAGE_DETAIL };

extern const struct zmc_app modele_appli;
void modele_init(void);	/* zc_init et les tables de langue de l'appli */
int modele_choisi(void);	/* la ligne dont le détail est montré */

#endif
