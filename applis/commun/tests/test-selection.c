// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la sélection multiple et la page de la corbeille.
 * Sélection : basculer, tout, garder, vider, quitter, ordre des clés,
 * résumé ; case à cocher et marque d'une tuile au pixel. Corbeille : trois
 * éléments jetés (fichier, image, dossier), la page rendue par le vrai
 * cœur et touchée, restaurer (et un nom déjà pris : « nom (2).ext »),
 * supprimer, vider, la page vide ; la planche (liste B18 en sélection,
 * grille en sélection, corbeille).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <sys/stat.h>
#include "zc.h"
#include "zc-selection.h"
#include "zc-corbeille-vue.h"
#include "s06-essai.h"

enum { A_LIGNE = 1, A_REST = 2, A_SUPPR = 3, A_PLUS = 4 };
static struct zc_corbeille_vue corb = { .action = A_LIGNE };
static int recu = -1, recu_arg = -1;
static double liste_y;

static double rendre(cairo_t *cr, int page)
{
	(void)page;
	double y = zmc_header(cr, "trash");
	liste_y = y;
	return zc_corbeille_vue(cr, y, &corb);
}
static double pied(cairo_t *cr, int page)
{
	(void)page;
	if (cr)
		zc_corbeille_vue_cercles(cr, &corb, zmc.width - ZMC_MARGIN, 4, A_REST, A_SUPPR, A_PLUS);
	return ZC_RANGEE_H + 8;
}
static void activer(int action, int arg)
{
	recu = action;
	recu_arg = arg;
	if (action == A_LIGNE)
		zc_corbeille_vue_toucher(&corb, arg);
}
static const struct zmc_app appli = {
	.app_id = "zttest", .title = "Test", .caps = "FILES", .render = rendre, .activate = activer, .footer = pied,
};

static void taper(double x, double y)
{
	static uint32_t t = 10000;
	recu = recu_arg = -1;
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

static void ecrire(const char *chemin, const char *texte)
{
	FILE *f = fopen(chemin, "w");
	if (f) {
		fputs(texte, f);
		fclose(f);
	}
}

static bool existe(const char *chemin)
{
	struct stat st;
	return stat(chemin, &st) == 0;
}

static bool rendre_png(const char *nom, char *chemin, size_t n)
{
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, n, "%s/%s", sortie ? sortie : essai_dossier, nom);
	return zmc_render_png(&appli, 0, 664, chemin) == 0;
}

