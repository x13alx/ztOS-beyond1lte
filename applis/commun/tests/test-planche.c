// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : la planche unique des pièces communes, pour
 * que x13alx juge l'ensemble d'un coup (suite 1 du shell 6) : en français, à
 * 600 points de large, en sombre puis en clair (zc-theme). Cinq pages rendues
 * par le vrai cœur (zmc_render_png) : couleurs, monogrammes, cercles,
 * sélection, icônes et voile ; le pavé ; les roues ; la grille à sections en
 * sélection ; la corbeille et le menu « … ». Assemblées dans
 * $ZC_TEST_SORTIE/commun-planche.png (sombre en haut, clair en bas).
 * Contrôles : chaque page rendue, et le fond de chaque thème au pixel.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <sys/stat.h>
#include <pango/pangocairo.h>
#include "zc.h"
#include "zc-theme.h"
#include "s06-essai.h"

#define LARGEUR 600
#define HAUTEUR 900
#define PAGES 5

static int quoi;
static struct zc_pin pin;
static struct zc_roues roues;
static struct zc_grille grille;
static struct zc_selection choix;
static struct zc_corbeille_vue corb = { .action = 1 };

static void encre(cairo_t *cr, uint32_t rgb)
{
	cairo_set_source_rgb(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0, (rgb & 0xff) / 255.0);
}

static double titre(cairo_t *cr, const char *t, double y)
{
	encre(cr, zc_palette()->secondaire);
	zmc_text(cr, t, FONT_SEMIBOLD, 14, ZMC_MARGIN, y, 0);
	return y + 24;
}

/* ---- page 1 : couleurs, monogrammes, cercles, sélection, icônes, voile ---- */
static double page_pieces(cairo_t *cr)
{
	double y = titre(cr, "COULEURS ET MONOGRAMMES", 16);
	struct zc_couleur c;
	for (int g = 0; g < 8; g++) {
		zc_couleur_tirer(&c, (uint64_t)g + 3);
		zc_couleur_peindre(cr, &c, ZMC_MARGIN + g * 70, y, 64, 64);
	}
	y += 76;
	static const struct { const char *p, *n; uint64_t g; } gens[] = {
		{ "Camille", "Martin", 11 }, { "Jean-Pierre", "Dupont", 5 }, { "Marie Louise", "Bernard", 42 } };
	char l[16];
	for (int i = 0; i < 3; i++) {
		zc_initiales(l, sizeof(l), gens[i].p, gens[i].n);
		zc_couleur_tirer(&c, gens[i].g);
		zc_monogramme(cr, l, &c, ZMC_MARGIN + i * 150, y, 140, 140);
		zc_pastille(cr, l, &c, ZMC_MARGIN + 470 + (i % 2) * 52, y + (i / 2) * 52, 44);
	}
	y += 156;
	y = titre(cr, "CERCLES", y);
	static const struct zc_cercle rangee[] = {
		{ "tuiles", "display", 1, 0 }, { "selection", "select", 1, 1 }, { "dossier", "folder", 1, 2 },
		{ "chercher", "search", 1, 3 }, { "favori", "favorite", 1, 4, true }, { "plus", NULL, 1, 5 } };
	y += zc_cercles(cr, rangee, 6, LARGEUR - ZMC_MARGIN, y) + 8;
	static const struct zc_cercle lecteur[] = {
		{ "precedent", NULL, 1, 0 }, { "pause", NULL, 1, 1 }, { "suivant", NULL, 1, 2 }, { "supprimer", "delete", 1, 3, false, true } };
	y += zc_cercles_centres(cr, lecteur, 4, LARGEUR / 2.0, y) + 12;
	y = titre(cr, "SÉLECTION", y);
	char t[96];
	zc_selection_resume(t, sizeof(t), 2, 434 * 1024);
	encre(cr, zc_palette()->encre);
	zmc_text_raw(cr, t, FONT_REGULAR, 15, ZMC_MARGIN, y, 0);
	zc_case(cr, ZMC_MARGIN + 300, y - 2, 25, false);
	zc_case(cr, ZMC_MARGIN + 336, y - 2, 25, true);
	for (int i = 0; i < 2; i++) {
		cairo_save(cr);
		cairo_translate(cr, ZMC_MARGIN + 390 + i * 96, y - 8);
		zc_couleur_tirer(&c, (uint64_t)i + 20);
		zc_couleur_peindre(cr, &c, 0, 0, 90, 90);
		zc_selection_tuile(cr, 90, i == 1);
		cairo_restore(cr);
	}
	y += 100;
	y = titre(cr, "TYPES DE FICHIERS ET VOILE", y);
	static const char *const noms[] = { "a.jpg", "a.pdf", "a.zip", "a.deb", "a.mp3", "a.py", "a.xlsx" };
	zc_icone_dossier(cr, ZMC_MARGIN, y, 64);
	for (int i = 0; i < 7; i++)
		zc_icone_type(cr, zc_type_de(noms[i]), ZMC_MARGIN + (i + 1) * 70, y, 64);
	y += 80;
	zc_couleur_tirer(&c, 7);
	zc_couleur_peindre(cr, &c, ZMC_MARGIN, y, LARGEUR - 2 * ZMC_MARGIN, 120);
	cairo_save(cr);
	cairo_translate(cr, ZMC_MARGIN, y);
	zc_voile_haut(cr, LARGEUR - 2 * ZMC_MARGIN, 70);
	cairo_restore(cr);
	zc_bandeau(cr, ZMC_MARGIN, y + 84, LARGEUR - 2 * ZMC_MARGIN, 36);
	return HAUTEUR;
}

