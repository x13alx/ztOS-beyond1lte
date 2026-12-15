// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les icônes des types de fichiers (voir zc-types.h,
 * maquette B21). Quarante extensions, vingt-quatre dessins tracés en cairo
 * dans un carré de 100, agrandis et coupés par le bord de l'icône ; le
 * pingouin des paquets Debian en chemins à nous (aucune image reprise) ; le
 * dossier et le type inconnu.
 * Les décalages dx, dy de la table sont ceux de la maquette, qui les note
 * mais ne les applique pas : le dessin ne les applique pas non plus.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <string.h>
#include <strings.h>
#include <pango/pangocairo.h>
#include "zrnmetrocore.h"
#include "zc-types.h"

#define PI 3.14159265358979323846

enum {
	D_IMAGE, D_SVG, D_DOC, D_TEXTE, D_PDF, D_TABLEUR, D_DIAPO, D_CODE, D_SHELL, D_RESEAU,
	D_DISQUE, D_LECTEUR, D_ARCHIVE, D_PAQUET, D_PINGOUIN, D_NOTE, D_ONDE, D_CAMERA, D_WEB,
	D_JSON, D_JOURNAL, D_ROBOT, D_APPLI, D_POLICE,
	D_NOMBRE
};

#define FOND_DOSSIER  0xe3a21a
#define FOND_INCONNU  0x4a4a4a

#define ODF  "application/vnd.oasis.opendocument."
#define OOX  "application/vnd.openxmlformats-officedocument."

