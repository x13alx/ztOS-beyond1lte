// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le monogramme. Règle des initiales (prénom
 * composé, deux prénoms, particules, accents, un seul mot, vide), place du
 * dessin (lettres posées sur le bas, rien hors de la zone), pastille, et la
 * planche des cas de la maquette B4 v5.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include "zc.h"
#include "s06-essai.h"

static void cas(const char *prenom, const char *nom, const char *attendu, int n)
{
	char s[16];
	int r = zc_initiales(s, sizeof(s), prenom, nom);
	VRAI(r == n && strcmp(s, attendu) == 0, "« %s » « %s » : « %s » (%d), attendu « %s » (%d)",
		prenom ? prenom : "(nul)", nom ? nom : "(nul)", s, r, attendu, n);
}

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

/* nombre de pixels clairs (lettres blanches) dans un rectangle */
static int clairs(cairo_surface_t *s, int x0, int y0, int x1, int y1)
{
	int n = 0;
	for (int y = y0; y < y1; y++)
		for (int x = x0; x < x1; x++)
			n += pixel(s, x, y) == 0xffffff;
	return n;
}

int main(void)
{
	/* les trois cas de la maquette B4 v5 */
	cas("Camille", "Martin", "CM", 2);
	cas("Jean-Pierre", "Dupont", "JPD", 3);
	cas("Marie Louise", "Bernard", "MLB", 3);
	/* accents, minuscules, espaces en trop */
	cas("élodie", "özil", "ÉÖ", 2);
	cas("  Zoé  ", "  Ångström ", "ZÅ", 2);
	cas("e\xcc\x81lodie", "Martin", "ÉM", 2);      /* é décomposé (NFD) */
	cas("Œdipe", "Roi", "ŒR", 2);
	/* plus de deux prénoms : les deux premiers */
	cas("Jean Pierre Paul", "Durand", "JPD", 3);
	/* particules ignorées, quelle que soit la casse */
	cas("Charles", "de Gaulle", "CG", 2);
	cas("Jean", "d'Ormesson", "JO", 2);
	cas("Vincent", "Van Gogh", "VG", 2);
	cas("Ludwig", "van der Rohe", "LR", 2);
	cas("Anne", "De", "AD", 2);                     /* que des particules : gardées */
	/* nom composé : la première lettre du nom seulement */
	cas("Camille", "Martin-Dupont", "CM", 2);
	cas("Yann", "Le Gall", "YL", 2);
	/* un seul champ */
	cas("Maman", "", "MA", 2);
	cas("", "Dupont", "DU", 2);
	cas(NULL, "Dupont", "DU", 2);
	cas("Maman", NULL, "MA", 2);
	cas("", "Société Générale", "SG", 2);
	cas("", "Cabinet du Docteur Petit", "CDP", 3);
	cas("Jean-Pierre", "", "JP", 2);
	cas("X", "", "X", 1);
	/* ponctuation, chiffres */
	cas("« Cam »", "(Martin)", "CM", 2);
	cas("", "3615 Ulla", "3U", 2);
	cas("", "+33 6 00 00 00 00", "360", 3);
	/* vide, invalide */
	cas("", "", "", 0);
	cas(NULL, NULL, "", 0);
	cas("  - ", "...", "", 0);
	cas("\xff\xfe", "Martin", "MA", 2);             /* UTF-8 invalide : champ ignoré */
	/* tampon trop court : rien, jamais un caractère coupé */
	char petit[3] = "zz";
	VRAI(zc_initiales(petit, sizeof(petit), "Élodie", "Özil") == 0 && petit[0] == '\0', "tampon court");
	VRAI(zc_initiales(NULL, 8, "a", "b") == 0, "sortie nulle");
	VRAI(zc_initiales(petit, 0, "a", "b") == 0, "taille nulle");

	/* le dessin : zone de 186 x 230 posée à (20, 30) dans une image verte */
	const int X = 20, Y = 30, L = 186, H = 230;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 240, 300);
	cairo_t *cr = cairo_create(s);
	struct zc_couleur c;
	zc_couleur_tirer(&c, 11);
	for (int essai = 0; essai < 2; essai++) {
		const char *lettres = essai ? "JPD" : "CM";
		cairo_set_source_rgb(cr, 0, 1, 0);
		cairo_paint(cr);
		zc_monogramme(cr, lettres, &c, X, Y, L, H);
		cairo_surface_flush(s);
		int dehors = 0;
		for (int y = 0; y < 300; y++)
			for (int x = 0; x < 240; x++)
				if ((x < X || x >= X + L || y < Y || y >= Y + H) && pixel(s, x, y) != 0x00ff00)
					dehors++;
		VRAI(dehors == 0, "%s : %d pixels hors de la zone", lettres, dehors);
		VRAI(pixel(s, X + 1, Y + 1) != 0x00ff00, "%s : le fond est peint", lettres);
		int bas = clairs(s, X, Y + H / 2, X + L, Y + H);
		int haut = clairs(s, X, Y, X + L, Y + H / 4);
		VRAI(bas > 800, "%s : lettres dans la moitié basse (%d pixels blancs)", lettres, bas);
		VRAI(haut == 0, "%s : rien de blanc dans le quart haut (%d)", lettres, haut);
		/* posées sur le bas : du blanc dans les 14 dernières rangées */
		VRAI(clairs(s, X, Y + H - 14, X + L, Y + H) > 20, "%s : posées sur le bas", lettres);
		/* espace à gauche : la première colonne de la zone sans blanc */
		VRAI(clairs(s, X, Y, X + 6, Y + H) == 0, "%s : espace à gauche", lettres);
	}
	/* deux lettres dépassent à droite : du blanc contre le bord droit */
	cairo_set_source_rgb(cr, 0, 1, 0);
	cairo_paint(cr);
	zc_monogramme(cr, "CM", &c, X, Y, L, H);
	cairo_surface_flush(s);
	VRAI(clairs(s, X + L - 3, Y, X + L, Y + H) > 0, "CM : coupé par le bord droit");
	/* sans couleur : les lettres seules ; sans lettres : le fond seul */
	cairo_set_source_rgb(cr, 0, 1, 0);
	cairo_paint(cr);
	zc_monogramme(cr, "CM", NULL, X, Y, L, H);
	cairo_surface_flush(s);
	VRAI(pixel(s, X + 1, Y + 1) == 0x00ff00 && clairs(s, X, Y, X + L, Y + H) > 800, "sans couleur");
	cairo_set_source_rgb(cr, 0, 1, 0);
	cairo_paint(cr);
	zc_monogramme(cr, NULL, &c, X, Y, L, H);
	zc_monogramme(cr, "", &c, X, Y, L, H);
	zc_monogramme(cr, "CM", &c, X, Y, 0, H);
	cairo_surface_flush(s);
	VRAI(clairs(s, X, Y, X + L, Y + H) == 0 && pixel(s, X + 1, Y + 1) != 0x00ff00, "sans lettres");
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* la pastille des listes : lettres centrées, rien hors du carré */
	s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 100, 100);
	cr = cairo_create(s);
	for (int essai = 0; essai < 2; essai++) {
		const char *lettres = essai ? "MLB" : "CM";
		cairo_set_source_rgb(cr, 0, 1, 0);
		cairo_paint(cr);
		zc_pastille(cr, lettres, &c, 20, 20, 60);
		cairo_surface_flush(s);
		/* la boîte des pixels presque blancs (les lettres, bords adoucis compris) */
		int dehors = 0, x0 = 999, x1 = -1, y0 = 999, y1 = -1;
		for (int y = 0; y < 100; y++)
			for (int x = 0; x < 100; x++) {
				uint32_t p = pixel(s, x, y);
				if (x < 20 || x >= 80 || y < 20 || y >= 80) {
					dehors += p != 0x00ff00;
				} else if ((p & 0xf0f0f0) == 0xf0f0f0) {
					if (x < x0) x0 = x;
					if (x > x1) x1 = x;
					if (y < y0) y0 = y;
					if (y > y1) y1 = y;
				}
			}
		VRAI(dehors == 0, "pastille %s : rien hors du carré", lettres);
		VRAI(x1 > x0 && abs(x0 + x1 + 1 - 100) <= 4 && abs(y0 + y1 + 1 - 100) <= 4,
			"pastille %s : lettres au centre (boîte %d..%d, %d..%d)", lettres, x0, x1, y0, y1);
		VRAI(clairs(s, 20, 20, 80, 26) == 0 && clairs(s, 20, 74, 80, 80) == 0
			&& clairs(s, 20, 20, 23, 80) == 0 && clairs(s, 77, 20, 80, 80) == 0, "pastille %s : une marge autour", lettres);
	}
	zc_pastille(cr, "CM", &c, 20, 20, 0);
	zc_pastille(cr, NULL, NULL, 20, 20, 60);
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* la planche : les trois zones d'appel (186 x 230, puis 186 x 194 pour un
	 * nom sur trois lignes), la fiche (214 x 150), le carré de 64, et trois
	 * pastilles de 44 */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	if (sortie) {
		static const struct { const char *prenom, *nom; uint64_t graine; double l, h; } zone[] = {
			{ "Camille", "Martin", 11, 186, 230 }, { "Jean-Pierre", "Dupont", 5, 186, 230 },
			{ "Marie Louise", "Bernard", 42, 186, 194 }, { "Camille", "Martin", 11, 214, 150 },
			{ "Camille", "Martin", 11, 64, 64 },
		};
		char chemin[1024], lettres[16];
		double x = 10;
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * 950, 3 * 250);
		cr = cairo_create(s);
		cairo_scale(cr, 3, 3);
		for (unsigned i = 0; i < sizeof(zone) / sizeof(zone[0]); i++) {
			zc_initiales(lettres, sizeof(lettres), zone[i].prenom, zone[i].nom);
			zc_couleur_tirer(&c, zone[i].graine);
			zc_monogramme(cr, lettres, &c, x, 10, zone[i].l, zone[i].h);
			if (i < 3)
				zc_pastille(cr, lettres, &c, 814 + i * 45, 90, 44);
			x += zone[i].l + 10;
		}
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-monogrammes.png", sortie);
		VRAI(cairo_surface_write_to_png(s, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(s);
	}

	BILAN("test-monogramme");
}
