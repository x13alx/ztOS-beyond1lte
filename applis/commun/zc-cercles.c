// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les petits cercles, leurs pictogrammes et le menu
 * « ... » (voir zc-cercles.h ; maquettes B10, B18 ; gen6.py : cercle, .pcc,
 * .fbar, .vbar2, .menuplus).
 * Les pictogrammes sont des tracés à nous dans un carré de 24, écrits dans
 * une petite langue de tracé : celle des chemins SVG (M L H V C S Q A Z, en
 * absolu et en relatif), plus O cx cy r (un cercle), R x y l h (un
 * rectangle) et B x y l h r (un rectangle aux coins arrondis). Ceux qui
 * viennent de la maquette en reprennent les tracés, les autres sont dessinés
 * ici dans le même esprit (trait de 1,6, bouts ronds).
 * Mesures : la maquette est à 228 de large ; × 1,58 pour 360 points.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <ctype.h>
#include <stdio.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <pango/pangocairo.h>
#include "zrnmetrocore.h"
#include "zc-cercles.h"
#include "zc-theme.h"

#define PI 3.14159265358979323846

/* ---- la langue de tracé ---- */

struct lecteur { const char *p; };

static void blancs(struct lecteur *l)
{
	while (*l->p == ' ' || *l->p == ',' || *l->p == '\t')
		l->p++;
}

/* Un nombre : « -6-6.5 » en fait deux, « 6.1.9 » aussi (6,1 puis 0,9) */
static bool nombre(struct lecteur *l, double *v)
{
	blancs(l);
	const char *s = l->p;
	char tampon[32];
	size_t n = 0;
	if (*s == '-' || *s == '+')
		tampon[n++] = *s++;
	bool chiffres = false, point = false;
	while (n < sizeof(tampon) - 1) {
		if (isdigit((unsigned char)*s)) {
			chiffres = true;
		} else if (*s == '.' && !point) {
			point = true;
		} else {
			break;
		}
		tampon[n++] = *s++;
	}
	if (!chiffres)
		return false;
	tampon[n] = '\0';
	*v = strtod(tampon, NULL);
	l->p = s;
	return true;
}

/* Un drapeau d'arc : « 0 » ou « 1 », collé ou non au suivant */
static bool drapeau(struct lecteur *l, int *v)
{
	blancs(l);
	if (*l->p != '0' && *l->p != '1')
		return false;
	*v = *l->p++ - '0';
	return true;
}

/* Arc elliptique SVG (de cx0, cy0 à x, y) en arcs de cairo, par le passage
 * du point final au centre (recommandation SVG 1.1, annexe F.6) */
static void arc_svg(cairo_t *cr, double x0, double y0, double rx, double ry, double rot,
                    int grand, int sens, double x, double y)
{
	if (rx == 0 || ry == 0) {
		cairo_line_to(cr, x, y);
		return;
	}
	rx = fabs(rx);
	ry = fabs(ry);
	double phi = rot * PI / 180, c = cos(phi), s = sin(phi);
	double dx = (x0 - x) / 2, dy = (y0 - y) / 2;
	double x1 = c * dx + s * dy, y1 = -s * dx + c * dy;
	double lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry);
	if (lambda > 1) {
		rx *= sqrt(lambda);
		ry *= sqrt(lambda);
	}
	double num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
	double den = rx * rx * y1 * y1 + ry * ry * x1 * x1;
	double k = den > 0 && num > 0 ? sqrt(num / den) : 0;
	if (grand == sens)
		k = -k;
	double cxp = k * rx * y1 / ry, cyp = -k * ry * x1 / rx;
	double cx = c * cxp - s * cyp + (x0 + x) / 2, cy = s * cxp + c * cyp + (y0 + y) / 2;
	double a1 = atan2((y1 - cyp) / ry, (x1 - cxp) / rx);
	double a2 = atan2((-y1 - cyp) / ry, (-x1 - cxp) / rx);
	double da = a2 - a1;
	if (sens && da < 0)
		da += 2 * PI;
	else if (!sens && da > 0)
		da -= 2 * PI;
	cairo_save(cr);
	cairo_translate(cr, cx, cy);
	cairo_rotate(cr, phi);
	cairo_scale(cr, rx, ry);
	if (sens)
		cairo_arc(cr, 0, 0, 1, a1, a1 + da);
	else
		cairo_arc_negative(cr, 0, 0, 1, a1, a1 + da);
	cairo_restore(cr);
}

