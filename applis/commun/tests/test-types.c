// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : les icônes des types de fichiers. La table
 * contre celle de la maquette (redite ici : extension, fond, zoom), la
 * recherche par nom de fichier, le dessin de chaque icône (fond, dessin
 * présent, étiquette, rien hors du carré), et la planche de la page B21.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdlib.h>
#include "zc.h"
#include "s06-essai.h"

/* la table de la maquette v6 (gen6.py, TYPES), dans son ordre */
static const struct { const char *ext; uint32_t fond; int zoom100; const char *dessin; } maquette[] = {
	{ "png", 0x0277bd, 170, "image" }, { "heic", 0x00695c, 170, "image" }, { "webp", 0x00838f, 170, "image" },
	{ "avif", 0x4527a0, 170, "image" }, { "jpg", 0x1565c0, 170, "image" }, { "svg", 0xef6c00, 160, "svg" },
	{ "gif", 0x8e24aa, 170, "image" }, { "pdf", 0xc4161c, 150, "texte" }, { "txt", 0x546e7a, 150, "texte" },
	{ "odt", 0x1e88e5, 150, "doc" }, { "docx", 0x1565c0, 150, "doc" }, { "ods", 0x2e7d32, 160, "tableur" },
	{ "xlsx", 0x1b5e20, 160, "tableur" }, { "csv", 0x558b2f, 150, "tableur" }, { "odp", 0xd84315, 150, "diapo" },
	{ "pptx", 0xbf360c, 150, "diapo" }, { "py", 0xf9a825, 150, "code" }, { "sh", 0x2e7d32, 150, "shell" },
	{ "conf", 0x455a64, 160, "reseau" }, { "json", 0x6d4c41, 150, "json" }, { "html", 0xe65100, 150, "web" },
	{ "log", 0x37474f, 150, "journal" }, { "iso", 0x5d4037, 170, "disque" }, { "img", 0x37474f, 160, "lecteur" },
	{ "zip", 0x6a1b9a, 150, "archive" }, { "pkg", 0x00838f, 160, "paquet" }, { "deb", 0x3a7ca5, 175, "pingouin" },
	{ "apk", 0x43a047, 150, "robot" }, { "ttf", 0x5e35b1, 150, "police" }, { "mp3", 0xc2185b, 160, "note" },
	{ "m4a", 0xad1457, 160, "note" }, { "ogg", 0x6a1b9a, 150, "onde" }, { "opus", 0x7b1fa2, 150, "onde" },
	{ "wav", 0x4a148c, 150, "onde" }, { "flac", 0x880e4f, 150, "onde" }, { "mp4", 0x283593, 170, "camera" },
	{ "mkv", 0x1a237e, 170, "camera" }, { "mov", 0x303f9f, 170, "camera" }, { "webm", 0x1565c0, 170, "camera" },
	{ "avi", 0x3949ab, 170, "camera" },
};
#define N_MAQUETTE ((int)(sizeof(maquette) / sizeof(maquette[0])))

static uint32_t pixel(cairo_surface_t *s, int x, int y)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + y * cairo_image_surface_get_stride(s) + x * 4, 4);
	return v & 0xffffff;
}

#define TEMOIN 0x00ff00       /* la couleur autour des icônes */

/* une icône de 80 au milieu d'une surface de 120 ; compte ce qui s'y trouve */
struct vu { int dehors, fond, autre, blanc_bas_gauche, blanc_haut_droit; };

static struct vu regarder(cairo_surface_t *s, uint32_t fond)
{
	struct vu v = { 0 };
	cairo_surface_flush(s);
	for (int y = 0; y < 120; y++)
		for (int x = 0; x < 120; x++) {
			uint32_t p = pixel(s, x, y);
			if (x < 20 || x >= 100 || y < 20 || y >= 100) {
				v.dehors += p != TEMOIN;
				continue;
			}
			if (p == fond)
				v.fond++;
			else
				v.autre++;
			if (p == 0xffffff && x < 60 && y >= 82)
				v.blanc_bas_gauche++;
			if ((p & 0xf0f0f0) == 0xf0f0f0 && x >= 50 && y < 70)
				v.blanc_haut_droit++;
		}
	return v;
}

