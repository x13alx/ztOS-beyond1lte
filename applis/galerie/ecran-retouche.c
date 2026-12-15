// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : l'écran de retouche (maquette B13). L'image, le cadre de
 * rognage et ses quatre poignées ; trois cercles (rogner, pivoter,
 * retourner) ; « annuler » et « enregistrer » en bas. Enregistrer demande,
 * comme sous Windows : une copie, ou remplacer l'original. Remplacer met
 * d'abord l'original à la corbeille de 30 jours (étude, question 8) : une
 * retouche reste rattrapable. Pour HEIC, AVIF, WEBP et GIF, seule la copie
 * (en JPEG) est proposée.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "ecran.h"
#include "zc-cercles.h"

#define HAUT		56.0	/* au-dessus de l'image */
#define BAS		150.0	/* sous l'image : cercles et barre */
#define POIGNEE		22.0	/* longueur d'un coin du cadre */
#define PRISE		34.0	/* rayon où un doigt prend un coin */
#define MIN_PART	0.1	/* le cadre ne descend pas sous 10 % */

static struct {
	uint32_t id;
	int retour;
	char chemin[4400], format[8];
	struct gal_retouche r, r0;
	bool rogner, menu;
	const char *avis;	/* une phrase à dire (menu d'une ligne), puis retour */
	bool avis_reste;	/* rien n'a été écrit : après l'avis, on reste sur la retouche */
	int doigt, poignee;	/* 0 à 3 : un coin (hg, hd, bg, bd) ; 4 : tout le cadre */
	double x0, y0;
} ed = { .doigt = -1 };

static bool a_l_ecran(void) {
	return zmc.display != NULL;
}

/* Le cadre de rognage est posé sur le GPU (.overlay) quand il y a un écran
 * (ou un écran simulé) : le déplacer ne demande qu'une image d'écran, pas la
 * page, où l'image est tournée et mise à l'échelle par cairo (1,5 à 2 images
 * par seconde au doigt : suite de 20 h 50, point 3). Sans écran (les rendus),
 * cairo le dessine dans la page. */
static bool cadre_gpu(void) {
	return a_l_ecran() || galerie_ecran_simule;
}

static int redessins;

static void redessiner(void) {
	if (a_l_ecran()) zmc_redraw();
	redessins++;
}

static void presenter(void) {
	if (a_l_ecran()) zmc_present();
}

int retouche_essai_redessins(void) {
	return redessins;
}

bool retouche_possible(const char *format) {
	return format && format[0] && strcmp(format, "gif") != 0;	/* une image animée perdrait ses images */
}

void retouche_ouvrir(uint32_t id, const char *chemin, const char *format, int retour) {
	ed.id = id;
	ed.retour = retour;
	snprintf(ed.chemin, sizeof(ed.chemin), "%s", chemin);
	snprintf(ed.format, sizeof(ed.format), "%s", format);
	gal_retouche_neutre(&ed.r);
	ed.rogner = true;
	ed.menu = false;
	ed.avis = NULL;
	ed.avis_reste = false;
	ed.doigt = -1;
	if (a_l_ecran()) zmc_go(P_EDIT, 1);
	else zmc.page = P_EDIT;
}

const char *retouche_avis(void) {
	return ed.avis;
}

const char *retouche_chemin(void) {
	return ed.chemin;
}

const struct gal_retouche *retouche_etat(void) {
	return &ed.r;
}

/* Où l'image retouchée (avant rognage) se pose sur l'écran. */
void retouche_cadre(double *x, double *y, double *w, double *h) {
	*x = *y = *w = *h = 0;
	cairo_surface_t *s = vig_entiere(ed.id);
	if (!s) return;
	double sw = cairo_image_surface_get_width(s), sh = cairo_image_surface_get_height(s);
	cairo_surface_destroy(s);
	if (ed.r.quarts % 2) {
		double t = sw;
		sw = sh;
		sh = t;
	}
	double zl = zmc.width - 2 * ZMC_MARGIN, zh = zmc.height - zmc.safe_bottom - HAUT - BAS;
	double k = zl / sw < zh / sh ? zl / sw : zh / sh;
	*w = sw * k;
	*h = sh * k;
	*x = (zmc.width - *w) / 2;
	*y = HAUT + (zh - *h) / 2;
}

