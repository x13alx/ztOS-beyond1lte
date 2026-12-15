// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le moteur de couleur (voir zc-couleur.h, maquette B4).
 * Une ou deux couleurs vives nuancées, mariées à une couleur sombre, en
 * dégradé oblique, avec une brillance douce en haut à gauche.
 * Le tirage est fait d'entiers seulement : même graine, même couleur, sur
 * arm64 comme sur x86-64.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */

#include <math.h>
#include <stddef.h>
#include <time.h>
#include <sys/random.h>
#include "zc-couleur.h"

/* Les vingt couleurs vives et les huit sombres de la maquette v6. */
static const uint32_t vives[] = {
	0x0a8a9f, /* bleu canard */        0x1cc6c9, /* turquoise lagon */
	0x7cc242, /* vert pomme */         0x3fae5a, /* vert de Savoie */
	0x3dd6a3, /* menthe glaciale */    0xf2c84b, /* jaune comté */
	0xe0a526, /* doré des Alpes */     0xd4af37, /* or des Champs-Élysées */
	0xf57c1f, /* orange clémentine */  0xff9a3c, /* mandarine */
	0xd81e3c, /* rouge cerise */       0xe0306f, /* framboise */
	0xf466a8, /* rose bonbon */        0xd63ad6, /* fuchsia */
	0x9b59d0, /* améthyste */          0x8f7ee8, /* lavande de Provence */
	0x2f55d4, /* bleu outremer */      0x2f9be8, /* bleu azur */
	0x1f63c9, /* saphir */             0xff6b5b, /* corail */
};
static const uint32_t sombres[] = {
	0x0e1838, /* bleu nuit */          0x3a1240, /* aubergine */
	0x0f3d2a, /* vert bouteille */     0x4e0d1c, /* bordeaux */
	0x3b2214, /* chocolat */           0x22303a, /* ardoise */
	0x1d1452, /* indigo profond */     0x141418, /* encre de Chine */
};
/* nos constantes : celles de math.h ne sont pas garanties en -std=c11 */
#define PI      3.14159265358979323846
#define RACINE2 1.41421356237309504880

#define N_VIVES   ((uint32_t)(sizeof(vives) / sizeof(vives[0])))
#define N_SOMBRES ((uint32_t)(sizeof(sombres) / sizeof(sombres[0])))

/* Bornes de la loi, en millièmes pour les nuances. */
#define NUANCE_MIN   850   /* en dessous de 1000 : vers le noir */
#define NUANCE_MAX  1180   /* au-dessus de 1000 : vers le blanc */
#define NUANCE_SEULE 1220  /* la version claire d'une vive tirée seule */
#define ANGLE_MIN 110
#define ANGLE_MAX 170
#define MILIEU_MIN 40      /* pour cent */
#define MILIEU_MAX 58
#define BX_MIN 15
#define BX_MAX 35
#define BY_MIN 8
#define BY_MAX 22

/* splitmix64 : notre générateur, pour ne dépendre ni de rand() ni de la libc */
uint64_t zc_alea(uint64_t *etat)
{
	uint64_t z = (*etat += 0x9e3779b97f4a7c15ULL);
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
	z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
	return z ^ (z >> 31);
}

/* entier dans [0, n), par les 32 bits hauts (n petit : biais négligeable) */
static uint32_t parmi(uint64_t *etat, uint32_t n)
{
	return (uint32_t)(((zc_alea(etat) >> 32) * n) >> 32);
}

/* Dans [a, b[ ; le produit est rangé avant la somme, pour que le compilateur
 * ne les fonde pas en une seule opération (arm64 le ferait, pas x86-64). */
double zc_alea_entre(uint64_t *etat, double a, double b)
{
	double u = (double)(zc_alea(etat) >> 11) * (1.0 / 9007199254740992.0);
	volatile double part = (b - a) * u;
	return a + part;
}

uint64_t zc_graine_hasard(void)
{
	uint64_t g = 0;
	if (getrandom(&g, sizeof(g), GRND_NONBLOCK) == (ssize_t)sizeof(g))
		return g;
	struct timespec t;            /* repli : l'horloge, brassée */
	clock_gettime(CLOCK_MONOTONIC, &t);
	g = (uint64_t)t.tv_sec * 1000000007ULL + (uint64_t)t.tv_nsec;
	return zc_alea(&g);
}

