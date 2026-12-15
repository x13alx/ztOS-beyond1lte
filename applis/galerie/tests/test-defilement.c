// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : mesure du défilement de la visionneuse sur des captures
 * d'écran du téléphone (PNG de 1440 × 3040), le cas où x13alx a vu la Galerie
 * figer le téléphone (suite de 20 h 10 du shell 25). Ne fait rien sans
 * GALERIE_DEFILEMENT=1 (la série rapide reste rapide) ; lancé par
 * tests/defilement.sh.
 *
 * Ce qui est mesuré, sur le fil qui dessine et sur le fil de travail :
 *   - le décodage d'une image entière (fil de travail) ;
 *   - la page de la visionneuse dessinée par cairo, à 4 pixels par point
 *     (1440 × 3040), comme le cœur la dessine à chaque arrivée d'une image et
 *     à la fin de chaque glissement ;
 *   - le travail du fil qui dessine pendant un glissement (gestes, pas de
 *     l'animation, .overlay), image par image : rien au-dessus de 16 ms ;
 *   - la mémoire.
 * Le banc n'a pas de GPU : l'envoi des textures n'y est pas mesuré (le cœur
 * le note sur le téléphone, « page uploaded in N ms », avec ZMC_PERFLOG).
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <ftw.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "ecran.h"

#define N_CAPTURES	8
#define CAPTURE_L	1440
#define CAPTURE_H	3040
#define ECHELLE		4
#define TRAME_MS	16.0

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

/* Une capture d'écran inventée, de la taille de celles du téléphone : un fond
 * noir, des tuiles de couleur, des lignes de texte, et (une sur deux) une
 * grande photo bruitée, comme une capture de la Galerie elle-même : c'est ce
 * qui rend un PNG lourd à décoder. */
static void capture(int k) {
	char c[4300];
	snprintf(c, sizeof(c), "%s/Pictures/Screenshots/Screenshot_20261214-%02d0000.png", maison, 10 + k);
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, CAPTURE_L, CAPTURE_H);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	for (int t = 0; t < 12; t++) {
		cairo_set_source_rgb(cr, (k * 40 + t * 20) % 255 / 255.0, 0.3 + t * 0.05, 0.6);
		cairo_rectangle(cr, 60 + (t % 2) * 680, 300 + (t / 2) * 420, 640, 400);
		cairo_fill(cr);
	}
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_select_font_face(cr, "sans", CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_NORMAL);
	cairo_set_font_size(cr, 64);
	for (int l = 0; l < 6; l++) {
		cairo_move_to(cr, 60, 2860 + l * 30 - 150);
		cairo_show_text(cr, "Galerie · capture d'écran inventée pour la mesure");
	}
	if (k % 2 == 0) {
		cairo_surface_flush(s);
		unsigned char *d = cairo_image_surface_get_data(s);
		int pas = cairo_image_surface_get_stride(s);
		uint32_t g = 2463534242u + (uint32_t)k;
		for (int y = 400; y < 2500; y++) {
			uint32_t *ligne = (uint32_t *)(d + (size_t)y * pas);
			for (int x = 0; x < CAPTURE_L; x++) {
				g ^= g << 13;
				g ^= g >> 17;
				g ^= g << 5;
				int b = (int)(g & 31);
				int r = (x * 255 / CAPTURE_L + b) & 255, v = (y * 255 / CAPTURE_H + b) & 255;
				ligne[x] = 0xff000000u | (uint32_t)r << 16 | (uint32_t)v << 8 | (uint32_t)((r + v) / 2);
			}
		}
		cairo_surface_mark_dirty(s);
	}
	cairo_destroy(cr);
	cairo_surface_write_to_png(s, c);
	cairo_surface_destroy(s);
	struct timespec t[2];
	t[0].tv_sec = t[1].tv_sec = time(NULL) - (time_t)k * 60;
	t[0].tv_nsec = t[1].tv_nsec = 0;
	utimensat(AT_FDCWD, c, t, 0);
}