static void rectangle_arrondi(cairo_t *cr, double x, double y, double l, double h, double r)
{
	cairo_new_sub_path(cr);
	cairo_arc(cr, x + l - r, y + r, r, -PI / 2, 0);
	cairo_arc(cr, x + l - r, y + h - r, r, 0, PI / 2);
	cairo_arc(cr, x + r, y + h - r, r, PI / 2, PI);
	cairo_arc(cr, x + r, y + r, r, PI, 3 * PI / 2);
	cairo_close_path(cr);
}

/* Trace le chemin `d` (rien n'est peint). Faux si le tracé est mal écrit. */
static bool tracer(cairo_t *cr, const char *d)
{
	struct lecteur l = { d };
	double x = 0, y = 0, x0 = 0, y0 = 0, cx2 = 0, cy2 = 0;   /* point courant, début, dernier contrôle */
	char cmd = 0, avant = 0;
	for (;;) {
		blancs(&l);
		if (!*l.p)
			return true;
		if (isalpha((unsigned char)*l.p))
			cmd = *l.p++;
		else if (!cmd)
			return false;
		bool rel = islower((unsigned char)cmd) && cmd != 'z';
		double ox = rel ? x : 0, oy = rel ? y : 0, a[7];
		int fl[2];
		char fait = (char)toupper((unsigned char)cmd);
		switch (fait) {
		case 'M':
			if (!nombre(&l, &a[0]) || !nombre(&l, &a[1]))
				return false;
			x = x0 = ox + a[0];
			y = y0 = oy + a[1];
			cairo_move_to(cr, x, y);
			cmd = rel ? 'l' : 'L';          /* les paires suivantes sont des lignes */
			break;
		case 'L':
			if (!nombre(&l, &a[0]) || !nombre(&l, &a[1]))
				return false;
			x = ox + a[0];
			y = oy + a[1];
			cairo_line_to(cr, x, y);
			break;
		case 'H':
			if (!nombre(&l, &a[0]))
				return false;
			x = ox + a[0];
			cairo_line_to(cr, x, y);
			break;
		case 'V':
			if (!nombre(&l, &a[0]))
				return false;
			y = oy + a[0];
			cairo_line_to(cr, x, y);
			break;
		case 'C':
			for (int i = 0; i < 6; i++)
				if (!nombre(&l, &a[i]))
					return false;
			cairo_curve_to(cr, ox + a[0], oy + a[1], ox + a[2], oy + a[3], ox + a[4], oy + a[5]);
			cx2 = ox + a[2];
			cy2 = oy + a[3];
			x = ox + a[4];
			y = oy + a[5];
			break;
		case 'S': {
			for (int i = 0; i < 4; i++)
				if (!nombre(&l, &a[i]))
					return false;
			/* le premier contrôle : le reflet du dernier, après une courbe */
			bool apres = avant == 'C' || avant == 'S';
			double c1x = apres ? 2 * x - cx2 : x, c1y = apres ? 2 * y - cy2 : y;
			cairo_curve_to(cr, c1x, c1y, ox + a[0], oy + a[1], ox + a[2], oy + a[3]);
			cx2 = ox + a[0];
			cy2 = oy + a[1];
			x = ox + a[2];
			y = oy + a[3];
			break;
		}
		case 'Q':
			for (int i = 0; i < 4; i++)
				if (!nombre(&l, &a[i]))
					return false;
			/* une quadratique en cubique */
			cairo_curve_to(cr, x + 2.0 / 3 * (ox + a[0] - x), y + 2.0 / 3 * (oy + a[1] - y),
				ox + a[2] + 2.0 / 3 * (ox + a[0] - ox - a[2]), oy + a[3] + 2.0 / 3 * (oy + a[1] - oy - a[3]),
				ox + a[2], oy + a[3]);
			x = ox + a[2];
			y = oy + a[3];
			break;
		case 'A':
			if (!nombre(&l, &a[0]) || !nombre(&l, &a[1]) || !nombre(&l, &a[2]) ||
			    !drapeau(&l, &fl[0]) || !drapeau(&l, &fl[1]) || !nombre(&l, &a[3]) || !nombre(&l, &a[4]))
				return false;
			arc_svg(cr, x, y, a[0], a[1], a[2], fl[0], fl[1], ox + a[3], oy + a[4]);
			x = ox + a[3];
			y = oy + a[4];
			break;
		case 'Z':
			cairo_close_path(cr);
			x = x0;
			y = y0;
			cmd = 0;
			break;
		case 'O':                               /* à nous : un cercle */
			if (rel || !nombre(&l, &a[0]) || !nombre(&l, &a[1]) || !nombre(&l, &a[2]))
				return false;
			cairo_new_sub_path(cr);
			cairo_arc(cr, a[0], a[1], a[2], 0, 2 * PI);
			cairo_close_path(cr);
			break;
		case 'R':                               /* à nous : un rectangle */
			if (rel)
				return false;
			for (int i = 0; i < 4; i++)
				if (!nombre(&l, &a[i]))
					return false;
			cairo_rectangle(cr, a[0], a[1], a[2], a[3]);
			break;
		case 'B':                               /* à nous : coins arrondis */
			if (rel)
				return false;
			for (int i = 0; i < 5; i++)
				if (!nombre(&l, &a[i]))
					return false;
			rectangle_arrondi(cr, a[0], a[1], a[2], a[3], a[4]);
			break;
		default:
			return false;
		}
		avant = fait;
	}
}

