// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : les cercles, les pictogrammes et le menu
 * « ... ». La table des 66 noms (contre la liste de zc-cercles.h, redite),
 * chaque tracé bien écrit et dessiné, deux à deux différents ; un cercle
 * (anneau, fond, actif, éteint) ; une rangée (place, zones, hauteur) ; le
 * menu rendu par le vrai cœur et touché par zmc_test_touch ; les planches.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <fcntl.h>
#include <math.h>
#include <sys/stat.h>
#include "zc.h"
#include "zc-mouvements.h"
#include "s06-essai.h"

/* la liste de zc-cercles.h, dans son ordre */
static const char *const attendus[] = {
	"plus", "partager", "favori", "favori-plein", "affichage", "selection", "dossier",
	"deplacer", "dupliquer", "renommer", "supprimer", "restaurer", "corbeille", "infos",
	"chercher", "ajouter", "enregistrer", "modifier", "annuler", "valider", "fermer",
	"retour", "actualiser", "trier", "filtrer", "liste", "tuiles", "telecharger",
	"lecture", "pause", "precedent", "suivant", "aleatoire", "repeter", "repeter-un",
	"volume", "muet", "file", "reglages", "appeler", "raccrocher", "message", "envoyer",
	"personnes", "pave", "effacer", "micro", "micro-coupe", "haut-parleur", "bluetooth",
	"rogner", "pivoter", "retourner", "lieu", "image", "video", "musique", "alarme",
	"minuteur", "chrono", "monde", "tour", "onglets", "accueil", "verrou", "terminal",
	"calendrier", "aujourdhui",     /* veille 5, pour le Calendrier du shell 2 */
};
#define N_ATTENDUS ((int)(sizeof(attendus) / sizeof(attendus[0])))

/* les paires que la maquette dessine pareil */
static bool jumeaux(const char *a, const char *b)
{
	static const char *const p[][2] = { { "annuler", "fermer" }, { "affichage", "tuiles" }, { "volume", "haut-parleur" } };
	for (unsigned i = 0; i < sizeof(p) / sizeof(p[0]); i++)
		if ((!strcmp(a, p[i][0]) && !strcmp(b, p[i][1])) || (!strcmp(a, p[i][1]) && !strcmp(b, p[i][0])))
			return true;
	return false;
}

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

static bool pres(double a, double b) { return fabs(a - b) < 0.01; }

/* ---- la page d'essai du menu, rendue par le cœur ---- */
enum { ACT_CERCLE = 10, ACT_LIGNE = 11, ACT_FERMER = 12 };
static int recu_action = -1, recu_arg = -1;
static const struct zc_cercle menu_cercles[] = {
	{ "partager", NULL, ACT_CERCLE, 0 }, { "favori", NULL, ACT_CERCLE, 1 }, { "modifier", NULL, ACT_CERCLE, 2 },
	{ "supprimer", NULL, ACT_CERCLE, 3 }, { "plus", NULL, ACT_FERMER, 0 },
};
static const char *const menu_lignes[] = { "set as lock screen", "properties", "open with" };
static double panneau_y;

static double rendre(cairo_t *cr, int page)
{
	(void)page;
	double y = zmc_header(cr, "photo");
	cairo_set_source_rgb(cr, 0.3, 0.5, 0.8);
	cairo_rectangle(cr, 0, y, zmc.width, 500);
	cairo_fill(cr);
	struct zc_menu m = { menu_cercles, 5, menu_lignes, 3, ACT_LIGNE, ACT_FERMER };
	zc_menu(cr, &m);
	panneau_y = zmc.scroll + zmc.height - zmc.safe_bottom - (13 + 44 + 10 + 3 * 41 + 16);
	return y + 500;
}

static void activer(int action, int arg)
{
	recu_action = action;
	recu_arg = arg;
}

static const struct zmc_app appli = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer, .fixed = true,
};

static void taper(double x, double y)
{
	static uint32_t t = 10000;
	recu_action = recu_arg = -1;
	zmc_test_touch(0, 1, x, y, t);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	t += 1000;
}