/* La page de la visionneuse, comme le cœur la dessine : à ECHELLE pixels par point. */
static double page_ms(void) {
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, zmc.width * ECHELLE, zmc.height * ECHELLE);
	cairo_t *cr = cairo_create(s);
	cairo_scale(cr, ECHELLE, ECHELLE);
	double a = maintenant_ms();
	zmc.n_hits = 0;
	vue_dessiner(cr);
	cairo_surface_flush(s);
	double b = maintenant_ms();
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	return b - a;
}

struct serie { double pire, somme; int n; };

static void noter(struct serie *s, double ms) {
	if (ms > s->pire) s->pire = ms;
	s->somme += ms;
	s->n++;
}

/* ---- un GPU simulé : l'envoi d'une bande coûte son temps, à un débit
 * choisi exprès bas (GALERIE_DEFILEMENT_DEBIT, en Mo par ms ; 0,5 par défaut :
 * 35 ms pour une capture entière) ---- */
static double debit = 0.5;
static double octets_envoyes;
static unsigned prochaine = 1;
static int vivantes;

static unsigned simu_nouvelle(int w, int h) {
	(void)w;
	(void)h;
	vivantes++;
	return prochaine++;
}

static void simu_liberer(unsigned t) {
	(void)t;
	vivantes--;
}

static void simu_lier(unsigned cible, unsigned t) {
	(void)cible;
	(void)t;
}

static void simu_ranger(unsigned nom, int valeur) {
	(void)nom;
	(void)valeur;
}

static void simu_bande(unsigned cible, int niveau, int x, int y, int l, int h, unsigned format, unsigned type,
		const void *px) {
	(void)cible; (void)niveau; (void)x; (void)y; (void)format; (void)type; (void)px;
	double octets = (double)l * h * 4;
	octets_envoyes += octets;
	double fin = maintenant_ms() + octets / (debit * 1e6);
	while (maintenant_ms() < fin) {
	}
}

static unsigned simu_erreur(void) {
	return 0;
}

static const struct vig_gpu simule = { simu_nouvelle, simu_liberer, simu_lier, simu_ranger, simu_bande, simu_erreur };

/* Glisse de la première capture à la dernière. Pendant chaque geste : le
 * travail du fil qui dessine image par image ; entre deux gestes, les images
 * d'écran à l'arrêt (où les textures se remplissent) jusqu'à ce qu'il n'y ait
 * plus rien à faire, chacune mesurée. */
static void glisser(const char *quoi, int n, bool attendre, struct serie *geste, struct serie *repos,
		int *images_repos, double *octets_geste) {
	uint32_t t = 100000;
	*images_repos = 0;
	*octets_geste = 0;
	struct vue_etat e0 = *vue_etat();
	for (int i = 0; i + 1 < n; i++) {
		vig_attendre();
		/* à l'arrêt : .overlay tant qu'il reste à envoyer (au plus 200 images) ;
		 * sans attendre : le geste suivant tout de suite */
		for (int f = 0; f < (attendre ? 200 : 0); f++) {
			double a = octets_envoyes, b = maintenant_ms();
			vue_par_dessus();
			double ms = maintenant_ms() - b;
			if (octets_envoyes == a) break;
			noter(repos, ms);
			(*images_repos)++;
		}
		double x = 300, avant = octets_envoyes;
		double b = maintenant_ms();
		vue_doigt(0, 1, x, 400, t);
		noter(geste, maintenant_ms() - b);
		for (int f = 0; f < 12; f++) {
			x -= 22;
			t += 16;
			b = maintenant_ms();
			vue_doigt(1, 1, x, 401, t);
			vue_par_dessus();
			noter(geste, maintenant_ms() - b);
		}
		t += 16;
		b = maintenant_ms();
		vue_doigt(2, 1, x, 401, t);	/* sans écran : l'animation va tout de suite au bout */
		noter(geste, maintenant_ms() - b);
		*octets_geste += octets_envoyes - avant;
		page_ms();	/* la page de la nouvelle image (elle demande les voisines) */
		t += 1000;
	}
	const struct vue_etat *e = vue_etat();
	printf("MESURE %s : par image d'écran pendant un geste %.2f ms en moyenne, %.2f ms au pire ;"
		" photos posées pendant les gestes : %d entières par le cœur, %d par leur texture, %d par leur aperçu\n",
		quoi, geste->somme / geste->n, geste->pire, e->entieres_au_coeur - e0.entieres_au_coeur,
		e->textures - e0.textures, e->apercus - e0.apercus);
}