/* ---- la table des pictogrammes ---- */

/* Une partie : trait (largeur > 0) ou plein (0) */
struct partie { float trait; const char *d; };
struct picto { const char *nom; struct partie p[4]; float tourne; /* degrés, autour du centre */ };

#define T(d)     { 1.6f, d }
#define T2(w, d) { w, d }
#define P(d)     { 0, d }

#define HP      "M4 9h4l5-4v14l-5-4H4z"
#define TEL     "M6.5 3.5l3 3-2 2.5a12 12 0 0 0 7.5 7.5l2.5-2 3 3-2.5 3C10 20 4 14 3.5 6z"
#define COEUR   "M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z"
#define CRAYON  "M4 20h4L19 9l-4-4L4 16z"
#define TUILES  "R4 4 7 7 R13 4 7 7 R4 13 7 7 R13 13 7 7"
#define CROIX   "M6 6l12 12M18 6L6 18"
#define POUBELLE "M5 7h14M7 7l1 13h8l1-13"
#define BOUCLE  "M4 11V8h14l-3-3M20 13v3H6l3 3"
#define MICRO   "B9 3 6 11 3 M6 11a6 6 0 0 0 12 0M12 17v4"

static const struct picto pictos[] = {
	{ "plus", { P("O5 12 1.7 O12 12 1.7 O19 12 1.7") } },
	{ "partager", { T("M12 15V3M7 8l5-5 5 5M5 13v7h14v-7") } },
	{ "favori", { T(COEUR) } },
	{ "favori-plein", { P(COEUR), T(COEUR) } },
	{ "affichage", { P(TUILES) } },
	{ "selection", { T("R4 4 16 16"), T2(1.8f, "M8 12l3 3 5-6") } },
	{ "dossier", { P("M3 6h7l2 2h9v11H3z") } },
	{ "deplacer", { T("M4 12h14M13 7l5 5-5 5") } },
	{ "dupliquer", { T("R8 8 12 12 M4 16V4h12") } },
	{ "renommer", { T(CRAYON) } },
	{ "supprimer", { T("M10 7V4h4v3" POUBELLE) } },
	{ "restaurer", { T(POUBELLE "M12 17v-6M9.5 13.5l2.5-2.5 2.5 2.5") } },
	{ "corbeille", { T("M10 7V4h4v3" POUBELLE "M10.5 10.5v6M13.5 10.5v6") } },
	{ "infos", { T("O12 12 9"), T2(2, "M12 11v6M12 7.5v.5") } },
	{ "chercher", { T2(1.8f, "O10.5 10.5 6 M15 15l5 5") } },
	{ "ajouter", { T2(1.8f, "M12 5v14M5 12h14") } },
	{ "enregistrer", { T("M5 4h11l3 3v13H5z M8 4v5h7V4 M8 20v-6h8v6") } },
	{ "modifier", { T(CRAYON "M13 7l4 4") } },
	{ "annuler", { T2(1.8f, CROIX) } },
	{ "valider", { T2(1.8f, "M5 12.5l4.5 4.5L19 7") } },
	{ "fermer", { T2(1.8f, CROIX) } },
	{ "retour", { T2(1.8f, "M19 12H5M11 6l-6 6 6 6") } },
	{ "actualiser", { T("M19 8a8 8 0 1 0 1 6M19 3v5h-5") } },
	{ "trier", { T("M7 4v16M3.5 16.5L7 20l3.5-3.5M17 20V4M13.5 7.5L17 4l3.5 3.5") } },
	{ "filtrer", { T("M3 5h18l-7 8v6l-4 2v-8z") } },
	{ "liste", { T2(1.8f, "M4 6h16M4 12h16M4 18h16") } },
	{ "tuiles", { P(TUILES) } },
	{ "telecharger", { T("M12 4v11M7 10l5 5 5-5M5 20h14") } },
	{ "lecture", { P("M8 5l11 7-11 7z") } },
	{ "pause", { P("R7 5 3.2 14 R13.8 5 3.2 14") } },
	{ "precedent", { P("M19 5l-10 7 10 7z R5.5 5 2.2 14") } },
	{ "suivant", { P("M5 5l10 7-10 7z R16.3 5 2.2 14") } },
	{ "aleatoire", { T("M3 7h4l10 10h4M3 17h4l3-3M14 10l3-3h4M18 4l3 3-3 3M18 14l3 3-3 3") } },
	{ "repeter", { T(BOUCLE) } },
	{ "repeter-un", { T(BOUCLE), T2(1.4f, "M10.8 11.2l1.6-1.2v4.4") } },
	{ "volume", { T(HP "M16 8.5a5 5 0 0 1 0 7M18.5 6a8.5 8.5 0 0 1 0 12") } },
	{ "muet", { T(HP "M16 9.5l5 5M21 9.5l-5 5") } },
	{ "file", { T("M4 6h12M4 11h12M4 16h8"), P("M17 14l5 3-5 3z") } },
	{ "reglages", { { 0, NULL } } },        /* la roue : dessinée à part */
	{ "appeler", { P(TEL) } },
	{ "raccrocher", { P(TEL) }, 135 },
	{ "message", { T("M4 5h16v11H10l-5 4v-4H4z") } },
	{ "envoyer", { T("M21 3L3 10.5l7 3 3 7z M10 13.5L21 3") } },
	{ "personnes", { T("O9 8 3.2 M3 20c0-3.5 2.7-6 6-6s6 2.5 6 6 O17 9 2.5 M17 14c2.5 0 4.5 2 4.5 5") } },
	{ "pave", { P("O7 5 1.6 O12 5 1.6 O17 5 1.6 O7 10 1.6 O12 10 1.6 O17 10 1.6 "
		"O7 15 1.6 O12 15 1.6 O17 15 1.6 O12 20 1.6") } },
	{ "effacer", { T("M9 6h11v12H9l-6-6z M12 9.5l5 5M17 9.5l-5 5") } },
	{ "micro", { T(MICRO) } },
	{ "micro-coupe", { T(MICRO "M4 4l16 16") } },
	{ "haut-parleur", { T(HP "M16 8.5a5 5 0 0 1 0 7M18.5 6a8.5 8.5 0 0 1 0 12") } },
	{ "bluetooth", { T("M7 7l10 10-5 4V3l5 4L7 17") } },
	{ "rogner", { T("M6 2v16h16M2 6h16v16") } },
	{ "pivoter", { T("M4 12a8 8 0 1 0 3-6.2M4 3v5h5") } },
	{ "retourner", { T("M12 3v18 M9 7L4 17h5z M15 7l5 10h-5z") } },
	{ "lieu", { T("M12 21s-6-6.5-6-11a6 6 0 0 1 12 0c0 4.5-6 11-6 11z"), P("O12 10 2.2") } },
	{ "image", { T("R3 5 18 14 M3 16l5-5 4 4 3-3 6 6") } },
	{ "video", { T("R3 6 13 12 M16 10.5l5-3v9l-5-3z") } },
	{ "musique", { T("M10 17.5V5l10-2v12.5"), P("O7.5 17.5 2.5 O17.5 15.5 2.5") } },
	{ "alarme", { T("O12 13 7 M12 9.5v4l2.5 1.5 M4 5.5l3-2.5M20 5.5l-3-2.5 M7 19.5l-1.5 2M17 19.5l1.5 2") } },
	{ "minuteur", { T("M7 3h10M7 21h10 M8 3v3l4 6 4-6V3 M8 21v-3l4-6 4 6v3") } },
	{ "chrono", { T("O12 13.5 7.5 M12 13.5V10 M10 3h4 M12 3v3 M18 7l1.5-1.5") } },
	{ "monde", { T("O12 12 9 M3 12h18 M12 3c-3 3-3 15 0 18 M12 3c3 3 3 15 0 18") } },
	{ "tour", { T("M6 21V4 M6 4h11l-2 4 2 4H6") } },
	{ "onglets", { T("R4 7 13 13 M8 4h12v12") } },
	{ "accueil", { T("M4 11l8-7 8 7v9h-5v-6h-6v6H4z") } },
	{ "verrou", { T("R5 11 14 9 M8 11V8a4 4 0 0 1 8 0v3") } },
	{ "terminal", { T("R3 4 18 16 M7 9l3 3-3 3 M12 15h5") } },
	/* ajoutés à la veille 5 pour le Calendrier (demande du shell 2) : une
	 * page de calendrier, ses anneaux, sa barre de titre ; « aujourd'hui »
	 * y marque un jour d'un carré plein */
	{ "calendrier", { T("R4 5 16 15 M4 10h16 M8 3v4 M16 3v4"), P("R7 13 2 2 R11 13 2 2 R15 13 2 2 R7 16 2 2 R11 16 2 2") } },
	{ "aujourdhui", { T("R4 5 16 15 M4 10h16 M8 3v4 M16 3v4"), P("R13 13 4 4") } },
};
#define N_PICTOS ((int)(sizeof(pictos) / sizeof(pictos[0])))

