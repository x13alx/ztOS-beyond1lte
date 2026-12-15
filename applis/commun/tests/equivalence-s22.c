// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS : les doubles des Fichiers (shell 22) face aux pièces communes, pour
 * que leur passage sur zc-util soit sûr (suite 1 du shell 6). Compile leur
 * zf-texte.c tel quel (equivalence-s22.sh) et compare, sur un même corpus :
 * zf_plie et zc_plier, zf_compare_naturel et zc_comparer_noms,
 * zf_taille_lisible et zc_taille_lisible. Chaque écart est imprimé. Ce n'est
 * pas un essai de check-commun (le Makefile ne le prend pas).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "zf-texte.h"
#include "zc.h"

static const char *const noms[] = {
	"Élodie", "élodie", "ELODIE", "Cœur", "coeur", "Straße", "strasse", "Ærø", "l’été", "l'ete",
	"Façade naïve", "Łódź", "Dvořák", "Ελλάδα", "МОСКВА", "ﬁn", "e\xcc\x81t\xc3\xa9",
	"  deux   mots ", "photo 2.jpg", "photo 10.jpg", "photo 007.jpg", "photo 7.jpg", "IMG_20261208_143210.jpg",
	"img_9.jpg", "a\xff" "b", "nbsp\xc2\xa0" "x", "日本", "Zoé", "zoe", "Ève", "eve", "Émile", "Éa", "adam", "Bob",
	"archive.tar.gz", "archive-2.tar.gz", "README", "readme", ".bashrc", "_tmp", "~sauvegarde", "100", "99", "",
};
#define N (int)(sizeof(noms) / sizeof(noms[0]))

static int signe(int x) { return (x > 0) - (x < 0); }

int main(void)
{
	int ecarts_pli = 0, ecarts_ordre = 0, ecarts_taille = 0;
	char a[256], b[256];

	setenv("LANG", "fr_FR.UTF-8", 1);
	for (int i = 0; i < N; i++) {
		zf_plie(a, sizeof(a), noms[i]);
		zc_plier(b, sizeof(b), noms[i]);
		if (strcmp(a, b)) {
			ecarts_pli++;
			printf("pliage « %s » : zf « %s », zc « %s »\n", noms[i], a, b);
		}
	}
	for (int i = 0; i < N; i++)
		for (int j = 0; j < N; j++) {
			int f = signe(zf_compare_naturel(noms[i], noms[j])), c = signe(zc_comparer_noms(noms[i], noms[j]));
			if (f != c) {
				if (ecarts_ordre < 25)
					printf("ordre « %s » / « %s » : zf %d, zc %d\n", noms[i], noms[j], f, c);
				ecarts_ordre++;
			}
		}
	static const int64_t tailles[] = { 0, 1, 512, 1023, 1024, 1536, 10240, 39845888, 100863795, 2516582,
		1073741824, 1288490189, 5497558138880LL, -5 };
	for (unsigned i = 0; i < sizeof(tailles) / sizeof(tailles[0]); i++) {
		char t[24];
		zf_taille_lisible(tailles[i], t);
		zc_taille_lisible(b, sizeof(b), tailles[i] < 0 ? 0 : (uint64_t)tailles[i]);
		if (strcmp(t, b)) {
			ecarts_taille++;
			printf("taille %lld : zf « %s », zc « %s »\n", (long long)tailles[i], t, b);
		}
	}
	printf("écarts : pliage %d (sur %d), ordre %d (sur %d paires), taille %d\n", ecarts_pli, N, ecarts_ordre, N * N,
		ecarts_taille);
	return 0;
}
