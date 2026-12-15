// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : zc_init (voir zc.h). Fichier du shell 3.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include "zc.h"

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

static char appli[64];

bool zc_init(const char *nom) {
	static bool tables;
	if (!nom || !*nom || strchr(nom, '/') || strlen(nom) >= sizeof(appli)) {
		return false;
	}
	snprintf(appli, sizeof(appli), "%s", nom);
	umask(077);
	if (!tables) {
		zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
		zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
		tables = true;
	}
	return true;
}

const char *zc_appli(void) {
	return appli;
}