static const struct picto *trouver(const char *nom)
{
	if (!nom)
		return NULL;
	for (int i = 0; i < N_PICTOS; i++)
		if (strcmp(pictos[i].nom, nom) == 0)
			return &pictos[i];
	return NULL;
}

bool zc_picto_existe(const char *nom)
{
	return trouver(nom) != NULL;
}

const char *const *zc_pictos(int *n)
{
	static const char *noms[N_PICTOS];
	for (int i = 0; i < N_PICTOS; i++)
		noms[i] = pictos[i].nom;
	if (n)
		*n = N_PICTOS;
	return noms;
}

/* la roue crantée de la maquette : couronne, huit dents carrées */
static void roue(cairo_t *cr)
{
	for (int a = 0; a < 360; a += 45) {
		cairo_save(cr);
		cairo_translate(cr, 12, 12);
		cairo_rotate(cr, a * PI / 180);
		cairo_rectangle(cr, -1.6, -10.4, 3.2, 4);
		cairo_restore(cr);
	}
	cairo_fill(cr);
	cairo_set_line_width(cr, 3);
	cairo_new_sub_path(cr);
	cairo_arc(cr, 12, 12, 6.6, 0, 2 * PI);
	cairo_stroke(cr);
}

/* Dessine dans la couleur courante de cr (blanc, ou noir sur un cercle
 * actif d'une autre appli) */
