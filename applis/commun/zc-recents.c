// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le journal commun des fichiers ouverts (zc-ouvrir.h,
 * partie « récents »). À part de zc-ouvrir.c pour qu'un démon (COEUR := non)
 * le tienne sans tirer zc-types, donc cairo et pango.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14,
 * d'après les récents de Fichiers (shell 22, applis/fichiers/zf-listes.c),
 * même format exact : ~/.local/share/ztos/recents, « secondes<TAB>chemin ».
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zc-ouvrir.h"
#include "zc-util.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define CHEMIN 4096
#define RECENTS_MAX 200

/* ---- le journal ---- */

static bool journal(char *sortie, size_t n, bool creer) {
	const char *xdg = getenv("XDG_DATA_HOME"), *home = getenv("HOME");
	char dossier[CHEMIN];
	int k;
	if (xdg && xdg[0] == '/') k = snprintf(dossier, sizeof(dossier), "%s/ztos", xdg);
	else if (home && home[0] == '/') k = snprintf(dossier, sizeof(dossier), "%s/.local/share/ztos", home);
	else return false;
	if (k <= 0 || (size_t)k >= sizeof(dossier)) return false;
	if (creer && !zc_creer_dossier(dossier)) return false;
	k = snprintf(sortie, n, "%s/recents", dossier);
	return k > 0 && (size_t)k < n;
}

/* le journal tel qu'il est écrit : ni trié ni vérifié */
static int lire(struct zc_recent **liste) {
	char f[CHEMIN], ligne[CHEMIN + 32];
	*liste = NULL;
	if (!journal(f, sizeof(f), false)) return 0;
	FILE *e = fopen(f, "re");
	if (!e) return 0;
	struct zc_recent *l = NULL;
	int n = 0, cap = 0;
	while (fgets(ligne, sizeof(ligne), e)) {
		ligne[strcspn(ligne, "\n")] = 0;
		char *tab = strchr(ligne, '\t'), *fin;
		if (!tab || tab[1] != '/' || strlen(tab + 1) >= CHEMIN) continue;
		long long quand = strtoll(ligne, &fin, 10);
		if (fin != tab || quand <= 0) continue;
		if (n == cap) {
			cap = cap ? cap * 2 : 64;
			struct zc_recent *plus = realloc(l, (size_t)cap * sizeof(*l));
			if (!plus) break;
			l = plus;
		}
		snprintf(l[n].chemin, sizeof(l[n].chemin), "%s", tab + 1);
		l[n].ouvert_le = quand;
		n++;
	}
	fclose(e);
	*liste = l;
	return n;
}

static int du_plus_recent(const void *a, const void *b) {
	const struct zc_recent *x = a, *y = b;
	if (x->ouvert_le != y->ouvert_le) return x->ouvert_le > y->ouvert_le ? -1 : 1;
	return strcmp(x->chemin, y->chemin);
}

/* trié, une ligne par chemin (la plus récente) ; rend le nouveau nombre */
static int ranger(struct zc_recent *l, int n) {
	if (n > 1) qsort(l, (size_t)n, sizeof(*l), du_plus_recent);
	int garde = 0;
	for (int i = 0; i < n; i++) {
		bool deja = false;
		for (int j = 0; j < garde && !deja; j++) deja = !strcmp(l[j].chemin, l[i].chemin);
		if (!deja) {
			if (garde != i) l[garde] = l[i];
			garde++;
		}
	}
	return garde;
}

/* réécrit d'un bloc (zc_ecrire_atomique : fichier voisin, fsync, rename) */
static void ecrire(const char *f, const struct zc_recent *l, int n) {
	size_t total = 0;
	for (int i = 0; i < n; i++) total += strlen(l[i].chemin) + 24;
	char *texte = malloc(total + 1);
	if (!texte) return;
	size_t k = 0;
	for (int i = 0; i < n; i++) {
		k += (size_t)snprintf(texte + k, total + 1 - k, "%lld\t%s\n", (long long)l[i].ouvert_le, l[i].chemin);
	}
	zc_ecrire_atomique(f, texte, k, 0600);
	free(texte);
}

void zc_recent_noter(const char *chemin) {
	char f[CHEMIN];
	if (!chemin || chemin[0] != '/' || strchr(chemin, '\n') || strlen(chemin) >= CHEMIN) return;
	if (!journal(f, sizeof(f), true)) return;
	struct zc_recent *l;
	int n = lire(&l);
	struct zc_recent *plus = realloc(l, (size_t)(n + 1) * sizeof(*l));
	if (!plus) {
		free(l);
		return;
	}
	l = plus;
	snprintf(l[n].chemin, sizeof(l[n].chemin), "%s", chemin);
	l[n].ouvert_le = (int64_t)time(NULL);
	n = ranger(l, n + 1);
	ecrire(f, l, n > RECENTS_MAX ? RECENTS_MAX : n);
	free(l);
}

int zc_recents(struct zc_recent **liste) {
	struct zc_recent *l;
	int n = lire(&l);
	n = ranger(l, n);
	int garde = 0;
	for (int i = 0; i < n; i++) {
		struct stat st;
		if (lstat(l[i].chemin, &st) < 0) continue;	/* disparu */
		if (garde != i) l[garde] = l[i];
		garde++;
	}
	if (!garde) {
		free(l);
		l = NULL;
	}
	*liste = l;
	return garde;
}

void zc_recents_vider(void) {
	char f[CHEMIN];
	if (journal(f, sizeof(f), false)) unlink(f);
}
