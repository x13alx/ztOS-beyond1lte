// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : les petits utilitaires. Chemins XDG (et leurs
 * refus), dossiers en 0700, écriture atomique, lecture bornée, pliage de
 * recherche, ordre des noms, lancement d'un programme, taille lisible, date
 * relative et durée en anglais et en français.
 * Tout se passe dans un dossier d'essai qui sert de HOME.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <sys/stat.h>
#include <time.h>
#include "zc.h"
#include "zc-tri.h"
#include "s06-essai.h"

static int mode_de(const char *chemin)
{
	struct stat st;
	return stat(chemin, &st) == 0 ? (int)(st.st_mode & 07777) : -1;
}

static int cmp(const void *a, const void *b)
{
	return zc_comparer_noms(*(const char *const *)a, *(const char *const *)b);
}

static int cmp_cles(const void *a, const void *b)
{
	return zc_comparer_cles(*(const char *const *)a, *(const char *const *)b);
}

static int restes(const char *dossier, const char *prefixe)
{
	char cmd[512];
	snprintf(cmd, sizeof(cmd), "ls -a '%s' | grep -c '^%s\\.' > /dev/null", dossier, prefixe);
	return system(cmd) == 0;
}

int main(void)
{
	const char *d = dossier_essai();
	char c[512], attendu[512];

	/* ---- 1. chemins ---- */
	VRAI(zc_chemin_donnees(c, sizeof(c), "galerie", "galerie.db"), "chemin des données");
	snprintf(attendu, sizeof(attendu), "%s/.local/share/ztos/galerie/galerie.db", d);
	VRAI(strcmp(c, attendu) == 0, "données par défaut : %s", c);
	snprintf(attendu, sizeof(attendu), "%s/.local/share/ztos/galerie", d);
	VRAI(mode_de(attendu) == 0700, "dossier créé en 0700 (%o)", mode_de(attendu));
	VRAI(zc_chemin_cache(c, sizeof(c), "galerie", NULL), "cache, le dossier lui-même");
	snprintf(attendu, sizeof(attendu), "%s/.cache/ztos/galerie", d);
	VRAI(strcmp(c, attendu) == 0 && mode_de(c) == 0700, "cache : %s", c);
	VRAI(zc_chemin_reglages(c, sizeof(c), "horloge", ""), "réglages, nom vide");
	snprintf(attendu, sizeof(attendu), "%s/.config/ztos/horloge", d);
	VRAI(strcmp(c, attendu) == 0, "réglages : %s", c);
	snprintf(attendu, sizeof(attendu), "%s/xdg", d);
	setenv("XDG_DATA_HOME", attendu, 1);
	VRAI(zc_chemin_donnees(c, sizeof(c), "musique", "m.db"), "XDG_DATA_HOME");
	snprintf(attendu, sizeof(attendu), "%s/xdg/ztos/musique/m.db", d);
	VRAI(strcmp(c, attendu) == 0, "XDG_DATA_HOME suivi : %s", c);
	setenv("XDG_DATA_HOME", "relatif/ignoré", 1);
	VRAI(zc_chemin_donnees(c, sizeof(c), "musique", "m.db") && strstr(c, "/.local/share/ztos/musique/m.db"),
		"XDG relatif ignoré : %s", c);
	unsetenv("XDG_DATA_HOME");
	VRAI(!zc_chemin_donnees(c, sizeof(c), "..", "x") && c[0] == '\0', "appli « .. » refusée");
	VRAI(!zc_chemin_donnees(c, sizeof(c), "a/b", "x"), "appli avec « / » refusée");
	VRAI(!zc_chemin_donnees(c, sizeof(c), "", "x") && !zc_chemin_donnees(c, sizeof(c), NULL, "x"), "appli vide refusée");
	VRAI(!zc_chemin_donnees(c, sizeof(c), "a", "../../evade"), "nom avec « .. » refusé");
	VRAI(!zc_chemin_donnees(c, sizeof(c), "a", "/etc/passwd"), "nom absolu refusé");
	VRAI(!zc_chemin_donnees(c, 10, "galerie", "galerie.db") && c[0] == '\0', "trop long pour la sortie : faux, sortie vide");
	VRAI(!zc_chemin_donnees(NULL, 0, "galerie", "x"), "sortie NULL");
	snprintf(attendu, sizeof(attendu), "%s/un/deux/trois/", d);
	VRAI(zc_creer_dossier(attendu) && mode_de(attendu) == 0700, "mkdir -p, barre finale");
	VRAI(zc_creer_dossier(attendu), "dossier déjà là : vrai");
	snprintf(attendu, sizeof(attendu), "%s/fichier", d);
	FILE *f = fopen(attendu, "w");
	fclose(f);
	VRAI(!zc_creer_dossier(attendu), "un fichier à sa place : faux");
	VRAI(!zc_creer_dossier("") && !zc_creer_dossier(NULL), "chemin vide");

	/* ---- 2. écriture atomique, lecture ---- */
	snprintf(c, sizeof(c), "%s/a.txt", d);
	VRAI(zc_ecrire_atomique(c, "bonjour", 7, 0600), "écriture");
	size_t t = 0;
	char *lu = zc_lire_fichier(c, 100, &t);
	VRAI(lu && t == 7 && strcmp(lu, "bonjour") == 0, "relu");
	free(lu);
	VRAI(mode_de(c) == 0600, "mode 0600 (%o)", mode_de(c));
	VRAI(zc_ecrire_atomique(c, "au revoir", 9, 0644) && mode_de(c) == 0644, "remplacé, mode 0644");
	lu = zc_lire_fichier(c, 100, &t);
	VRAI(lu && strcmp(lu, "au revoir") == 0, "nouveau contenu");
	free(lu);
	VRAI(!restes(d, "a.txt"), "aucun fichier temporaire laissé");
	VRAI(zc_ecrire_atomique(c, NULL, 0, 0600), "fichier vide");
	lu = zc_lire_fichier(c, 100, &t);
	VRAI(lu && t == 0 && lu[0] == '\0', "vide relu");
	free(lu);
	snprintf(c, sizeof(c), "%s/absent/a.txt", d);
	VRAI(!zc_ecrire_atomique(c, "x", 1, 0600), "dossier absent : faux");
	snprintf(c, sizeof(c), "%s/a.txt", d);
	VRAI(zc_ecrire_atomique(c, "0123456789", 10, 0600), "dix octets");
	VRAI(zc_lire_fichier(c, 9, &t) == NULL && t == 0, "plus gros que max : NULL");
	lu = zc_lire_fichier(c, 10, NULL);
	VRAI(lu && strlen(lu) == 10, "juste max : lu");
	free(lu);
	lu = zc_lire_fichier("/proc/self/status", 1 << 20, &t);
	VRAI(lu && t > 100 && strstr(lu, "Pid:"), "/proc (taille annoncée nulle) : lu en entier (%zu)", t);
	free(lu);
	VRAI(zc_lire_fichier("/proc/self/status", 10, &t) == NULL, "/proc plus gros que max : NULL");
	VRAI(zc_lire_fichier("/absent/x", 10, &t) == NULL && zc_lire_fichier(d, 10, &t) == NULL
		&& zc_lire_fichier(NULL, 10, &t) == NULL, "absent, dossier, NULL");

	/* ---- 3. pliage ---- */
	static const struct { const char *de, *vers; } pl[] = {
		{ "Élodie", "elodie" }, { "ÉCOLE", "ecole" }, { "Cœur", "coeur" }, { "Straße", "strasse" },
		{ "Ærø", "aero" }, { "  deux   mots\tici  ", "deux mots ici" }, { "l’été", "l'ete" },
		{ "Façade naïve", "facade naive" }, { "Łódź", "lodz" }, { "Dvořák", "dvorak" },
		{ "Ελλάδα", "ελλάδα" }, { "МОСКВА", "москва" }, { "Ёж", "ёж" }, { "ﬁn", "fin" },
		{ "e\xcc\x81t\xc3\xa9", "ete" },                 /* « e » + accent combinant */
		{ "12 h 30", "12 h 30" }, { "", "" }, { "a\xff" "b", "ab" },  /* octet invalide sauté */
		{ "nbsp\xc2\xa0" "et\xe2\x80\xaf" "fine", "nbsp et fine" }, { "Ŀ", "l" }, { "日本", "日本" },
	};
	for (unsigned i = 0; i < sizeof(pl) / sizeof(pl[0]); i++) {
		zc_plier(c, sizeof(c), pl[i].de);
		VRAI(strcmp(c, pl[i].vers) == 0, "plier « %s » : « %s » (attendu « %s »)", pl[i].de, c, pl[i].vers);
	}
	zc_plier(c, sizeof(c), NULL);
	VRAI(c[0] == '\0', "plier NULL");
	zc_plier(c, 4, "Cœur");             /* « coe » + 0 */
	VRAI(strcmp(c, "coe") == 0, "plier tronqué : %s", c);
	zc_plier(c, 3, "日本");              /* un caractère de 3 octets ne tient pas */
	VRAI(c[0] == '\0', "jamais un caractère coupé");
	zc_plier(c, 6, "ab   cd");
	VRAI(strcmp(c, "ab cd") == 0, "espaces dans la limite : %s", c);

	/* ---- 4. ordre des noms ---- */
	const char *noms[] = { "zoé", "Émile", "adam", "Éa", "ève", "Ève", "eve", "Zack", "Bob" };
	qsort(noms, 9, sizeof(noms[0]), cmp);
	VRAI(strcmp(noms[0], "adam") == 0 && strcmp(noms[1], "Bob") == 0 && strcmp(noms[2], "Éa") == 0
		&& strcmp(noms[3], "Émile") == 0 && strcmp(noms[7], "Zack") == 0 && strcmp(noms[8], "zoé") == 0,
		"ordre : %s %s %s %s ... %s %s", noms[0], noms[1], noms[2], noms[3], noms[7], noms[8]);
	VRAI(zc_comparer_noms("ève", "eve") != 0 && zc_comparer_noms("ève", "ève") == 0, "égalité stricte seulement à l'identique");
	/* l'ordre naturel (demande du shell 22) */
	const char *nat[] = { "IMG_10.jpg", "img_2.jpg", "IMG_1.jpg", "img_007.jpg", "img_7.jpg", "img_7b.jpg",
		"img_20261208_143210.jpg", "img_.jpg", "img_99999999999999999999999.jpg", "img_100000000000000000000000.jpg" };
	qsort(nat, 10, sizeof(nat[0]), cmp);
	VRAI(strcmp(nat[0], "img_.jpg") == 0 && strcmp(nat[1], "IMG_1.jpg") == 0 && strcmp(nat[2], "img_2.jpg") == 0
		&& strcmp(nat[3], "img_7.jpg") == 0 && strcmp(nat[4], "img_007.jpg") == 0 && strcmp(nat[5], "img_7b.jpg") == 0
		&& strcmp(nat[6], "IMG_10.jpg") == 0 && strcmp(nat[7], "img_20261208_143210.jpg") == 0
		&& strcmp(nat[8], "img_99999999999999999999999.jpg") == 0 && strcmp(nat[9], "img_100000000000000000000000.jpg") == 0,
		"ordre naturel : %s %s %s %s %s %s %s %s ...", nat[0], nat[1], nat[2], nat[3], nat[4], nat[5], nat[6], nat[7]);
	VRAI(zc_comparer_noms("a2", "a10") < 0 && zc_comparer_noms("a10", "a2") > 0 && zc_comparer_noms("a02", "a2") > 0,
		"deux à dix, zéros en tête après");

	/* les clés de tri (demande 8 du shell 22) : le même ordre que
	 * zc_comparer_noms, sur toutes les paires d'un corpus */
	{
		static const char *const durs[] = { "Été", "ete", "été", "ETE", "Cœur", "coeur", "Straße", "strasse", "a", "ab",
			"a b", "a1", "a01", "a001", "a12", "a2", "photo 7.jpg", "photo 007.jpg", "photo 10.jpg", "Ærø", "aero",
			"ﬁn", "fin", "", "l’été", "l'ete", "Zoé", "zoe", "img_20261208_143210.jpg", "IMG_20261208_143210.jpg" };
		enum { N_DURS = sizeof(durs) / sizeof(durs[0]), N_CORPUS = 260 };
		static const char *const morceaux[] = { "a", "b", "é", "E", "œ", "1", "0", "9", "10", "007", " ", "_", "Z", "ß", "x" };
		char corpus[N_CORPUS][32];
		uint64_t g = 0x9E3779B97F4A7C15ULL;
		for (int i = 0; i < N_CORPUS; i++) {
			if (i < N_DURS) {
				snprintf(corpus[i], sizeof(corpus[i]), "%s", durs[i]);
				continue;
			}
			corpus[i][0] = '\0';
			int k = 1 + (int)(g % 5);
			for (int j = 0; j < k; j++) {
				g ^= g << 13; g ^= g >> 7; g ^= g << 17;
				strncat(corpus[i], morceaux[g % (sizeof(morceaux) / sizeof(morceaux[0]))], sizeof(corpus[i]) - strlen(corpus[i]) - 1);
			}
		}
		static char cles[N_CORPUS][80];
		for (int i = 0; i < N_CORPUS; i++)
			zc_cle_nom(cles[i], sizeof(cles[i]), corpus[i]);
		int ecarts = 0;
		for (int i = 0; i < N_CORPUS; i++)
			for (int j = 0; j < N_CORPUS; j++) {
				int a = zc_comparer_noms(corpus[i], corpus[j]), b = zc_comparer_cles(cles[i], cles[j]);
				if ((a > 0) - (a < 0) != (b > 0) - (b < 0)) {
					if (ecarts < 5)
						printf("  écart : « %s » / « %s » : noms %d, clés %d\n", corpus[i], corpus[j], a, b);
					ecarts++;
				}
			}
		VRAI(ecarts == 0, "clés de tri : même ordre que zc_comparer_noms sur %d paires (%d écarts)", N_CORPUS * N_CORPUS, ecarts);
		char courte[8];
		VRAI(zc_cle_nom(courte, sizeof(courte), "Élodie-longue") == 7 && strlen(courte) == 7, "clé coupée à la place donnée");
		VRAI(zc_cle_nom(NULL, 0, "x") == 0 && zc_comparer_cles(NULL, "") == 0, "clés : NULL");

		/* le gain : 20 000 noms triés par zc_comparer_noms, puis par clés
		 * (les clés faites comprises) ; temps processeur du fil */
		enum { N_TRI = 20000 };
		char (*noms20)[40] = malloc(sizeof(*noms20) * N_TRI);
		char (*cles20)[84] = malloc(sizeof(*cles20) * N_TRI);
		const char **p1 = malloc(sizeof(*p1) * N_TRI), **p2 = malloc(sizeof(*p2) * N_TRI);
		for (int i = 0; i < N_TRI; i++) {
			g ^= g << 13; g ^= g >> 7; g ^= g << 17;
			snprintf(noms20[i], sizeof(noms20[i]), "Photo %s %llu.jpg", (g & 1) ? "été" : "Ete", (unsigned long long)(g % 100000));
			p1[i] = noms20[i];
		}
		struct timespec t0, t1, t2;
		clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t0);
		qsort(p1, N_TRI, sizeof(p1[0]), cmp);
		clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t1);
		for (int i = 0; i < N_TRI; i++) {
			zc_cle_nom(cles20[i], sizeof(cles20[i]), noms20[i]);
			p2[i] = cles20[i];
		}
		qsort(p2, N_TRI, sizeof(p2[0]), cmp_cles);
		clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t2);
		double avant = (t1.tv_sec - t0.tv_sec) * 1e3 + (t1.tv_nsec - t0.tv_nsec) / 1e6;
		double apres = (t2.tv_sec - t1.tv_sec) * 1e3 + (t2.tv_nsec - t1.tv_nsec) / 1e6;
		printf("  tri de %d noms : %.0f ms par zc_comparer_noms, %.0f ms par clés (clés faites comprises)\n", N_TRI, avant, apres);
		int memes = 1;
		for (int i = 0; i < N_TRI; i++)
			memes &= strncmp(p2[i] + strlen(p2[i]) - strlen(p1[i]), p1[i], strlen(p1[i])) == 0;
		VRAI(memes, "20 000 noms : le même ordre par clés");
		VRAI(apres * 3 < avant, "le tri par clés au moins trois fois plus rapide (%.0f contre %.0f ms)", apres, avant);
		free(noms20);
		free(cles20);
		free(p1);
		free(p2);
	}

	/* ---- 5. lancer ---- */
	snprintf(c, sizeof(c), "%s/lance", d);
	char script[2000];
	/* écrit à côté puis renommé : quand le fichier existe, il est complet
	 * (relevé du shell 3 : sous qemu, l'essai lisait un fichier encore vide) */
	snprintf(script, sizeof(script), "echo ok > '%s.part' && mv '%s.part' '%s'", c, c, c);
	const char *argv[] = { "sh", "-c", script, NULL };
	VRAI(zc_lancer(argv), "sh lancé");
	for (int i = 0; i < 1000 && access(c, F_OK) != 0; i++)       /* 10 s au plus : qemu est lent */
		usleep(10000);
	lu = zc_lire_fichier(c, 100, NULL);
	VRAI(lu && strcmp(lu, "ok\n") == 0, "le programme lancé a tourné");
	free(lu);
	const char *absent[] = { "/absent/programme", NULL };
	VRAI(!zc_lancer(absent), "programme absent : faux");
	VRAI(!zc_lancer(NULL), "argv NULL : faux");

	/* ---- 6. taille, date, durée, en anglais ---- */
	setenv("LANG", "C", 1);
	setenv("TZ", "UTC", 1);
	tzset();
	zt_lang_reload();
	static const struct { uint64_t o; const char *en, *fr; } ta[] = {
		{ 0, "0 B", "0 o" }, { 512, "512 B", "512 o" }, { 1023, "1023 B", "1023 o" }, { 1024, "1 KB", "1 Ko" },
		{ 1536, "1.5 KB", "1,5 Ko" }, { 2516582, "2.4 MB", "2,4 Mo" }, { 2097152, "2 MB", "2 Mo" },
		{ 1288490189, "1.2 GB", "1,2 Go" }, { 160432128, "153 MB", "153 Mo" }, { 1023 * 1024, "1 MB", "1 Mo" },
		{ 1000 * 1024 - 1, "1000 KB", "1000 Ko" }, { 104857600, "100 MB", "100 Mo" }, { 99 * 1048576 + 1000000, "100 MB", "100 Mo" },
		{ 5ULL << 40, "5 TB", "5 To" }, { 18446744073709551615ULL, "16777216 TB", "16777216 To" },
	};
	for (unsigned i = 0; i < sizeof(ta) / sizeof(ta[0]); i++) {
		zc_taille_lisible(c, sizeof(c), ta[i].o);
		VRAI(strcmp(c, ta[i].en) == 0, "%llu octets : « %s » (attendu « %s »)", (unsigned long long)ta[i].o, c, ta[i].en);
	}
	static const struct { int64_t s; const char *v; } du[] = {
		{ 0, "0:00" }, { 7, "0:07" }, { 187, "3:07" }, { 3765, "1:02:45" }, { -5, "0:00" }, { 360000, "100:00:00" },
	};
	for (unsigned i = 0; i < sizeof(du) / sizeof(du[0]); i++) {
		zc_duree(c, sizeof(c), du[i].s);
		VRAI(strcmp(c, du[i].v) == 0, "durée %lld : %s", (long long)du[i].s, c);
	}
	/* maintenant : mercredi 16 décembre 2026, 15:00 UTC */
	const time_t m = 1797433200;
	static const struct { time_t q; const char *en, *fr; } da[] = {
		{ m, "just now", "just now" }, { m - 30, "just now", "just now" }, { m + 30, "just now", "just now" },
		{ m - 5 * 60, "5 min ago", "5 min ago" }, { m - 59 * 60, "59 min ago", "59 min ago" },
		{ m - 3 * 3600, "12:00 PM", "12:00" }, { m + 2 * 3600, "5:00 PM", "17:00" },
		{ m - 16 * 3600, "yesterday", "yesterday" }, { m - 39 * 3600, "yesterday", "yesterday" },
		{ m - 2 * 86400, "Monday", "lundi" }, { m - 6 * 86400, "Thursday", "jeudi" },
		{ m - 13 * 86400, "Dec 3", "3 déc." }, { m - 380 * 86400, "Dec 1, 2025", "1 déc. 2025" },
		{ m + 30 * 86400, "Jan 15, 2027", "15 janv. 2027" },
	};
	for (unsigned i = 0; i < sizeof(da) / sizeof(da[0]); i++) {
		zc_date_relative(c, sizeof(c), da[i].q, m);
		VRAI(strcmp(c, da[i].en) == 0, "date %+ld s : « %s » (attendu « %s »)", (long)(da[i].q - m), c, da[i].en);
	}

	/* ---- 7. en français (la langue du fichier de configuration) ---- */
	char conf[600];
	snprintf(conf, sizeof(conf), "%s/.config/ztmetro", d);
	zc_creer_dossier(conf);
	snprintf(conf, sizeof(conf), "%s/.config/ztmetro/config", d);
	VRAI(zc_ecrire_atomique(conf, "language = fr\n", 14, 0600), "configuration en français");
	zt_lang_reload();
	VRAI(zt_lang() == ZT_FR, "langue : français");
	for (unsigned i = 0; i < sizeof(ta) / sizeof(ta[0]); i++) {
		zc_taille_lisible(c, sizeof(c), ta[i].o);
		VRAI(strcmp(c, ta[i].fr) == 0, "%llu octets : « %s » (attendu « %s »)", (unsigned long long)ta[i].o, c, ta[i].fr);
	}
	/* les trois clés nouvelles restent en anglais tant que commun/langue-fr.h
	 * ne les a pas : on ne compare que les autres */
	for (unsigned i = 0; i < sizeof(da) / sizeof(da[0]); i++) {
		zc_date_relative(c, sizeof(c), da[i].q, m);
		if (strcmp(da[i].fr, da[i].en) != 0)
			VRAI(strcmp(c, da[i].fr) == 0, "date %+ld s : « %s » (attendu « %s »)", (long)(da[i].q - m), c, da[i].fr);
	}
	zc_taille_lisible(c, 4, 2516582);
	VRAI(strlen(c) == 3, "taille tronquée proprement");
	zc_date_relative(NULL, 0, m, m);
	zc_duree(NULL, 0, 5);

	fin_dossier_essai();
	BILAN("test-util");
}
