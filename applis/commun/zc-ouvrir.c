// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : ouvrir un fichier dans l'appli qui convient, et le
 * journal commun des fichiers ouverts (zc-ouvrir.h) ; le journal lui-même
 * est dans zc-recents.c. Le choix « toujours » (mimeapps.list) passe avant
 * la règle par famille (zc-applis, shell 22 ; demande du shell 22).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14,
 * d'après les récents de Fichiers (shell 22, applis/fichiers/zf-listes.c),
 * même format exact : ~/.local/share/ztos/recents, « secondes<TAB>chemin ».
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zc-ouvrir.h"
#include "zc-types.h"
#include "zc-applis.h"
#include "zc-util.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHEMIN 4096

/* ---- quelle appli ---- */

const char *zc_appli_pour(const char *chemin) {
	if (!chemin) return NULL;
	const struct zc_type *t = zc_type_de(chemin);
	switch (t ? t->famille : ZC_F_AUTRE) {
	case ZC_F_IMAGE:
	case ZC_F_VIDEO:
		return "ztgalerie";
	case ZC_F_SON:
		return "ztmusique";
	case ZC_F_WEB:
		return "ztnavigateur";
	case ZC_F_DOCUMENT:
		/* le lecteur PDF (0.7, demande du shell 22) ; les autres documents : xdg-open */
		return t->mime && !strcmp(t->mime, "application/pdf") ? "ztpdf" : NULL;
	default:
		return NULL;
	}
}

/* `programme` se trouve dans le PATH */
static bool dans_path(const char *programme) {
	const char *path = getenv("PATH");
	char un[CHEMIN];
	if (!path) path = "/usr/local/bin:/usr/bin:/bin";
	for (const char *p = path; *p;) {
		size_t n = strcspn(p, ":");
		if (n && snprintf(un, sizeof(un), "%.*s/%s", (int)n, p, programme) < (int)sizeof(un) &&
				access(un, X_OK) == 0) {
			return true;
		}
		p += n;
		if (*p == ':') p++;
	}
	return false;
}

/* lancé détaché par zc_lancer (zc-util, shell 6 : double fork, faux si
 * l'exec a raté) */
static bool lancer(const char *programme, const char *chemin) {
	const char *argv[] = { programme, chemin, NULL };
	return zc_lancer(argv);
}

bool zc_ouvrir(const char *chemin) {
	if (!chemin || chemin[0] != '/') return false;
	/* le choix « toujours » de la personne d'abord ([Default Applications] de
	 * mimeapps.list, par zc-applis du shell 22), puis la règle commune */
	char mime[128];
	struct zc_appli *l = NULL;
	int n = zc_applis_pour(zc_mime_de(chemin, mime, sizeof(mime)), &l);
	bool retenu = n > 0 && l[0].defaut && zc_ouvrir_avec(chemin, &l[0]);	/* (note le récent) */
	free(l);
	if (retenu) return true;
	const char *a = zc_appli_pour(chemin);
	bool fait = (a && dans_path(a) && lancer(a, chemin)) || lancer("xdg-open", chemin);
	if (fait) zc_recent_noter(chemin);
	return fait;
}