static void effacer(cairo_t *cr)
{
	cairo_set_source_rgb(cr, 0, 1, 0);
	cairo_paint(cr);
}

int main(void)
{
	int n = 0;
	const struct zc_type *t = zc_types(&n);

	/* ---- 1. la table ---- */
	VRAI(n == 40 && n == N_MAQUETTE, "quarante types (%d)", n);
	VRAI(zc_types(NULL) == t, "zc_types(NULL) rend la table");
	int dessins[64] = { 0 }, nd = 0;
	for (int i = 0; i < n && i < N_MAQUETTE; i++) {
		VRAI(strcmp(t[i].ext, maquette[i].ext) == 0, "rang %d : %s (maquette : %s)", i, t[i].ext, maquette[i].ext);
		VRAI(t[i].fond == maquette[i].fond, "%s : fond %06x", t[i].ext, t[i].fond);
		VRAI((int)(t[i].zoom * 100 + 0.5) == maquette[i].zoom100, "%s : zoom %.2f", t[i].ext, t[i].zoom);
		VRAI(t[i].dessin >= 0 && t[i].dessin < 24, "%s : dessin %d", t[i].ext, t[i].dessin);
		VRAI(t[i].mime != NULL || strcmp(t[i].ext, "pkg") == 0, "%s : un type MIME", t[i].ext);
		/* même dessin dans la maquette <=> même rang ici */
		for (int j = 0; j < i; j++)
			VRAI((strcmp(maquette[i].dessin, maquette[j].dessin) == 0) == (t[i].dessin == t[j].dessin),
				"%s et %s : dessins %s", t[i].ext, t[j].ext,
				t[i].dessin == t[j].dessin ? "confondus" : "séparés à tort");
		for (int j = 0; j < i; j++)
			VRAI(strcmp(t[i].ext, t[j].ext) != 0, "%s en double", t[i].ext);
		if (t[i].dessin >= 0 && t[i].dessin < 64 && !dessins[t[i].dessin]++)
			nd++;
	}
	VRAI(nd == 22, "vingt-deux dessins servent aux quarante types (%d) ; pdf et appli restent en réserve", nd);
	static const struct { const char *ext; enum zc_famille f; const char *mime; } fam[] = {
		{ "jpg", ZC_F_IMAGE, "image/jpeg" }, { "svg", ZC_F_IMAGE, "image/svg+xml" }, { "mkv", ZC_F_VIDEO, "video/x-matroska" },
		{ "opus", ZC_F_SON, "audio/opus" }, { "txt", ZC_F_TEXTE, "text/plain" }, { "pdf", ZC_F_DOCUMENT, "application/pdf" },
		{ "zip", ZC_F_ARCHIVE, "application/zip" }, { "deb", ZC_F_PAQUET, "application/vnd.debian.binary-package" },
		{ "py", ZC_F_CODE, "text/x-python" }, { "html", ZC_F_WEB, "text/html" }, { "ttf", ZC_F_AUTRE, "font/ttf" },
	};
	for (unsigned i = 0; i < sizeof(fam) / sizeof(fam[0]); i++) {
		char nom[32];
		snprintf(nom, sizeof(nom), "a.%s", fam[i].ext);
		const struct zc_type *u = zc_type_de(nom);
		VRAI(u && u->famille == fam[i].f && u->mime && strcmp(u->mime, fam[i].mime) == 0, "%s : famille et MIME", fam[i].ext);
	}

	/* ---- 2. la recherche par nom ---- */
	static const struct { const char *nom, *ext; } cas[] = {
		{ "capture.png", "png" }, { "CAPTURE.PNG", "png" }, { "Photo.JpG", "jpg" }, { "photo.jpeg", "jpg" },
		{ "page.htm", "html" }, { "archive.tar.zip", "zip" }, { "/home/moi/notes.v2.txt", "txt" },
		{ "linux-6.12-1-aarch64.pkg.tar.zst", "pkg" }, { "outil.pkg.tar.xz", "pkg" }, { "outil.PKG", "pkg" },
		{ "paquet.deb", "deb" }, { "wg0.conf", "conf" }, { "un nom à espaces.odt", "odt" }, { "été.flac", "flac" },
		{ "notes", NULL }, { "", NULL }, { ".bashrc", NULL }, { ".png", NULL }, { "fin.", NULL },
		{ "sauvegarde.tar.zst", NULL }, { "dossier.png/fichier", NULL }, { "a.pngx", NULL }, { "a.pn", NULL },
		{ "a.tar.gz", NULL }, { ".pkg.tar.zst", NULL }, { "x.jpe", NULL },
	};
	for (unsigned i = 0; i < sizeof(cas) / sizeof(cas[0]); i++) {
		const struct zc_type *u = zc_type_de(cas[i].nom);
		VRAI(cas[i].ext ? (u && strcmp(u->ext, cas[i].ext) == 0) : u == NULL,
			"« %s » : %s (attendu : %s)", cas[i].nom, u ? u->ext : "inconnu", cas[i].ext ? cas[i].ext : "inconnu");
	}
	VRAI(zc_type_de(NULL) == NULL, "nom NULL : inconnu");
	for (int i = 0; i < n; i++) {
		char nom[32];
		snprintf(nom, sizeof(nom), "fichier.%s", t[i].ext);
		VRAI(zc_type_de(nom) == &t[i], "%s retrouvé", nom);
	}

	/* ---- 3. le dessin de chaque icône ---- */
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 120, 120);
	cairo_t *cr = cairo_create(s);
	for (int i = 0; i < n; i++) {
		effacer(cr);
		zc_icone_type(cr, &t[i], 20, 20, 80);
		struct vu v = regarder(s, t[i].fond);
		VRAI(v.dehors == 0, "%s : rien hors du carré (%d)", t[i].ext, v.dehors);
		VRAI(pixel(s, 22, 60) == t[i].fond, "%s : le fond à gauche (%06x)", t[i].ext, pixel(s, 22, 60));
		VRAI(v.fond > 6400 * 30 / 100, "%s : au moins 30 %% de fond (%d)", t[i].ext, v.fond);
		VRAI(v.autre > 6400 * 6 / 100, "%s : un dessin (%d pixels)", t[i].ext, v.autre);
		VRAI(v.blanc_haut_droit > 60, "%s : le dessin est en haut à droite (%d)", t[i].ext, v.blanc_haut_droit);
		VRAI(v.blanc_bas_gauche > 12, "%s : l'étiquette en bas à gauche (%d)", t[i].ext, v.blanc_bas_gauche);
	}
	/* deux types du même dessin ne diffèrent que par le fond et l'étiquette ;
	 * deux dessins différents donnent deux images différentes */
	int pareils = 0;
	for (int essai = 0; essai < 2; essai++) {
		const struct zc_type *a = zc_type_de(essai ? "a.odt" : "a.txt"), *b = zc_type_de(essai ? "a.ods" : "a.pdf");
		cairo_surface_t *sa = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 80, 60);
		cairo_surface_t *sb = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 80, 60);
		cairo_t *ca = cairo_create(sa), *cb = cairo_create(sb);
		zc_icone_type(ca, a, 0, 0, 80);          /* les 60 lignes du haut : sans l'étiquette */
		zc_icone_type(cb, b, 0, 0, 80);
		cairo_surface_flush(sa);
		cairo_surface_flush(sb);
		int memes = 0;
		for (int y = 0; y < 60; y++)
			for (int x = 0; x < 80; x++)
				memes += (pixel(sa, x, y) == a->fond) == (pixel(sb, x, y) == b->fond);
		pareils += essai ? memes < 4700 : memes == 4800;
		cairo_destroy(ca);
		cairo_destroy(cb);
		cairo_surface_destroy(sa);
		cairo_surface_destroy(sb);
	}
	VRAI(pareils == 2, "txt et pdf : même dessin ; odt et ods : dessins différents");

	/* le pingouin : noir, ventre clair, orange */
	effacer(cr);
	zc_icone_type(cr, zc_type_de("a.deb"), 20, 20, 80);
	cairo_surface_flush(s);
	int noir = 0, ventre = 0, orange = 0;
	for (int y = 20; y < 100; y++)
		for (int x = 20; x < 100; x++) {
			uint32_t p = pixel(s, x, y);
			noir += p == 0x111111;
			ventre += p == 0xf7f7f2;
			orange += p == 0xf08a24;
		}
	VRAI(noir > 400 && ventre > 400 && orange > 10, "le pingouin : noir %d, ventre %d, orange %d", noir, ventre, orange);

	/* le type inconnu : gris, une feuille, pas d'étiquette */
	effacer(cr);
	zc_icone_type(cr, NULL, 20, 20, 80);
	struct vu v = regarder(s, 0x4a4a4a);
	VRAI(v.dehors == 0 && v.fond > 3000 && v.autre > 300 && v.blanc_bas_gauche == 0,
		"type inconnu : feuille grise sans étiquette (%d %d %d %d)", v.dehors, v.fond, v.autre, v.blanc_bas_gauche);

	/* le dossier : jaune, pictogramme blanc au centre */
	effacer(cr);
	zc_icone_dossier(cr, 20, 20, 80);
	v = regarder(s, 0xe3a21a);
	VRAI(v.dehors == 0 && pixel(s, 22, 22) == 0xe3a21a && pixel(s, 60, 65) == 0xffffff && pixel(s, 60, 30) == 0xe3a21a,
		"dossier : jaune, blanc au centre");
	VRAI(v.autre > 800 && v.autre < 2600, "dossier : la taille du pictogramme (%d)", v.autre);

	/* tailles extrêmes et côté nul : rien ne casse, rien ne déborde */
	effacer(cr);
	zc_icone_type(cr, &t[0], 20, 20, 0);
	zc_icone_dossier(cr, 20, 20, 0);
	zc_icone_type(cr, &t[0], 20, 20, -5);
	cairo_surface_flush(s);
	VRAI(pixel(s, 20, 20) == TEMOIN && pixel(s, 60, 60) == TEMOIN, "côté nul : rien n'est dessiné");
	for (int i = 0; i < n; i++) {
		effacer(cr);
		zc_icone_type(cr, &t[i], 50, 50, 12);
		cairo_surface_flush(s);
		int dehors = 0;
		for (int y = 0; y < 120; y++)
			for (int x = 0; x < 120; x++)
				if (x < 50 || x >= 62 || y < 50 || y >= 62)
					dehors += pixel(s, x, y) != TEMOIN;
		VRAI(dehors == 0, "%s à 12 points : rien hors du carré", t[i].ext);
	}
	/* l'icône ne laisse ni chemin ni réglage derrière elle */
	cairo_set_line_width(cr, 3);
	zc_icone_type(cr, &t[5], 20, 20, 80);
	zc_icone_dossier(cr, 20, 20, 80);
	VRAI(!cairo_has_current_point(cr) && cairo_get_line_width(cr) == 3, "le contexte est rendu comme il était");
	cairo_destroy(cr);
	cairo_surface_destroy(s);

	/* ---- 4. la planche : page B21 (dix par ligne, 80 points), puis la
	 * taille des listes (34) et celle des tuiles (58) ---- */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	if (sortie) {
		char chemin[1024];
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 2 * 932, 2 * 520);
		cr = cairo_create(s);
		cairo_scale(cr, 2, 2);
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_paint(cr);
		for (int i = 0; i < n; i++)
			zc_icone_type(cr, &t[i], 12 + (i % 10) * 92, 12 + (i / 10) * 92, 80);
		zc_icone_dossier(cr, 12, 380, 80);
		zc_icone_type(cr, NULL, 104, 380, 80);
		for (int i = 0; i < n && i < 20; i++)
			zc_icone_type(cr, &t[i * 2], 208 + i * 36, 380, 34);
		zc_icone_dossier(cr, 208, 424, 34);
		zc_icone_type(cr, NULL, 244, 424, 34);
		static const char *const tuiles[] = { "a.zip", "a.img", "a.png", "a.py", "a.txt", "a.deb", "a.xlsx", "a.conf" };
		zc_icone_dossier(cr, 300, 424, 58);
		for (int i = 0; i < 8; i++)
			zc_icone_type(cr, zc_type_de(tuiles[i]), 364 + i * 64, 424, 58);
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-types.png", sortie);
		VRAI(cairo_surface_write_to_png(s, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(s);
	}

	BILAN("test-types");
}
