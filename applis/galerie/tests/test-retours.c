// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : un essai par retour de x13alx sur l'image b (suite de
 * 20 h 50 du shell 25), sur un écran simulé (vue_essai_ecran) : les
 * animations et la minuterie y suivent le chemin du téléphone, l'essai fait
 * passer les images d'écran et les tics, chacun mesuré (16 ms au plus).
 *   1. « … » puis « détails » : le volet s'ouvre, l'appli répond ;
 *   2. le diaporama : il démarre, avance, s'arrête au bout ;
 * Des captures d'écran de 1440 × 3040, comme celles de x13alx.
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
#include "ecran.h"

#define N_CAPTURES	4
#define TRAME_MS	16.0

static int ko;
static char maison[4096];

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

/* Une limite de temps : sous ASan ou ThreadSanitizer (GALERIE_ANALYSEUR,
 * posé par tests/analyseurs.sh), le code tourne plusieurs fois plus lentement
 * : la limite y est dite, pas comptée. */
/* Le banc est chargé quand la charge moyenne d'une minute passe le nombre de
 * processeurs (d'autres shells construisent une image sous émulation) : les
 * temps n'y disent rien de la Galerie. */
static bool banc_charge(void) {
	double c = 0;
	FILE *f = fopen("/proc/loadavg", "r");
	if (f) {
		if (fscanf(f, "%lf", &c) != 1) c = 0;
		fclose(f);
	}
	long n = sysconf(_SC_NPROCESSORS_ONLN);
	return n > 0 && c > n;
}

static void verifie_temps(bool vrai, const char *quoi) {
	if (!vrai && getenv("GALERIE_ANALYSEUR")) {
		printf("AV %s (sous analyseur : temps non compté)\n", quoi);
		return;
	}
	if (!vrai && banc_charge()) {
		printf("AV %s (banc chargé par d'autres : temps non compté)\n", quoi);
		return;
	}
	/* une durée ne se juge qu'au banc natif, jamais sous émulation (ZT_EMULE :
	 * construction de l'image en arm64 sous qemu ; shell 1, 2026-12-14) */
	if (!vrai && getenv("ZT_EMULE")) {
		printf("AV %s (sous émulation : temps non compté)\n", quoi);
		return;
	}
	verifie(vrai, quoi);
}

static int effacer(const char *chemin, const struct stat *st, int type, struct FTW *f) {
	(void)st;
	(void)f;
	return type == FTW_DP ? rmdir(chemin) : unlink(chemin);
}

/* Le temps processeur de ce fil (celui qui dessine), pas le temps écoulé : le
 * banc est partagé par d'autres shells, dont les constructions ralentissaient
 * les mesures de 2 à 3 fois d'un passage à l'autre. */
static double maintenant_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

/* une capture d'écran inventée : fond noir, bandes de couleur */
static void capture(int k) {
	char c[4300];
	snprintf(c, sizeof(c), "%s/Pictures/Screenshots/Screenshot_20261214-%02d0000.png", maison, 10 + k);
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 1440, 3040);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	for (int t = 0; t < 8; t++) {
		cairo_set_source_rgb(cr, (k * 50 + t * 25) % 255 / 255.0, 0.4, 0.7);
		cairo_rectangle(cr, 80, 300 + t * 320, 1280, 280);
		cairo_fill(cr);
	}
	cairo_destroy(cr);
	cairo_surface_write_to_png(s, c);
	cairo_surface_destroy(s);
	struct timespec t[2];
	t[0].tv_sec = t[1].tv_sec = time(NULL) - (time_t)k * 60;
	t[0].tv_nsec = t[1].tv_nsec = 0;
	utimensat(AT_FDCWD, c, t, 0);
}

/* la page de la visionneuse dessinée comme le cœur la dessine, mesurée */
static double page_ms(void) {
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, zmc.width * 4, zmc.height * 4);
	cairo_t *cr = cairo_create(s);
	cairo_scale(cr, 4, 4);
	double a = maintenant_ms();
	zmc.n_hits = 0;
	vue_dessiner(cr);
	double b = maintenant_ms();
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	return b - a;
}