static const struct zc_type types[] = {
	{ "png",  0x0277bd, D_IMAGE,    1.7f,  -35, -20, ZC_F_IMAGE,    "image/png" },
	{ "heic", 0x00695c, D_IMAGE,    1.7f,    0,   0, ZC_F_IMAGE,    "image/heic" },
	{ "webp", 0x00838f, D_IMAGE,    1.7f,    0,   0, ZC_F_IMAGE,    "image/webp" },
	{ "avif", 0x4527a0, D_IMAGE,    1.7f,    0,   0, ZC_F_IMAGE,    "image/avif" },
	{ "jpg",  0x1565c0, D_IMAGE,    1.7f,  -10, -25, ZC_F_IMAGE,    "image/jpeg" },
	{ "svg",  0xef6c00, D_SVG,      1.6f,  -20, -12, ZC_F_IMAGE,    "image/svg+xml" },
	{ "gif",  0x8e24aa, D_IMAGE,    1.7f,  -30, -45, ZC_F_IMAGE,    "image/gif" },
	{ "pdf",  0xc4161c, D_TEXTE,    1.5f,   -8, -10, ZC_F_DOCUMENT, "application/pdf" },
	{ "txt",  0x546e7a, D_TEXTE,    1.5f,  -10, -15, ZC_F_TEXTE,    "text/plain" },
	{ "odt",  0x1e88e5, D_DOC,      1.5f,   -5, -12, ZC_F_DOCUMENT, ODF "text" },
	{ "docx", 0x1565c0, D_DOC,      1.5f,  -25, -20, ZC_F_DOCUMENT, OOX "wordprocessingml.document" },
	{ "ods",  0x2e7d32, D_TABLEUR,  1.6f,   -8, -10, ZC_F_DOCUMENT, ODF "spreadsheet" },
	{ "xlsx", 0x1b5e20, D_TABLEUR,  1.6f,  -25, -22, ZC_F_DOCUMENT, OOX "spreadsheetml.sheet" },
	{ "csv",  0x558b2f, D_TABLEUR,  1.5f,  -12, -30, ZC_F_DOCUMENT, "text/csv" },
	{ "odp",  0xd84315, D_DIAPO,    1.5f,   -8,  -8, ZC_F_DOCUMENT, ODF "presentation" },
	{ "pptx", 0xbf360c, D_DIAPO,    1.5f,  -25, -12, ZC_F_DOCUMENT, OOX "presentationml.presentation" },
	{ "py",   0xf9a825, D_CODE,     1.5f,   -6, -12, ZC_F_CODE,     "text/x-python" },
	{ "sh",   0x2e7d32, D_SHELL,    1.5f,   -6, -10, ZC_F_CODE,     "application/x-shellscript" },
	{ "conf", 0x455a64, D_RESEAU,   1.6f,  -12,  -8, ZC_F_TEXTE,    "text/plain" },
	{ "json", 0x6d4c41, D_JSON,     1.5f,  -15, -10, ZC_F_CODE,     "application/json" },
	{ "html", 0xe65100, D_WEB,      1.5f,  -10, -10, ZC_F_WEB,      "text/html" },
	{ "log",  0x37474f, D_JOURNAL,  1.5f,   -8, -10, ZC_F_TEXTE,    "text/plain" },
	{ "iso",  0x5d4037, D_DISQUE,   1.7f,  -50, -15, ZC_F_ARCHIVE,  "application/x-iso9660-image" },
	{ "img",  0x37474f, D_LECTEUR,  1.6f,  -35, -12, ZC_F_ARCHIVE,  "application/octet-stream" },
	{ "zip",  0x6a1b9a, D_ARCHIVE,  1.5f,  -12,  -8, ZC_F_ARCHIVE,  "application/zip" },
	{ "pkg",  0x00838f, D_PAQUET,   1.6f,  -15, -12, ZC_F_PAQUET,   NULL },
	{ "deb",  0x3a7ca5, D_PINGOUIN, 1.75f, -20,  -8, ZC_F_PAQUET,   "application/vnd.debian.binary-package" },
	{ "apk",  0x43a047, D_ROBOT,    1.5f,  -15, -10, ZC_F_PAQUET,   "application/vnd.android.package-archive" },
	{ "ttf",  0x5e35b1, D_POLICE,   1.5f,  -10, -20, ZC_F_AUTRE,    "font/ttf" },
	{ "mp3",  0xc2185b, D_NOTE,     1.6f,  -10, -10, ZC_F_SON,      "audio/mpeg" },
	{ "m4a",  0xad1457, D_NOTE,     1.6f,    0,   0, ZC_F_SON,      "audio/mp4" },
	{ "ogg",  0x6a1b9a, D_ONDE,     1.5f,    0,   0, ZC_F_SON,      "audio/ogg" },
	{ "opus", 0x7b1fa2, D_ONDE,     1.5f,    0,   0, ZC_F_SON,      "audio/opus" },
	{ "wav",  0x4a148c, D_ONDE,     1.5f,    0,   0, ZC_F_SON,      "audio/wav" },
	{ "flac", 0x880e4f, D_ONDE,     1.5f,  -10, -10, ZC_F_SON,      "audio/flac" },
	{ "mp4",  0x283593, D_CAMERA,   1.7f,  -12, -15, ZC_F_VIDEO,    "video/mp4" },
	{ "mkv",  0x1a237e, D_CAMERA,   1.7f,  -40, -25, ZC_F_VIDEO,    "video/x-matroska" },
	{ "mov",  0x303f9f, D_CAMERA,   1.7f,    0,   0, ZC_F_VIDEO,    "video/quicktime" },
	{ "webm", 0x1565c0, D_CAMERA,   1.7f,    0,   0, ZC_F_VIDEO,    "video/webm" },
	{ "avi",  0x3949ab, D_CAMERA,   1.7f,    0,   0, ZC_F_VIDEO,    "video/x-msvideo" },
};
#define N_TYPES ((int)(sizeof(types) / sizeof(types[0])))

const struct zc_type *zc_types(int *n)
{
	if (n)
		*n = N_TYPES;
	return types;
}

static const struct zc_type *par_extension(const char *ext, size_t l)
{
	/* deux autres écritures courantes des mêmes types */
	if (l == 4 && strncasecmp(ext, "jpeg", 4) == 0)
		return par_extension("jpg", 3);
	if (l == 3 && strncasecmp(ext, "htm", 3) == 0)
		return par_extension("html", 4);
	for (int i = 0; i < N_TYPES; i++)
		if (strlen(types[i].ext) == l && strncasecmp(types[i].ext, ext, l) == 0)
			return &types[i];
	return NULL;
}

