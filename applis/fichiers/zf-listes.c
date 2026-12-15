// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/fichiers : les favoris et les récents, en fichiers texte.
 * Voir zf-listes.h.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-listes.h"
#include "zf-chemin.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define RECENTS_MAX 200

/* ---- favoris ---- */

static bool fichier_favoris(char *sortie, size_t taille, bool cree) {
	char reglages[ZF_CHEMIN_MAX], dossier[ZF_CHEMIN_MAX];
	if (!zf_dossier_reglages(reglages, sizeof(reglages)) ||
		!zf_joint(dossier, sizeof(dossier), reglages, "ztos/fichiers")) return false;
	if (cree && zf_cree_dossiers(dossier, 0700)) return false;
	return zf_joint(sortie, taille, dossier, "favoris");
}

static bool pousse(struct zf_favoris *f, const char *chemin) {
	if (f->n == f->cap) {
		int cap = f->cap ? f->cap * 2 : 16;
		char **plus = realloc(f->chemins, (size_t)cap * sizeof(*plus));
		if (!plus) return false;
		f->chemins = plus;
		f->cap = cap;
	}
	char *copie = strdup(chemin);
	if (!copie) return false;
	f->chemins[f->n++] = copie;
	return true;
}

static int ecrit_favoris(const struct zf_favoris *f) {
	char fichier[ZF_CHEMIN_MAX];
	if (!fichier_favoris(fichier, sizeof(fichier), true)) return ENOENT;
	size_t total = 0;
	for (int i = 0; i < f->n; i++) total += strlen(f->chemins[i]) + 1;
	char *texte = malloc(total + 1), *p = texte;
	if (!texte) return ENOMEM;
	for (int i = 0; i < f->n; i++) {
		size_t l = strlen(f->chemins[i]);
		memcpy(p, f->chemins[i], l);
		p += l;
		*p++ = '\n';
	}
	int err = zf_ecrit_atomique(fichier, texte, total, 0600);
	free(texte);
	return err;
}

void zf_favoris_charge(struct zf_favoris *f) {
	char fichier[ZF_CHEMIN_MAX];
	memset(f, 0, sizeof(*f));
	if (!fichier_favoris(fichier, sizeof(fichier), false)) return;
	char *texte = zf_lit_fichier(fichier, NULL);
	if (!texte) {
		struct stat st;
		if (errno != ENOENT && lstat(fichier, &st) == 0) return;	/* illisible : ne pas l'écraser */
		/* premier lancement */
		static const char *const cles[] = { "DOCUMENTS", "DOWNLOAD", "PICTURES", "MUSIC", "VIDEOS" };
		char d[ZF_CHEMIN_MAX];
		for (size_t i = 0; i < sizeof(cles) / sizeof(cles[0]); i++)
			if (zf_dossier_xdg(cles[i], d, sizeof(d)) && stat(d, &st) == 0 && S_ISDIR(st.st_mode)) pousse(f, d);
		ecrit_favoris(f);
		return;
	}
	char *suite = NULL;
	for (char *ligne = strtok_r(texte, "\n", &suite); ligne; ligne = strtok_r(NULL, "\n", &suite))
		if (ligne[0] == '/' && !zf_favoris_contient(f, ligne)) pousse(f, ligne);
	free(texte);
}

void zf_favoris_libere(struct zf_favoris *f) {
	for (int i = 0; i < f->n; i++) free(f->chemins[i]);
	free(f->chemins);
	memset(f, 0, sizeof(*f));
}

bool zf_favoris_contient(const struct zf_favoris *f, const char *chemin) {
	for (int i = 0; i < f->n; i++)
		if (!strcmp(f->chemins[i], chemin)) return true;
	return false;
}

int zf_favoris_ajoute(struct zf_favoris *f, const char *chemin) {
	if (chemin[0] != '/' || strchr(chemin, '\n')) return EINVAL;
	if (zf_favoris_contient(f, chemin)) return EEXIST;
	if (!pousse(f, chemin)) return ENOMEM;
	return ecrit_favoris(f);
}

int zf_favoris_retire(struct zf_favoris *f, const char *chemin) {
	for (int i = 0; i < f->n; i++) {
		if (strcmp(f->chemins[i], chemin)) continue;
		free(f->chemins[i]);
		memmove(&f->chemins[i], &f->chemins[i + 1], (size_t)(f->n - i - 1) * sizeof(*f->chemins));
		f->n--;
		return ecrit_favoris(f);
	}
	return ENOENT;
}

bool zf_favoris_deplace(struct zf_favoris *f, const char *ancien, const char *nouveau) {
	bool change = false;
	size_t la = strlen(ancien);
	for (int i = 0; i < f->n; i++) {
		if (!zf_est_sous(f->chemins[i], ancien)) continue;
		char suivi[ZF_CHEMIN_MAX];
		int n = snprintf(suivi, sizeof(suivi), "%s%s", nouveau, f->chemins[i] + la);
		if (n <= 0 || (size_t)n >= sizeof(suivi)) continue;
		char *copie = strdup(suivi);
		if (!copie) continue;
		free(f->chemins[i]);
		f->chemins[i] = copie;
		change = true;
	}
	if (change) ecrit_favoris(f);
	return change;
}