/* un GPU simulé, sans coût : les textures des photos se remplissent */
static unsigned simu_n = 1;
static unsigned simu_nouvelle(int w, int h) { (void)w; (void)h; return simu_n++; }
static void simu_liberer(unsigned t) { (void)t; }
static void simu_lier(unsigned c, unsigned t) { (void)c; (void)t; }
static void simu_ranger(unsigned n, int v) { (void)n; (void)v; }
static void simu_bande(unsigned c, int n, int x, int y, int l, int h, unsigned f, unsigned t, const void *p) {
	(void)c; (void)n; (void)x; (void)y; (void)l; (void)h; (void)f; (void)t; (void)p;
}
static unsigned simu_erreur(void) { return 0; }
static const struct vig_gpu simule = { simu_nouvelle, simu_liberer, simu_lier, simu_ranger, simu_bande, simu_erreur };

/* à l'arrêt : les images d'écran où les textures se remplissent */
static void repos(void) {
	vig_attendre();
	for (int f = 0; f < 100; f++) vue_par_dessus();
	vue_essai_octets_max();
}

static void ouvrir(int i) {
	vue_ouvrir(P_CHRONO, i);
	zmc.page = P_VUE;
	page_ms();
	vig_attendre();
	page_ms();
	repos();
}

#define ENVOI_MAX	(4.0 * 1024 * 1024)	/* au GPU, par image d'écran en mouvement */