const struct zc_type *zc_type_de(const char *nom)
{
	if (!nom)
		return NULL;
	const char *base = strrchr(nom, '/');
	base = base ? base + 1 : nom;
	const char *point = strrchr(base, '.');
	if (!point || point == base || point[1] == '\0')
		return NULL;                /* « notes », « .bashrc », « fin. » */

	/* les paquets d'Arch : « nom.pkg.tar.zst » (ou .xz, .gz) */
	static const char *const fins[] = { ".pkg.tar.zst", ".pkg.tar.xz", ".pkg.tar.gz", ".pkg.tar" };
	size_t lb = strlen(base);
	for (unsigned i = 0; i < sizeof(fins) / sizeof(fins[0]); i++) {
		size_t lf = strlen(fins[i]);
		if (lb > lf && strcasecmp(base + lb - lf, fins[i]) == 0)
			return par_extension("pkg", 3);
	}
	return par_extension(point + 1, strlen(point + 1));
}

/* ---- petits outils de tracé ---- */

static void couleur(cairo_t *cr, uint32_t rgb, double alpha)
{
	cairo_set_source_rgba(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0,
		(rgb & 0xff) / 255.0, alpha);
}

static void blanc(cairo_t *cr) { cairo_set_source_rgb(cr, 1, 1, 1); }

static void rect(cairo_t *cr, double x, double y, double l, double h)
{
	cairo_rectangle(cr, x, y, l, h);
	cairo_fill(cr);
}

static void rond(cairo_t *cr, double cx, double cy, double r)
{
	cairo_new_sub_path(cr);
	cairo_arc(cr, cx, cy, r, 0, 2 * PI);
	cairo_fill(cr);
}

static void ellipse(cairo_t *cr, double cx, double cy, double rx, double ry)
{
	cairo_save(cr);
	cairo_translate(cr, cx, cy);
	cairo_scale(cr, rx, ry);
	cairo_new_sub_path(cr);
	cairo_arc(cr, 0, 0, 1, 0, 2 * PI);
	cairo_restore(cr);
	cairo_fill(cr);
}

static void arrondi(cairo_t *cr, double x, double y, double l, double h, double r)
{
	cairo_new_sub_path(cr);
	cairo_arc(cr, x + l - r, y + r, r, -PI / 2, 0);
	cairo_arc(cr, x + l - r, y + h - r, r, 0, PI / 2);
	cairo_arc(cr, x + r, y + h - r, r, PI / 2, PI);
	cairo_arc(cr, x + r, y + r, r, PI, 3 * PI / 2);
	cairo_close_path(cr);
	cairo_fill(cr);
}

static void trait(cairo_t *cr, double x0, double y0, double x1, double y1, double epaisseur)
{
	cairo_set_line_width(cr, epaisseur);
	cairo_move_to(cr, x0, y0);
	cairo_line_to(cr, x1, y1);
	cairo_stroke(cr);
}

/* des lignes pleines : (y, largeur) */
static void lignes(cairo_t *cr, double x, double h, const double (*l)[2], int n)
{
	for (int i = 0; i < n; i++)
		rect(cr, x, l[i][0], l[i][1], h);
}

/* un texte dont la ligne de base passe par (x, y), comme en SVG */
static void lettres(cairo_t *cr, const char *s, const char *police, double corps, double x, double y)
{
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(police);
	pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, s, -1);
	cairo_move_to(cr, x, y - pango_layout_get_baseline(pl) / (double)PANGO_SCALE);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}

#define MONO_GRAS "DejaVu Sans Mono Bold, Liberation Mono Bold, monospace Bold"
#define SERIF     "Liberation Serif, DejaVu Serif, Noto Serif, serif"

/* le pingouin des paquets Debian, dans un carré de 110 (tracé à nous, d'après
 * le dessin de la maquette) */
