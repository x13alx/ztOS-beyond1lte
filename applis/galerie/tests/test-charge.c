// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : essai de charge, 20 000 médias factices (suite 1 du
 * shell 25). Ne fait rien sans GALERIE_CHARGE=1 (la série rapide reste
 * rapide) ; lancé par tests/charge.sh. Mesure l'ouverture (balayage et
 * lecture des en-têtes), le défilement de la chronologie (pages rendues à
 * plusieurs hauteurs, vignettes faites), le pincement de 4 à 3 puis à 6, la
 * corbeille (100 médias jetés, la page commune ouverte, tout restauré), et la
 * mémoire : rien au-dessus de 300 Mo.
 * Les fichiers : 200 vraies photos JPEG de 160 × 120, recopiées sous 20 000
 * noms, datées sur deux ans (24 mois dans la chronologie).
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <ftw.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "ecran.h"

#define N_MEDIAS	20000
#define N_MODELES	200
#define PLAFOND_KO	(300 * 1024)

static int ko;
static char maison[4096];

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static int effacer(const char *chemin, const struct stat *st, int type, struct FTW *f) {
	(void)st;
	(void)f;
	return type == FTW_DP ? rmdir(chemin) : unlink(chemin);
}

static double maintenant_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

/* la mémoire du processus, en Ko : en ce moment (VmRSS), au plus haut (VmHWM) */
static long memoire(const char *cle) {
	char l[256];
	long v = -1;
	FILE *f = fopen("/proc/self/status", "r");
	while (f && fgets(l, sizeof(l), f)) {
		if (!strncmp(l, cle, strlen(cle))) v = atol(l + strlen(cle) + 1);
	}
	if (f) fclose(f);
	return v;
}

/* une vraie photo JPEG d'une teinte, dans un tampon */
static gchar *modele(int k, gsize *n) {
	GdkPixbuf *p = gdk_pixbuf_new(GDK_COLORSPACE_RGB, FALSE, 8, 160, 120);
	guchar *px = gdk_pixbuf_get_pixels(p);
	int pas = gdk_pixbuf_get_rowstride(p);
	for (int y = 0; y < 120; y++) {
		for (int x = 0; x < 160; x++) {
			guchar *o = px + y * pas + x * 3;
			o[0] = (guchar)(k * 37 + x);
			o[1] = (guchar)(k * 91 + y * 2);
			o[2] = (guchar)(k * 13 + (x ^ y));
		}
	}
	gchar *b = NULL;
	gdk_pixbuf_save_to_buffer(p, &b, n, "jpeg", NULL, "quality", "80", NULL);
	g_object_unref(p);
	return b;
}