/* ---- récents ---- */

static bool fichier_recents(char *sortie, size_t taille, bool cree) {
	char donnees[ZF_CHEMIN_MAX], dossier[ZF_CHEMIN_MAX];
	if (!zf_dossier_donnees(donnees, sizeof(donnees)) || !zf_joint(dossier, sizeof(dossier), donnees, "ztos"))
		return false;
	if (cree && zf_cree_dossiers(dossier, 0700)) return false;
	return zf_joint(sortie, taille, dossier, "recents");
}

/* Lit le journal tel quel (sans tri, sans contrôle d'existence). */
static int lit_recents(struct zf_recent **liste) {
	char fichier[ZF_CHEMIN_MAX];
	*liste = NULL;
	if (!fichier_recents(fichier, sizeof(fichier), false)) return 0;
	char *texte = zf_lit_fichier(fichier, NULL);
	if (!texte) return 0;
	struct zf_recent *l = NULL;
	int n = 0, cap = 0;
	char *suite = NULL;
	for (char *ligne = strtok_r(texte, "\n", &suite); ligne; ligne = strtok_r(NULL, "\n", &suite)) {
		char *tab = strchr(ligne, '\t');
		if (!tab || tab[1] != '/') continue;
		char *fin;
		long long quand = strtoll(ligne, &fin, 10);
		if (fin != tab || quand <= 0) continue;
		if (n == cap) {
			cap = cap ? cap * 2 : 64;
			struct zf_recent *plus = realloc(l, (size_t)cap * sizeof(*l));
			if (!plus) break;
			l = plus;
		}
		l[n].chemin = strdup(tab + 1);
		if (!l[n].chemin) break;
		l[n].ouvert_le = quand;
		n++;
	}
	free(texte);
	*liste = l;
	return n;
}

static int compare_recents(const void *a, const void *b) {
	const struct zf_recent *x = a, *y = b;
	if (x->ouvert_le != y->ouvert_le) return x->ouvert_le > y->ouvert_le ? -1 : 1;
	return strcmp(x->chemin, y->chemin);
}

/* Trie du plus récent au plus ancien et ne garde que la ligne la plus
 * récente de chaque chemin. Rend le nouveau nombre. */
static int range_recents(struct zf_recent *l, int n) {
	if (n > 1) qsort(l, (size_t)n, sizeof(*l), compare_recents);
	int garde = 0;
	for (int i = 0; i < n; i++) {
		bool deja = false;
		for (int j = 0; j < garde && !deja; j++) deja = !strcmp(l[j].chemin, l[i].chemin);
		if (deja) { free(l[i].chemin); continue; }
		l[garde++] = l[i];
	}
	return garde;
}

void zf_recents_libere(struct zf_recent *liste, int n) {
	for (int i = 0; i < n; i++) free(liste[i].chemin);
	free(liste);
}

int zf_recents_note(const char *chemin, int64_t maintenant) {
	if (chemin[0] != '/' || strchr(chemin, '\n') || maintenant <= 0) return EINVAL;
	char fichier[ZF_CHEMIN_MAX];
	if (!fichier_recents(fichier, sizeof(fichier), true)) return ENOENT;
	struct zf_recent *l;
	int n = lit_recents(&l);
	struct zf_recent *plus = realloc(l, (size_t)(n + 1) * sizeof(*l));
	if (!plus) { zf_recents_libere(l, n); return ENOMEM; }
	l = plus;
	l[n].chemin = strdup(chemin);
	if (!l[n].chemin) { zf_recents_libere(l, n); return ENOMEM; }
	l[n].ouvert_le = maintenant;
	n = range_recents(l, n + 1);
	int garde = n > RECENTS_MAX ? RECENTS_MAX : n;
	size_t total = 0;
	for (int i = 0; i < garde; i++) total += strlen(l[i].chemin) + 24;
	char *texte = malloc(total + 1);
	int err = ENOMEM;
	if (texte) {
		size_t p = 0;
		for (int i = 0; i < garde; i++)
			p += (size_t)snprintf(texte + p, total + 1 - p, "%lld\t%s\n", (long long)l[i].ouvert_le, l[i].chemin);
		err = zf_ecrit_atomique(fichier, texte, p, 0600);
		free(texte);
	}
	zf_recents_libere(l, n);
	return err;
}

int zf_recents_liste(struct zf_recent **liste, int64_t depuis) {
	struct zf_recent *l;
	int n = lit_recents(&l);
	n = range_recents(l, n);
	int garde = 0;
	for (int i = 0; i < n; i++) {
		struct stat st;
		if (l[i].ouvert_le < depuis || lstat(l[i].chemin, &st) < 0) { free(l[i].chemin); continue; }
		l[garde++] = l[i];
	}
	if (!garde) { free(l); l = NULL; }
	*liste = l;
	return garde;
}

void zf_recents_vide(void) {
	char fichier[ZF_CHEMIN_MAX];
	if (fichier_recents(fichier, sizeof(fichier), false)) unlink(fichier);
}
