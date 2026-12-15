// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zct-google : main() seul.
 *	zct-google		lit le protocole sur l'entrée standard (outil.c)
 * ZCT_DOSSIER : une autre base que celle de la session (bancs).
 * Une transaction laissée ouverte à la fin de l'entrée est annulée.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "outil.h"

int main(void)
{
	struct outil o;
	struct zct_options opt = { .dossier = getenv("ZCT_DOSSIER") };
	char *ligne = NULL;
	size_t cap = 0;
	int ko = 0;
	umask(077);
	memset(&o, 0, sizeof(o));
	int rc = zct_ouvrir(&o.t, &opt);
	if (rc != ZCT_OK) {
		printf("erreur base %d\n", rc);	/* trop récente (lecture seule) ou illisible */
		return 1;
	}
	setvbuf(stdout, NULL, _IOLBF, 0);
	while (getline(&ligne, &cap, stdin) > 0)
		ko += outil_ligne(&o, ligne, stdout);
	if (o.ouverte)
		zct_google_fin(o.t, false);
	free(ligne);
	zct_contact_liberer(&o.fiche);
	zct_fermer(o.t);
	return ko ? 2 : 0;
}
