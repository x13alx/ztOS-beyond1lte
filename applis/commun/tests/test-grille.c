// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : la grille de vignettes et le dégradé. La
 * grille rendue par le vrai cœur à 3, 4, 5 et 6 colonnes (place et côté des
 * vignettes, rien dans les écarts), touchée par zmc_test_touch (la bonne
 * vignette, rien dans un écart), le pincement par crans, la ligne d'une
 * vignette ; le voile gris chaud et le bandeau (trois pixels chacun) ; la
 * planche de la page B9.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdlib.h>
#include "zc.h"
#include "zc-mouvements.h"
#include "zc-sections.h"
#include "s06-essai.h"

enum { ACT_VIGNETTE = 3 };
static struct zc_grille grille;
static double grille_y;
static int recu_action = -1, recu_arg = -1;

static uint32_t teinte(int i)
{
	static const uint32_t t[] = { 0xb06030, 0x3060b0, 0x40a050, 0x8040a0, 0xc04030, 0x707070, 0x30a0a0, 0xb0a040 };
	return t[i % 8];
}

static void dessiner(cairo_t *cr, int i, double cote)
{
	uint32_t c = teinte(i);
	cairo_set_source_rgb(cr, ((c >> 16) & 0xff) / 255.0, ((c >> 8) & 0xff) / 255.0, (c & 0xff) / 255.0);
	cairo_rectangle(cr, -5, -5, cote + 10, cote + 10);     /* déborde : la grille doit rogner */
	cairo_fill(cr);
}

static bool page_sections;
static int premier_de(int s) { static const int p[3] = { 0, 5, 5 }; return p[s]; }
static void titre_mois(cairo_t *cr, int s, double l, double h)
{
	(void)s;
	cairo_set_source_rgb(cr, 0x20 / 255.0, 0x20 / 255.0, 0x20 / 255.0);
	cairo_rectangle(cr, 0, 0, l, h);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_rectangle(cr, ZMC_MARGIN, h * 0.3, 60, h * 0.4);    /* le « nom du mois » */
	cairo_fill(cr);
}
static const struct zc_sections mois = { 3, premier_de, titre_mois };

static double rendre(cairo_t *cr, int page)
{
	(void)page;
	double y = zmc_header(cr, "gallery");
	grille_y = y;
	return page_sections ? zc_grille_sections(cr, y, &grille, &mois) : zc_grille(cr, y, &grille);
}

static void activer(int action, int arg)
{
	recu_action = action;
	recu_arg = arg;
}

static const struct zmc_app appli = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
};

static void taper(double x, double y)
{
	static uint32_t t = 10000;
	recu_action = recu_arg = -1;
	zmc_test_touch(0, 1, x, y, t);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	t += 1000;
}

static uint32_t pixel(cairo_surface_t *s, double x, double y, double e)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + (int)(y * e) * cairo_image_surface_get_stride(s) + (int)(x * e) * 4, 4);
	return v & 0xffffff;
}

static bool pres(double a, double b) { return fabs(a - b) < 0.01; }