static void pingouin(cairo_t *cr)
{
	const uint32_t noir = 0x111111, ventre = 0xf7f7f2, jaune = 0xf4b23c, orange = 0xf08a24;
	couleur(cr, noir, 1);                                   /* le corps */
	cairo_move_to(cr, 50, 6);
	cairo_curve_to(cr, 66, 6, 74, 20, 74, 34);
	cairo_curve_to(cr, 86, 48, 92, 70, 86, 92);
	cairo_line_to(cr, 82, 104);
	cairo_line_to(cr, 18, 104);
	cairo_line_to(cr, 14, 92);
	cairo_curve_to(cr, 8, 70, 14, 48, 26, 34);
	cairo_curve_to(cr, 26, 20, 34, 6, 50, 6);
	cairo_fill(cr);
	couleur(cr, ventre, 1);                                 /* le ventre */
	cairo_move_to(cr, 50, 30);
	cairo_curve_to(cr, 64, 34, 72, 54, 70, 76);
	cairo_curve_to(cr, 68, 94, 60, 104, 50, 104);
	cairo_curve_to(cr, 40, 104, 32, 94, 30, 76);
	cairo_curve_to(cr, 28, 54, 36, 34, 50, 30);
	cairo_fill(cr);
	couleur(cr, jaune, 0.9);                                /* le col */
	cairo_move_to(cr, 38, 26);
	cairo_curve_to(cr, 42, 34, 46, 36, 50, 36);
	cairo_curve_to(cr, 54, 36, 58, 34, 62, 26);
	cairo_curve_to(cr, 60, 40, 56, 46, 50, 48);
	cairo_curve_to(cr, 44, 46, 40, 40, 38, 26);
	cairo_fill(cr);
	couleur(cr, jaune, 1);                                  /* la joue */
	cairo_move_to(cr, 30, 22);
	cairo_curve_to(cr, 27, 28, 27, 34, 30, 38);
	cairo_curve_to(cr, 33, 33, 34, 27, 30, 22);
	cairo_fill(cr);
	couleur(cr, orange, 1);                                 /* le bec */
	cairo_move_to(cr, 50, 18);
	cairo_line_to(cr, 60, 22);
	cairo_line_to(cr, 50, 26);
	cairo_fill(cr);
	blanc(cr);                                              /* l'œil */
	rond(cr, 43, 17, 2.4);
	couleur(cr, noir, 1);
	rond(cr, 43.4, 17, 1.2);
	cairo_move_to(cr, 18, 50);                              /* les ailes */
	cairo_curve_to(cr, 8, 62, 6, 78, 12, 90);
	cairo_curve_to(cr, 16, 78, 20, 66, 24, 56);
	cairo_fill(cr);
	cairo_move_to(cr, 82, 50);
	cairo_curve_to(cr, 92, 62, 94, 78, 88, 90);
	cairo_curve_to(cr, 84, 78, 80, 66, 76, 56);
	cairo_fill(cr);
	couleur(cr, orange, 1);                                 /* les pattes */
	cairo_move_to(cr, 30, 100);
	cairo_curve_to(cr, 34, 96, 44, 96, 46, 100);
	cairo_line_to(cr, 46, 104);
	cairo_line_to(cr, 30, 104);
	cairo_fill(cr);
	cairo_move_to(cr, 54, 100);
	cairo_curve_to(cr, 56, 96, 66, 96, 70, 100);
	cairo_line_to(cr, 70, 104);
	cairo_line_to(cr, 54, 104);
	cairo_fill(cr);
}

/* la feuille au coin plié ; avec_lignes : le document, sinon le type inconnu */
static void feuille(cairo_t *cr, bool avec_lignes)
{
	static const double l[][2] = { { 40, 48 }, { 53, 48 }, { 66, 36 }, { 79, 44 } };
	cairo_set_line_width(cr, 7);
	cairo_move_to(cr, 15, 5);
	cairo_line_to(cr, 65, 5);
	cairo_line_to(cr, 87, 27);
	cairo_line_to(cr, 87, 102);
	cairo_line_to(cr, 15, 102);
	cairo_close_path(cr);
	cairo_stroke(cr);
	cairo_move_to(cr, 65, 5);
	cairo_line_to(cr, 65, 27);
	cairo_line_to(cr, 87, 27);
	cairo_stroke(cr);
	if (avec_lignes)
		lignes(cr, 27, 6, l, 4);
}

