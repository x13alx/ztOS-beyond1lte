// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : un dossier d'essai, à soi, sous /tmp (ou
 * $TMPDIR), qui sert de HOME et de dossiers XDG ; effacé à la fin, et
 * seulement lui (mkdtemp, puis nftw sans suivre les liens).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef S06_DOSSIER_H
#define S06_DOSSIER_H

#define _XOPEN_SOURCE_EXTENDED 1
#include <ftw.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static char essai_dossier[256];

static const char *dossier_essai(void)
{
	const char *t = getenv("TMPDIR");
	snprintf(essai_dossier, sizeof(essai_dossier), "%s/zc-essai-XXXXXX", t && t[0] == '/' ? t : "/tmp");
	if (!mkdtemp(essai_dossier)) {
		perror("mkdtemp");
		exit(2);
	}
	setenv("HOME", essai_dossier, 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CACHE_HOME");
	unsetenv("XDG_CONFIG_HOME");
	return essai_dossier;
}

static int effacer_un(const char *chemin, const struct stat *st, int type, struct FTW *f)
{
	(void)st;
	(void)f;
	/* rien hors du dossier d'essai */
	if (strncmp(chemin, essai_dossier, strlen(essai_dossier)) != 0)
		return 1;
	return type == FTW_DP ? rmdir(chemin) : unlink(chemin);
}

static void fin_dossier_essai(void)
{
	if (strstr(essai_dossier, "/zc-essai-"))
		nftw(essai_dossier, effacer_un, 16, FTW_DEPTH | FTW_PHYS);
}

#endif
