// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le pavé à astérisques. Saisie, validation,
 * clavier, effacement de la mémoire, courbes du saut et du tremblement aux
 * instants clés, zones de toucher, dessin à des instants choisis (l'essai
 * recule p->anim_debut pour se placer dans l'animation), et la planche.
 * Sans écran : zmc_on_frame et zmc_redraw ne font rien tant que le cœur n'a
 * pas de fenêtre.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdlib.h>
#include "zc.h"
#include "s06-essai.h"

#define ACT 77

static int pres(double a, double b) { return fabs(a - b) < 0.002; }

static void taper(struct zc_pin *p, const char *chiffres)
{
	for (; *chiffres; chiffres++)
		zc_pin_touche(p, *chiffres - '0');
}

/* se placer « ms » après le début de l'animation en cours */
static void apres(struct zc_pin *p, uint32_t ms) { p->anim_debut = zmc_now_ms() - ms; }
/* laisser finir toute animation */
static void repos(struct zc_pin *p)
{
	apres(p, 1000);
	zc_pin_touche(p, -1);
	apres(p, 1000);
	zc_pin_touche(p, -1);
}

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

static int compte(cairo_surface_t *s, int x0, int y0, int x1, int y1, uint32_t rgb)
{
	int n = 0;
	for (int y = y0; y < y1; y++)
		for (int x = x0; x < x1; x++)
			n += pixel(s, x, y) == rgb;
	return n;
}

/* pixels gris (trois composantes égales) d'un niveau entre lo et hi : un
 * fondu saisi à 1 ms près, puisque l'horloge du cœur est la vraie */
static int compte_gris(cairo_surface_t *s, int x0, int y0, int x1, int y1, unsigned lo, unsigned hi)
{
	int n = 0;
	for (int y = y0; y < y1; y++)
		for (int x = x0; x < x1; x++) {
			uint32_t p = pixel(s, x, y);
			unsigned g = p & 0xff;
			n += p == g * 0x010101 && g >= lo && g <= hi;
		}
	return n;
}

/* la boîte des pixels d'une couleur dans un rectangle : centre et hauteur */
static int boite(cairo_surface_t *s, int x0, int y0, int x1, int y1, uint32_t rgb, double *cy, double *h)
{
	int haut = -1, bas = -1, n = 0;
	for (int y = y0; y < y1; y++)
		for (int x = x0; x < x1; x++)
			if (pixel(s, x, y) == rgb) {
				if (haut < 0)
					haut = y;
				bas = y;
				n++;
			}
	*cy = (haut + bas + 1) / 2.0;
	*h = bas - haut + 1;
	return n;
}

static int tout_nul(const char *m, size_t n)
{
	for (size_t i = 0; i < n; i++)
		if (m[i])
			return 0;
	return 1;
}

static cairo_t *page(cairo_surface_t **s, int l, int h)
{
	*s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, l, h);
	cairo_t *cr = cairo_create(*s);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	return cr;
}