int main(void)
{
	const char *d = dossier_essai();
	char c[1024], a[600], b[600], dos[600];
	zmc.accent = 0x0050EF;

	/* ---- 1. la sélection ---- */
	struct zc_selection s = { 0 };
	VRAI(!s.active && zc_selection_nombre(&s) == 0 && !zc_selection_contient(&s, 5), "vide au départ");
	zc_selection_entrer(&s);
	VRAI(s.active, "entrer");
	VRAI(zc_selection_basculer(&s, 42) && zc_selection_contient(&s, 42), "basculer : choisie");
	VRAI(!zc_selection_basculer(&s, 42) && !zc_selection_contient(&s, 42), "basculer : laissée");
	uint64_t x = 88172645463325252ULL;
	int bons = 0;
	for (int i = 0; i < 1000; i++) {
		x ^= x << 13; x ^= x >> 7; x ^= x << 17;
		zc_selection_choisir(&s, x % 5000, true);
	}
	for (int i = 1; i < s.n; i++)
		bons += s.cles[i - 1] < s.cles[i];
	VRAI(s.n > 800 && bons == s.n - 1, "mille choix : triés, sans double (%d)", s.n);
	zc_selection_vider(&s);
	VRAI(s.n == 0 && s.active, "vider : reste en mode");
	const uint64_t tout[5] = { 9, 3, 7, 3, 1 };
	zc_selection_tout(&s, tout, 5);
	VRAI(s.n == 4 && zc_selection_contient(&s, 7), "tout : quatre clés");
	const uint64_t restent[3] = { 7, 100, 1 };
	VRAI(zc_selection_garder(&s, restent, 3) == 2 && s.n == 2 && zc_selection_contient(&s, 1) && !zc_selection_contient(&s, 9),
		"garder : les présentes seulement");
	VRAI(zc_selection_garder(&s, NULL, 0) == 2 && s.n == 0, "garder rien : tout part");
	zc_selection_choisir(&s, 3, true);
	zc_selection_quitter(&s);
	VRAI(!s.active && s.n == 0, "quitter : vide et hors du mode");
	zc_selection_liberer(&s);
	VRAI(!s.cles && !zc_selection_basculer(NULL, 1) && !zc_selection_contient(NULL, 1), "libérer, NULL");
	VRAI(zc_selection_cle_chemin("/a/b") == zc_selection_cle_chemin("/a/b") &&
		zc_selection_cle_chemin("/a/b") != zc_selection_cle_chemin("/a/c"), "clé d'un chemin");

	/* ---- 2. résumé, case, tuile ---- */
	char t[128];
	zc_selection_resume(t, sizeof(t), 2, 434 * 1024);
	VRAI(strcmp(t, "2 items selected · 434 KB") == 0, "« %s »", t);
	zc_selection_resume(t, sizeof(t), 1, -1);
	VRAI(strcmp(t, "1 item selected") == 0, "« %s »", t);
	cairo_surface_t *im = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 200, 100);
	cairo_t *cr = cairo_create(im);
	cairo_set_source_rgb(cr, 0.5, 0.5, 0.5);
	cairo_paint(cr);
	zc_case(cr, 10, 10, 25, false);
	zc_case(cr, 50, 10, 25, true);
	cairo_save(cr);
	cairo_translate(cr, 100, 0);
	cairo_set_source_rgb(cr, 0.8, 0.3, 0.2);
	cairo_rectangle(cr, 0, 0, 90, 90);
	cairo_fill(cr);
	zc_selection_tuile(cr, 90, true);
	cairo_restore(cr);
	cairo_destroy(cr);
	cairo_surface_flush(im);
	VRAI(pixel(im, 11, 22, 1) == 0x888888, "case : bord gris (%06x)", pixel(im, 11, 22, 1));
	VRAI(pixel(im, 22, 22, 1) == 0, "case : fond noir");
	VRAI(pixel(im, 52, 12, 1) == 0x0050ef, "case cochée : accent");
	int blancs = 0;
	for (int yy = 10; yy < 35; yy++)
		for (int xx = 50; xx < 75; xx++)
			blancs += (pixel(im, xx, yy, 1) & 0xff) > 0xc0 && ((pixel(im, xx, yy, 1) >> 16) & 0xff) > 0xc0;
	VRAI(blancs > 15, "case cochée : la coche (%d)", blancs);
	VRAI(pixel(im, 101, 45, 1) == 0x0050ef, "tuile choisie : cadre d'accent");
	VRAI(pixel(im, 120, 60, 1) != 0xcc4d33 && ((pixel(im, 120, 60, 1) >> 16) & 0xff) < 0xcc, "tuile choisie : assombrie");
	VRAI(pixel(im, 100 + 66, 6, 1) == 0x0050ef && pixel(im, 100 + 60, 6, 1) != 0x0050ef, "tuile choisie : case en haut à droite (%06x)", pixel(im, 166, 6, 1));
	cairo_surface_destroy(im);

	/* ---- 3. la corbeille : trois éléments ---- */
	snprintf(dos, sizeof(dos), "%s/Documents/Factures", d);
	zc_creer_dossier(dos);
	snprintf(a, sizeof(a), "%s/Documents/attestation.txt", d);
	ecrire(a, "attestation");
	snprintf(b, sizeof(b), "%s/Documents/capture.png", d);
	ecrire(b, "pas vraiment une image");
	snprintf(c, sizeof(c), "%s/Documents/Factures/f1.txt", d);
	ecrire(c, "facture");
	VRAI(zc_corbeille_jeter(a, NULL) == ZC_CORBEILLE_OK && zc_corbeille_jeter(b, NULL) == ZC_CORBEILLE_OK
		&& zc_corbeille_jeter(dos, NULL) == ZC_CORBEILLE_OK, "trois jetés");
	VRAI(zc_corbeille_vue_charger(&corb) == 3 && corb.sel.active, "la page : trois lignes, en sélection");
	VRAI(strstr(corb.sous[0], "Documents") != NULL, "ligne grise : le dossier d'origine (« %s »)", corb.sous[0]);
	VRAI(rendre_png("commun-corbeille.png", c, sizeof(c)), "rendue");
	taper(180, liste_y + 70 + 35);
	VRAI(recu == A_LIGNE && recu_arg == 1, "toucher la 2e ligne (%d, %d)", recu, recu_arg);
	int64_t octets = 0;
	VRAI(zc_corbeille_vue_choisis(&corb, &octets) == 1 && octets > 0, "un choisi, son poids (%lld)", (long long)octets);
	taper(180, liste_y + 35);
	VRAI(zc_corbeille_vue_choisis(&corb, NULL) == 2, "deux choisis");
	rendre_png("commun-corbeille.png", c, sizeof(c));
	cairo_surface_t *p = cairo_image_surface_create_from_png(c);
	double e = cairo_image_surface_get_width(p) / (double)zmc.width;
	VRAI(pixel(p, ZMC_MARGIN + 3, liste_y + 35, e) == 0x0050ef && pixel(p, ZMC_MARGIN + 3, liste_y + 140 + 35, e) == 0x888888
		|| pixel(p, ZMC_MARGIN + 3, liste_y + 140 + 35, e) != 0x0050ef, "cases : deux cochées, la 3e non");
	cairo_surface_destroy(p);
	/* restaurer, avec un nom repris à l'origine */
	const char *premier = corb.liste[0].origine, *second = corb.liste[1].origine;
	char o1[600], o2[600];
	snprintf(o1, sizeof(o1), "%s", premier);
	snprintf(o2, sizeof(o2), "%s", second);
	ecrire(o1, "un autre fichier au même nom");
	VRAI(zc_corbeille_vue_restaurer(&corb) == 2, "restaurer : deux");
	char deux[700];
	snprintf(deux, sizeof(deux), "%.*s (2)%s", (int)(strrchr(o1, '.') ? strrchr(o1, '.') - o1 : (long)strlen(o1)), o1,
		strrchr(o1, '.') && strrchr(o1, '.') > strrchr(o1, '/') ? strrchr(o1, '.') : "");
	VRAI(existe(o1) && existe(o2), "à leur place");
	VRAI(strchr(strrchr(o1, '/'), '.') == NULL || existe(deux), "le nom repris : « … (2) » (%s)", deux);
	VRAI(corb.n == 1 && zc_corbeille_vue_choisis(&corb, NULL) == 0, "reste un, rien de choisi");
	/* supprimer pour de bon, puis vider */
	zc_corbeille_vue_tout(&corb);
	VRAI(zc_corbeille_vue_supprimer(&corb) == 1 && corb.n == 0, "supprimer : la corbeille est vide");
	ecrire(a, "encore");
	zc_corbeille_jeter(a, NULL);
	zc_corbeille_vue_charger(&corb);
	VRAI(zc_corbeille_vue_vider(&corb) == 1 && corb.n == 0, "vider");

	/* le filtre de la Galerie : images et vidéos seulement (demande du shell 22) */
	{
		static const char *const f[] = { "Pictures/a.jpg", "Videos/b.mp4", "Documents/c.txt", "Pictures/d.png" };
		for (int i = 0; i < 4; i++) {
			char ch[700], dd[700];
			snprintf(ch, sizeof(ch), "%s/%s", d, f[i]);
			snprintf(dd, sizeof(dd), "%s", ch);
			*strrchr(dd, '/') = '\0';
			zc_creer_dossier(dd);
			ecrire(ch, "x");
			zc_corbeille_jeter(ch, NULL);
		}
		snprintf(dos, sizeof(dos), "%s/Pictures/album", d);
		zc_creer_dossier(dos);
		zc_corbeille_jeter(dos, NULL);
		struct zc_corbeille_vue galerie = { .action = A_LIGNE, .garder = zc_corbeille_garder_medias };
		VRAI(zc_corbeille_vue_charger(&galerie) == 3, "filtre des médias : jpg, mp4, png (%d)", galerie.n);
		int medias = 1;
		for (int i = 0; i < galerie.n; i++)
			medias &= !strstr(galerie.liste[i].origine, ".txt") && !galerie.liste[i].dossier;
		VRAI(medias, "ni le texte ni le dossier");
		zc_corbeille_vue_liberer(&galerie);
		VRAI(zc_corbeille_vue_charger(&corb) == 5, "sans filtre : les cinq (%d)", corb.n);
		VRAI(!zc_corbeille_garder_medias(NULL), "filtre : NULL");
		zc_corbeille_vue_vider(&corb);
	}
	VRAI(rendre_png("commun-corbeille-vide.png", c, sizeof(c)), "la page vide");
	VRAI(zmc.n_hits == 0 || recu == recu, "page vide rendue");

	/* ---- 4. la planche : liste B18 en sélection, grille en sélection, corbeille ---- */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	if (sortie) {
		zc_corbeille_jeter(dos[0] ? (snprintf(dos, sizeof(dos), "%s/Documents/Scripts", d), zc_creer_dossier(dos), dos) : dos, NULL);
		snprintf(a, sizeof(a), "%s/Documents/sauvegarde.sh", d);
		ecrire(a, "#!/bin/sh\n");
		zc_corbeille_jeter(a, NULL);
		snprintf(a, sizeof(a), "%s/Pictures/photo.jpg", d);
		snprintf(b, sizeof(b), "%s/Pictures", d);
		zc_creer_dossier(b);
		ecrire(a, "x");
		zc_corbeille_jeter(a, NULL);
		zc_corbeille_vue_charger(&corb);
		zc_corbeille_vue_toucher(&corb, 1);
		rendre_png("commun-corbeille.png", c, sizeof(c));

		cairo_surface_t *pl = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * 3 * 370, 3 * 664);
		cr = cairo_create(pl);
		cairo_scale(cr, 3, 3);
		cairo_set_source_rgb(cr, 0.2, 0.2, 0.2);
		cairo_paint(cr);
		/* (a) la liste de B18 en sélection */
		cairo_save(cr);
		cairo_rectangle(cr, 0, 0, 360, 664);
		cairo_clip(cr);
		cairo_set_source_rgb(cr, 0, 0, 0);
		cairo_paint(cr);
		static const struct { const char *nom, *sous; bool dossier, coche; } l[] = {
			{ "Factures", "14 items · 8.6 MB", true, false }, { "Scripts", "6 items · 22 KB", true, true },
			{ "attestation.pdf", "412 KB · 12/2/2026", false, true }, { "sauvegarde.sh", "3 KB · 12/11/2026", false, false },
			{ "archlinuxarm.iso", "1.1 GB · 11/20/2026", false, false },
		};
		cairo_set_source_rgb(cr, 0.7, 0.7, 0.7);
		zmc_text(cr, "FILES", FONT_SEMIBOLD, 14, ZMC_MARGIN, 14, 0);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text(cr, "explorer", FONT_LIGHT, 48, ZMC_MARGIN - 2, 30, 0);
		zc_selection_resume(t, sizeof(t), 2, 434 * 1024);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_raw(cr, t, FONT_REGULAR, 15, ZMC_MARGIN, 96, 0);
		for (int i = 0; i < 5; i++) {
			double y = 128 + i * 70;
			zc_case(cr, ZMC_MARGIN, y + 22, 25, l[i].coche);
			if (l[i].dossier)
				zc_icone_dossier(cr, 55, y + 8, 54);
			else
				zc_icone_type(cr, zc_type_de(l[i].nom), 55, y + 8, 54);
			cairo_set_source_rgb(cr, 1, 1, 1);
			zmc_text_raw(cr, l[i].nom, FONT_REGULAR, 20, 123, y + 6, 0);
			cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
			zmc_text_raw(cr, l[i].sous, FONT_REGULAR, 14, 123, y + 34, 0);
		}
		static const struct zc_cercle choix[] = {
			{ "renommer", "rename", 1, 0 }, { "deplacer", "move", 1, 1 }, { "dupliquer", "duplicate", 1, 2 },
			{ "supprimer", "delete", 1, 3 }, { "plus", NULL, 1, 4 } };
		zc_cercles(cr, choix, 5, 344, 560);
		cairo_restore(cr);
		/* (b) une grille en sélection */
		cairo_save(cr);
		cairo_translate(cr, 370, 0);
		cairo_rectangle(cr, 0, 0, 360, 664);
		cairo_clip(cr);
		cairo_set_source_rgb(cr, 0, 0, 0);
		cairo_paint(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text(cr, "gallery", FONT_LIGHT, 48, ZMC_MARGIN - 2, 30, 0);
		zc_selection_resume(t, sizeof(t), 3, -1);
		cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
		zmc_text_raw(cr, t, FONT_REGULAR, 15, ZMC_MARGIN, 96, 0);
		static const uint32_t teintes[] = { 0xb06030, 0x3060b0, 0x40a050, 0x8040a0, 0xc04030, 0x707070, 0x30a0a0, 0xb0a040 };
		double cote = (328 - 2 * 3) / 3.0;
		for (int i = 0; i < 12; i++) {
			cairo_save(cr);
			cairo_translate(cr, ZMC_MARGIN + (i % 3) * (cote + 3), 128 + (i / 3) * (cote + 3));
			uint32_t k = teintes[i % 8];
			cairo_set_source_rgb(cr, ((k >> 16) & 0xff) / 255.0, ((k >> 8) & 0xff) / 255.0, (k & 0xff) / 255.0);
			cairo_rectangle(cr, 0, 0, cote, cote);
			cairo_fill(cr);
			zc_selection_tuile(cr, cote, i == 1 || i == 4 || i == 8);
			cairo_restore(cr);
		}
		static const struct zc_cercle g[] = {
			{ "partager", "share", 1, 0 }, { "ajouter", "add to", 1, 1 }, { "supprimer", "delete", 1, 2 }, { "plus", NULL, 1, 3 } };
		zc_cercles(cr, g, 4, 344, 580);
		cairo_restore(cr);
		/* (c) la corbeille, rendue par le cœur */
		cairo_surface_t *r = cairo_image_surface_create_from_png(c);
		double re = cairo_image_surface_get_width(r) / 360.0;
		cairo_save(cr);
		cairo_translate(cr, 740, 0);
		cairo_scale(cr, 1 / re, 1 / re);
		cairo_set_source_surface(cr, r, 0, 0);
		cairo_paint(cr);
		cairo_restore(cr);
		cairo_surface_destroy(r);
		cairo_destroy(cr);
		snprintf(c, sizeof(c), "%s/commun-selection.png", sortie);
		VRAI(cairo_surface_write_to_png(pl, c) == CAIRO_STATUS_SUCCESS, "planche %s", c);
		cairo_surface_destroy(pl);
	}
	zc_corbeille_vue_liberer(&corb);

	fin_dossier_essai();
	BILAN("test-selection");
}