void zc_picto(cairo_t *cr, const char *nom, double x, double y, double cote)
{
	if (cote <= 0)
		return;
	const struct picto *p = trouver(nom);
	cairo_save(cr);
	cairo_new_path(cr);
	cairo_translate(cr, x, y);
	cairo_scale(cr, cote / 24.0, cote / 24.0);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
	if (!p) {                       /* nom inconnu : un cercle vide */
		cairo_set_line_width(cr, 1.6);
		cairo_arc(cr, 12, 12, 8, 0, 2 * PI);
		cairo_stroke(cr);
	} else if (!p->p[0].d) {
		roue(cr);
	} else {
		if (p->tourne) {
			cairo_translate(cr, 12, 12);
			cairo_rotate(cr, p->tourne * PI / 180);
			cairo_translate(cr, -12, -12);
		}
		for (int i = 0; i < 4 && p->p[i].d; i++) {
			cairo_new_path(cr);
			if (!tracer(cr, p->p[i].d))
				fprintf(stderr, "zc_picto %s : tracé mal écrit\n", nom);
			if (p->p[i].trait > 0) {
				cairo_set_line_width(cr, p->p[i].trait);
				cairo_stroke(cr);
			} else {
				cairo_fill(cr);
			}
		}
	}
	cairo_restore(cr);
}

/* ---- les cercles ---- */

#define ANNEAU          2.5     /* trait de 1,6 à × 1,58 */
#define PICTO_PART      (24.0 / 44.0)
#define ETIQUETTE_CORPS 11.0
#define ETIQUETTE_SOUS  3.0
#define ZC_RANGEE_MAX   8       /* cercles d'une rangée, au plus */
#define ETEINT          0.35

static void couleur(cairo_t *cr, uint32_t rgb, double alpha)
{
	cairo_set_source_rgba(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0,
		(rgb & 0xff) / 255.0, alpha);
}

static void etiquette(cairo_t *cr, const char *cle, double cx, double y, double alpha)
{
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(FONT_REGULAR);
	pango_font_description_set_absolute_size(d, ETIQUETTE_CORPS * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, ZT_(cle), -1);
	int l, h;
	pango_layout_get_size(pl, &l, &h);
	couleur(cr, zc_palette()->encre, alpha);
	cairo_move_to(cr, cx - l / (2.0 * PANGO_SCALE), y);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}

