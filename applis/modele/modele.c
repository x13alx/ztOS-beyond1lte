// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/modele : les pages de l'appli modèle. Une liste et son
 * détail, une table de langue par langue, rien qui tourne au repos. Tout ce
 * qui n'est pas main() est ici (ou dans d'autres fichiers), pour que les
 * tests s'y lient.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Deux volets (zc-forme, mode d'emploi dans ../LISEZ-MOI.md, « Tablette ») :
 * au téléphone, la liste, puis le détail sur sa propre page ; à partir de
 * 600 points, la liste à gauche et le détail de la ligne choisie à droite,
 * sur une seule page. La mise en page part de zmc.width à chaque dessin :
 * rien à garder quand la fenêtre change de taille.
 */
#include "modele.h"

enum { ACT_LIGNE = 1 };

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

/* les lignes : un titre, une ligne grise, le texte du détail */
static const struct { const char *titre, *sous, *detail; } lignes[] = {
	{ "first row", "a page of the model app", "Nothing runs while nothing moves." },
	{ "second row", "two panes from 600 points", "On a phone the detail is a page of its own; on a tablet it stays beside the list." },
	{ "third row", "one layout, drawn from zmc.width", "The layout is worked out again at each drawing, so a new size needs nothing kept." },
};
#define N_LIGNES (int)(sizeof(lignes) / sizeof(lignes[0]))
static int choisi;

void modele_init(void) {
	zc_init("modele");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
}

int modele_choisi(void) {
	return choisi;
}

/* Une ligne de la liste dans la colonne x, l : les widgets du cœur
 * (zmc_entry) prennent toute la largeur ; dans un volet on dessine la ligne
 * soi-même et on pose sa zone de toucher dans le volet seul. */
static double ligne(cairo_t *cr, double x, double l, double y, int i, bool marquee) {
	double l_texte = l - 2 * ZMC_MARGIN;
	if (marquee) {
		zmc_accent(cr);	/* la ligne dont le détail est à droite */
	} else {
		cairo_set_source_rgb(cr, 1, 1, 1);
	}
	double h = zmc_text(cr, lignes[i].titre, FONT_SEMILIGHT, 24, x + ZMC_MARGIN, y, l_texte);
	cairo_set_source_rgb(cr, 0.6, 0.6, 0.6);
	h += zmc_text(cr, lignes[i].sous, FONT_REGULAR, 14, x + ZMC_MARGIN, y + h + 2, l_texte) + 2;
	zmc_add_hit(x, y - 6, l, h + 18, ACT_LIGNE, i);
	return y + h + 24;
}

/* le détail d'une ligne dans la colonne x, l */
static double detail(cairo_t *cr, double x, double l, double y, int i) {
	cairo_set_source_rgb(cr, 1, 1, 1);
	double h = zmc_text(cr, lignes[i].titre, FONT_SEMILIGHT, 30, x + ZMC_MARGIN, y, l - 2 * ZMC_MARGIN);
	cairo_set_source_rgb(cr, 0.85, 0.85, 0.85);
	h += 12 + zmc_text(cr, lignes[i].detail, FONT_REGULAR, 17, x + ZMC_MARGIN, y + h + 12, l - 2 * ZMC_MARGIN);
	return y + h + 16;
}

static double render(cairo_t *cr, int page) {
	struct zc_colonnes c;
	zc_colonnes(&c);
	if (page == PAGE_DETAIL) {
		double y = zmc_header(cr, "detail");
		return detail(cr, 0, zmc.width, y, choisi);
	}
	double haut = zmc_header(cr, "model app"), y = haut;
	for (int i = 0; i < N_LIGNES; i++) {
		y = ligne(cr, c.x1, c.l1, y, i, c.deux && i == choisi);
	}
	if (!c.deux) {
		return y;
	}
	/* le filet entre les volets, puis le détail de la ligne choisie */
	cairo_set_source_rgb(cr, 0.2, 0.2, 0.2);
	cairo_rectangle(cr, c.l1, haut, 1, zmc.height - haut);
	cairo_fill(cr);
	double y2 = detail(cr, c.x2, c.l2, haut, choisi);
	return y > y2 ? y : y2;
}

static void activate(int action, int arg) {
	if (action != ACT_LIGNE || arg < 0 || arg >= N_LIGNES) {
		return;
	}
	choisi = arg;
	struct zc_colonnes c;
	zc_colonnes(&c);
	if (!c.deux) {
		zmc_go(PAGE_DETAIL, 1);	/* téléphone : le détail sur sa page */
	}				/* deux volets : la page est redessinée après activate */
}

static bool back(void) {
	if (zmc.page == PAGE_DETAIL) {
		zmc_go(PAGE_ACCUEIL, -1);
		return true;
	}
	return false;
}

const struct zmc_app modele_appli = {
	.app_id = "ztmodele", .title = "Model", .caps = "MODEL",
	.render = render, .activate = activate, .back = back,
};