int main(void)
{
	struct zc_pin p;
	double m, e;

	zmc.width = 360;
	zmc.scale = 1;
	zmc.accent = 0x0050EF;

	/* ---- 1. les deux courbes, aux instants clés de la maquette ---- */
	zc_pin_saut(0, &m, &e);
	VRAI(pres(m, 0) && pres(e, 1), "saut à 0 ms : en place");
	zc_pin_saut(45 / 200.0, &m, &e);
	VRAI(e > 1.14 && e < 1.28 && m > 0.10 && m < 0.20, "saut à 45 ms : plus qu'à mi-course (sortie douce) : %.3f %.3f", m, e);
	zc_pin_saut(90 / 200.0, &m, &e);
	VRAI(pres(m, 0.20) && pres(e, 1.28), "saut à 90 ms : monté de 20 %%, 128 %% (%.3f %.3f)", m, e);
	zc_pin_saut(150 / 200.0, &m, &e);
	VRAI(pres(m, 0) && pres(e, 0.96), "saut à 150 ms : revenu, 96 %% (%.3f %.3f)", m, e);
	zc_pin_saut(1, &m, &e);
	VRAI(pres(m, 0) && pres(e, 1), "saut à 200 ms : 100 %%");
	zc_pin_saut(2, &m, &e);
	VRAI(pres(m, 0) && pres(e, 1), "après : en place");
	zc_pin_saut(-1, &m, &e);
	VRAI(pres(m, 0) && pres(e, 1), "avant : en place");
	zc_pin_saut(0.45, NULL, NULL);
	double monte = 0, avant = 0;
	int croissant = 1;
	for (int i = 0; i <= 45; i++) {
		zc_pin_saut(i / 100.0, &monte, NULL);
		croissant &= monte >= avant;
		avant = monte;
	}
	VRAI(croissant, "la montée ne redescend pas avant le sommet");
	static const struct { double t, dx; } cles[] = {
		{ 0, 0 }, { 0.16, -9 }, { 0.33, 9 }, { 0.50, -9 }, { 0.66, 9 }, { 0.83, -9 }, { 1, 0 }, { 1.5, 0 }, { -1, 0 },
	};
	for (unsigned i = 0; i < sizeof(cles) / sizeof(cles[0]); i++)
		VRAI(pres(zc_pin_tremblement(cles[i].t), cles[i].dx), "tremblement à %.2f : %.3f", cles[i].t,
			zc_pin_tremblement(cles[i].t));
	double pire = 0;
	for (int i = 0; i <= 300; i++)
		if (fabs(zc_pin_tremblement(i / 300.0)) > pire)
			pire = fabs(zc_pin_tremblement(i / 300.0));
	VRAI(pire <= 9.3, "jamais beaucoup plus de 9 points (%.2f)", pire);

	/* ---- 2. saisie : PIN de carte, 4 à 8 chiffres, validation par « ✓ » ---- */
	zc_pin_init(&p, 4, 8, false, ACT);
	VRAI(p.min == 4 && p.max == 8 && p.n == 0 && p.action == ACT && p.anim == 0, "init");
	VRAI(!zc_pin_touche(&p, ZC_PIN_VALIDER), "valider à vide ne fait rien");
	VRAI(!zc_pin_touche(&p, ZC_PIN_EFFACER) && p.n == 0, "effacer à vide ne fait rien");
	taper(&p, "123");
	VRAI(p.n == 3 && strcmp(p.code, "123") == 0, "trois chiffres");
	VRAI(p.anim == 1 && p.anim_rang == 2, "le 3e astérisque saute");
	VRAI(!zc_pin_touche(&p, ZC_PIN_VALIDER), "trois chiffres : pas encore");
	VRAI(!zc_pin_touche(&p, 4) && p.n == 4, "le 4e chiffre ne valide pas tout seul");
	VRAI(zc_pin_touche(&p, ZC_PIN_VALIDER), "quatre chiffres : valider répond");
	taper(&p, "5678");
	VRAI(p.n == 8 && strcmp(p.code, "12345678") == 0, "huit chiffres");
	VRAI(!zc_pin_touche(&p, 9) && p.n == 8, "pas de 9e chiffre");
	zc_pin_touche(&p, ZC_PIN_EFFACER);
	VRAI(p.n == 7 && strcmp(p.code, "1234567") == 0 && p.anim == 3 && p.anim_rang == 7, "effacer retire le dernier, fondu sans saut");
	VRAI(!zc_pin_touche(&p, 12) && !zc_pin_touche(&p, -1) && p.n == 7, "identifiants inconnus ignorés");
	zc_pin_effacer(&p);
	VRAI(p.n == 0 && tout_nul(p.code, sizeof(p.code)) && p.anim == 0, "effacer écrase le code");
	VRAI(p.min == 4 && p.max == 8 && p.action == ACT, "effacer garde les réglages");
	/* le clavier matériel */
	VRAI(!zc_pin_texte(&p, "12a3\b4") && strcmp(p.code, "124") == 0, "clavier : chiffres, retour arrière, lettres ignorées");
	VRAI(!zc_pin_texte(&p, "\n") && zc_pin_texte(&p, "5\n") && strcmp(p.code, "1245") == 0, "clavier : entrée valide à 4 chiffres");
	VRAI(!zc_pin_texte(&p, NULL) && !zc_pin_texte(&p, ""), "clavier : rien");
	zc_pin_effacer(&p);
	/* bornes de init */
	struct zc_pin b;
	zc_pin_init(&b, 0, 99, false, 1);
	VRAI(b.min == 1 && b.max == 8, "init : bornes ramenées (%d, %d)", b.min, b.max);
	zc_pin_init(&b, 9, 0, false, 1);
	VRAI(b.min == 6 && b.max == 6, "init : max nul = 6, min ramené (%d, %d)", b.min, b.max);

	/* ---- 3. code de verrouillage : six chiffres, envoi au sixième ---- */
	struct zc_pin v;
	zc_pin_init(&v, 6, 6, true, ACT);
	taper(&v, "12345");
	VRAI(v.n == 5 && !zc_pin_touche(&v, ZC_PIN_VALIDER), "cinq chiffres : rien");
	VRAI(zc_pin_touche(&v, 6), "le sixième chiffre complète le code");
	VRAI(!zc_pin_touche(&v, 7) && v.n == 6, "pas de 7e chiffre");
	zc_pin_effacer(&v);

	/* ---- 4. les zones et le dessin au repos ---- */
	cairo_surface_t *s;
	cairo_t *cr = page(&s, 360, 400);
	taper(&p, "123");
	repos(&p);
	VRAI(p.anim == 0, "au repos : aucune animation");
	zmc.n_hits = 0;
	double bas = zc_pin_dessiner(cr, &p, 10);
	cairo_surface_flush(s);
	double tl = (360 - 32 - 10) / 3.0, y0 = 10 + 34 + 18;
	VRAI(pres(bas, y0 + 4 * 64 + 3 * 5), "le bas du pavé est rendu (%.1f)", bas);
	VRAI(pres(p.asterisques_y, 10), "place de la rangée notée");
	VRAI(zmc.n_hits == 12, "douze zones (%d)", zmc.n_hits);
	static const int ordre[12] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, ZC_PIN_EFFACER, 0, ZC_PIN_VALIDER };
	int bon = 0;
	for (int i = 0; i < 12 && i < zmc.n_hits; i++)
		bon += zmc.hits[i].action == ACT && zmc.hits[i].arg == ordre[i]
			&& pres(zmc.hits[i].x, 16 + (i % 3) * (tl + 5)) && pres(zmc.hits[i].y, y0 + (i / 3) * 69)
			&& pres(zmc.hits[i].w, tl) && pres(zmc.hits[i].h, 64);
	VRAI(bon == 12, "chaque zone à sa place donne (action, identifiant) : %d sur 12", bon);
	VRAI(pixel(s, 16 + 17, 10 + 17) == 0xffffff, "1er astérisque blanc en son centre");
	VRAI(pixel(s, 16 + 2 * 44 + 17, 27) == 0xffffff, "3e blanc");
	/* code de 4 à 8 : quatre emplacements au repos (décision de x13alx du
	 * 2026-12-14, demande 3 du shell 21) */
	VRAI(pixel(s, 16 + 3 * 44 + 17, 27) == 0x4a4a4a, "4e gris");
	VRAI(pixel(s, 16 + 4 * 44 + 17, 27) == 0x000000, "pas de 5e à trois chiffres");
	VRAI(pixel(s, 16 + 17, 10 + 6) == 0xffffff && pixel(s, 16 + 4, 27) == 0x000000, "trait vertical, pas de trait horizontal");
	VRAI(pixel(s, 18, (int)y0 + 2) == 0x1f1f1f, "touche en 1f1f1f");
	VRAI(pixel(s, 16 + (int)tl + 2, (int)y0 + 2) == 0x000000, "écart noir entre deux touches");
	VRAI(pixel(s, 340, (int)y0 + 3 * 69 + 2) == 0x143068, "valider éteinte à 3 chiffres sur 4 : %06x", pixel(s, 340, (int)y0 + 3 * 69 + 2));
	VRAI(compte(s, 16, (int)y0, 16 + (int)tl, (int)y0 + 64, 0xffffff) > 10, "le chiffre 1 est dessiné");
	VRAI(compte(s, 0, (int)bas + 1, 360, 400, 0x000000) == 360 * (400 - (int)bas - 1), "rien sous le pavé");
	zc_pin_touche(&p, 4);
	repos(&p);
	zc_pin_dessiner(cr, &p, 10);
	cairo_surface_flush(s);
	VRAI(pixel(s, 340, (int)y0 + 3 * 69 + 2) == 0x0050ef, "valider en couleur d'accent à 4 chiffres : %06x", pixel(s, 340, (int)y0 + 3 * 69 + 2));
	VRAI(pixel(s, 16 + 4 * 44 + 17, 27) == 0x000000, "quatre chiffres : pas de 5e");
	/* du 5e au 8e : un emplacement de plus par chiffre tapé */
	taper(&p, "5");
	repos(&p);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	zc_pin_dessiner(cr, &p, 10);
	cairo_surface_flush(s);
	VRAI(pixel(s, 16 + 4 * 44 + 17, 27) == 0xffffff && pixel(s, 16 + 5 * 44 + 17, 27) == 0x000000,
		"cinq chiffres : cinq astérisques, pas de 6e");
	taper(&p, "678");
	repos(&p);
	zc_pin_dessiner(cr, &p, 10);
	cairo_surface_flush(s);
	VRAI(pixel(s, 16 + 7 * 44 + 17, 27) == 0xffffff, "huit chiffres : huit astérisques");
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	zc_pin_effacer(&p);

	/* ---- 5. le saut, vu dans le dessin ---- */
	double cy, h, cy0, h0;
	taper(&p, "12");
	repos(&p);
	zc_pin_touche(&p, 7);
	apres(&p, 90);                             /* le sommet */
	cr = page(&s, 360, 120);
	zc_pin_dessiner(cr, &p, 40);
	cairo_surface_flush(s);
	boite(s, 16 + 44, 0, 16 + 44 + 34, 85, 0xffffff, &cy0, &h0);            /* le voisin, au repos */
	VRAI(boite(s, 16 + 88 - 5, 0, 16 + 88 + 39, 85, 0xffffff, &cy, &h) > 100, "sommet : le 3e est blanc");
	VRAI(fabs((cy0 - cy) - 0.20 * 34) < 1.0, "sommet : monté de 20 %% de son côté (%.1f points)", cy0 - cy);
	VRAI(fabs(h / h0 - 1.28) < 0.06, "sommet : 128 %% (%.2f)", h / h0);
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	apres(&p, 150);
	cr = page(&s, 360, 120);
	zc_pin_dessiner(cr, &p, 40);
	cairo_surface_flush(s);
	boite(s, 16 + 88 - 5, 0, 16 + 88 + 39, 85, 0xffffff, &cy, &h);
	VRAI(fabs(cy - cy0) < 0.8 && h <= h0, "150 ms : revenu à sa place, pas plus grand (%.1f / %.1f)", h, h0);
	VRAI(p.anim == 1, "150 ms : encore en cours");
	apres(&p, 200);
	zc_pin_dessiner(cr, &p, 40);
	VRAI(p.anim == 0, "200 ms : fini");
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	/* mi-fondu : gris vers blanc en 90 ms */
	zc_pin_touche(&p, 8);
	apres(&p, 45);
	cr = page(&s, 360, 120);
	zc_pin_dessiner(cr, &p, 40);
	cairo_surface_flush(s);
	VRAI(compte_gris(s, 16 + 3 * 44 - 5, 0, 16 + 3 * 44 + 39, 85, 0x9c, 0xb4) > 100, "45 ms : à mi-fondu entre gris et blanc");
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	/* retour arrière : mi-fondu vers le gris, sans mouvement */
	repos(&p);
	zc_pin_touche(&p, ZC_PIN_EFFACER);
	apres(&p, 45);
	cr = page(&s, 360, 120);
	zc_pin_dessiner(cr, &p, 40);
	cairo_surface_flush(s);
	VRAI(compte_gris(s, 16 + 3 * 44 - 5, 0, 16 + 3 * 44 + 39, 85, 0x96, 0xae) > 100 && p.anim == 3,
		"retour arrière à 45 ms : mi-fondu, sans saut");
	apres(&p, 90);
	zc_pin_dessiner(cr, &p, 40);
	VRAI(p.anim == 0, "retour arrière : fini à 90 ms");
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* ---- 6. code faux : tremblement, puis vidage ---- */
	taper(&p, "9");
	repos(&p);
	VRAI(p.n == 4, "quatre chiffres avant le refus");
	zc_pin_refuser(&p);
	VRAI(p.anim == 2, "le tremblement est parti");
	VRAI(!zc_pin_touche(&p, 1) && p.n == 4, "aucune touche pendant le tremblement");
	apres(&p, 150);                            /* 50 % : 9 points à gauche */
	cr = page(&s, 360, 120);
	zc_pin_dessiner(cr, &p, 40);
	cairo_surface_flush(s);
	VRAI(compte(s, 0, 0, 360, 85, 0x7a2020) > 600 && compte(s, 0, 0, 360, 85, 0xffffff) == 0
		&& compte(s, 0, 0, 360, 85, 0x4a4a4a) == 0, "tremblement : les six en rouge");
	VRAI(pixel(s, 16 + 17 - 9, 40 + 17) == 0x7a2020 && pixel(s, 16 + 17 - 9, 40 + 6) == 0x7a2020
		&& pixel(s, 16 + 17 + 4, 40 + 6) != 0x7a2020, "à 150 ms : 9 points à gauche");
	VRAI(p.n == 4, "le code est encore là pendant le tremblement");
	apres(&p, 300);
	zc_pin_dessiner(cr, &p, 40);
	VRAI(p.n == 0 && tout_nul(p.code, sizeof(p.code)), "300 ms : code vidé et écrasé");
	VRAI(p.anim == 4, "300 ms : reste le fondu du rouge vers le gris");
	apres(&p, 90);
	zc_pin_dessiner(cr, &p, 40);
	VRAI(p.anim == 0, "390 ms : repos");
	VRAI(!zc_pin_touche(&p, 1) && p.n == 1, "on peut retaper");
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	/* refuser puis effacer aussitôt (l'usage que décrit zc-pin.h) : le refus se montre quand même */
	taper(&p, "234");
	zc_pin_refuser(&p);
	zc_pin_effacer(&p);
	VRAI(p.n == 0 && tout_nul(p.code, sizeof(p.code)) && p.anim == 2, "refuser puis effacer : code écrasé, tremblement gardé");
	repos(&p);
	VRAI(p.anim == 0, "puis repos");
	/* sans GPU, overlay ne fait rien et ne casse rien */
	zc_pin_overlay(&p);
	zc_pin_touche(&p, 1);
	zc_pin_overlay(&p);
	zc_pin_effacer(&p);

	/* ---- 7. la planche : page « B5 » et « B5 · animation » ---- */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	if (sortie) {
		char chemin[1024];
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * (2 * 360 + 300), 3 * 370);
		cr = cairo_create(s);
		cairo_scale(cr, 3, 3);
		cairo_set_source_rgb(cr, 0, 0, 0);
		cairo_paint(cr);
		/* saisie : 3 chiffres sur 6, le 3e au sommet de son saut */
		taper(&p, "12");
		repos(&p);
		zc_pin_touche(&p, 7);
		apres(&p, 90);
		zc_pin_dessiner(cr, &p, 22);
		zc_pin_effacer(&p);
		/* code faux, au plus fort du tremblement */
		cairo_translate(cr, 360, 0);
		taper(&p, "123456");
		zc_pin_refuser(&p);
		apres(&p, 150);
		zc_pin_dessiner(cr, &p, 22);
		repos(&p);
		zc_pin_effacer(&p);
		/* les cinq images de la page d'animation (la rangée seule) */
		static const struct { const char *deja; int touche; uint32_t ms; } image[5] = {
			{ "12", -1, 0 }, { "12", 7, 0 }, { "12", 7, 90 }, { "12", 7, 150 }, { "12345", 6, 300 },
		};
		cairo_translate(cr, 360, 0);
		for (int i = 0; i < 5; i++) {
			struct zc_pin a;
			zc_pin_init(&a, 6, 6, false, ACT);
			taper(&a, image[i].deja);
			repos(&a);
			if (image[i].touche >= 0) {
				zc_pin_touche(&a, image[i].touche);
				apres(&a, image[i].ms);
			}
			cairo_save(cr);
			cairo_rectangle(cr, 0, i * 66, 300, 66);
			cairo_clip(cr);
			zc_pin_dessiner(cr, &a, 22 + i * 66);
			cairo_restore(cr);
			zc_pin_effacer(&a);
		}
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-pin.png", sortie);
		VRAI(cairo_surface_write_to_png(s, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(s);
	}

	BILAN("test-pin");
}
