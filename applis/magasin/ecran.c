// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : le dessin. Catalogue (ce qui convient au téléphone d'abord),
// installées, recherche, détail d'une appli (tailles avant l'accord,
// description), pied fixe (bande de progression, cercles, onglets du bas).
// Les noms et textes du catalogue sont dessinés tels quels (_raw).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "magasin.h"
#include "zc-cercles.h"
#include "zc-onglets.h"
#include "zc-util.h"

#include <stdio.h>
#include <string.h>

#define LIGNE_H		72.0
#define ICONE		48.0
#define BANDE_H		30.0
#define RANG_H		60.0
#define GRIS		0x999999

static void couleur(cairo_t *cr, uint32_t c, double a) {
	cairo_set_source_rgba(cr, ((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0, a);
}

/* L'icône du catalogue, ou un carré de la couleur d'accent avec l'initiale. */
static void icone(cairo_t *cr, int i, double x, double y, double cote) {
	cairo_surface_t *s = mg.icones && i >= 0 && i < mg.cat.n ? mg.icones[i] : NULL;
	if (s) {
		double w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
		cairo_save(cr);
		cairo_translate(cr, x, y);
		cairo_scale(cr, cote / (w > 0 ? w : 1), cote / (h > 0 ? h : 1));
		cairo_set_source_surface(cr, s, 0, 0);
		cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
		cairo_paint(cr);
		cairo_restore(cr);
		return;
	}
	zmc_accent(cr);
	cairo_rectangle(cr, x, y, cote, cote);
	cairo_fill(cr);
	char initiale[8] = "";
	const char *nom = i >= 0 && i < mg.cat.n ? mg.cat.applis[i].nom : "?";
	size_t n = 1;
	while (nom[n] && ((unsigned char)nom[n] & 0xc0) == 0x80) n++;
	snprintf(initiale, sizeof(initiale), "%.*s", (int)n, nom);
	couleur(cr, 0xffffff, 1);
	zmc_text_centred(cr, initiale, FONT_SEMILIGHT, cote * 0.5, x + cote / 2, y + cote * 0.18);
}

/* ---- les lignes ---- */

static void ligne_appli(cairo_t *cr, int rang) {
	if (rang >= mg.n_liste) return;
	int i = mg.liste[rang];
	const struct zm_appli *a = &mg.cat.applis[i];
	icone(cr, i, ZMC_MARGIN, (LIGNE_H - ICONE) / 2, ICONE);
	double x = ZMC_MARGIN + ICONE + 14, l = zmc.width - x - ZMC_MARGIN;
	couleur(cr, 0xffffff, 1);
	zmc_text_line_raw(cr, a->nom, FONT_SEMILIGHT, 20, x, 10, l);
	char d[300];
	const char *etat = magasin_a_maj(a->id) ? ZT_("update available")
		: magasin_installee(a->id) ? ZT_("on this phone")	/* pas « installed » : c'est le nom de l'onglet (« installées ») */
		: a->ajoutee ? ZT_("added by you") : NULL;
	snprintf(d, sizeof(d), "%s%s%s", etat ? etat : "", etat && a->resume ? " · " : "", a->resume ? a->resume : "");
	couleur(cr, etat ? 0xffffff : GRIS, etat ? 0.85 : 1);
	if (etat) zmc_accent(cr);
	zmc_text_line_raw(cr, d, FONT_REGULAR, 12.5, x, 40, l);
}

static bool touche_appli(int rang, double x, double y, struct zmc_hit *hit) {
	*hit = (struct zmc_hit){ .x = 0, .y = 0, .w = zmc.width, .h = LIGNE_H, .action = A_LIGNE, .arg = rang };
	return true;
}

/* ---- pages ---- */

static double sous_titre(cairo_t *cr, double y, const char *t) {
	couleur(cr, GRIS, 1);
	return y + zmc_text_raw(cr, t, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 12;
}

static double message(cairo_t *cr, double y) {
	if (!mg.message[0]) return y;
	couleur(cr, 0xffffff, 1);
	return y + zmc_text_raw(cr, mg.message, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 12;
}

static double page_liste(cairo_t *cr, int page) {
	double y = zmc_header(cr, magasin_titre(page));
	char t[256];
	if (!mg.disponible) {
		couleur(cr, GRIS, 1);
		return y + zmc_text(cr, "The store needs Flatpak, which this system does not have yet.", FONT_REGULAR, 16,
			ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 16;
	}
	if (page == P_RECHERCHE) y = zmc_textbox(cr, y, "name or description", mg.mots, mg.saisie, A_SAISIE, 0);
	y = message(cr, y);
	switch (page) {
	case P_CATALOGUE:
		if (!mg.cat.n) {
			couleur(cr, GRIS, 1);
			return y + zmc_text(cr, mg.travail ? "loading the catalogue…" : "no catalogue yet: tap refresh",
				FONT_REGULAR, 16, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 16;
		}
		snprintf(t, sizeof(t), ZT_(mg.cat.n == 1 ? "%d app chosen for ztOS" : "%d apps chosen for ztOS"), mg.cat.n);
		y = sous_titre(cr, y, t);
		break;
	case P_INSTALLEES:
		if (mg.maj_cherchees) snprintf(t, sizeof(t), ZT_(mg.n_maj == 1 ? "%d update" : "%d updates"), mg.n_maj);
		else snprintf(t, sizeof(t), "%s", ZT_("updates: tap refresh to look"));
		y = sous_titre(cr, y, t);
		if (!mg.n_liste) {
			couleur(cr, GRIS, 1);
			return y + zmc_text(cr, "nothing installed from the store", FONT_REGULAR, 16, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 16;
		}
		break;
	case P_RECHERCHE:
		if (mg.mots[0] && !mg.n_liste) {
			couleur(cr, GRIS, 1);
			return y + zmc_text(cr, "nothing in the store by that name", FONT_REGULAR, 16, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 16;
		}
		break;
	}
	struct zmc_list l = { .count = mg.n_liste, .row_h = LIGNE_H, .revision = mg.revision,
		.draw_row = ligne_appli, .row_hit = touche_appli };
	return zmc_list(cr, y, &l);
}

static double page_detail(cairo_t *cr) {
	if (mg.choisi < 0 || mg.choisi >= mg.cat.n) return zmc_header(cr, "");
	const struct zm_appli *a = &mg.cat.applis[mg.choisi];
	/* la tête : petit « STORE », puis l'icône et le nom (le nom est brut) */
	double y = 14;
	couleur(cr, 0xffffff, 1);
	zmc_text(cr, "STORE", FONT_SEMIBOLD, 11.5, ZMC_MARGIN, y, 0);
	zmc_add_hit(0, 0, zmc.width, 40, ZMC_ACT_BACK, 0);
	y = 44;
	icone(cr, mg.choisi, ZMC_MARGIN, y, 72);
	double x = ZMC_MARGIN + 72 + 16, l = zmc.width - x - ZMC_MARGIN;
	couleur(cr, 0xffffff, 1);
	zmc_text_raw(cr, a->nom, FONT_SEMILIGHT, 30, x, y, l);
	couleur(cr, GRIS, 1);
	zmc_text_line_raw(cr, a->developpeur ? a->developpeur : "", FONT_REGULAR, 13, x, y + 44, l);
	y += 72 + 18;
	y = message(cr, y);
	char t[512], d[48] = "", i[48] = "";
	if (a->resume) {
		couleur(cr, 0xffffff, 1);
		y += zmc_text_raw(cr, a->resume, FONT_SEMILIGHT, 18, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 12;
	}
	/* ce que ça coûte, avant de dire oui */
	if (a->telechargement > 0) zc_taille_lisible(d, sizeof(d), (uint64_t)a->telechargement);
	if (a->installe > 0) zc_taille_lisible(i, sizeof(i), (uint64_t)a->installe);
	if (d[0] || i[0]) {
		snprintf(t, sizeof(t), ZT_("download %s · on the phone %s (plus what it needs to run)"), d[0] ? d : "?", i[0] ? i : "?");
		y = sous_titre(cr, y, t);
	}
	snprintf(t, sizeof(t), "%s%s%s", a->telephone ? ZT_("made for a phone screen") : ZT_("made for a computer: may be hard to use"),
		a->licence ? " · " : "", a->licence ? a->licence : "");
	y = sous_titre(cr, y, t);
	/* ajoutée par l'utilisateur (ztstore autoriser, ou un dépôt à lui) */
	if (a->ajoutee) {
		if (a->depot) snprintf(t, sizeof(t), ZT_("added by you, not yet tried by ztOS · from %s"), a->depot);
		else snprintf(t, sizeof(t), "%s", ZT_("added by you, not yet tried by ztOS"));
		y = sous_titre(cr, y, t);
	}
	if (magasin_installee(a->id)) y = sous_titre(cr, y, ZT_(magasin_a_maj(a->id) ? "installed · update available" : "installed on this phone"));
	if (a->description) {
		couleur(cr, 0xdddddd, 1);
		y += zmc_text_raw(cr, a->description, FONT_REGULAR, 15, ZMC_MARGIN, y + 6, zmc.width - 2 * ZMC_MARGIN) + 18;
	}
	return y;
}

double magasin_render(cairo_t *cr, int page) {
	double y = page == P_DETAIL ? page_detail(cr) : page_liste(cr, page);
	if (mg.menu_retirer) {
		static const char *lignes[] = { "uninstall", "uninstall and delete its data", "cancel" };
		struct zc_menu m = { .lignes = lignes, .n_lignes = 3, .action_ligne = A_MENU_LIGNE, .action_fermer = A_MENU_FERMER };
		zc_menu(cr, &m);
	}
	return y + 16;
}

/* ---- pied ---- */

static int cercles(int page, struct zc_cercle c[4]) {
	if (!mg.disponible) return 0;
	bool occupe = mg.travail;
	if (page == P_DETAIL) {
		if (mg.choisi < 0 || mg.choisi >= mg.cat.n) return 0;
		const char *id = mg.cat.applis[mg.choisi].id;
		int n = 0;
		if (!magasin_installee(id)) {
			c[n++] = (struct zc_cercle){ .picto = "telecharger", .etiquette = "install", .action = A_INSTALLER, .eteint = occupe };
			return n;
		}
		bool demarre = mg.demarre[0] && !strcmp(mg.demarre, id);
		c[n++] = (struct zc_cercle){ .picto = "lecture", .etiquette = demarre ? "starting…" : "start the app",
			.action = A_OUVRIR, .eteint = demarre };
		if (magasin_a_maj(id))
			c[n++] = (struct zc_cercle){ .picto = "actualiser", .etiquette = "update", .action = A_METTRE_A_JOUR, .eteint = occupe };
		c[n++] = (struct zc_cercle){ .picto = "supprimer", .etiquette = "uninstall", .action = A_RETIRER, .eteint = occupe };
		return n;
	}
	int n = 0;
	if (page == P_INSTALLEES && mg.n_maj > 0)
		c[n++] = (struct zc_cercle){ .picto = "telecharger", .action = A_METTRE_A_JOUR, .eteint = occupe };
	c[n++] = (struct zc_cercle){ .picto = "actualiser", .action = A_ACTUALISER, .eteint = occupe };
	if (page != P_RECHERCHE) c[n++] = (struct zc_cercle){ .picto = "chercher", .action = A_CHERCHER };
	return n;
}

static double hauteur(int page) {
	struct zc_cercle c[4];
	double h = mg.travail ? BANDE_H : 0;
	if (cercles(page, c)) h += (page == P_DETAIL ? ZC_RANGEE_H : ZC_CERCLE_D) + 8;
	if (page < P_DETAIL) h += ZC_ONGLETS_H_PT;
	return h;
}

static void bande(cairo_t *cr, double y) {
	static const char *quoi[] = { "installing", "updating", "uninstalling", "loading the catalogue", "looking for updates" };
	const struct zm_avance *a = &mg.avance;
	couleur(cr, 0x1f1f1f, 1);
	cairo_rectangle(cr, 0, y, zmc.width, BANDE_H);
	cairo_fill(cr);
	zmc_accent(cr);
	cairo_rectangle(cr, 0, y + BANDE_H - 3, zmc.width * a->pourcent / 100.0, 3);
	cairo_fill(cr);
	char t[200];
	if (a->operations > 1) snprintf(t, sizeof(t), ZT_("%s · step %d of %d · %d %%"), ZT_(quoi[a->quoi]), a->operation, a->operations, a->pourcent);
	else snprintf(t, sizeof(t), "%s · %d %%", ZT_(quoi[a->quoi]), a->pourcent);
	couleur(cr, 0xffffff, 1);
	zmc_text_line_raw(cr, t, FONT_REGULAR, 13, ZMC_MARGIN, y + 6, zmc.width - 2 * ZMC_MARGIN - 70);
	double l = zmc_text_width("cancel", FONT_SEMIBOLD, 13);
	zmc_text(cr, "cancel", FONT_SEMIBOLD, 13, zmc.width - ZMC_MARGIN - l, y + 6, 0);
	zmc_add_hit(zmc.width - ZMC_MARGIN - l - 16, y, l + 32, BANDE_H, A_ANNULER, 0);
}

double magasin_footer(cairo_t *cr, int page) {
	double h = hauteur(page);
	if (!cr) return h;
	double y = 0;
	if (mg.travail) {
		bande(cr, y);
		y += BANDE_H;
	}
	struct zc_cercle c[4];
	int n = cercles(page, c);
	if (n) {
		zc_cercles(cr, c, n, zmc.width - ZMC_MARGIN, y + 4);
		y += (page == P_DETAIL ? ZC_RANGEE_H : ZC_CERCLE_D) + 8;
	}
	if (page < P_DETAIL) {
		const char *titres[N_ONGLETS];
		for (int i = 0; i < N_ONGLETS; i++) titres[i] = magasin_titre(i);
		zc_onglets(cr, titres, N_ONGLETS, page, y, A_ONGLET);
	}
	return h;
}