/* La photo est posée par le GPU (.overlay) sauf sous un menu ou un avis,
 * que la page dessine par-dessus elle : la page n'a alors que son aperçu au
 * quart (voilé à 60 %, il suffit), pas la photo entière tournée et mise à
 * l'échelle par cairo (46 ms au banc par dessin : suite de 20 h 50, point 7). */
static bool photo_gpu(void) {
	return cadre_gpu() && !ed.avis && !ed.menu;
}

double retouche_dessiner(cairo_t *cr) {
	double x, y, w, h;
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	cairo_surface_t *s = photo_gpu() ? NULL : cadre_gpu() ? vig_apercu(ed.id) : vig_entiere(ed.id);
	retouche_cadre(&x, &y, &w, &h);
	if (s && w > 0) {
		double sw = cairo_image_surface_get_width(s), sh = cairo_image_surface_get_height(s);
		double k = (ed.r.quarts % 2 ? h : w) / sw;
		cairo_save(cr);
		cairo_translate(cr, x + w / 2, y + h / 2);
		if (ed.r.miroir) cairo_scale(cr, -1, 1);	/* après la rotation, sur l'image tournée */
		cairo_rotate(cr, ed.r.quarts * M_PI / 2);
		cairo_scale(cr, k, k);
		cairo_set_source_surface(cr, s, -sw / 2, -sh / 2);
		cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
		cairo_paint(cr);
		cairo_restore(cr);
	}
	if (s) cairo_surface_destroy(s);
	if (ed.rogner && w > 0 && !cadre_gpu()) {
		double cx0 = x + ed.r.x0 * w, cy0 = y + ed.r.y0 * h, cx1 = x + ed.r.x1 * w, cy1 = y + ed.r.y1 * h;
		cairo_save(cr);
		cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
		cairo_rectangle(cr, x, y, w, h);
		cairo_rectangle(cr, cx0, cy0, cx1 - cx0, cy1 - cy0);
		cairo_set_source_rgba(cr, 0, 0, 0, 0.6);
		cairo_fill(cr);
		cairo_restore(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_set_line_width(cr, 1.5);
		cairo_rectangle(cr, cx0, cy0, cx1 - cx0, cy1 - cy0);
		cairo_stroke(cr);
		cairo_set_line_width(cr, 4);
		const double cx[4] = { cx0, cx1, cx0, cx1 }, cy[4] = { cy0, cy0, cy1, cy1 };
		for (int k = 0; k < 4; k++) {
			double sx = k % 2 ? -1 : 1, sy = k < 2 ? 1 : -1;
			cairo_move_to(cr, cx[k] + sx * POIGNEE, cy[k]);
			cairo_line_to(cr, cx[k], cy[k]);
			cairo_line_to(cr, cx[k], cy[k] + sy * POIGNEE);
			cairo_stroke(cr);
		}
	}
	struct zc_cercle c[3] = {
		{ .picto = "rogner", .etiquette = "crop", .action = ACT_E_ROGNER, .actif = ed.rogner },
		{ .picto = "pivoter", .etiquette = "rotate", .action = ACT_E_PIVOTER },
		{ .picto = "retourner", .etiquette = "flip", .action = ACT_E_RETOURNER },
	};
	double yb = zmc.height - zmc.safe_bottom - BAS + 18;
	zc_cercles_centres(cr, c, 3, zmc.width / 2, yb);
	double yl = zmc.height - zmc.safe_bottom - 44;
	zmc_set_rgb(cr, 0xaaaaaa);
	zmc_text(cr, "cancel", FONT_SEMILIGHT, 18, ZMC_MARGIN + 4, yl + 10, 0);
	zmc_add_hit(0, yl, zmc.width / 2, 44, ACT_E_ANNULER, 0);
	double l = zmc_text_width("save", FONT_SEMILIGHT, 18);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text(cr, "save", FONT_SEMILIGHT, 18, zmc.width - ZMC_MARGIN - 4 - l, yl + 10, 0);
	zmc_add_hit(zmc.width / 2, yl, zmc.width / 2, 44, ACT_E_ENREGISTRER, 0);
	if (ed.avis) {
		/* l'avis en entier, sur plusieurs lignes (une ligne de zc_menu le
		 * couperait) ; un toucher n'importe où le ferme */
		double l = zmc.width - 2 * ZMC_MARGIN, bas = zmc.height - zmc.safe_bottom;
		cairo_set_source_rgba(cr, 0, 0, 0, 0.6);
		cairo_paint(cr);
		cairo_surface_t *essai = cairo_image_surface_create(CAIRO_FORMAT_A8, 1, 1);
		cairo_t *ce = cairo_create(essai);
		double h = zmc_text(ce, ed.avis, FONT_LIGHT, 20, 0, 0, l);
		cairo_destroy(ce);
		cairo_surface_destroy(essai);
		cairo_set_source_rgb(cr, 0x1f / 255.0, 0x1f / 255.0, 0x1f / 255.0);
		cairo_rectangle(cr, 0, bas - h - 48, zmc.width, h + 48);
		cairo_fill(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text(cr, ed.avis, FONT_LIGHT, 20, ZMC_MARGIN, bas - h - 24, l);
		zmc.n_hits = 0;
		zmc_add_hit(0, 0, zmc.width, zmc.height, ACT_E_FERMER, 0);
	} else if (ed.menu) {
		static const char *const lignes[] = { "save a copy", "replace the original" };
		bool remplacer = !strcmp(ed.format, "jpeg") || !strcmp(ed.format, "png");
		struct zc_menu m = { .lignes = lignes, .n_lignes = remplacer ? 2 : 1, .action_ligne = ACT_E_LIGNE,
			.action_fermer = ACT_E_FERMER };
		zc_menu(cr, &m);
	}
	return zmc.height;
}

/* ---- enregistrer ---- */

enum { RETOUCHE_PAS_REMPLACE = 2, RETOUCHE_NOM_PRIS = 3 };

static int ecrire(bool remplacer) {
	char dossier[4096], nom[1024], sortie[1100], libre[1100];
	if (gal_coupe_chemin(ed.chemin, dossier, sizeof(dossier), nom, sizeof(nom)) < 0) return -1;
	/* le nom de la copie, avec l'extension de ce qui est écrit */
	if (strcmp(gal_retouche_format(ed.format), "jpeg") == 0 && strcmp(ed.format, "jpeg") != 0) {
		char *point = strrchr(nom, '.');
		if (point) *point = 0;
		snprintf(sortie, sizeof(sortie), "%.1000s.jpg", nom);
	} else {
		snprintf(sortie, sizeof(sortie), "%s", nom);
	}
	int dfd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (dfd < 0) return -1;
	int r = gal_nom_libre(dfd, sortie, ZT_("edited"), libre, sizeof(libre));
	if (r == 0) r = gal_retoucher(ed.chemin, &ed.r, dossier, libre);
	if (r == 0 && remplacer) {
		/* l'original à la corbeille, puis la retouche prend son nom ; si
		 * l'une des deux étapes échoue, la copie reste et l'écran le dit
		 * (revue du shell 6, défaut 6 : il se taisait) */
		struct gal *g = galerie_base();
		if (!g || gal_corbeille_jeter(g, ed.id) != 0) r = RETOUCHE_PAS_REMPLACE;
		else if (renameat2(dfd, libre, dfd, nom, RENAME_NOREPLACE) < 0) r = RETOUCHE_NOM_PRIS;
	}
	close(dfd);
	return r;
}

static void fini(void) {
	ed.menu = false;
	travail_balayer();
	galerie_recharger();
	if (a_l_ecran()) zmc_go(ed.retour, -1);
	else zmc.page = ed.retour;
}

void retouche_activer(int action, int arg) {
	switch (action) {
	case ACT_E_ROGNER:
		ed.rogner = !ed.rogner;
		if (!ed.rogner) {	/* sans le cadre, pas de rognage */
			ed.r.x0 = ed.r.y0 = 0;
			ed.r.x1 = ed.r.y1 = 1;
		}
		break;
	case ACT_E_PIVOTER: gal_retouche_pivoter(&ed.r); break;
	case ACT_E_RETOURNER: gal_retouche_retourner(&ed.r); break;
	case ACT_E_ANNULER: retouche_retour(); return;
	case ACT_E_ENREGISTRER:
		if (gal_retouche_vide(&ed.r)) {
			retouche_retour();
			return;
		}
		ed.menu = true;
		break;
	case ACT_E_FERMER:
		ed.menu = false;
		if (ed.avis) {	/* l'avis lu */
			ed.avis = NULL;
			if (!ed.avis_reste) {
				fini();
				return;
			}
			ed.avis_reste = false;
		}
		break;
	case ACT_E_LIGNE: {
		ed.menu = false;
		int e = ecrire(arg == 1);
		if (e == 0) {
			fini();
			return;
		}
		ed.avis = e == RETOUCHE_PAS_REMPLACE ? "The original could not be replaced: the edited copy is beside it." :
			e == RETOUCHE_NOM_PRIS ? "The original is in the trash; its name was taken, the edit keeps its own." :
			"The edit could not be saved.";
		if (e < 0) {	/* rien d'écrit : on reste sur la retouche */
			redessiner();
			ed.avis_reste = true;
		}
		break;
	}
	}
	redessiner();
}

bool retouche_retour(void) {
	if (ed.menu) {
		ed.menu = false;
		redessiner();
		return true;
	}
	if (a_l_ecran()) zmc_go(ed.retour, -1);
	else zmc.page = ed.retour;
	return true;
}

/* ---- le cadre sur le GPU ---- */

/* Un rectangle noir à 60 % : un pixel noir opaque, posé en quad à 0,6. */
static void voile(double x, double y, double w, double h) {
	static cairo_surface_t *noir;
	if (w <= 0 || h <= 0) return;
	if (!noir) {
		noir = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
		cairo_surface_flush(noir);
		*(uint32_t *)cairo_image_surface_get_data(noir) = 0xff000000u;
		cairo_surface_mark_dirty(noir);
	}
	const double c[4][3] = { { x, y, 0 }, { x + w, y, 0 }, { x, y + h, 0 }, { x + w, y + h, 0 } };
	zmc_gpu_quad(noir, 1, c, 0.6);
}

static void trait(double x, double y, double w, double h) {
	zmc_gpu_rect(x, y, w, h, 1, 1, 1);
}

/* La photo sur le GPU, tournée et retournée en échangeant les coins du quad :
 * coin de l'image (haut gauche, haut droit, bas gauche, bas droit) -> coin
 * du rectangle à l'écran, pour 0 à 3 quarts de tour (sens des aiguilles) ;
 * le miroir (après la rotation, comme dans cairo) échange gauche et droite. */
static void photo_par_dessus(double x, double y, double w, double h) {
	static const int tour[4][4] = { { 0, 1, 2, 3 }, { 1, 3, 0, 2 }, { 3, 2, 1, 0 }, { 2, 0, 3, 1 } };
	const double ecran[4][2] = { { x, y }, { x + w, y }, { x, y + h }, { x + w, y + h } };
	double c[4][3];
	int q = ((ed.r.quarts % 4) + 4) % 4;
	for (int k = 0; k < 4; k++) {
		int e = tour[q][k];
		if (ed.r.miroir) e ^= 1;
		c[k][0] = ecran[e][0];
		c[k][1] = ecran[e][1];
		c[k][2] = 0;
	}
	int tl, th;
	unsigned t = vig_texture(ed.id, &tl, &th);
	if (t) {
		zmc_gpu_texture_draw(t, c, 1);
		return;
	}
	/* pas encore pleine : l'aperçu, et la texture continue de se remplir */
	cairo_surface_t *s = vig_apercu(ed.id);
	if (s) {
		zmc_gpu_quad(s, ed.id * 2 + 1, c, 1);
		cairo_surface_destroy(s);
	}
	uint32_t id = ed.id;
	if (vig_televerser(&id, 1, 4.0)) presenter();
}

void retouche_par_dessus(void) {
	double x, y, w, h;
	if (zmc.page != P_EDIT || !photo_gpu()) return;
	retouche_cadre(&x, &y, &w, &h);
	if (w <= 0) return;
	photo_par_dessus(x, y, w, h);
	if (!ed.rogner) return;
	double cx0 = x + ed.r.x0 * w, cy0 = y + ed.r.y0 * h, cx1 = x + ed.r.x1 * w, cy1 = y + ed.r.y1 * h;
	/* l'image hors du cadre, voilée : quatre rectangles autour */
	voile(x, y, w, cy0 - y);
	voile(x, cy1, w, y + h - cy1);
	voile(x, cy0, cx0 - x, cy1 - cy0);
	voile(cx1, cy0, x + w - cx1, cy1 - cy0);
	/* le cadre (1,5 point) et ses coins (4 points sur 22) */
	const double l = 1.5, e = 4;
	trait(cx0 - l / 2, cy0 - l / 2, cx1 - cx0 + l, l);
	trait(cx0 - l / 2, cy1 - l / 2, cx1 - cx0 + l, l);
	trait(cx0 - l / 2, cy0 - l / 2, l, cy1 - cy0 + l);
	trait(cx1 - l / 2, cy0 - l / 2, l, cy1 - cy0 + l);
	const double px[4] = { cx0, cx1, cx0, cx1 }, py[4] = { cy0, cy0, cy1, cy1 };
	for (int k = 0; k < 4; k++) {
		double sx = k % 2 ? -1 : 1, sy = k < 2 ? 1 : -1;
		double ax = sx > 0 ? px[k] - e / 2 : px[k] - POIGNEE, ay = sy > 0 ? py[k] - e / 2 : py[k] - POIGNEE;
		trait(ax, py[k] - e / 2, POIGNEE + e / 2, e);	/* la branche horizontale */
		trait(px[k] - e / 2, ay, e, POIGNEE + e / 2);	/* la verticale */
	}
}

/* ---- le cadre sous le doigt ---- */

static double borne(double v, double a, double b) {
	return v < a ? a : v > b ? b : v;
}

bool retouche_doigt(int phase, int id, double x, double y, uint32_t quand) {
	double ix, iy, iw, ih;
	if (zmc.page != P_EDIT) return false;
	retouche_cadre(&ix, &iy, &iw, &ih);
	if (phase == 0) {
		if (!ed.rogner || ed.menu || ed.doigt >= 0 || iw <= 0) return false;
		const double px[4] = { ed.r.x0, ed.r.x1, ed.r.x0, ed.r.x1 }, py[4] = { ed.r.y0, ed.r.y0, ed.r.y1, ed.r.y1 };
		ed.poignee = -1;
		for (int k = 0; k < 4 && ed.poignee < 0; k++) {
			double dx = x - (ix + px[k] * iw), dy = y - (iy + py[k] * ih);
			if (dx * dx + dy * dy <= PRISE * PRISE) ed.poignee = k;
		}
		if (ed.poignee < 0 && x > ix + ed.r.x0 * iw && x < ix + ed.r.x1 * iw &&
				y > iy + ed.r.y0 * ih && y < iy + ed.r.y1 * ih) ed.poignee = 4;
		if (ed.poignee < 0) return false;
		ed.doigt = id;
		ed.x0 = x;
		ed.y0 = y;
		ed.r0 = ed.r;
		return true;
	}
	if (id != ed.doigt) return false;
	if (phase == 1) {
		double dx = (x - ed.x0) / iw, dy = (y - ed.y0) / ih;
		struct gal_retouche r = ed.r0;
		if (ed.poignee == 4) {	/* tout le cadre, sans en sortir */
			double l = r.x1 - r.x0, h = r.y1 - r.y0;
			r.x0 = borne(r.x0 + dx, 0, 1 - l);
			r.y0 = borne(r.y0 + dy, 0, 1 - h);
			r.x1 = r.x0 + l;
			r.y1 = r.y0 + h;
		} else {
			if (ed.poignee % 2 == 0) r.x0 = borne(r.x0 + dx, 0, r.x1 - MIN_PART);
			else r.x1 = borne(r.x1 + dx, r.x0 + MIN_PART, 1);
			if (ed.poignee < 2) r.y0 = borne(r.y0 + dy, 0, r.y1 - MIN_PART);
			else r.y1 = borne(r.y1 + dy, r.y0 + MIN_PART, 1);
		}
		ed.r = r;
		if (cadre_gpu()) presenter();	/* une image d'écran : le cadre seul */
		else redessiner();
		return true;
	}
	ed.doigt = -1;
	if (phase == 3) ed.r = ed.r0;
	if (cadre_gpu()) presenter();
	else redessiner();
	return true;
}