static int entre(uint64_t *etat, int min, int max)
{
	return min + (int)parmi(etat, (uint32_t)(max - min + 1));
}

/* Éclaircit (f > 1000) ou assombrit (f < 1000) une couleur, f en millièmes. */
static uint32_t nuance(uint32_t rgb, int f)
{
	uint32_t sortie = 0;
	for (int d = 16; d >= 0; d -= 8) {
		int c = (int)((rgb >> d) & 0xff);
		if (f >= 1000)
			c += (255 - c) * (f - 1000) / 1000;
		else
			c = c * f / 1000;
		sortie |= (uint32_t)c << d;
	}
	return sortie;
}

void zc_couleur_tirer(struct zc_couleur *c, uint64_t graine)
{
	uint64_t e = graine;
	uint32_t v[2];
	int nv = parmi(&e, 3) == 0 ? 1 : 2;   /* deux vives deux fois sur trois */
	uint32_t i1 = parmi(&e, N_VIVES);
	uint32_t i2 = parmi(&e, N_VIVES - 1);  /* tiré toujours : suite stable */
	if (i2 >= i1)
		i2++;                              /* deux vives différentes */
	uint32_t sombre = sombres[parmi(&e, N_SOMBRES)];
	int f1 = entre(&e, NUANCE_MIN, NUANCE_MAX);
	int f2 = entre(&e, NUANCE_MIN, NUANCE_MAX);
	int sombre_au_debut = parmi(&e, 2) == 0;

	if (nv == 1) {
		v[0] = nuance(vives[i1], NUANCE_SEULE);
		v[1] = nuance(vives[i1], f1);
	} else {
		v[0] = nuance(vives[i1], f1);
		v[1] = nuance(vives[i2], f2);
	}
	c->n = 3;
	if (sombre_au_debut) {
		c->arret[0] = sombre; c->arret[1] = v[0]; c->arret[2] = v[1];
	} else {
		c->arret[0] = v[0]; c->arret[1] = v[1]; c->arret[2] = sombre;
	}
	c->angle = entre(&e, ANGLE_MIN, ANGLE_MAX);
	c->milieu = entre(&e, MILIEU_MIN, MILIEU_MAX) / 100.0;
	c->bx = entre(&e, BX_MIN, BX_MAX) / 100.0;
	c->by = entre(&e, BY_MIN, BY_MAX) / 100.0;
}

uint64_t zc_graine_texte(const char *s)
{
	uint64_t h = 0xcbf29ce484222325ULL;    /* FNV-1a 64 */
	if (!s)
		return h;
	for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
		h ^= *p;
		h *= 0x100000001b3ULL;
	}
	return h;
}

/* L'arrêt du milieu est toujours une vive : la sombre est au début ou à la fin. */
uint32_t zc_couleur_vive(const struct zc_couleur *c)
{
	if (!c || c->n < 2)
		return 0xffffff;
	return c->n >= 3 ? c->arret[1] : c->arret[0];
}