/* zone_g, zone_d : la zone de toucher s'étend d'autant à gauche et à droite
 * du centre (une rangée la borne à mi-chemin de ses voisins, pour que deux
 * zones voisines ne se recouvrent pas) */
static void cercle(cairo_t *cr, const struct zc_cercle *c, double cx, double cy, double d, double zone_g, double zone_d)
{
	if (!c || d <= 0)
		return;
	double alpha = c->eteint ? ETEINT : 1;
	uint32_t accent = zmc.accent ? zmc.accent : 0x0050EF;
	double r = d / 2 - ANNEAU / 2;
	cairo_save(cr);
	cairo_new_path(cr);
	cairo_arc(cr, cx, cy, r, 0, 2 * PI);
	const struct zc_palette *pal = zc_palette();
	if (c->actif)
		couleur(cr, accent, alpha);
	else
		couleur(cr, pal->fond, 0.25 * alpha);   /* un voile du fond, lisible sur une photo */
	cairo_fill_preserve(cr);
	couleur(cr, pal->encre, alpha);
	cairo_set_line_width(cr, ANNEAU);
	cairo_stroke(cr);
	double pc = d * PICTO_PART;
	couleur(cr, c->actif ? 0xffffff : pal->encre, alpha);   /* blanc sur l'accent, dans les deux thèmes */
	zc_picto(cr, c->picto, cx - pc / 2, cy - pc / 2, pc);
	if (c->etiquette && c->etiquette[0])
		etiquette(cr, c->etiquette, cx, cy + d / 2 + ETIQUETTE_SOUS, alpha);
	cairo_restore(cr);
	if (!c->eteint) {
		double zh = ZC_CERCLE_TOUCHER > d ? ZC_CERCLE_TOUCHER : d;
		zmc_add_hit(cx - zone_g, cy - zh / 2, zone_g + zone_d, zh, c->action, c->arg);
	}
}

void zc_cercle(cairo_t *cr, const struct zc_cercle *c, double cx, double cy, double diametre)
{
	double z = (ZC_CERCLE_TOUCHER > diametre ? ZC_CERCLE_TOUCHER : diametre) / 2;
	cercle(cr, c, cx, cy, diametre, z, z);
}

static bool avec_etiquettes(const struct zc_cercle *c, int n)
{
	for (int i = 0; i < n; i++)
		if (c[i].etiquette && c[i].etiquette[0])
			return true;
	return false;
}

/* La largeur d'une étiquette, dans la langue de l'écran (0 sans étiquette). */
static double largeur_etiquette(const struct zc_cercle *c)
{
	if (!c->etiquette || !c->etiquette[0])
		return 0;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
	cairo_t *cr = cairo_create(s);
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(FONT_REGULAR);
	pango_font_description_set_absolute_size(d, ETIQUETTE_CORPS * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, ZT_(c->etiquette), -1);
	int l, h;
	pango_layout_get_size(pl, &l, &h);
	g_object_unref(pl);
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	return l / (double)PANGO_SCALE;
}

#define ETIQUETTE_JOUR 6.0      /* au moins 6 points entre deux étiquettes */

/* Les centres d'une rangée, depuis le premier : le pas entre deux voisins est
 * celui de la maquette (54), ou plus si leurs étiquettes ne tiennent pas.
 * Rend la largeur, du bord gauche du premier cercle au bord droit du
 * dernier ; *deborde : ce que la dernière étiquette dépasse à droite. */
static double centres(const struct zc_cercle *c, int n, double *x, double *deborde)
{
	double l[ZC_RANGEE_MAX], pas_min = ZC_CERCLE_D + ZC_CERCLE_ECART;
	for (int i = 0; i < n; i++)
		l[i] = largeur_etiquette(&c[i]);
	x[0] = 0;
	for (int i = 1; i < n; i++) {
		double pas = (l[i - 1] + l[i]) / 2 + ETIQUETTE_JOUR;
		x[i] = x[i - 1] + (pas > pas_min ? pas : pas_min);
	}
	*deborde = l[n - 1] > ZC_CERCLE_D ? (l[n - 1] - ZC_CERCLE_D) / 2 : 0;
	return x[n - 1] + ZC_CERCLE_D;
}