int main(void)
{
	const char *sortie = getenv("ZC_TEST_SORTIE");
	char chemin[1024];
	grille = (struct zc_grille){ .n = 100, .colonnes = 3, .ecart = 3, .revision = 1, .dessiner = dessiner,
		.action = ACT_VIGNETTE };

	/* ---- 1. le côté ---- */
	VRAI(pres(zc_grille_cote(&grille, 328), (328 - 6) / 3.0), "côté à 3 colonnes : %.2f", zc_grille_cote(&grille, 328));
	grille.colonnes = 6;
	VRAI(pres(zc_grille_cote(&grille, 328), (328 - 15) / 6.0), "côté à 6 colonnes");
	grille.colonnes = 9;
	VRAI(pres(zc_grille_cote(&grille, 328), (328 - 15) / 6.0), "9 colonnes ramenées à 6");
	grille.colonnes = 1;
	VRAI(pres(zc_grille_cote(&grille, 328), (328 - 6) / 3.0), "1 colonne ramenée à 3");
	VRAI(pres(zc_grille_cote(NULL, 328), 0) && pres(zc_grille_cote(&grille, 2), 0), "rien, ou trop étroit : 0");

	/* ---- 2. rendue par le cœur, puis touchée, à chaque palier ---- */
	cairo_surface_t *planche = NULL;
	cairo_t *pcr = NULL;
	if (sortie) {
		planche = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 2 * (4 * 370), 2 * 664);
		pcr = cairo_create(planche);
		cairo_scale(pcr, 2, 2);
	}
	for (int c = 3; c <= 6; c++) {
		grille.colonnes = c;
		grille.revision++;
		snprintf(chemin, sizeof(chemin), "%s/commun-grille-%d.png", sortie ? sortie : "/tmp", c);
		VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "%d colonnes : rendue", c);
		double cote = zc_grille_cote(&grille, zmc.width - 2 * ZMC_MARGIN);
		cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
		double e = cairo_image_surface_get_width(s) / (double)zmc.width;
		int bonnes = 0, ecarts = 0;
		for (int i = 0; i < 2 * c; i++) {
			double x = ZMC_MARGIN + (i % c) * (cote + 3), y = grille_y + (i / c) * (cote + 3);
			bonnes += pixel(s, x + cote / 2, y + cote / 2, e) == teinte(i) && pixel(s, x + 1, y + 1, e) == teinte(i)
				&& pixel(s, x + cote - 1, y + cote - 1, e) == teinte(i);
			if (i % c < c - 1)
				ecarts += pixel(s, x + cote + 1.5, y + cote / 2, e) == 0;   /* l'écart vertical, noir */
		}
		VRAI(bonnes == 2 * c, "%d colonnes : les deux premières lignes en place (%d sur %d)", c, bonnes, 2 * c);
		VRAI(ecarts == 2 * (c - 1), "%d colonnes : écarts noirs, rien n'y déborde (%d)", c, ecarts);
		VRAI(pixel(s, ZMC_MARGIN / 2.0, grille_y + cote / 2, e) == 0, "%d colonnes : marge gauche noire", c);
		/* toucher la 3e vignette de la 2e ligne */
		taper(ZMC_MARGIN + 2 * (cote + 3) + cote / 2, grille_y + (cote + 3) + cote / 2);
		VRAI(recu_action == ACT_VIGNETTE && recu_arg == c + 2, "%d colonnes : toucher donne la vignette %d (%d)", c, c + 2, recu_arg);
		taper(ZMC_MARGIN + cote + 1.5, grille_y + cote / 2);
		VRAI(recu_action == -1, "%d colonnes : un écart ne donne rien (%d)", c, recu_action);
		taper(ZMC_MARGIN / 2.0, grille_y + cote / 2);
		VRAI(recu_action == -1, "%d colonnes : la marge ne donne rien", c);
		if (pcr) {
			cairo_set_source_surface(pcr, s, 0, 0);
			cairo_save(pcr);
			cairo_scale(pcr, 1 / e, 1 / e);
			cairo_set_source_surface(pcr, s, (c - 3) * 370 * e, 0);
			cairo_paint(pcr);
			cairo_restore(pcr);
		}
		cairo_surface_destroy(s);
	}
	/* la dernière ligne incomplète : 100 vignettes à 6 colonnes, 16 lignes */
	grille.n = 7;
	grille.colonnes = 3;
	grille.revision++;
	snprintf(chemin, sizeof(chemin), "%s/commun-grille-7.png", sortie ? sortie : "/tmp");
	zmc_render_png(&appli, 0, 664, chemin);
	double cote = zc_grille_cote(&grille, zmc.width - 2 * ZMC_MARGIN);
	taper(ZMC_MARGIN + 1 * (cote + 3) + cote / 2, grille_y + 2 * (cote + 3) + cote / 2);
	VRAI(recu_action == -1, "après la dernière vignette : rien (%d)", recu_arg);
	taper(ZMC_MARGIN + cote / 2, grille_y + 2 * (cote + 3) + cote / 2);
	VRAI(recu_action == ACT_VIGNETTE && recu_arg == 6, "la 7e, seule sur sa ligne (%d)", recu_arg);
	if (pcr) {
		cairo_destroy(pcr);
		snprintf(chemin, sizeof(chemin), "%s/commun-grille.png", sortie);
		VRAI(cairo_surface_write_to_png(planche, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(planche);
	}

	/* ---- 3. le pincement ---- */
	struct zc_grille g = { .n = 50, .colonnes = 4, .ecart = 3 };
	VRAI(!zc_grille_pincer(&g, 0, 1.0), "début : rien");
	VRAI(!zc_grille_pincer(&g, 1, 1.2) && g.colonnes == 4, "1,2 : pas encore");
	VRAI(zc_grille_pincer(&g, 1, 1.3) && g.colonnes == 3, "1,3 : un cran de moins (plus grand)");
	VRAI(!zc_grille_pincer(&g, 1, 1.5) && g.colonnes == 3, "1,5 : la référence est repartie de 1,3");
	VRAI(!zc_grille_pincer(&g, 1, 2.5) && g.colonnes == 3, "au minimum : plus rien");
	VRAI(!zc_grille_pincer(&g, 2, 2.5), "fin");
	VRAI(!zc_grille_pincer(&g, 0, 1.0) && zc_grille_pincer(&g, 1, 0.78) && g.colonnes == 4, "0,78 : un cran de plus");
	VRAI(zc_grille_pincer(&g, 1, 0.6) && g.colonnes == 5, "0,6 (0,77 de 0,78) : encore un");
	VRAI(zc_grille_pincer(&g, 1, 0.45) && g.colonnes == 6, "0,45 : six");
	VRAI(!zc_grille_pincer(&g, 1, 0.2) && g.colonnes == 6, "au maximum : plus rien");
	VRAI(!zc_grille_pincer(&g, 0, 1.0) && !zc_grille_pincer(&g, 3, 2.0) && g.colonnes == 6, "annulé : rien");
	VRAI(!zc_grille_pincer(NULL, 1, 2) && !zc_grille_pincer(&g, 1, 0), "appels mal formés");

	/* ---- 3 bis. changer de colonnes (le réarrangement de 250 ms) ---- */
	grille.n = 100;
	grille.colonnes = 4;
	snprintf(chemin, sizeof(chemin), "%s/commun-grille-avant.png", sortie ? sortie : "/tmp");
	zmc_render_png(&appli, 0, 664, chemin);                 /* la grille est à l'écran */
	VRAI(zc_grille_changer(&grille, 3) && grille.colonnes == 3, "4 -> 3");
	VRAI(!zc_grille_changer(&grille, 3), "même nombre : rien");
	VRAI(zc_grille_changer(&grille, 9) && grille.colonnes == 6, "9 ramené à 6");
	VRAI(zc_grille_changer(&grille, 0) && grille.colonnes == 3, "0 ramené à 3");
	VRAI(!zc_grille_changer(NULL, 4), "NULL");
	zc_grille_overlay();                                    /* sans GPU : rien ne casse */
	grille.revision++;
	VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "rendue après le changement");
	cote = zc_grille_cote(&grille, zmc.width - 2 * ZMC_MARGIN);
	taper(ZMC_MARGIN + 2 * (cote + 3) + cote / 2, grille_y + cote / 2);
	VRAI(recu_action == ACT_VIGNETTE && recu_arg == 2, "la nouvelle disposition répond (%d)", recu_arg);
	struct zc_grille hors = { .n = 10, .colonnes = 4, .ecart = 3, .dessiner = dessiner };
	VRAI(zc_grille_changer(&hors, 5) && hors.colonnes == 5, "une grille jamais dessinée change sans mouvement");

	/* ---- 4 bis. avec des en-têtes de section (les mois de la Galerie) ---- */
	{
		snprintf(chemin, sizeof(chemin), "%s/commun-grille-mois-3.png", sortie ? sortie : "/tmp");
		grille = (struct zc_grille){ .n = 17, .colonnes = 3, .ecart = 3, .revision = 50, .dessiner = dessiner,
			.action = ACT_VIGNETTE };
		page_sections = true;
		VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "sections : rendue");
		double cote3 = zc_grille_cote(&grille, zmc.width - 2 * ZMC_MARGIN);
		double th = zc_grille_sections_titre_h(&grille, zmc.width);
		VRAI(th > 25 && th < 45, "un en-tête près de 34 points (%.1f)", th);
		VRAI(fabs(fmod(cote3 + 3, th)) < 0.01 || fabs(fmod(cote3 + 3, th) - th) < 0.01, "une rangée = un nombre entier de tranches");
		cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
		double e = cairo_image_surface_get_width(s) / (double)zmc.width;
		VRAI(pixel(s, 4, grille_y + th / 2, e) == 0x202020, "1er en-tête en haut (%06x)", pixel(s, 4, grille_y + th / 2, e));
		/* section 0 : 5 vignettes (2 rangées), section 1 : 0, section 2 : 12 */
		double y2 = grille_y + th + 2 * (cote3 + 3);             /* l'en-tête de la section 1 */
		VRAI(pixel(s, 4, y2 + th / 2, e) == 0x202020, "2e en-tête après deux rangées");
		double y3 = y2 + th;                                    /* section vide : l'en-tête suivant aussitôt */
		VRAI(pixel(s, 4, y3 + th / 2, e) == 0x202020, "section vide : son en-tête seul");
		VRAI(pixel(s, ZMC_MARGIN + cote3 / 2, y3 + th + cote3 / 2, e) == teinte(5), "1re vignette de la section 2 : la 6e (%06x)",
			pixel(s, ZMC_MARGIN + cote3 / 2, y3 + th + cote3 / 2, e));
		VRAI(pixel(s, ZMC_MARGIN + 2 * (cote3 + 3) + cote3 / 2, grille_y + th + (cote3 + 3) + cote3 / 2, e) == 0,
			"la 6e case de la section 0 est vide (5 vignettes)");
		/* pas de couture entre deux tranches d'une même tuile */
		int coutures = 0;
		for (double yy = grille_y + th + 0.5; yy < grille_y + th + cote3 - 0.5; yy += 0.5)
			coutures += pixel(s, ZMC_MARGIN + 10, yy, e) != teinte(0);
		VRAI(coutures == 0, "une tuile coupée en tranches, sans couture (%d)", coutures);
		cairo_surface_destroy(s);
		taper(ZMC_MARGIN + cote3 + 3 + cote3 / 2, y3 + th + (cote3 + 3) + cote3 / 2);
		VRAI(recu_action == ACT_VIGNETTE && recu_arg == 5 + 3 + 1, "toucher : la 2e de la 2e rangée de la section 2 (%d)", recu_arg);
		taper(ZMC_MARGIN + 10, y2 + th / 2);
		VRAI(recu_action == -1, "un en-tête ne donne rien");
		taper(ZMC_MARGIN + 2 * (cote3 + 3) + cote3 / 2, grille_y + th + (cote3 + 3) + cote3 / 2);
		VRAI(recu_action == -1, "une case vide ne donne rien");
		int k3 = (int)lround((cote3 + 3) / th);
		VRAI(zc_grille_sections_ligne(&grille, &mois, 0) == 1 && zc_grille_sections_ligne(&grille, &mois, 3) == 1 + k3
			&& zc_grille_sections_ligne(&grille, &mois, 5) == 1 + 2 * k3 + 1 + 1, "lignes de liste des vignettes");
		if (sortie) {
			grille.colonnes = 6;
			grille.revision++;
			grille.n = 60;
			snprintf(chemin, sizeof(chemin), "%s/commun-grille-mois-6.png", sortie);
			VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "sections à 6 colonnes");
			grille.colonnes = 3;
			grille.revision++;
			snprintf(chemin, sizeof(chemin), "%s/commun-grille-mois-3.png", sortie);
			zmc_render_png(&appli, 0, 664, chemin);
			VRAI(zc_grille_changer(&grille, 4), "changer, avec sections");
			zc_grille_overlay();
		}
		page_sections = false;
	}

	/* ---- 4. la ligne d'une vignette ---- */
	g.colonnes = 4;
	VRAI(zc_grille_ligne(&g, 0) == 0 && zc_grille_ligne(&g, 3) == 0 && zc_grille_ligne(&g, 4) == 1
		&& zc_grille_ligne(&g, 13) == 3, "lignes");
	VRAI(zc_grille_ligne(&g, 999) == 12 && zc_grille_ligne(&g, -4) == 0 && zc_grille_ligne(NULL, 5) == 0, "bornes");

	/* ---- 5. le voile et le bandeau, sur du blanc ---- */
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 100, 200);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_paint(cr);
	zc_voile_haut(cr, 100, 100);
	zc_bandeau(cr, 0, 150, 100, 50);
	cairo_destroy(cr);
	cairo_surface_flush(s);
	uint32_t haut = pixel(s, 50, 0, 1), milieu = pixel(s, 50, 45, 1), bas = pixel(s, 50, 99, 1);
	/* 0,94 de 2A2623 sur du blanc : 55, 51, 48 ; 0,72 à 45 % : 102, 99, 97 */
	VRAI(abs((int)(haut >> 16) - 55) <= 2 && abs((int)(haut & 0xff) - 48) <= 2, "haut : 0,94 (%06x)", haut);
	VRAI(abs((int)(milieu >> 16) - 102) <= 2 && abs((int)(milieu & 0xff) - 97) <= 2, "45 %% : 0,72 (%06x)", milieu);
	VRAI(bas >= 0xf8f8f8, "bas : transparent (%06x)", bas);
	VRAI(pixel(s, 50, 120, 1) == 0xffffff, "rien sous le voile");
	VRAI(pixel(s, 50, 170, 1) == 0x999999, "bandeau : noir à 40 %% (%06x)", pixel(s, 50, 170, 1));
	cairo_surface_destroy(s);
	s = zc_voile_surface(100, 100, 3);
	VRAI(s && cairo_image_surface_get_width(s) == 300 && cairo_image_surface_get_format(s) == CAIRO_FORMAT_ARGB32, "surface du voile, 3 px par point");
	if (s) {
		uint32_t v;
		memcpy(&v, cairo_image_surface_get_data(s), 4);
		VRAI(abs((int)(v >> 24) - 240) <= 2, "surface : alpha 0,94 en haut (%u)", v >> 24);
		memcpy(&v, cairo_image_surface_get_data(s) + 299 * cairo_image_surface_get_stride(s), 4);
		VRAI(v >> 24 <= 2, "surface : transparente en bas (%u)", v >> 24);
		cairo_surface_destroy(s);
	}
	VRAI(zc_voile_surface(0, 10, 1) == NULL, "voile vide : NULL");

	BILAN("test-grille");
}