/* ---- page 4 : la grille à sections, en sélection ---- */
static int premier_mois(int s) { static const int p[3] = { 0, 4, 13 }; return p[s]; }
static void titre_mois(cairo_t *cr, int s, double l, double h)
{
	static const char *const mois[3] = { "aujourd'hui", "décembre 2026", "novembre 2026" };
	encre(cr, zc_palette()->fond);
	cairo_rectangle(cr, 0, 0, l, h);
	cairo_fill(cr);
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(FONT_SEMILIGHT);
	pango_font_description_set_absolute_size(d, 20 * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, mois[s], -1);
	encre(cr, zc_palette()->encre);
	cairo_move_to(cr, ZMC_MARGIN, (h - 26) / 2);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}
static const struct zc_sections sections = { 3, premier_mois, titre_mois };
static void vignette(cairo_t *cr, int i, double cote)
{
	struct zc_couleur c;
	zc_couleur_tirer(&c, (uint64_t)i * 7 + 1);
	zc_couleur_peindre(cr, &c, 0, 0, cote, cote);
	zc_selection_tuile(cr, cote, zc_selection_contient(&choix, (uint64_t)i));
}

static double rendre(cairo_t *cr, int page)
{
	(void)page;
	encre(cr, zc_palette()->fond);
	cairo_paint(cr);
	double y;
	switch (quoi) {
	case 0:
		return page_pieces(cr);
	case 1:
		y = titre(cr, "CARTE SIM : CODE PIN", 16) + 12;
		zc_pin_dessiner(cr, &pin, y);
		return HAUTEUR;
	case 2:
		return zc_roues_dessiner(cr, &roues);
	case 3:
		/* une liste du cœur vit sous la bande fixe du titre (ZMC_HEADER_H),
		 * comme dans une appli qui a appelé zmc_header */
		titre(cr, "GALERIE : GRILLE À SECTIONS, EN SÉLECTION", 16);
		return zc_grille_sections(cr, ZMC_HEADER_H, &grille, &sections);
	default:
		titre(cr, "CORBEILLE ET MENU « … »", 16);
		y = zc_corbeille_vue(cr, ZMC_HEADER_H, &corb);
		static const struct zc_cercle mc[] = {
			{ "partager", NULL, 1, 0 }, { "favori", NULL, 1, 1 }, { "modifier", NULL, 1, 2 }, { "supprimer", NULL, 1, 3 },
			{ "plus", NULL, 2, 0 } };
		static const char *const lignes[] = { "set as lock screen", "properties" };
		struct zc_menu m = { mc, 5, lignes, 2, 3, 4 };
		zc_menu(cr, &m);
		return HAUTEUR;
	}
}

static const struct zmc_app appli = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .fixed = true,
};

static void ecrire(const char *chemin, const char *texte)
{
	FILE *f = fopen(chemin, "w");
	if (f) {
		fputs(texte, f);
		fclose(f);
	}
}

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

