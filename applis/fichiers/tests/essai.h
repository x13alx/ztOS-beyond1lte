// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : le strict nécessaire pour des tests unitaires sans
// bibliothèque. VRAI() compte et continue ; faux arbres dans un dossier
// temporaire, retiré à la fin par le test lui-même.
#ifndef ZF_ESSAI_H
#define ZF_ESSAI_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int essais, echecs;

#define VRAI(cond) do { \
	essais++; \
	if (!(cond)) { echecs++; fprintf(stderr, "ÉCHEC %s:%d : %s\n", __FILE__, __LINE__, #cond); } \
} while (0)

#define EGAL_TEXTE(a, b) do { \
	const char *a_ = (a), *b_ = (b); \
	essais++; \
	if (strcmp(a_, b_)) { echecs++; fprintf(stderr, "ÉCHEC %s:%d : « %s » au lieu de « %s »\n", __FILE__, __LINE__, a_, b_); } \
} while (0)

#define EGAL_ENTIER(a, b) do { \
	long long a_ = (long long)(a), b_ = (long long)(b); \
	essais++; \
	if (a_ != b_) { echecs++; fprintf(stderr, "ÉCHEC %s:%d : %s vaut %lld au lieu de %lld\n", __FILE__, __LINE__, #a, a_, b_); } \
} while (0)

static char racine[512];	/* le dossier temporaire du test */

static void racine_cree(void) {
	const char *tmp = getenv("TMPDIR");
	snprintf(racine, sizeof(racine), "%s/zf-essai-XXXXXX", tmp && tmp[0] ? tmp : "/tmp");
	if (!mkdtemp(racine)) { perror("mkdtemp"); exit(2); }
}

static int retire_un(const char *chemin, const struct stat *st, int genre, struct FTW *ftw) {
	(void)st; (void)genre; (void)ftw;
	chmod(chemin, 0700);
	return remove(chemin);
}

/* Retire le dossier temporaire, et lui seul : le chemin doit sortir de
 * racine_cree(). */
static void racine_retire(void) {
	if (!strstr(racine, "/zf-essai-")) return;
	nftw(racine, retire_un, 16, FTW_DEPTH | FTW_PHYS);
}

/* Chemin sous la racine ; tampon tournant, quatre chemins vivants à la fois. */
static const char *sous(const char *relatif) {
	static char tampons[4][1024];
	static int tour;
	char *t = tampons[tour++ & 3];
	snprintf(t, 1024, "%s/%s", racine, relatif);
	return t;
}

/* Crée le dossier et ses parents manquants. */
__attribute__((unused)) static void fais_dossier(const char *relatif) {
	char chemin[1024];
	snprintf(chemin, sizeof(chemin), "%s", sous(relatif));
	for (char *p = chemin + strlen(racine) + 1;; p++) {
		if (*p && *p != '/') continue;
		char garde = *p;
		*p = 0;
		if (mkdir(chemin, 0755) < 0 && errno != EEXIST) { perror(relatif); exit(2); }
		if (!garde) break;
		*p = garde;
	}
}

__attribute__((unused)) static void fais_fichier(const char *relatif, const char *contenu) {
	FILE *f = fopen(sous(relatif), "w");
	if (!f) { perror(relatif); exit(2); }
	fputs(contenu, f);
	fclose(f);
}

__attribute__((unused)) static bool existe(const char *relatif) {
	struct stat st;
	return lstat(sous(relatif), &st) == 0;
}

__attribute__((unused)) static const char *contenu_de(const char *relatif) {
	static char tampon[4096];
	FILE *f = fopen(sous(relatif), "r");
	tampon[0] = 0;
	if (!f) return tampon;
	size_t n = fread(tampon, 1, sizeof(tampon) - 1, f);
	tampon[n] = 0;
	fclose(f);
	return tampon;
}

static int bilan(const char *nom) {
	printf("%s : %d contrôles, %d échec%s\n", nom, essais, echecs, echecs > 1 ? "s" : "");
	return echecs ? 1 : 0;
}

#endif
