// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zct-google : l'outil d'écriture de la synchronisation Google
 * (voir outil.c), ce que main.c et les tests partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZCT_GOOGLE_OUTIL_H
#define ZCT_GOOGLE_OUTIL_H

#include <stdio.h>
#include "telephonie/zct.h"

struct outil {
	zct *t;
	bool ouverte, en_fiche, complete, rebase;
	struct zct_contact fiche;
	struct zct_google_compte compte;
};

/* Une ligne du protocole ; sa réponse sur `sortie`. 0 : ok. */
int outil_ligne(struct outil *o, char *ligne, FILE *sortie);

#endif