int main(void)
{
	dossier_essai();
	int n = 0;
	const char *const *noms = zc_pictos(&n);

	/* ---- 1. la table ---- */
	VRAI(n == N_ATTENDUS, "%d pictogrammes (attendu %d)", n, N_ATTENDUS);
	for (int i = 0; i < N_ATTENDUS; i++) {
		bool la = false;
		for (int j = 0; j < n; j++)
			la |= strcmp(noms[j], attendus[i]) == 0;
		VRAI(la && zc_picto_existe(attendus[i]), "« %s » dans la table", attendus[i]);
	}
	VRAI(!zc_picto_existe("inconnu") && !zc_picto_existe(NULL) && !zc_picto_existe(""), "noms inconnus");

	/* ---- 2. chaque tracé : bien écrit, dessiné, différent des autres ---- */
	char journal[300];
	snprintf(journal, sizeof(journal), "%s/stderr", essai_dossier);
	int sauve = dup(2), fd = open(journal, O_WRONLY | O_CREAT | O_TRUNC, 0600);
	dup2(fd, 2);
	close(fd);
	enum { C = 48 };
	static unsigned char images[80][C * C];
	for (int i = 0; i < n && i < 80; i++) {
		cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, C, C);
		cairo_t *cr = cairo_create(s);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zc_picto(cr, noms[i], 0, 0, C);
		VRAI(!cairo_has_current_point(cr), "%s : pas de chemin laissé", noms[i]);
		cairo_destroy(cr);
		cairo_surface_flush(s);
		int blancs = 0, bord = 0;
		for (int y = 0; y < C; y++)
			for (int x = 0; x < C; x++) {
				uint32_t p = pixel(s, x, y);
				images[i][y * C + x] = (unsigned char)(p & 0xff);
				blancs += (p & 0xff) > 128;
				bord += (p & 0xff) > 128 && (x == 0 || y == 0 || x == C - 1 || y == C - 1);
			}
		VRAI(blancs > 60 && blancs < C * C * 6 / 10, "%s : dessiné (%d pixels)", noms[i], blancs);
		VRAI(bord < 12, "%s : tient dans son carré (%d au bord)", noms[i], bord);
		cairo_surface_destroy(s);
	}
	/* un nom inconnu : un cercle vide */
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, C, C);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zc_picto(cr, "inconnu", 0, 0, C);
	zc_picto(cr, "plus", 0, 0, 0);
	cairo_destroy(cr);
	cairo_surface_flush(s);
	VRAI((pixel(s, 24, 24) & 0xff) == 0 && (pixel(s, 24, 8) & 0xff) > 128, "inconnu : un cercle vide");
	cairo_surface_destroy(s);
	fflush(stderr);
	dup2(sauve, 2);
	close(sauve);
	struct stat st;
	VRAI(stat(journal, &st) == 0 && st.st_size == 0, "aucun tracé mal écrit (%ld octets sur stderr)", (long)st.st_size);
	int pareils = 0;
	for (int i = 0; i < n && i < 80; i++)
		for (int j = i + 1; j < n && j < 80; j++) {
			int diff = 0;
			for (int k = 0; k < C * C; k++)
				diff += abs(images[i][k] - images[j][k]) > 64;
			if (diff < 20) {
				pareils++;
				VRAI(jumeaux(noms[i], noms[j]), "%s et %s se ressemblent trop (%d pixels)", noms[i], noms[j], diff);
			}
		}
	VRAI(pareils == 3, "trois paires jumelles seulement, voulues par la maquette (%d)", pareils);

	/* ---- 3. un cercle ---- */
	zmc.width = 360;
	zmc.accent = 0x0050EF;
	s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 200, 100);
	cr = cairo_create(s);
	cairo_set_source_rgb(cr, 0.5, 0.5, 0.5);
	cairo_paint(cr);
	zmc.n_hits = 0;
	struct zc_cercle c = { "chercher", NULL, 5, 9, false, false };
	zc_cercle(cr, &c, 50, 50, 44);
	c.actif = true;
	zc_cercle(cr, &c, 150, 50, 44);
	cairo_surface_flush(s);
	VRAI(pixel(s, 50 - 21, 50) == 0xffffff || (pixel(s, 50 - 21, 50) & 0xff) > 230, "anneau blanc (%06x)", pixel(s, 29, 50));
	VRAI(pixel(s, 50 - 12, 50 + 12) == 0x606060, "fond : noir à 25 %% (%06x)", pixel(s, 38, 62));
	VRAI(pixel(s, 150 - 12, 50 + 12) == 0x0050ef, "actif : couleur d'accent (%06x)", pixel(s, 138, 62));
	VRAI(pixel(s, 50 - 30, 50) == 0x808080, "rien hors du cercle");
	VRAI(zmc.n_hits == 2 && pres(zmc.hits[0].w, 68) && pres(zmc.hits[0].h, 68) && pres(zmc.hits[0].x, 16)
		&& pres(zmc.hits[0].y, 16) && zmc.hits[0].action == 5 && zmc.hits[0].arg == 9, "zone de 68 centrée");
	c.actif = false;
	c.eteint = true;
	cairo_set_source_rgb(cr, 0.5, 0.5, 0.5);
	cairo_paint(cr);
	zc_cercle(cr, &c, 50, 50, 44);
	cairo_surface_flush(s);
	VRAI(zmc.n_hits == 2, "éteint : pas de zone");
	VRAI((pixel(s, 29, 50) & 0xff) > 130 && (pixel(s, 29, 50) & 0xff) < 200, "éteint : anneau grisé (%06x)", pixel(s, 29, 50));
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* ---- 4. une rangée ---- */
	struct zc_cercle r[5] = {
		{ "affichage", "view", 1, 0 }, { "selection", "select", 1, 1 }, { "dossier", "folder", 1, 2, false, true },
		{ "chercher", "search", 1, 3 }, { "plus", NULL, 1, 4 },
	};
	s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 360, 200);
	cr = cairo_create(s);
	zmc.n_hits = 0;
	double h = zc_cercles(cr, r, 5, 344, 20);
	VRAI(pres(h, ZC_RANGEE_H), "avec étiquettes : %g", h);
	VRAI(zmc.n_hits == 4, "quatre zones, l'éteint n'en a pas (%d)", zmc.n_hits);
	VRAI(zmc.n_hits == 4 && pres(zmc.hits[3].x + zmc.hits[3].w / 2, 344 - 22) && pres(zmc.hits[0].x + zmc.hits[0].w / 2, 344 - 22 - 4 * 54),
		"calée à droite, pas de 54");
	VRAI(zmc.n_hits == 4 && pres(zmc.hits[0].w, 54) && pres(zmc.hits[0].h, 68), "zones de 54 × 68 : voisines sans recouvrement");
	VRAI(zmc.n_hits == 4 && zmc.hits[2].arg == 3, "les zones gardent leurs arguments");
	cairo_surface_flush(s);
	int etiquette = 0;
	for (int y = 20 + 44; y < 20 + 72; y++)
		for (int x = 344 - 22 - 4 * 54 - 27; x < 344 - 22 - 4 * 54 + 27; x++)
			etiquette += (pixel(s, x, y) & 0xff) > 128;
	VRAI(etiquette > 15, "étiquette sous le premier cercle (%d)", etiquette);
	r[0].etiquette = r[1].etiquette = r[2].etiquette = r[3].etiquette = NULL;
	zmc.n_hits = 0;
	VRAI(pres(zc_cercles(cr, r, 5, 344, 20), ZC_CERCLE_D), "sans étiquettes : %g", ZC_CERCLE_D);
	zmc.n_hits = 0;
	zc_cercles_centres(cr, r, 3, 180, 100);
	VRAI(zmc.n_hits == 2 && pres(zmc.hits[0].x + zmc.hits[0].w / 2, 180 - 54) && pres(zmc.hits[1].x + zmc.hits[1].w / 2, 180),
		"centrée : le cercle du milieu sur cx");
	VRAI(pres(zc_cercles(cr, r, 0, 344, 20), 0) && pres(zc_cercles(cr, NULL, 3, 344, 20), 0), "rangée vide");
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* ---- 4 bis. des étiquettes larges (français) ne se chevauchent pas ---- */
	{
		static const struct zc_cercle fr[] = {
			{ "selection", "sélectionner", 1, 0 }, { "enregistrer", "enregistrer", 1, 1 },
			{ "supprimer", "supprimer", 1, 2 }, { "dupliquer", "dupliquer", 1, 3 }, { "plus", NULL, 1, 4 },
		};
		cairo_surface_t *le = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 360, 200);
		cairo_t *lc = cairo_create(le);
		zmc.n_hits = 0;
		zc_cercles(lc, fr, 5, 344, 20);
		int zones_ok = 1;
		for (int i = 1; i < zmc.n_hits; i++)
			zones_ok &= zmc.hits[i - 1].x + zmc.hits[i - 1].w <= zmc.hits[i].x + 0.01;
		VRAI(zmc.n_hits == 5 && zones_ok, "étiquettes larges : zones sans recouvrement");
		zmc.n_hits = 0;
		zc_cercles_centres(lc, fr, 4, 180, 100);
		cairo_destroy(lc);
		cairo_surface_flush(le);
		/* dans la bande des étiquettes, les morceaux de texte séparés par une colonne vide */
		int morceaux = 0, vides = 99, depasse = 0;
		for (int xx = 0; xx < 360; xx++) {
			int plein = 0;
			for (int yy = 20 + 46; yy < 20 + 72; yy++)
				plein |= (pixel(le, xx, yy) & 0xff) > 60;
			if (plein && vides >= 4)
				morceaux++;      /* au moins 4 colonnes vides : une autre étiquette */
			vides = plein ? 0 : vides + 1;
			if (plein && xx >= 358)
				depasse = 1;
		}
		VRAI(morceaux == 4, "quatre étiquettes distinctes (%d morceaux)", morceaux);
		VRAI(!depasse, "aucune étiquette ne sort de l'écran");
		const char *sortie_e = getenv("ZC_TEST_SORTIE");
		if (sortie_e) {
			char ch[1024];
			snprintf(ch, sizeof(ch), "%s/commun-cercles-etiquettes.png", sortie_e);
			cairo_surface_write_to_png(le, ch);
		}
		cairo_surface_destroy(le);
	}

	/* ---- 5. le menu, rendu par le cœur et touché ---- */
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/commun-menu.png", sortie ? sortie : essai_dossier);
	VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "menu rendu");
	VRAI(zmc.n_hits == 9, "zones : 5 cercles, 3 lignes, le voile (%d)", zmc.n_hits);
	double ly = panneau_y + 13 + 44 + 10;
	taper(180, ly + 41 + 20);
	VRAI(recu_action == ACT_LIGNE && recu_arg == 1, "la 2e ligne (%d, %d)", recu_action, recu_arg);
	taper(30, ly + 5);
	VRAI(recu_action == ACT_LIGNE && recu_arg == 0, "la 1re ligne, à gauche (%d, %d)", recu_action, recu_arg);
	taper(360 - 16 - 22 - 3 * 54, panneau_y + 13 + 22);
	VRAI(recu_action == ACT_CERCLE && recu_arg == 1, "le cercle « favori » (%d, %d)", recu_action, recu_arg);
	taper(360 - 16 - 22, panneau_y + 13 + 22);
	VRAI(recu_action == ACT_FERMER, "« ... » referme (%d)", recu_action);
	taper(180, 200);
	VRAI(recu_action == ACT_FERMER, "au-dessus du panneau : fermer (%d)", recu_action);
	s = cairo_image_surface_create_from_png(chemin);
	if (cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) {
		double e = cairo_image_surface_get_width(s) / 360.0;
		VRAI(pixel(s, (int)(5 * e), (int)((panneau_y + 5) * e)) == 0x1f1f1f, "panneau en 1f1f1f");
		VRAI(pixel(s, (int)(5 * e), (int)((panneau_y - 30) * e)) != 0x4c80cc, "la page au-dessus est voilée");
	}
	cairo_surface_destroy(s);

	/* ---- 5 bis. la montée : 250 ms sans panneau dans la page, zones déjà là ---- */
	zc_menu_monter();
	VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "rendu pendant la montée");
	s = cairo_image_surface_create_from_png(chemin);
	if (cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) {
		double e = cairo_image_surface_get_width(s) / 360.0;
		VRAI(pixel(s, (int)(5 * e), (int)((panneau_y + 5) * e)) != 0x1f1f1f, "en montée : le panneau n'est pas dans la page (le GPU le colle)");
	}
	cairo_surface_destroy(s);
	VRAI(zmc.n_hits == 9, "en montée : les zones finales sont là (%d)", zmc.n_hits);
	taper(180, ly + 41 + 20);
	VRAI(recu_action == ACT_LIGNE && recu_arg == 1, "en montée : une ligne répond déjà");
	zc_menu_overlay();                                      /* sans GPU : rien ne casse */
	usleep(270000);
	VRAI(zmc_render_png(&appli, 0, 664, chemin) == 0, "rendu après la montée");
	s = cairo_image_surface_create_from_png(chemin);
	if (cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) {
		double e = cairo_image_surface_get_width(s) / 360.0;
		VRAI(pixel(s, (int)(5 * e), (int)((panneau_y + 5) * e)) == 0x1f1f1f, "après 250 ms : le panneau est dans la page");
	}
	cairo_surface_destroy(s);

	/* ---- 6. les planches : les 66 pictogrammes, et les rangées de B18 ---- */
	if (sortie) {
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * 400, 3 * 420);
		cr = cairo_create(s);
		cairo_scale(cr, 3, 3);
		cairo_set_source_rgb(cr, 0, 0, 0);
		cairo_paint(cr);
		for (int i = 0; i < n; i++) {
			struct zc_cercle p = { noms[i], noms[i], 0, 0 };
			zc_cercle(cr, &p, 30 + (i % 7) * 56, 30 + (i / 7) * 40, 26);
		}
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-pictos.png", sortie);
		VRAI(cairo_surface_write_to_png(s, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(s);

		static const struct zc_cercle liste[] = {
			{ "tuiles", "display", 1, 0 }, { "selection", "select", 1, 1 }, { "dossier", "folder", 1, 2 },
			{ "chercher", "search", 1, 3 }, { "plus", NULL, 1, 4 } };
		static const struct zc_cercle tuiles[] = {
			{ "liste", "display", 1, 0 }, { "selection", "select", 1, 1 }, { "dossier", "folder", 1, 2 },
			{ "chercher", "search", 1, 3 }, { "plus", NULL, 1, 4 } };
		static const struct zc_cercle choix[] = {
			{ "renommer", "rename", 1, 0 }, { "deplacer", "move", 1, 1 }, { "dupliquer", "duplicate", 1, 2 },
			{ "supprimer", "delete", 1, 3 }, { "plus", NULL, 1, 4 } };
		static const struct zc_cercle lecteur[] = {
			{ "precedent", NULL, 1, 0 }, { "pause", NULL, 1, 1, true }, { "suivant", NULL, 1, 2 } };
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * 360, 3 * 330);
		cr = cairo_create(s);
		cairo_scale(cr, 3, 3);
		cairo_set_source_rgb(cr, 0, 0, 0);
		cairo_paint(cr);
		zc_cercles(cr, liste, 5, 344, 10);
		zc_cercles(cr, tuiles, 5, 344, 90);
		zc_cercles(cr, choix, 5, 344, 170);
		zc_cercles_centres(cr, lecteur, 3, 180, 250);
		struct zc_cercle grand = { "lecture", NULL, 1, 0 };
		zc_cercle(cr, &grand, 300, 272, ZC_GRAND_CERCLE_D);
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-cercles.png", sortie);
		VRAI(cairo_surface_write_to_png(s, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(s);
	}

	fin_dossier_essai();
	BILAN("test-cercles");
}