/* gauche : bord gauche du premier cercle */
static double rangee(cairo_t *cr, const struct zc_cercle *c, int n, double gauche, double y)
{
	if (!c || n <= 0)
		return 0;
	if (n > ZC_RANGEE_MAX)
		n = ZC_RANGEE_MAX;
	double x[ZC_RANGEE_MAX], deborde;
	centres(c, n, x, &deborde);
	const double demi = (ZC_CERCLE_D + ZC_CERCLE_ECART) / 2;
	for (int i = 0; i < n; i++) {
		double g = i > 0 ? (x[i] - x[i - 1]) / 2 : demi;
		double d = i < n - 1 ? (x[i + 1] - x[i]) / 2 : demi;
		cercle(cr, &c[i], gauche + ZC_CERCLE_D / 2 + x[i], y + ZC_CERCLE_D / 2, ZC_CERCLE_D, g, d);
	}
	return avec_etiquettes(c, n) ? ZC_RANGEE_H : ZC_CERCLE_D;
}

double zc_cercles(cairo_t *cr, const struct zc_cercle *c, int n, double droite, double y)
{
	if (!c || n <= 0)
		return 0;
	double x[ZC_RANGEE_MAX], deborde;
	double l = centres(c, n > ZC_RANGEE_MAX ? ZC_RANGEE_MAX : n, x, &deborde);
	/* calée à droite par son dernier cercle ; une dernière étiquette plus
	 * large que lui peut entrer dans la marge, pas sortir de l'écran */
	double gauche = droite - l, trop = droite + deborde - (zmc.width - 4);
	if (trop > 0)
		gauche -= trop;
	return rangee(cr, c, n, gauche, y);
}

double zc_cercles_centres(cairo_t *cr, const struct zc_cercle *c, int n, double cx, double y)
{
	if (!c || n <= 0)
		return 0;
	double x[ZC_RANGEE_MAX], deborde;
	int m = n > ZC_RANGEE_MAX ? ZC_RANGEE_MAX : n;
	centres(c, m, x, &deborde);
	/* le milieu de la rangée (entre les centres extrêmes) sur cx */
	return rangee(cr, c, n, cx - (x[m - 1] / 2) - ZC_CERCLE_D / 2, y);
}

/* ---- le menu « ... » ---- */

#define MENU_HAUT       13.0    /* padding 8 */
#define MENU_SOUS_RANG  10.0    /* padding 6 */
#define MENU_BAS        16.0    /* padding 10 */
#define LIGNE_CORPS     20.0    /* 12,5 en léger */
#define LIGNE_H         41.0    /* 26 de haut avec son padding */
#define LIGNE_GAUCHE    22.0    /* padding 14 */
#define MENU_VOILE      0.6

/* le contenu du panneau, son haut en y : fond, cercles, lignes, et leurs zones */
static void panneau(cairo_t *cr, const struct zc_menu *m, double y, double h)
{
	double rang = m->n_cercles > 0 ? ZC_CERCLE_D + MENU_SOUS_RANG : 0;
	couleur(cr, zc_palette()->panneau, 1);
	cairo_rectangle(cr, 0, y, zmc.width, h);
	cairo_fill(cr);
	if (m->n_cercles > 0)
		zc_cercles(cr, m->cercles, m->n_cercles, zmc.width - ZMC_MARGIN, y + MENU_HAUT);
	double ly = y + MENU_HAUT + rang;
	for (int i = 0; i < m->n_lignes; i++) {
		PangoLayout *pl = pango_cairo_create_layout(cr);
		PangoFontDescription *d = pango_font_description_from_string(FONT_LIGHT);
		pango_font_description_set_absolute_size(d, LIGNE_CORPS * PANGO_SCALE);
		pango_layout_set_font_description(pl, d);
		pango_font_description_free(d);
		pango_layout_set_text(pl, ZT_(m->lignes[i] ? m->lignes[i] : ""), -1);
		pango_layout_set_width(pl, (int)((zmc.width - 2 * LIGNE_GAUCHE) * PANGO_SCALE));
		pango_layout_set_ellipsize(pl, PANGO_ELLIPSIZE_END);
		int lw, lh;
		pango_layout_get_size(pl, &lw, &lh);
		couleur(cr, zc_palette()->encre, 1);
		cairo_move_to(cr, LIGNE_GAUCHE, ly + (LIGNE_H - lh / (double)PANGO_SCALE) / 2);
		pango_cairo_show_layout(cr, pl);
		g_object_unref(pl);
		zmc_add_hit(0, ly, zmc.width, LIGNE_H, m->action_ligne, i);
		ly += LIGNE_H;
	}
}

/* ---- la montée du menu (zc-mouvements.h) ----
 * Pendant 250 ms, la page porte le voile et les zones finales, mais pas le
 * panneau : .overlay colle par le GPU une image du panneau (faite une fois,
 * opaque) qui monte du bas ; puis la page est redessinée une fois, panneau
 * compris. */
