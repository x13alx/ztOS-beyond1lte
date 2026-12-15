// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le moteur de couleur. Générateur contre ses
 * valeurs de référence, loi du tirage sur 20 000 graines (tables redites ici,
 * pour un contrôle indépendant), 24 tirages figés (les mêmes sur arm64 et
 * x86-64), quelques pixels de la peinture, et la planche des 24 pastilles.
 *   test-couleur            lance l'essai
 *   test-couleur --tirer    écrit les 24 tirages (pour figer la table)
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include "zc.h"
#include "s06-essai.h"

/* la loi de la maquette v6 (gen6.py), redite sans regarder zc-couleur.c */
static const uint32_t vives[] = {
	0x0a8a9f, 0x1cc6c9, 0x7cc242, 0x3fae5a, 0x3dd6a3, 0xf2c84b, 0xe0a526, 0xd4af37, 0xf57c1f, 0xff9a3c,
	0xd81e3c, 0xe0306f, 0xf466a8, 0xd63ad6, 0x9b59d0, 0x8f7ee8, 0x2f55d4, 0x2f9be8, 0x1f63c9, 0xff6b5b,
};
static const uint32_t sombres[] = {
	0x0e1838, 0x3a1240, 0x0f3d2a, 0x4e0d1c, 0x3b2214, 0x22303a, 0x1d1452, 0x141418,
};
#define N_VIVES 20u
#define N_SOMBRES 8u
#define NUANCE_MIN 850
#define NUANCE_MAX 1180
#define NUANCE_SEULE 1220
#define ANGLE_MIN 110
#define ANGLE_MAX 170
#define MILIEU_MIN 40
#define MILIEU_MAX 58
#define BX_MIN 15
#define BX_MAX 35
#define BY_MIN 8
#define BY_MAX 22

static uint32_t nuance(uint32_t rgb, int f)
{
	uint32_t sortie = 0;
	for (int d = 16; d >= 0; d -= 8) {
		int c = (int)((rgb >> d) & 0xff);
		c = f >= 1000 ? c + (255 - c) * (f - 1000) / 1000 : c * f / 1000;
		sortie |= (uint32_t)c << d;
	}
	return sortie;
}

struct fige { uint32_t a[3]; int angle, milieu, bx, by; };
static const struct fige figes[24] = {
#include "couleur-figes.h"
};

static int cent(double v) { return (int)(v * 100.0 + 0.5); }

static int rang(const uint32_t *t, uint32_t n, uint32_t v)
{
	for (uint32_t i = 0; i < n; i++)
		if (t[i] == v)
			return (int)i;
	return -1;
}

/* la vive d'origine d'un arrêt, pour une nuance de la plage ; -1 : aucune */
static int origine(uint32_t arret, int fmin, int fmax)
{
	for (uint32_t i = 0; i < N_VIVES; i++)
		for (int f = fmin; f <= fmax; f++)
			if (nuance(vives[i], f) == arret)
				return (int)i;
	return -1;
}

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

static int proche(uint32_t a, uint32_t b, int marge)
{
	for (int d = 0; d <= 16; d += 8)
		if (abs((int)((a >> d) & 0xff) - (int)((b >> d) & 0xff)) > marge)
			return 0;
	return 1;
}