static void poser_medias(void) {
	char d[4300], c[4400];
	gchar *m[N_MODELES];
	gsize nm[N_MODELES];
	for (int k = 0; k < N_MODELES; k++) m[k] = modele(k, &nm[k]);
	time_t t0 = time(NULL);
	for (int i = 0; i < N_MEDIAS; i++) {
		/* 100 dossiers de 200 fichiers */
		snprintf(d, sizeof(d), "%s/Pictures/lot-%03d", maison, i / 200);
		if (i % 200 == 0) gal_mkdir_p(d, 0700);
		snprintf(c, sizeof(c), "%s/photo-%05d.jpg", d, i);
		int fd = open(c, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
		if (fd < 0) continue;
		if (write(fd, m[i % N_MODELES], nm[i % N_MODELES]) < 0) {
		}
		close(fd);
		/* sur deux ans : une photo toutes les heures environ */
		struct timespec t[2];
		t[0].tv_sec = t[1].tv_sec = t0 - (time_t)i * 3150;
		t[0].tv_nsec = t[1].tv_nsec = 0;
		utimensat(AT_FDCWD, c, t, 0);
	}
	for (int k = 0; k < N_MODELES; k++) g_free(m[k]);
}

static double rendre(int page, double scroll) {
	char chemin[1024], s[32];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/charge.png", sortie ? sortie : "/tmp");
	snprintf(s, sizeof(s), "%.0f", scroll);
	if (scroll > 0) setenv("ZMC_RENDER_SCROLL", s, 1);
	else unsetenv("ZMC_RENDER_SCROLL");
	double a = maintenant_ms();
	zmc_render_png(&galerie_appli, page, 664, chemin);
	vig_attendre();
	zmc_render_png(&galerie_appli, page, 664, chemin);	/* avec les vignettes */
	double b = maintenant_ms();
	unsetenv("ZMC_RENDER_SCROLL");
	return b - a;
}

int main(void) {
	if (!getenv("GALERIE_CHARGE")) {
		printf("SAUTÉ test-charge (GALERIE_CHARGE=1 pour le lancer : tests/charge.sh)\n");
		return 0;
	}
	const char *base = getenv("HOME");
	snprintf(maison, sizeof(maison), "%s/charge-XXXXXX", base ? base : "/tmp");
	if (!mkdtemp(maison)) {
		perror("mkdtemp");
		return 1;
	}
	setenv("HOME", maison, 1);
	char cfg[4300];
	snprintf(cfg, sizeof(cfg), "%s/.config/ztmetro", maison);
	gal_mkdir_p(cfg, 0700);

	double a = maintenant_ms();
	poser_medias();
	printf("MESURE poser %d fichiers : %.0f ms\n", N_MEDIAS, maintenant_ms() - a);

	/* l'ouverture : balayage, lecture des en-têtes, première liste */
	a = maintenant_ms();
	verifie(galerie_init() == 0, "galerie_init");
	travail_attendre();
	galerie_recharger();
	double ouvrir = maintenant_ms() - a;
	printf("MESURE ouverture (balayage, en-têtes, liste) : %.0f ms\n", ouvrir);
	verifie(galerie_compte(P_CHRONO) == N_MEDIAS, "les 20 000 médias dans la chronologie");
	printf("MESURE mémoire après l'ouverture : %ld Ko (pic %ld Ko)\n", memoire("VmRSS:"), memoire("VmHWM:"));

	/* le défilement : la chronologie rendue en haut, au milieu, en bas */
	zmc.page = P_CHRONO;
	double haut = rendre(P_CHRONO, 0);
	double milieu = rendre(P_CHRONO, 200000);
	double loin = rendre(P_CHRONO, 900000);
	printf("MESURE chronologie rendue, vignettes faites : haut %.0f ms, milieu %.0f ms, loin %.0f ms\n",
		haut, milieu, loin);

	/* le pincement */
	a = maintenant_ms();
	galerie_pincer(0, 1, 180, 300);
	galerie_pincer(1, 1.3, 180, 300);
	galerie_pincer(2, 1.3, 180, 300);
	double p3 = maintenant_ms() - a;
	verifie(galerie_colonnes() == 3, "pincement : 3 par ligne");
	a = maintenant_ms();
	galerie_pincer(0, 1, 180, 300);
	for (double r = 0.75; r > 0.3; r *= 0.75) galerie_pincer(1, r, 180, 300);
	galerie_pincer(2, 0.3, 180, 300);
	double p6 = maintenant_ms() - a;
	verifie(galerie_colonnes() == 6, "pincement : 6 par ligne");
	double rendu6 = rendre(P_CHRONO, 0);
	printf("MESURE pincement 4 -> 3 : %.1f ms ; 3 -> 6 : %.1f ms ; page à 6 rendue : %.0f ms\n", p3, p6, rendu6);

	/* la corbeille : 100 médias jetés, la page commune, tout restauré */
	a = maintenant_ms();
	for (int k = 0; k < 100; k++) {
		zmc.page = P_CHRONO;
		galerie_appli.hold(ACT_TUILE, 0);
		galerie_appli.activate(ACT_MENU, MENU_JETER);
	}
	double jeter = maintenant_ms() - a;
	verifie(galerie_compte(P_CHRONO) == N_MEDIAS - 100, "100 médias jetés");
	a = maintenant_ms();
	zmc.page = P_PARAMS;
	galerie_appli.activate(ACT_CORBEILLE, 0);
	double page = rendre(P_CORBEILLE, 0);
	double ouvrir_corb = maintenant_ms() - a;
	verifie(galerie_compte(P_CORBEILLE) == 100, "la page de la corbeille les montre");
	a = maintenant_ms();
	galerie_appli.activate(ACT_CV_PLUS, 0);
	galerie_appli.activate(ACT_MENU, CV_TOUT);
	galerie_appli.activate(ACT_CV_RESTAURER, 0);
	double restaurer = maintenant_ms() - a;
	verifie(galerie_compte(P_CHRONO) == N_MEDIAS && galerie_compte(P_CORBEILLE) == 0, "tout restauré");
	printf("MESURE corbeille : jeter 100 %.0f ms ; ouvrir la page %.0f ms (rendu %.0f) ; tout restaurer %.0f ms\n",
		jeter, ouvrir_corb, page, restaurer);

	long pic = memoire("VmHWM:");
	printf("MESURE mémoire à la fin : %ld Ko (pic %ld Ko)\n", memoire("VmRSS:"), pic);
	verifie(pic > 0 && pic < PLAFOND_KO, "pic de mémoire sous 300 Mo");
	galerie_fin();
	/* le dossier personnel de l'essai (20 000 fichiers, fait par lui-même
	 * dans le dossier de construction) : effacé, sans suivre de lien */
	if (strstr(maison, "/charge-")) nftw(maison, effacer, 64, FTW_DEPTH | FTW_PHYS);
	printf("%s test-charge (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