#define MONTEE_MS 250
static uint32_t montee_debut;
static bool montee;                     /* demandée, en cours */
static cairo_surface_t *image_panneau;  /* gardée : le GPU reconnaît une texture à son adresse */
static unsigned image_revision;
static double image_y, image_h;         /* sur la page */
static int image_pour;                  /* la montée pour laquelle l'image est faite */
static int montee_numero;

static double montee_part(uint32_t ms)
{
	double u = (double)(uint32_t)(ms - montee_debut) / MONTEE_MS;
	if (u >= 1)
		return 1;
	return 1 - (1 - u) * (1 - u) * (1 - u);    /* sortie douce */
}

static void montee_pas(void)
{
	if (montee && (uint32_t)(zmc_now_ms() - montee_debut) < MONTEE_MS)
		return;
	montee = false;
	zmc_on_frame(NULL);
	zmc_redraw();
}

void zc_menu_monter(void)
{
	montee = true;
	montee_debut = zmc_now_ms();
	montee_numero++;
	zmc_on_frame(montee_pas);
}

void zc_menu_overlay(void)
{
	if (!montee || !image_panneau || image_pour != montee_numero)
		return;
	double d = image_h * (1 - montee_part(zmc_now_ms()));   /* ce qui est encore sous le bas */
	double e = cairo_image_surface_get_width(image_panneau) / (double)zmc.width;
	double y = image_y - zmc.scroll + d, h = image_h - d;
	if (h <= 0)
		return;
	const double coins[4][3] = { { 0, y, 0 }, { zmc.width, y, 0 }, { 0, y + h, 0 }, { zmc.width, y + h, 0 } };
	zmc_gpu_quad_region(image_panneau, image_revision, 0, 0, zmc.width * e, h * e, coins, 1);
}

void zc_menu(cairo_t *cr, const struct zc_menu *m)
{
	if (!m)
		return;
	double pied = zmc.app && zmc.app->footer ? zmc.app->footer(NULL, zmc.page) : 0;
	double bas = zmc.scroll + zmc.height - zmc.safe_bottom - pied;
	double rang = m->n_cercles > 0 ? ZC_CERCLE_D + MENU_SOUS_RANG : 0;
	double h = MENU_HAUT + rang + m->n_lignes * LIGNE_H + MENU_BAS;
	double y = bas - h;

	cairo_save(cr);
	couleur(cr, zc_palette()->fond, MENU_VOILE);   /* le reste de la page, voilé */
	cairo_paint(cr);
	cairo_restore(cr);

	/* toutes les zones sont reprises : le premier trouvé l'emporte, donc les
	 * cercles et les lignes d'abord, le voile en dernier */
	zmc.n_hits = 0;
	bool en_montee = montee && (uint32_t)(zmc_now_ms() - montee_debut) < MONTEE_MS;
	if (en_montee && image_pour != montee_numero) {
		/* l'image du panneau, une fois par montée */
		int e = zmc.scale > 0 ? zmc.scale : 1;
		int lp = (int)ceil(zmc.width * e), hp = (int)ceil(h * e);
		if (!image_panneau || cairo_image_surface_get_width(image_panneau) != lp ||
		    cairo_image_surface_get_height(image_panneau) != hp) {
			if (image_panneau)
				cairo_surface_destroy(image_panneau);
			image_panneau = cairo_image_surface_create(CAIRO_FORMAT_RGB24, lp, hp);
		}
		cairo_t *ic = cairo_create(image_panneau);
		cairo_scale(ic, e, e);
		cairo_translate(ic, 0, -y);
		panneau(ic, m, y, h);
		cairo_destroy(ic);
		cairo_surface_flush(image_panneau);
		image_revision++;
		image_pour = montee_numero;
		image_y = y;
		image_h = h;
		zmc.n_hits = 0;                 /* les zones, une seule fois : ci-dessous */
	}
	if (en_montee) {
		/* les zones finales, sans dessin : une surface jetable reçoit le panneau */
		cairo_surface_t *rien = cairo_surface_create_similar(cairo_get_target(cr), CAIRO_CONTENT_COLOR, 1, 1);
		cairo_t *rc = cairo_create(rien);
		panneau(rc, m, y, h);
		cairo_destroy(rc);
		cairo_surface_destroy(rien);
	} else {
		panneau(cr, m, y, h);
	}
	/* ailleurs, et sur le fond du panneau : fermer */
	zmc_add_hit(0, 0, zmc.width, 1e6, m->action_fermer, 0);
}