int main(int argc, char **argv)
{
	struct zc_couleur c;

	if (argc > 1 && strcmp(argv[1], "--tirer") == 0) {
		for (uint64_t g = 1; g <= 24; g++) {
			zc_couleur_tirer(&c, g);
			printf("\t{ { 0x%06x, 0x%06x, 0x%06x }, %d, %d, %d, %d },\n",
				c.arret[0], c.arret[1], c.arret[2], (int)c.angle,
				cent(c.milieu), cent(c.bx), cent(c.by));
		}
		return 0;
	}

	/* 1. splitmix64 : valeurs de référence publiées pour la graine 1234567 */
	uint64_t e = 1234567;
	VRAI(zc_alea(&e) == 6457827717110365317ULL, "splitmix64, 1re valeur");
	VRAI(zc_alea(&e) == 3203168211198807973ULL, "splitmix64, 2e valeur");
	VRAI(zc_alea(&e) == 9817491932198370423ULL, "splitmix64, 3e valeur");

	/* 2. FNV-1a 64 : valeurs de référence */
	VRAI(zc_graine_texte("") == 0xcbf29ce484222325ULL, "FNV vide");
	VRAI(zc_graine_texte(NULL) == 0xcbf29ce484222325ULL, "FNV NULL");
	VRAI(zc_graine_texte("a") == 0xaf63dc4c8601ec8cULL, "FNV a");
	VRAI(zc_graine_texte("foobar") == 0x85944171f73967e8ULL, "FNV foobar");
	VRAI(zc_graine_texte("Camille Martin") != zc_graine_texte("Camille Martine"), "FNV distingue");

	/* 3. zc_alea_entre, zc_graine_hasard, zc_couleur_vive */
	e = 42;
	int dedans = 1;
	for (int i = 0; i < 1000; i++) {
		double v = zc_alea_entre(&e, 2.0, 5.0);
		dedans &= v >= 2.0 && v < 5.0;
	}
	VRAI(dedans, "zc_alea_entre reste dans [2, 5[");
	e = 42;
	uint64_t e2 = 42;
	VRAI(zc_alea_entre(&e, 0, 1) == (double)(zc_alea(&e2) >> 11) / 9007199254740992.0, "zc_alea_entre : les 53 bits hauts");
	VRAI(zc_graine_hasard() != zc_graine_hasard(), "deux graines du noyau diffèrent");
	zc_couleur_tirer(&c, 1);
	VRAI(zc_couleur_vive(&c) == c.arret[1] && zc_couleur_vive(NULL) == 0xffffff, "la vive dominante est l'arrêt du milieu");

	/* 4. la loi, sur 20 000 graines */
	int deux = 0, debut = 0, vu_vive[32] = { 0 }, vu_sombre[8] = { 0 };
	int amin = 999, amax = 0, mmin = 999, mmax = 0;
	const int N = 20000;
	for (uint64_t g = 0; g < (uint64_t)N; g++) {
		zc_couleur_tirer(&c, g * 0x9e3779b1ULL + 7);
		VRAI(c.n == 3, "n = %d", c.n);
		int s0 = rang(sombres, N_SOMBRES, c.arret[0]);
		int s2 = rang(sombres, N_SOMBRES, c.arret[2]);
		VRAI((s0 >= 0) != (s2 >= 0), "une sombre et une seule, au début ou à la fin");
		const uint32_t *v = s0 >= 0 ? &c.arret[1] : &c.arret[0];
		if (s0 >= 0) { debut++; vu_sombre[s0]++; } else if (s2 >= 0) vu_sombre[s2]++;
		int o1 = origine(v[1], NUANCE_MIN, NUANCE_MAX);
		int o0 = origine(v[0], NUANCE_MIN, NUANCE_MAX);
		int seule = origine(v[0], NUANCE_SEULE, NUANCE_SEULE);
		VRAI(o1 >= 0, "arrêt %06x hors de la loi", v[1]);
		if (o0 >= 0 && o0 != o1) {       /* deux vives différentes */
			deux++; vu_vive[o0]++; vu_vive[o1]++;
		} else {                         /* une vive et sa version claire */
			VRAI(seule >= 0 && nuance(vives[seule], NUANCE_SEULE) == v[0], "vive seule : %06x", v[0]);
			vu_vive[o1]++;
		}
		int a = (int)c.angle, m = cent(c.milieu);
		if (a < amin) amin = a;
		if (a > amax) amax = a;
		if (m < mmin) mmin = m;
		if (m > mmax) mmax = m;
		VRAI(cent(c.bx) >= BX_MIN && cent(c.bx) <= BX_MAX, "bx %f", c.bx);
		VRAI(cent(c.by) >= BY_MIN && cent(c.by) <= BY_MAX, "by %f", c.by);
	}
	VRAI(amin == ANGLE_MIN && amax == ANGLE_MAX, "angles %d..%d", amin, amax);
	VRAI(mmin == MILIEU_MIN && mmax == MILIEU_MAX, "milieux %d..%d", mmin, mmax);
	VRAI(deux > N * 62 / 100 && deux < N * 71 / 100, "deux vives %d fois sur %d (attendu 2/3)", deux, N);
	VRAI(debut > N * 47 / 100 && debut < N * 53 / 100, "sombre au début %d fois sur %d", debut, N);
	for (uint32_t i = 0; i < N_VIVES; i++)
		VRAI(vu_vive[i] > N / 40, "vive %u vue %d fois", i, vu_vive[i]);
	for (uint32_t i = 0; i < N_SOMBRES; i++)
		VRAI(vu_sombre[i] > N / 12, "sombre %u vue %d fois", i, vu_sombre[i]);

	/* 5. même graine, même tirage ; graines voisines, tirages différents */
	struct zc_couleur c2;
	int memes = 0;
	for (uint64_t g = 1; g <= 24; g++) {
		zc_couleur_tirer(&c, g);
		zc_couleur_tirer(&c2, g);
		VRAI(memcmp(c.arret, c2.arret, sizeof(c.arret)) == 0 && c.angle == c2.angle
			&& c.milieu == c2.milieu && c.bx == c2.bx && c.by == c2.by, "graine %d rejouée", (int)g);
		zc_couleur_tirer(&c2, g + 1);
		memes += memcmp(c.arret, c2.arret, sizeof(c.arret)) == 0;
	}
	VRAI(memes == 0, "%d graines voisines donnent les mêmes couleurs", memes);

	/* 6. les 24 tirages figés : les mêmes sur toute machine */
	for (int g = 1; g <= 24; g++) {
		const struct fige *f = &figes[g - 1];
		zc_couleur_tirer(&c, (uint64_t)g);
		VRAI(c.arret[0] == f->a[0] && c.arret[1] == f->a[1] && c.arret[2] == f->a[2]
			&& (int)c.angle == f->angle && cent(c.milieu) == f->milieu
			&& cent(c.bx) == f->bx && cent(c.by) == f->by, "tirage figé %d", g);
	}

	/* 7. la peinture : dégradé vertical connu, brillance au centre */
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 120, 120);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 0, 1, 0);
	cairo_paint(cr);
	c = (struct zc_couleur){ { 0x102030, 0x405060, 0x708090 }, 3, 180.0, 0.5, 0.5, 0.5 };
	zc_couleur_peindre(cr, &c, 10, 10, 100, 100);
	cairo_surface_flush(s);
	VRAI(pixel(s, 5, 5) == 0x00ff00 && pixel(s, 115, 60) == 0x00ff00 && pixel(s, 60, 112) == 0x00ff00,
		"rien hors du cadre");
	VRAI(proche(pixel(s, 108, 109), 0x708090, 3), "bas à droite : dernière couleur, %06x", pixel(s, 108, 109));
	VRAI(proche(pixel(s, 11, 109), 0x708090, 3), "bas à gauche : dernière couleur, %06x", pixel(s, 11, 109));
	uint32_t centre = pixel(s, 60, 60), haut = pixel(s, 11, 10);
	VRAI(((centre >> 16) & 0xff) > 0x40 + 30 && (centre & 0xff) > 0x60 + 30,
		"centre éclairci par la brillance : %06x", centre);
	VRAI(((haut >> 16) & 0xff) >= 0x10 && ((haut >> 16) & 0xff) < 0x40, "haut : première couleur, %06x", haut);
	/* angle de 90° : la première couleur à gauche, la dernière à droite */
	c = (struct zc_couleur){ { 0x102030, 0x405060, 0x708090 }, 3, 90.0, 0.5, 0.5, 0.5 };
	zc_couleur_peindre(cr, &c, 10, 10, 100, 100);
	cairo_surface_flush(s);
	VRAI(proche(pixel(s, 109, 108), 0x708090, 3), "90° : à droite la dernière, %06x", pixel(s, 109, 108));
	VRAI(proche(pixel(s, 10, 108), 0x102030, 3), "90° : à gauche la première, %06x", pixel(s, 10, 108));
	/* entrées sans effet */
	zc_couleur_peindre(cr, NULL, 0, 0, 120, 120);
	zc_couleur_peindre(cr, &c, 0, 0, 0, 120);
	cairo_surface_flush(s);
	VRAI(pixel(s, 5, 5) == 0x00ff00, "NULL et largeur nulle : rien de peint");
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* 8. la planche : page « B4 · couleurs », 24 tirages, pastilles de 44 */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	if (sortie) {
		char chemin[1024];
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * 310, 3 * 210);
		cr = cairo_create(s);
		cairo_scale(cr, 3, 3);
		for (int g = 1; g <= 24; g++) {
			zc_couleur_tirer(&c, (uint64_t)g);
			zc_couleur_peindre(cr, &c, 8 + ((g - 1) % 6) * 50, 8 + ((g - 1) / 6) * 50, 44, 44);
		}
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-couleurs.png", sortie);
		VRAI(cairo_surface_write_to_png(s, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(s);
	}

	BILAN("test-couleur");
}