int main(void) {
	const char *base = getenv("HOME");
	snprintf(maison, sizeof(maison), "%s/retours-XXXXXX", base ? base : "/tmp");
	if (!mkdtemp(maison)) {
		perror("mkdtemp");
		return 1;
	}
	setenv("HOME", maison, 1);
	char d[4300];
	snprintf(d, sizeof(d), "%s/.config/ztmetro", maison);
	gal_mkdir_p(d, 0700);
	snprintf(d, sizeof(d), "%s/.config/ztmetro/config", maison);
	FILE *cf = fopen(d, "w");
	if (cf) {
		fputs("language = fr\n", cf);
		fclose(cf);
	}
	snprintf(d, sizeof(d), "%s/Pictures/Screenshots", maison);
	gal_mkdir_p(d, 0700);
	for (int k = 0; k < N_CAPTURES; k++) capture(k);
	zmc.width = 360;
	zmc.height = 760;
	zmc.scale = 4;
	verifie(galerie_init() == 0, "galerie_init");
	travail_attendre();
	galerie_recharger();
	verifie(galerie_compte(P_CHRONO) == N_CAPTURES, "les captures dans la chronologie");
	vue_essai_ecran(true);
	vig_gpu_essai(&simule);
	double pire, envoi;

	/* 1. « … » puis « détails » */
	ouvrir(0);
	vue_activer(ACT_V_PLUS, 0);
	verifie(vue_etat()->menu, "1. « … » ouvre le menu");
	double a = maintenant_ms();
	vue_activer(ACT_V_LIGNE, 0);	/* « détails », la première ligne */
	double geste = maintenant_ms() - a;
	int n = vue_essai_images(200, &pire);
	envoi = vue_essai_octets_max();
	printf("MESURE 1. détails : la ligne en %.1f ms, %d images d'écran pour ouvrir le volet, %.1f ms au pire,"
		" %.1f Mo envoyés au GPU au plus par image\n", geste, n, pire, envoi / 1048576);
	verifie(envoi <= ENVOI_MAX, "1. le volet glisse sans grand envoi au GPU (4 Mo au plus par image)");
	verifie(!vue_etat()->menu && vue_etat()->volet, "1. « détails » ouvre le volet");
	verifie(n > 0 && n < 200, "1. l'animation du volet se termine");
	verifie_temps(geste <= TRAME_MS && pire <= TRAME_MS, "1. rien au-dessus de 16 ms (la ligne, chaque image)");
	verifie_temps(page_ms() <= TRAME_MS * 4, "1. la page avec le volet se dessine");
	vue_activer(ACT_V_VOLET_FERMER, 0);
	n = vue_essai_images(200, &pire);
	verifie(!vue_etat()->volet && n < 200, "1. le volet se referme");
	verifie_temps(pire <= TRAME_MS, "1. le volet se referme sans image au-dessus de 16 ms");

	/* 2. le diaporama */
	vue_activer(ACT_V_PLUS, 0);
	int i0 = vue_etat()->i;
	vue_activer(ACT_V_LIGNE, 5);	/* « diaporama », la sixième ligne d'une photo */
	verifie(vue_etat()->diaporama && vue_etat()->immersif, "2. le diaporama démarre, immersif");
	int pas = 0;
	double pire_diapo = 0;
	double envoi_diapo = 0;
	repos();
	while (vue_essai_minuterie() && pas < 10) {
		vue_essai_images(200, &pire);
		envoi = vue_essai_octets_max();
		if (envoi > envoi_diapo) envoi_diapo = envoi;
		if (pire > pire_diapo) pire_diapo = pire;
		page_ms();
		repos();	/* 4 s entre deux tics : les textures ont le temps */
		pas++;
	}
	printf("MESURE 2. diaporama : %d tics, %.1f ms au pire par image d'écran, %.1f Mo envoyés au GPU au plus\n",
		pas, pire_diapo, envoi_diapo / 1048576);
	verifie(envoi_diapo <= ENVOI_MAX, "2. le diaporama glisse sans grand envoi au GPU");
	verifie(vue_etat()->i == N_CAPTURES - 1 && vue_etat()->i > i0, "2. le diaporama va jusqu'au bout");
	verifie(!vue_etat()->diaporama, "2. il s'arrête à la dernière");
	verifie_temps(pire_diapo <= TRAME_MS, "2. rien au-dessus de 16 ms par image");

	/* 3 et 4. rogner : le cadre suit le doigt, rien d'autre ne bouge */
	ouvrir(0);
	vue_activer(ACT_V_MODIFIER, 0);
	verifie(zmc.page == P_EDIT, "3. « modifier » ouvre la retouche");
	page_ms();
	vig_attendre();
	double ix, iy, iw, ih;
	retouche_cadre(&ix, &iy, &iw, &ih);
	{
		/* la page de la retouche (avant : 46 à 54 ms au banc, la photo tournée et
		 * mise à l'échelle par cairo, à chaque déplacement du cadre) */
		cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, zmc.width * 4, zmc.height * 4);
		cairo_t *cr = cairo_create(s);
		cairo_scale(cr, 4, 4);
		a = maintenant_ms();
		zmc.n_hits = 0;
		retouche_dessiner(cr);
		double pg = maintenant_ms() - a;
		a = maintenant_ms();
		retouche_par_dessus();
		double gp = maintenant_ms() - a;
		printf("MESURE 3 et 7. retouche : page %.1f ms, photo et cadre au GPU %.2f ms\n", pg, gp);
		verifie_temps(pg <= TRAME_MS && gp <= TRAME_MS, "7. la retouche dessinée en 16 ms au plus (banc)");
		cairo_destroy(cr);
		cairo_surface_destroy(s);
	}
	int avant = retouche_essai_redessins();
	double pire_doigt = 0, x = ix + 2, y = iy + 2;
	uint32_t t = 500000;
	verifie(galerie_appli.touch(0, 3, x, y, t), "3. le coin haut gauche du cadre est pris");
	verifie(galerie_appli.fixed, "4. la retouche est une page fixe : elle ne défile pas sous le doigt");
	for (int k = 0; k < 30; k++) {
		x += 2;
		y += 3;
		t += 16;
		a = maintenant_ms();
		galerie_appli.touch(1, 3, x, y, t);
		retouche_par_dessus();
		double ms = maintenant_ms() - a;
		if (ms > pire_doigt) pire_doigt = ms;
	}
	galerie_appli.touch(2, 3, 0, 0, t + 16);
	int redessins = retouche_essai_redessins() - avant;
	printf("MESURE 3. rogner : 30 déplacements du cadre, %.2f ms au pire chacun (doigt et cadre au GPU),"
		" %d pages redessinées\n", pire_doigt, redessins);
	verifie(redessins == 0, "3. déplacer le cadre ne redessine pas la page");
	verifie_temps(pire_doigt <= TRAME_MS, "3. chaque déplacement en moins de 16 ms");
	verifie(retouche_etat()->x0 > 0.05 && retouche_etat()->y0 > 0.05, "3. le cadre a suivi le doigt");
	retouche_activer(ACT_E_ANNULER, 0);
	verifie(zmc.page == P_VUE, "3. annuler revient à la visionneuse");
	galerie_appli.touch(0, 4, 100, 400, t + 1000);
	galerie_appli.touch(3, 4, 0, 0, t + 1016);
	vue_retour();
	galerie_appli.touch(0, 5, 100, 400, t + 2000);
	verifie(!galerie_appli.fixed, "4. la chronologie, elle, défile");
	galerie_appli.touch(3, 5, 0, 0, t + 2016);

	/* 5. ajouter à un album : une note le dit */
	{
		struct gal *g = galerie_base();
		verifie(g && gal_album_creer(g, "ZZA1") >= 0, "5. un album ZZA1");
		galerie_recharger();
		ouvrir(1);
		galerie_note_effacer();
		vue_activer(ACT_V_PLUS, 0);
		vue_activer(ACT_V_LIGNE, 1);	/* « ajouter à un album » */
		verifie(vue_etat()->menu, "5. la liste des albums s'ouvre");
		vue_activer(ACT_V_LIGNE, 0);	/* ZZA1 */
		const char *n = galerie_note();
		printf("MESURE 5. note : « %s »\n", n ? n : "(aucune)");
		verifie(n && !strcmp(n, "ajoutée à l'album ZZA1"), "5. « ajoutée à l'album ZZA1 » est dit");
		vue_retour();
	}

	/* 6. définir comme fond d'écran : l'aperçu de Paramètres, pas d'écriture directe */
	ouvrir(2);
	vue_activer(ACT_V_PLUS, 0);
	vue_activer(ACT_V_LIGNE, 3);	/* « définir comme fond d'Accueil » */
	printf("MESURE 6. commande : %s\n", vue_essai_commande());
	verifie(!strncmp(vue_essai_commande(), "ztsettings --wallpaper start /", 30) &&
		strstr(vue_essai_commande(), "Screenshot_"), "6. fond d'Accueil : l'aperçu de Paramètres sur cette capture");
	vue_activer(ACT_V_PLUS, 0);
	vue_activer(ACT_V_LIGNE, 4);
	verifie(!strncmp(vue_essai_commande(), "ztsettings --wallpaper lock /", 29), "6. fond de verrouillage : de même");
	vue_retour();

	/* 7. chaque écran : sa page dessinée comme le cœur la dessine (à 4 pixels
	 * par point), la première fois puis à nouveau ; une transition ne coûte à
	 * l'appli que la page d'arrivée (le cœur fait tourner des images faites) */
	{
		static const struct { int page; const char *nom; } P[] = {
			{ P_CHRONO, "chronologie" }, { P_ALBUMS, "albums" }, { P_LIEUX, "lieux" },
			{ P_PARAMS, "paramètres" }, { P_CORBEILLE, "corbeille" }, { P_VUE, "visionneuse" },
		};
		double pire_page = 0;
		zmc.app = &galerie_appli;	/* (le cœur la connaît d'ordinaire par zmc_run ou zmc_render_png) */
		for (size_t k = 0; k < sizeof(P) / sizeof(P[0]); k++) {
			if (P[k].page == P_VUE) ouvrir(1);
			zmc.page = P[k].page;
			double premiere = 0, ensuite = 0;
			for (int r = 0; r < 4; r++) {
				cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, zmc.width * 4, zmc.height * 4);
				cairo_t *cr = cairo_create(s);
				cairo_scale(cr, 4, 4);
				zmc.n_hits = 0;
				a = maintenant_ms();
				galerie_appli.render(cr, P[k].page);
				double ms = maintenant_ms() - a;
				cairo_destroy(cr);
				cairo_surface_destroy(s);
				if (r == 0) premiere = ms;
				else if (ms > ensuite) ensuite = ms;
				vig_attendre();
			}
			printf("MESURE 7. %s : %.1f ms la première fois, %.1f ms ensuite au pire\n", P[k].nom, premiere, ensuite);
			if (ensuite > pire_page) pire_page = ensuite;
			if (premiere > pire_page) pire_page = premiere;
			if (P[k].page == P_VUE) vue_retour();
		}
		verifie_temps(pire_page <= TRAME_MS, "7. chaque écran dessiné en 16 ms au plus (banc)");
	}

	vue_essai_ecran(false);
	vig_gpu_essai(NULL);
	vue_ouvrir(P_CHRONO, 0);
	zmc.page = P_VUE;
	vue_retour();
	vig_attendre();
	galerie_fin();
	nftw(maison, effacer, 16, FTW_DEPTH | FTW_PHYS);
	printf("%s test-retours (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko ? 1 : 0;
}
