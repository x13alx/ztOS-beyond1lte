// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le dessin du pavé à astérisques qui ne dépend de rien
 * (voir zc-pin.h, maquette B5, prototype-code-pin.html). Les deux courbes
 * (saut, tremblement) et le tracé d'un astérisque : cairo seul, ni le cœur ni
 * Wayland, pour que le shell (code de verrouillage) s'en serve aussi.
 * Le reste du pavé, lié au cœur, est dans zc-pin.c.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "zc-pin.h"

/* le saut : sommet à 45 % (90 ms), creux à 75 % (150 ms) */
#define SAUT_SOMMET 0.45
#define SAUT_CREUX  0.75
#define SAUT_HAUT   0.20     /* monte de 20 % de son côté */
#define SAUT_GROS   1.28
#define SAUT_PETIT  0.96
#define TREMBLE_POINTS 9.0

/* Courbe de Bézier cubique d'une transition (0,0) (x1,y1) (x2,y2) (1,1) :
 * la hauteur pour l'abscisse u, par dichotomie (trente pas, toujours les
 * mêmes). */
static double courbe(double x1, double y1, double x2, double y2, double u)
{
	if (u <= 0)
		return 0;
	if (u >= 1)
		return 1;
	double bas = 0, haut = 1, t = u;
	for (int i = 0; i < 30; i++) {
		t = (bas + haut) / 2;
		double x = 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t;
		if (x < u)
			bas = t;
		else
			haut = t;
	}
	return 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t;
}

static double sortie_douce(double u) { return courbe(0.0, 0.0, 0.58, 1.0, u); }
static double douce(double u)        { return courbe(0.25, 0.1, 0.25, 1.0, u); }

/* montee : part du côté de l'astérisque, vers le haut ; echelle : 1 au repos */
void zc_pin_saut(double t, double *montee, double *echelle)
{
	double m = 0, e = 1;
	if (t > 0 && t < SAUT_SOMMET) {
		double k = sortie_douce(t / SAUT_SOMMET);
		m = SAUT_HAUT * k;
		e = 1 + (SAUT_GROS - 1) * k;
	} else if (t >= SAUT_SOMMET && t < SAUT_CREUX) {
		double k = douce((t - SAUT_SOMMET) / (SAUT_CREUX - SAUT_SOMMET));
		m = SAUT_HAUT * (1 - k);
		e = SAUT_GROS + (SAUT_PETIT - SAUT_GROS) * k;
	} else if (t >= SAUT_CREUX && t < 1) {
		double k = douce((t - SAUT_CREUX) / (1 - SAUT_CREUX));
		e = SAUT_PETIT + (1 - SAUT_PETIT) * k;
	}
	if (montee)
		*montee = m;
	if (echelle)
		*echelle = e;
}

/* trois allers-retours : 9 points à gauche, à droite, à gauche, à droite, à
 * gauche, aux instants clés de la maquette */
double zc_pin_tremblement(double t)
{
	static const double quand[] = { 0, 0.16, 0.33, 0.50, 0.66, 0.83, 1 };
	static const double ou[] = { 0, -1, 1, -1, 1, -1, 0 };
	for (int i = 0; i < 6; i++)
		if (t >= quand[i] && t < quand[i + 1]) {
			double k = douce((t - quand[i]) / (quand[i + 1] - quand[i]));
			return (ou[i] + (ou[i + 1] - ou[i]) * k) * TREMBLE_POINTS;
		}
	return 0;
}

/* Un astérisque, son centre en (cx, cy) : trois traits par le centre, à 90°,
 * 30° et 150° ; boîte de 24, demi-longueur 7,6, épaisseur 4,4, bouts ronds.
 * (Déclaré dans zc-pin.h, version 1.1.) */
void zc_pin_asterisque(cairo_t *cr, double cx, double cy, double cote, uint32_t rgb)
{
	static const double dx[3] = { 0.0, 0.86602540378443865, -0.86602540378443865 };
	static const double dy[3] = { 1.0, 0.5, 0.5 };
	double r = 7.6 / 24.0 * cote;
	cairo_save(cr);
	cairo_new_path(cr);
	cairo_set_source_rgb(cr, ((rgb >> 16) & 0xff) / 255.0, ((rgb >> 8) & 0xff) / 255.0,
		(rgb & 0xff) / 255.0);
	cairo_set_line_width(cr, 4.4 / 24.0 * cote);
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
	for (int i = 0; i < 3; i++) {
		cairo_move_to(cr, cx - dx[i] * r, cy - dy[i] * r);
		cairo_line_to(cr, cx + dx[i] * r, cy + dy[i] * r);
	}
	cairo_stroke(cr);
	cairo_restore(cr);
}