int main(void)
{
	const char *d = dossier_essai();
	char c[1100];
	const char *sortie = getenv("ZC_TEST_SORTIE");

	/* en français, à 600 points (ZMC_RENDER_WIDTH), deux pixels par point */
	snprintf(c, sizeof(c), "%s/.config/ztmetro", d);
	zc_creer_dossier(c);
	snprintf(c, sizeof(c), "%s/.config/ztmetro/config", d);
	ecrire(c, "language = fr\nclock = 24\n");
	zt_lang_reload();
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	setenv("ZMC_RENDER_SCALE", "2", 1);
	zmc.accent = 0x0050EF;
	zc_init("essai-planche");

	/* ce que montrent les pages */
	zc_pin_init(&pin, 4, 8, false, 1);
	zc_pin_texte(&pin, "123");
	roues = (struct zc_roues){ .colonnes = ZC_ROUE_H | ZC_ROUE_M, .du_jour = true, .titre = "choose a time",
		.action_valider = 1, .action_annuler = 2 };
	zc_roues_ouvrir(&roues, 7 * 3600 + 30 * 60);
	grille = (struct zc_grille){ .n = 40, .colonnes = 4, .ecart = 3, .revision = 1, .dessiner = vignette, .action = 1 };
	zc_selection_entrer(&choix);
	zc_selection_choisir(&choix, 1, true);
	zc_selection_choisir(&choix, 6, true);
	static const char *const jetes[] = { "Documents/attestation.pdf", "Documents/notes.txt", "Pictures/photo.jpg" };
	for (int i = 0; i < 3; i++) {
		snprintf(c, sizeof(c), "%s/%s", d, jetes[i]);
		char dossier[1100];
		snprintf(dossier, sizeof(dossier), "%s", c);
		*strrchr(dossier, '/') = '\0';
		zc_creer_dossier(dossier);
		ecrire(c, "x");
		zc_corbeille_jeter(c, NULL);
	}
	zc_corbeille_vue_charger(&corb);
	zc_corbeille_vue_toucher(&corb, 1);

	cairo_surface_t *planche = cairo_image_surface_create(CAIRO_FORMAT_RGB24, PAGES * (LARGEUR + 20) - 20, 2 * HAUTEUR + 20);
	cairo_t *pc = cairo_create(planche);
	cairo_set_source_rgb(pc, 0.45, 0.45, 0.45);
	cairo_paint(pc);
	for (int theme = 0; theme < 2; theme++) {
		zc_theme_poser(theme == 1);
		for (quoi = 0; quoi < PAGES; quoi++) {
			snprintf(c, sizeof(c), "%s/commun-planche-%s-%d.png", sortie ? sortie : d, theme ? "clair" : "sombre", quoi + 1);
			VRAI(zmc_render_png(&appli, 0, HAUTEUR, c) == 0, "page %d (%s) rendue", quoi + 1, theme ? "clair" : "sombre");
			cairo_surface_t *p = cairo_image_surface_create_from_png(c);
			if (cairo_surface_status(p) != CAIRO_STATUS_SUCCESS) {
				cairo_surface_destroy(p);
				continue;
			}
			double e = cairo_image_surface_get_width(p) / (double)LARGEUR;
			uint32_t fond = pixel(p, (int)(LARGEUR * e) - 3, 3);
			VRAI(fond == (theme ? 0xffffff : 0x000000), "page %d (%s) : le fond du thème (%06x)", quoi + 1,
				theme ? "clair" : "sombre", fond);
			cairo_save(pc);
			cairo_translate(pc, quoi * (LARGEUR + 20), theme * (HAUTEUR + 20));
			cairo_scale(pc, 1 / e, 1 / e);
			cairo_set_source_surface(pc, p, 0, 0);
			cairo_pattern_set_filter(cairo_get_source(pc), CAIRO_FILTER_GOOD);
			cairo_paint(pc);
			cairo_restore(pc);
			cairo_surface_destroy(p);
			if (!sortie)
				unlink(c);
		}
	}
	zc_theme_poser(false);
	cairo_destroy(pc);
	if (sortie) {
		snprintf(c, sizeof(c), "%s/commun-planche.png", sortie);
		VRAI(cairo_surface_write_to_png(planche, c) == CAIRO_STATUS_SUCCESS, "planche %s", c);
	}
	cairo_surface_destroy(planche);
	zc_corbeille_vue_liberer(&corb);
	zc_selection_liberer(&choix);
	fin_dossier_essai();
	BILAN("test-planche");
}