/* Un dessin dans son carré de 100 ; « fond » est la couleur de l'icône, pour
 * les parties percées. La couleur courante est le blanc. */
static void dessiner(cairo_t *cr, int dessin, uint32_t fond)
{
	blanc(cr);
	switch (dessin) {
	case D_IMAGE:
		rond(cr, 70, 28, 13);
		cairo_move_to(cr, -5, 95);
		cairo_line_to(cr, 30, 45);
		cairo_line_to(cr, 52, 72);
		cairo_line_to(cr, 68, 55);
		cairo_line_to(cr, 110, 95);
		cairo_fill(cr);
		break;
	case D_SVG:
		cairo_set_line_width(cr, 7);
		cairo_move_to(cr, 5, 85);
		cairo_curve_to(cr, 25, 10, 75, 10, 95, 85);
		cairo_stroke(cr);
		rect(cr, 0, 78, 14, 14);
		rect(cr, 88, 78, 14, 14);
		rond(cr, 50, 28, 7);
		break;
	case D_DOC:
		feuille(cr, true);
		break;
	case D_TEXTE: {
		static const double l[][2] = { { 8, 90 }, { 24, 80 }, { 40, 92 }, { 56, 60 }, { 72, 85 }, { 88, 50 } };
		lignes(cr, 5, 8, l, 6);
		break;
	}
	case D_PDF: {
		static const double l[][2] = { { 30, 92 }, { 42, 92 }, { 54, 92 }, { 66, 70 }, { 82, 92 }, { 94, 80 } };
		rect(cr, 5, 6, 60, 12);
		lignes(cr, 5, 6, l, 6);
		break;
	}
	case D_TABLEUR:
		cairo_set_line_width(cr, 6);
		cairo_rectangle(cr, 4, 4, 92, 92);
		cairo_stroke(cr);
		trait(cr, 36, 4, 36, 96, 5);
		trait(cr, 66, 4, 66, 96, 5);
		trait(cr, 4, 26, 96, 26, 5);
		trait(cr, 4, 48, 96, 48, 5);
		trait(cr, 4, 70, 96, 70, 5);
		rect(cr, 4, 4, 92, 22);
		break;
	case D_DIAPO:
		cairo_set_line_width(cr, 7);
		cairo_rectangle(cr, 3, 12, 94, 62);
		cairo_stroke(cr);
		rect(cr, 20, 48, 12, 16);
		rect(cr, 40, 36, 12, 28);
		rect(cr, 60, 26, 12, 38);
		trait(cr, 50, 74, 50, 92, 7);
		trait(cr, 35, 92, 65, 92, 7);
		break;
	case D_CODE:
		lettres(cr, "{ }", MONO_GRAS, 40, 0, 40);
		rect(cr, 0, 56, 40, 7);
		rect(cr, 14, 70, 60, 7);
		rect(cr, 14, 84, 48, 7);
		rect(cr, 0, 98, 30, 7);
		break;
	case D_SHELL:
		cairo_set_line_width(cr, 9);
		cairo_move_to(cr, 5, 20);
		cairo_line_to(cr, 30, 40);
		cairo_line_to(cr, 5, 60);
		cairo_stroke(cr);
		rect(cr, 38, 54, 40, 9);
		cairo_set_source_rgba(cr, 1, 1, 1, 0.85);
		rect(cr, 5, 78, 70, 6);
		rect(cr, 5, 92, 50, 6);
		break;
	case D_RESEAU:
		rond(cr, 50, 20, 11);
		rond(cr, 18, 80, 11);
		rond(cr, 82, 80, 11);
		trait(cr, 50, 20, 18, 80, 6);
		trait(cr, 50, 20, 82, 80, 6);
		trait(cr, 18, 80, 82, 80, 6);
		break;
	case D_DISQUE:
		rond(cr, 50, 50, 46);
		couleur(cr, fond, 1);
		rond(cr, 50, 50, 14);
		blanc(cr);
		rond(cr, 50, 50, 5);
		couleur(cr, fond, 0.5);
		cairo_set_line_width(cr, 3);
		cairo_new_sub_path(cr);
		cairo_arc(cr, 50, 50, 38, -PI / 2, atan2(-12, 36));
		cairo_stroke(cr);
		break;
	case D_LECTEUR:
		arrondi(cr, 4, 18, 92, 64, 4);
		couleur(cr, fond, 1);
		rond(cr, 62, 50, 22);
		blanc(cr);
		rond(cr, 62, 50, 6);
		couleur(cr, fond, 1);
		rect(cr, 14, 66, 20, 6);
		break;
	case D_ARCHIVE:
		cairo_set_line_width(cr, 6);
		cairo_rectangle(cr, 10, 4, 80, 92);
		cairo_stroke(cr);
		for (int i = 0; i < 8; i++)
			rect(cr, i % 2 ? 42 : 50, 8 + i * 8, 8, 6);
		arrondi(cr, 40, 72, 20, 18, 3);
		break;
	case D_PAQUET:
		cairo_move_to(cr, 50, 6);
		cairo_line_to(cr, 94, 26);
		cairo_line_to(cr, 94, 76);
		cairo_line_to(cr, 50, 96);
		cairo_line_to(cr, 6, 76);
		cairo_line_to(cr, 6, 26);
		cairo_fill(cr);
		couleur(cr, fond, 1);
		cairo_set_line_width(cr, 4);
		cairo_move_to(cr, 6, 26);
		cairo_line_to(cr, 50, 46);
		cairo_line_to(cr, 94, 26);
		cairo_move_to(cr, 50, 46);
		cairo_line_to(cr, 50, 96);
		cairo_stroke(cr);
		trait(cr, 28, 16, 72, 36, 5);
		break;
	case D_NOTE:
		ellipse(cr, 28, 78, 20, 15);
		rect(cr, 40, 10, 9, 70);
		cairo_move_to(cr, 49, 10);
		cairo_curve_to(cr, 70, 20, 88, 22, 84, 50);
		cairo_curve_to(cr, 80, 36, 66, 34, 49, 30);
		cairo_fill(cr);
		break;
	case D_ONDE: {
		static const double h[10] = { 10, 24, 38, 18, 44, 30, 12, 36, 22, 8 };
		for (int i = 0; i < 10; i++)
			rect(cr, 4 + i * 10, 50 - h[i], 6, 2 * h[i]);
		break;
	}
	case D_CAMERA:
		arrondi(cr, 2, 25, 66, 50, 5);
		cairo_move_to(cr, 70, 42);
		cairo_line_to(cr, 98, 26);
		cairo_line_to(cr, 98, 74);
		cairo_line_to(cr, 70, 58);
		cairo_fill(cr);
		rond(cr, 20, 18, 10);
		rond(cr, 46, 16, 12);
		break;
	case D_WEB:
		lettres(cr, "</>", MONO_GRAS, 48, 2, 70);
		break;
	case D_JSON:
		lettres(cr, "{ }", MONO_GRAS, 60, 4, 72);
		break;
	case D_JOURNAL: {
		static const double l[][2] = { { 8, 60 }, { 24, 45 }, { 40, 64 }, { 56, 38 }, { 72, 58 }, { 88, 50 } };
		lignes(cr, 32, 7, l, 6);
		cairo_set_source_rgba(cr, 1, 1, 1, 0.7);
		for (int i = 0; i < 6; i++)
			rect(cr, 4, l[i][0], 22, 7);
		break;
	}
	case D_ROBOT:
		cairo_move_to(cr, 14, 62);
		cairo_arc(cr, 50, 62, 36, PI, 2 * PI);
		cairo_fill(cr);
		cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
		trait(cr, 28, 30, 18, 12, 6);
		trait(cr, 72, 30, 82, 12, 6);
		cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT);
		arrondi(cr, 14, 68, 72, 34, 6);
		couleur(cr, fond, 1);
		rond(cr, 36, 46, 5);
		rond(cr, 64, 46, 5);
		break;
	case D_APPLI:
		arrondi(cr, 18, 4, 64, 94, 10);
		couleur(cr, fond, 1);
		rect(cr, 28, 16, 44, 64);
		rond(cr, 50, 89, 4);
		break;
	case D_POLICE:
		lettres(cr, "AaBb", SERIF, 72, 0, 74);
		break;
	}
}