static void arret_rgb(cairo_pattern_t *p, double position, uint32_t rgb)
{
	cairo_pattern_add_color_stop_rgb(p, position, ((rgb >> 16) & 0xff) / 255.0,
		((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0);
}

/* Dégradé linéaire à l'angle des maquettes : 0° vers le haut, 90° vers la
 * droite ; la ligne passe par le centre et va d'un coin à l'autre. */
static cairo_pattern_t *lineaire(double x, double y, double l, double h, double degres)
{
	double a = degres * PI / 180.0;
	double dx = sin(a), dy = -cos(a);
	double demi = (fabs(l * dx) + fabs(h * dy)) / 2.0;
	double cx = x + l / 2.0, cy = y + h / 2.0;
	return cairo_pattern_create_linear(cx - dx * demi, cy - dy * demi,
		cx + dx * demi, cy + dy * demi);
}

static void peindre_direct(cairo_t *cr, const struct zc_couleur *c,
                           double x, double y, double l, double h)
{
	cairo_save(cr);
	cairo_rectangle(cr, x, y, l, h);
	cairo_clip(cr);

	/* le dégradé des deux ou trois couleurs */
	cairo_pattern_t *p = lineaire(x, y, l, h, c->angle);
	arret_rgb(p, 0.0, c->arret[0]);
	if (c->n >= 3)
		arret_rgb(p, c->milieu, c->arret[1]);
	arret_rgb(p, 1.0, c->arret[c->n >= 3 ? 2 : 1]);
	cairo_set_source(cr, p);
	cairo_paint(cr);
	cairo_pattern_destroy(p);

	/* la brillance : une ellipse blanche qui s'éteint à 55 % du chemin vers
	 * le coin le plus lointain */
	double cx = c->bx * l, cy = c->by * h;
	double rx = (cx > l - cx ? cx : l - cx) * RACINE2;
	double ry = (cy > h - cy ? cy : h - cy) * RACINE2;
	cairo_save(cr);
	cairo_translate(cr, x + cx, y + cy);
	cairo_scale(cr, rx, ry);
	p = cairo_pattern_create_radial(0, 0, 0, 0, 0, 1);
	cairo_pattern_add_color_stop_rgba(p, 0.0, 1, 1, 1, 0.28);
	cairo_pattern_add_color_stop_rgba(p, 0.55, 1, 1, 1, 0.0);
	cairo_set_source(cr, p);
	cairo_paint(cr);
	cairo_pattern_destroy(p);
	cairo_restore(cr);

	/* et un voile blanc léger, du coin haut gauche jusqu'à 40 % */
	p = lineaire(x, y, l, h, 160.0);
	cairo_pattern_add_color_stop_rgba(p, 0.0, 1, 1, 1, 0.08);
	cairo_pattern_add_color_stop_rgba(p, 0.40, 1, 1, 1, 0.0);
	cairo_set_source(cr, p);
	cairo_paint(cr);
	cairo_pattern_destroy(p);

	cairo_restore(cr);
}

/* Au-delà de cette surface (en pixels), les dégradés sont calculés au
 * huitième de la résolution puis agrandis : ils sont doux, l'agrandissement bilinéaire
 * ne se voit pas, et la brillance (un dégradé radial elliptique, que pixman
 * calcule pixel par pixel) coûtait 100 ms pour un plein écran de téléphone
 * (mesure de la suite 1, lot 3). */
#define DIRECT_PIXELS   (160 * 160)
#define REDUCTION       8

void zc_couleur_peindre(cairo_t *cr, const struct zc_couleur *c,
                        double x, double y, double l, double h)
{
	if (!c || c->n < 2 || l <= 0 || h <= 0)
		return;
	double dl = l, dh = h;
	cairo_user_to_device_distance(cr, &dl, &dh);
	dl = fabs(dl);
	dh = fabs(dh);
	if (dl * dh <= DIRECT_PIXELS) {
		peindre_direct(cr, c, x, y, l, h);
		return;
	}
	int sl = (int)ceil(dl / REDUCTION), sh = (int)ceil(dh / REDUCTION);
	if (sl < 2)
		sl = 2;
	if (sh < 2)
		sh = 2;
	cairo_surface_t *petite = cairo_image_surface_create(CAIRO_FORMAT_RGB24, sl, sh);
	if (cairo_surface_status(petite) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(petite);
		peindre_direct(cr, c, x, y, l, h);
		return;
	}
	cairo_t *pc = cairo_create(petite);
	cairo_scale(pc, sl / l, sh / h);
	peindre_direct(pc, c, 0, 0, l, h);
	cairo_destroy(pc);
	cairo_surface_flush(petite);

	cairo_save(cr);
	cairo_rectangle(cr, x, y, l, h);
	cairo_clip(cr);
	cairo_translate(cr, x, y);
	cairo_scale(cr, l / sl, h / sh);
	cairo_set_source_surface(cr, petite, 0, 0);
	cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BILINEAR);
	cairo_pattern_set_extend(cairo_get_source(cr), CAIRO_EXTEND_PAD);
	cairo_paint(cr);
	cairo_restore(cr);
	cairo_surface_destroy(petite);
}