int main(void) {
	if (!getenv("GALERIE_DEFILEMENT")) {
		printf("SAUTÉ test-defilement (GALERIE_DEFILEMENT=1 pour le lancer : tests/defilement.sh)\n");
		return 0;
	}
	const char *base = getenv("HOME");
	snprintf(maison, sizeof(maison), "%s/defilement-XXXXXX", base ? base : "/tmp");
	if (!mkdtemp(maison)) {
		perror("mkdtemp");
		return 1;
	}
	setenv("HOME", maison, 1);
	char d[4300];
	snprintf(d, sizeof(d), "%s/.config/ztmetro", maison);
	gal_mkdir_p(d, 0700);
	snprintf(d, sizeof(d), "%s/Pictures/Screenshots", maison);
	gal_mkdir_p(d, 0700);
	double a = maintenant_ms();
	for (int k = 0; k < N_CAPTURES; k++) capture(k);
	printf("MESURE %d captures de %d x %d posées : %.0f ms\n", N_CAPTURES, CAPTURE_L, CAPTURE_H, maintenant_ms() - a);

	/* le téléphone : 360 × 760 points, 4 pixels par point ; GALERIE_DEFILEMENT_H
	 * donne une autre hauteur (une fenêtre un peu plus basse que l'écran : la
	 * capture n'y tombe plus pixel pour pixel) */
	zmc.width = CAPTURE_L / ECHELLE;
	zmc.height = getenv("GALERIE_DEFILEMENT_H") ? atoi(getenv("GALERIE_DEFILEMENT_H")) : CAPTURE_H / ECHELLE;
	if (zmc.height < 300 || zmc.height > 2000) zmc.height = CAPTURE_H / ECHELLE;
	zmc.scale = ECHELLE;
	printf("MESURE fenêtre de %d x %d points, %d pixels par point\n", zmc.width, zmc.height, ECHELLE);
	verifie(galerie_init() == 0, "galerie_init");
	travail_attendre();
	galerie_recharger();
	const struct gal_item *v;
	int n = 0;
	verifie(galerie_liste(P_CHRONO, &v, &n) && n == N_CAPTURES, "les captures dans la chronologie");
	if (n != N_CAPTURES) return 1;

	/* le décodage d'une image entière, une à une, sur le fil de travail */
	vig_cadre(zmc.width * ECHELLE, zmc.height * ECHELLE);
	struct serie dec = { 0 };
	for (int i = 0; i < n; i++) {
		a = maintenant_ms();
		cairo_surface_t *s = vig_entiere(v[i].id);
		vig_attendre();
		if (!s) s = vig_entiere(v[i].id);
		noter(&dec, maintenant_ms() - a);
		if (i == 0) {
			verifie(s && cairo_image_surface_get_width(s) <= zmc.width * ECHELLE &&
				cairo_image_surface_get_height(s) <= zmc.height * ECHELLE,
				"image entière, pas plus grande que l'écran");
		}
		if (s) cairo_surface_destroy(s);
	}
	printf("MESURE décodage d'une capture (fil de travail) : %.0f ms en moyenne, %.0f ms au pire\n",
		dec.somme / dec.n, dec.pire);

	/* la page de la visionneuse, image présente */
	vue_ouvrir(P_CHRONO, 0);
	zmc.page = P_VUE;
	vig_attendre();
	struct serie pg = { 0 };
	for (int k = 0; k < 5; k++) noter(&pg, page_ms());
	printf("MESURE page de la visionneuse dessinée par cairo (1440 x 3040) : %.0f ms en moyenne, %.0f ms au pire\n",
		pg.somme / pg.n, pg.pire);

	/* 1. sans textures à nous (le banc n'a pas de GPU) : le chemin d'avant,
	 * où chaque photo d'un geste est donnée entière au cœur */
	struct serie geste = { 0 }, repos = { 0 };
	int images_repos;
	double octets_geste;
	glisser("sans textures à nous (chemin d'avant)", n, true, &geste, &repos, &images_repos, &octets_geste);
	verifie(vue_etat()->i == n - 1, "glissé jusqu'à la dernière capture");
	verifie(geste.pire <= TRAME_MS, "glissement : rien au-dessus de 16 ms par image (fil qui dessine, sans GPU)");
	int avant = vue_etat()->entieres_au_coeur;
	printf("MESURE chemin d'avant : %d photos entières (17,5 Mo chacune) données au cœur pendant les gestes,"
		" envoyées au GPU à leur première image d'écran\n", avant);
	vue_retour();
	vig_attendre();

	/* 2. avec des textures à nous, sur un GPU simulé lent */
	if (getenv("GALERIE_DEFILEMENT_DEBIT") && atof(getenv("GALERIE_DEFILEMENT_DEBIT")) > 0.01)
		debit = atof(getenv("GALERIE_DEFILEMENT_DEBIT"));
	vig_gpu_essai(&simule);
	vue_ouvrir(P_CHRONO, 0);
	zmc.page = P_VUE;
	page_ms();
	vig_attendre();
	struct serie geste2 = { 0 }, repos2 = { 0 };
	int entieres0 = vue_etat()->entieres_au_coeur, textures0 = vue_etat()->textures;
	glisser("textures à nous", n, true, &geste2, &repos2, &images_repos, &octets_geste);
	printf("MESURE textures (GPU simulé à %.2f Mo/ms) : à l'arrêt, %d images d'écran pour tout envoyer, "
		"%.2f ms en moyenne, %.2f ms au pire ; envoyé pendant les gestes : %.0f octets\n",
		debit, images_repos, repos2.n ? repos2.somme / repos2.n : 0, repos2.pire, octets_geste);
	verifie(vue_etat()->i == n - 1, "glissé jusqu'à la dernière capture (textures)");
	verifie(octets_geste == 0, "rien n'est envoyé au GPU pendant un geste");
	verifie(vue_etat()->entieres_au_coeur == entieres0, "aucune photo entière donnée au cœur pendant un geste");
	verifie(vue_etat()->textures > textures0, "les photos des gestes posées par leurs textures");
	verifie(repos2.pire <= TRAME_MS, "à l'arrêt : chaque image d'écran en moins de 16 ms, envois compris");
	verifie(geste2.pire <= TRAME_MS, "glissement : rien au-dessus de 16 ms par image (textures)");
	vig_attendre();
	for (int f = 0; f < 200; f++) vue_par_dessus();	/* (les textures sorties sont rendues là) */
	verifie(vivantes <= 3, "trois textures au plus (la photo et ses voisines)");

	/* 3. des gestes enchaînés sans arrêt : les textures n'ont pas le temps de
	 * se remplir ; les photos passent par leur aperçu, rien de gros n'est envoyé */
	vue_retour();
	vig_attendre();
	vue_ouvrir(P_CHRONO, 0);
	zmc.page = P_VUE;
	page_ms();
	vig_attendre();
	struct serie geste3 = { 0 }, repos3 = { 0 };
	int apercus0 = vue_etat()->apercus;
	glisser("gestes enchaînés", n, false, &geste3, &repos3, &images_repos, &octets_geste);
	verifie(octets_geste == 0, "gestes enchaînés : rien n'est envoyé au GPU pendant un geste");
	verifie(vue_etat()->apercus > apercus0, "gestes enchaînés : les photos pas encore envoyées passent par leur aperçu");
	verifie(geste3.pire <= TRAME_MS, "gestes enchaînés : rien au-dessus de 16 ms par image");
	printf("MESURE mémoire : %ld Ko (pic %ld Ko)\n", memoire("VmRSS:"), memoire("VmHWM:"));

	vue_retour();
	vig_attendre();
	vig_gpu_essai(NULL);
	nftw(maison, effacer, 16, FTW_DEPTH | FTW_PHYS);
	printf("%s test-defilement (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko ? 1 : 0;
}