/* l'extension, en capitales grasses, en bas à gauche */
static void etiquette(cairo_t *cr, const char *ext, double x, double y, double cote)
{
	char maj[16];
	size_t i = 0;
	for (; ext[i] && i < sizeof(maj) - 1; i++)
		maj[i] = (char)(ext[i] >= 'a' && ext[i] <= 'z' ? ext[i] - 32 : ext[i]);
	maj[i] = '\0';

	double corps = cote * 0.2 < 7 ? 7 : cote * 0.2;
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(FONT_REGULAR);
	pango_font_description_set_weight(d, PANGO_WEIGHT_BOLD);
	pango_font_description_set_absolute_size(d, corps * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, maj, -1);
	int l, h;
	pango_layout_get_size(pl, &l, &h);
	blanc(cr);
	cairo_move_to(cr, x + 4, y + cote - 2 - h / (double)PANGO_SCALE);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}

void zc_icone_type(cairo_t *cr, const struct zc_type *t, double x, double y, double cote)
{
	if (cote <= 0)
		return;
	uint32_t fond = t ? t->fond : FOND_INCONNU;
	int dessin = t ? t->dessin : D_DOC;
	double zoom = t ? t->zoom : 1.5;

	cairo_save(cr);
	cairo_new_path(cr);
	cairo_rectangle(cr, x, y, cote, cote);
	cairo_clip(cr);
	couleur(cr, fond, 1);
	cairo_paint(cr);

	cairo_save(cr);
	if (dessin == D_PINGOUIN) {
		/* boîte de 118 % du côté, 40 % hors de l'icône à droite, 12 % en haut */
		double e = 1.18 * cote / 110.0;
		cairo_translate(cr, x + 0.22 * cote + 5 * e, y - 0.12 * cote);
		cairo_scale(cr, e, e);
		pingouin(cr);
	} else {
		/* boîte de zoom x 55 % du côté, qui sort de zoom x 13 % à droite et
		 * de zoom x 9 % en haut ; un rien de transparence, comme la maquette */
		cairo_translate(cr, x + cote * (1 - 0.42 * zoom), y - cote * 0.09 * zoom);
		cairo_scale(cr, 0.55 * zoom * cote / 100.0, 0.55 * zoom * cote / 100.0);
		cairo_push_group(cr);
		if (t)
			dessiner(cr, dessin, fond);
		else {
			blanc(cr);
			feuille(cr, false);
		}
		cairo_pop_group_to_source(cr);
		cairo_paint_with_alpha(cr, 0.95);
	}
	cairo_restore(cr);

	if (t)
		etiquette(cr, t->ext, x, y, cote);
	cairo_restore(cr);
}

void zc_icone_dossier(cairo_t *cr, double x, double y, double cote)
{
	if (cote <= 0)
		return;
	/* le pictogramme du dossier (carré de 24), à 58 % du côté, centré */
	double e = 0.58 * cote / 24.0;
	cairo_save(cr);
	cairo_new_path(cr);
	couleur(cr, FOND_DOSSIER, 1);
	cairo_rectangle(cr, x, y, cote, cote);
	cairo_fill(cr);
	cairo_translate(cr, x + (cote - 24 * e) / 2, y + (cote - 24 * e) / 2);
	cairo_scale(cr, e, e);
	blanc(cr);
	cairo_move_to(cr, 3, 6);
	cairo_line_to(cr, 10, 6);
	cairo_line_to(cr, 12, 8);
	cairo_line_to(cr, 21, 8);
	cairo_line_to(cr, 21, 19);
	cairo_line_to(cr, 3, 19);
	cairo_close_path(cr);
	cairo_fill(cr);
	cairo_restore(cr);
}
