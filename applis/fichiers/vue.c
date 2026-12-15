// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : le dessin. Tête (titre, fil d'Ariane ou sélection), liste ou
// tuiles (3 colonnes au téléphone, plus sur un écran large), pied fixe
// (bande de progression, cinq cercles, onglets du bas), menus et invites.
// Les noms de fichiers sont dessinés tels quels (_raw) : jamais traduits.
// Étude : docs/etudes/etude-06-fichiers.md, §§ 3.2 à 3.4, 3.9.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "fichiers.h"
#include "zc-cercles.h"
#include "zc-forme.h"
#include "zc-onglets.h"
#include "zc-types.h"
#include "zc-util.h"

#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#define LIGNE_H		60.0	/* une ligne de liste */
#define ICONE		40.0	/* l'icône carrée d'une ligne */
#define CASE		22.0	/* la case de sélection */
#define TUILE_MODULE	112.0	/* une tuile et son écart, pour compter les colonnes */
#define TUILE_NOM_H	36.0	/* le nom sous une tuile, deux lignes au plus */
#define BANDE_H		30.0	/* la bande de progression */
#define RANG_H		60.0	/* la rangée de cercles et ses marges */
#define GRIS		0x999999
#define ROUGE		0xe51400	/* la tête de l'onglet racine */

static void couleur(cairo_t *cr, uint32_t c, double a) {
	cairo_set_source_rgba(cr, ((c >> 16) & 255) / 255.0, ((c >> 8) & 255) / 255.0, (c & 255) / 255.0, a);
}

/* ---- l'icône d'une entrée ---- */

static void icone(cairo_t *cr, const char *nom, bool dossier, double x, double y, double cote, bool attenue) {
	if (attenue) cairo_push_group(cr);
	if (dossier) zc_icone_dossier(cr, x, y, cote);
	else zc_icone_type(cr, zc_type_de(nom), x, y, cote);
	if (attenue) {
		cairo_pop_group_to_source(cr);
		cairo_paint_with_alpha(cr, 0.45);
	}
}

static void case_cochee(cairo_t *cr, double x, double y, bool cochee) {
	cairo_set_line_width(cr, 2);
	couleur(cr, 0xffffff, 1);
	cairo_rectangle(cr, x + 1, y + 1, CASE - 2, CASE - 2);
	cairo_stroke(cr);
	if (!cochee) return;
	zmc_accent(cr);
	cairo_rectangle(cr, x + 4, y + 4, CASE - 8, CASE - 8);
	cairo_fill(cr);
}

/* ---- une ligne : icône, nom, détail ---- */

static void ligne(cairo_t *cr, const char *nom, const char *detail, bool dossier, bool attenue, bool selection,
		bool cochee) {
	double x = ZMC_MARGIN;
	if (selection) {
		case_cochee(cr, x, (LIGNE_H - CASE) / 2, cochee);
		x += CASE + 12;
	}
	icone(cr, nom, dossier, x, (LIGNE_H - ICONE) / 2, ICONE, attenue);
	x += ICONE + 12;
	double l = zmc.width - x - ZMC_MARGIN;
	couleur(cr, 0xffffff, attenue ? 0.5 : 1);
	zmc_text_line_raw(cr, nom, FONT_SEMILIGHT, 19, x, 9, l);
	couleur(cr, GRIS, attenue ? 0.6 : 1);
	zmc_text_line_raw(cr, detail, FONT_REGULAR, 12.5, x, 35, l);
}

/* ---- le dossier affiché : liste ---- */

static int colonnes(void) {
	return zc_colonnes_de(zmc.width - 2 * ZMC_MARGIN, TUILE_MODULE) < 3 ? 3
		: zc_colonnes_de(zmc.width - 2 * ZMC_MARGIN, TUILE_MODULE);
}

static void detail_entree(const struct zf_dossier *d, const struct zf_entree *e, char *sortie, size_t taille) {
	if (e->genre == ZF_DOSSIER) {
		if (e->n_elements >= 0) snprintf(sortie, taille, ZT_(e->n_elements == 1 ? "%d item" : "%d items"), e->n_elements);
		else sortie[0] = 0;
		return;
	}
	char t[48] = "", q[64] = "";
	zc_taille_lisible(t, sizeof(t), (uint64_t)(e->taille > 0 ? e->taille : 0));
	if (e->modifie > 0) zc_date_relative(q, sizeof(q), (time_t)e->modifie, time(NULL));
	snprintf(sortie, taille, "%s%s%s", t, q[0] ? " · " : "", q);
	(void)d;
}

static bool est_coche(const struct zf_dossier *d, const struct zf_entree *e) {
	if (!fi.v.selection || !fi.v.n_coches) return false;
	char chemin[ZF_CHEMIN_MAX];
	return zf_dossier_chemin(d, e, chemin, sizeof(chemin)) && zf_coche(&fi.v, chemin);
}

static void rang_dossier(cairo_t *cr, int rang) {
	struct zf_dossier *d = (struct zf_dossier *)fi_dossier();
	if (!d || rang >= d->n_montrees) return;
	/* « n éléments » : compté pour les seules lignes dessinées */
	zf_dossier_compte(d, rang);
	const struct zf_entree *e = zf_dossier_ligne(d, rang);
	char detail[160];
	detail_entree(d, e, detail, sizeof(detail));
	ligne(cr, zf_dossier_nom(d, e), detail, e->genre == ZF_DOSSIER, (e->drapeaux & ZF_D_CACHE) != 0,
		fi.v.selection, est_coche(d, e));
}

static bool touche_dossier(int rang, double x, double y, struct zmc_hit *hit) {
	*hit = (struct zmc_hit){ .x = 0, .y = 0, .w = zmc.width, .h = LIGNE_H, .action = A_LIGNE, .arg = rang };
	return true;
}

/* ---- le dossier affiché : tuiles ---- */

static double cote_tuile(void) {
	int c = colonnes();
	return (zmc.width - 2 * ZMC_MARGIN - (c - 1) * 8.0) / c;
}

static void rang_tuiles(cairo_t *cr, int rang) {
	struct zf_dossier *d = (struct zf_dossier *)fi_dossier();
	if (!d) return;
	int c = colonnes();
	double cote = cote_tuile();
	for (int k = 0; k < c; k++) {
		int i = rang * c + k;
		if (i >= d->n_montrees) break;
		const struct zf_entree *e = zf_dossier_ligne(d, i);
		double x = ZMC_MARGIN + k * (cote + 8);
		icone(cr, zf_dossier_nom(d, e), e->genre == ZF_DOSSIER, x, 4, cote, (e->drapeaux & ZF_D_CACHE) != 0);
		if (fi.v.selection) case_cochee(cr, x + cote - CASE - 4, 8, est_coche(d, e));
		couleur(cr, 0xffffff, 1);
		zmc_text_line_raw(cr, zf_dossier_nom(d, e), FONT_REGULAR, 12.5, x, 4 + cote + 4, cote);
	}
}

static bool touche_tuiles(int rang, double x, double y, struct zmc_hit *hit) {
	int c = colonnes();
	double cote = cote_tuile();
	int k = (int)((x - ZMC_MARGIN) / (cote + 8));
	if (x < ZMC_MARGIN || k < 0 || k >= c) return false;
	const struct zf_dossier *d = fi_dossier();
	int i = rang * c + k;
	if (!d || i >= d->n_montrees) return false;
	*hit = (struct zmc_hit){ .x = ZMC_MARGIN + k * (cote + 8), .y = 4, .w = cote, .h = cote, .action = A_LIGNE, .arg = i };
	return true;
}

/* ---- les pages de liste (favoris, récents, recherche, corbeille, choix) ---- */

static void rang_lignes(cairo_t *cr, int rang) {
	if (rang >= fi.n_lignes) return;
	const struct fi_ligne *l = &fi.lignes[rang];
	bool sel = fi.v.selection && (zmc.page == P_RECENTS || zmc.page == P_RECHERCHE);
	ligne(cr, l->nom, l->manque ? ZT_("missing · tap to remove") : l->detail, l->dossier, l->attenue, sel,
		sel && zf_coche(&fi.v, l->chemin));
}

static bool touche_lignes(int rang, double x, double y, struct zmc_hit *hit) {
	*hit = (struct zmc_hit){ .x = 0, .y = 0, .w = zmc.width, .h = LIGNE_H, .action = A_LIGNE, .arg = rang };
	return true;
}

/* ---- la tête ---- */

static double sous_titre(cairo_t *cr, double y, const char *texte, int action) {
	couleur(cr, GRIS, 1);
	zmc_text_line_raw(cr, texte, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN);
	if (action) zmc_add_hit(0, y - 6, zmc.width, 30, action, 0);
	return y + 26;
}

/* « ~ › Documents › Impôts » */
static void fil_ariane(char *sortie, size_t taille, const char *chemin) {
	char court[ZF_CHEMIN_MAX];
	fi_chemin_court(court, sizeof(court), chemin);
	size_t n = 0;
	for (const char *p = court; *p && n + 6 < taille; p++) {
		if (*p == '/' && p != court) {
			n += (size_t)snprintf(sortie + n, taille - n, " › ");
			continue;
		}
		if (*p == '/' && p == court) {
			n += (size_t)snprintf(sortie + n, taille - n, "/");
			if (p[1]) n += (size_t)snprintf(sortie + n, taille - n, " ");
			continue;
		}
		sortie[n++] = *p;
	}
	sortie[n] = 0;
}

static double tete(cairo_t *cr, int page) {
	double y = zmc_header(cr, fi_titre_page(page));
	if (page == P_RACINE) {
		/* la tête rouge de l'onglet racine : « FICHIERS · SYSTÈME » */
		couleur(cr, 0x000000, 1);
		cairo_rectangle(cr, 0, 10, zmc.width, 20);
		cairo_fill(cr);
		couleur(cr, ROUGE, 1);
		zmc_text(cr, "FILES · SYSTEM", FONT_SEMIBOLD, 11.5, ZMC_MARGIN, 14, 0);
	}
	char t[ZF_CHEMIN_MAX + 128];
	if (fi.v.selection && page < ZF_N_PAGES) {
		char o[48];
		zc_taille_lisible(o, sizeof(o), (uint64_t)zf_coches_octets(&fi.v));
		snprintf(t, sizeof(t), ZT_(fi.v.n_coches == 1 ? "%d item selected · %s" : "%d items selected · %s"),
			fi.v.n_coches, o);
		y = sous_titre(cr, y, t, 0);
	} else if (page == P_EXPLORER) {
		fil_ariane(t, sizeof(t), zf_dossier_affiche(&fi.v));
		y = sous_titre(cr, y, t, A_MONTE);
	} else if (page == P_RACINE) {
		char a[ZF_CHEMIN_MAX];
		fil_ariane(a, sizeof(a), zf_dossier_affiche(&fi.v));
		snprintf(t, sizeof(t), "%s · %s", a, ZT_("disappears when the app closes"));
		y = sous_titre(cr, y, t, A_MONTE);
	}
	if (fi.message[0]) {
		couleur(cr, 0xffffff, 1);
		y += zmc_text_raw(cr, fi.message, FONT_REGULAR, 14, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 8;
	}
	return y + 6;
}

static double rien(cairo_t *cr, double y, const char *cle) {
	couleur(cr, GRIS, 1);
	return y + zmc_text(cr, cle, FONT_REGULAR, 16, ZMC_MARGIN, y + 8, zmc.width - 2 * ZMC_MARGIN) + 16;
}

/* ---- les pages ---- */

static double page_dossier(cairo_t *cr, int page) {
	double y = tete(cr, page);
	const struct zf_dossier *d = fi_dossier();
	if (!d) return y;
	switch (zf_dossier_etat(d)) {
	case ZF_CHARGEMENT: if (d->n_montrees == 0) return rien(cr, y, "loading…"); break;
	case ZF_VIDE: return rien(cr, y, "this folder is empty");
	case ZF_ILLISIBLE: return rien(cr, y, "you are not allowed to open this folder");
	case ZF_ABSENT: return rien(cr, y, "this folder no longer exists");
	case ZF_ERREUR: return rien(cr, y, "this folder could not be read");
	case ZF_PRET: break;
	}
	if (fi.v.tuiles) {
		int c = colonnes();
		struct zmc_list l = { .count = (d->n_montrees + c - 1) / c, .row_h = cote_tuile() + TUILE_NOM_H,
			.revision = d->revision ^ fi.revision ^ ((uint64_t)c << 48) ^ 0x7417u,
			.draw_row = rang_tuiles, .row_hit = touche_tuiles };
		return zmc_list(cr, y, &l);
	}
	struct zmc_list l = { .count = d->n_montrees, .row_h = LIGNE_H, .revision = d->revision ^ fi.revision,
		.draw_row = rang_dossier, .row_hit = touche_dossier };
	return zmc_list(cr, y, &l);
}

static double page_lignes(cairo_t *cr, int page) {
	double y = tete(cr, page);
	char t[256];
	switch (page) {
	case P_FAVORIS:
		snprintf(t, sizeof(t), ZT_(fi.favoris.n == 1 ? "%d pinned" : "%d pinned"), fi.favoris.n);
		y = sous_titre(cr, y, t, 0);
		if (!fi.n_lignes) return rien(cr, y, "nothing pinned yet: select something, then … › add to favourites");
		break;
	case P_RECENTS:
		y = sous_titre(cr, y, ZT_("opened in the last 7 days"), 0);
		if (!fi.n_lignes) return rien(cr, y, "nothing opened lately");
		break;
	case P_RECHERCHE:
		y = zmc_textbox(cr, y, "name contains", fi.mots, fi.saisie_active, A_SAISIE, 0);
		if (fi.res.en_cours) snprintf(t, sizeof(t), "%s", ZT_("searching…"));
		else if (fi.res.plafond) snprintf(t, sizeof(t), ZT_("more than %d: refine your search"), ZF_RECHERCHE_PLAFOND);
		else if (fi.mots[0]) snprintf(t, sizeof(t), ZT_(fi.res.n == 1 ? "%d result in your home" : "%d results in your home"), fi.res.n);
		else snprintf(t, sizeof(t), "%s", ZT_("in all your home folder"));
		y = sous_titre(cr, y, t, 0);
		break;
	case P_CORBEILLE:
		/* la page commune : cases, icône du type, origine et date */
		y = sous_titre(cr, y, ZT_("removed after 30 days"), 0);
		return zc_corbeille_vue(cr, y, &fi.corb);
	case P_CHOIX: {
		char a[512];
		fil_ariane(a, sizeof(a), fi.choix);
		y = sous_titre(cr, y, a, A_CHOIX_MONTE);
		if (!fi.n_lignes) return rien(cr, y, "no folder here");
		break;
	}
	}
	struct zmc_list l = { .count = fi.n_lignes, .row_h = LIGNE_H, .revision = fi.revision,
		.draw_row = rang_lignes, .row_hit = touche_lignes };
	return zmc_list(cr, y, &l);
}

static double champ(cairo_t *cr, double y, const char *legende, const char *valeur) {
	couleur(cr, GRIS, 1);
	zmc_text(cr, legende, FONT_REGULAR, 13, ZMC_MARGIN, y, 0);
	couleur(cr, 0xffffff, 1);
	return y + 20 + zmc_text_raw(cr, valeur, FONT_SEMILIGHT, 18, ZMC_MARGIN, y + 18, zmc.width - 2 * ZMC_MARGIN) + 12;
}

static double page_proprietes(cairo_t *cr) {
	double y = tete(cr, P_PROPRIETES);
	struct stat st;
	const char *c = fi.proprietes;
	char t[512], court[ZF_CHEMIN_MAX], parent[ZF_CHEMIN_MAX] = "/";
	y = champ(cr, y, "name", *zf_nom(c) ? zf_nom(c) : "/");
	zf_parent(parent, sizeof(parent), c);
	fi_chemin_court(court, sizeof(court), parent);
	y = champ(cr, y, "location", court);
	if (lstat(c, &st) < 0) return rien(cr, y, "this no longer exists");
	const struct zc_type *ty = S_ISDIR(st.st_mode) ? NULL : zc_type_de(c);
	snprintf(t, sizeof(t), "%s", S_ISDIR(st.st_mode) ? ZT_("folder") : S_ISLNK(st.st_mode) ? ZT_("link")
		: ty && ty->mime ? ty->mime : ZT_("file"));
	y = champ(cr, y, "type", t);
	char o[48], disque[48];
	zc_taille_lisible(o, sizeof(o), (uint64_t)fi.mesure_r.octets);
	zc_taille_lisible(disque, sizeof(disque), (uint64_t)fi.mesure_r.disque);
	snprintf(t, sizeof(t), "%s (%s %s)%s", o, disque, ZT_("on disk"), fi.mesure_r.fini ? "" : ZT_(" · measuring…"));
	y = champ(cr, y, "size", t);
	if (S_ISDIR(st.st_mode)) {
		snprintf(t, sizeof(t), ZT_("%lld files, %lld folders"), (long long)fi.mesure_r.fichiers, (long long)fi.mesure_r.dossiers);
		y = champ(cr, y, "contains", t);
	}
	zc_date_relative(t, sizeof(t), st.st_mtim.tv_sec, time(NULL));
	y = champ(cr, y, "modified", t);
	return champ(cr, y, "you can change it", ZT_(zf_inscriptible(S_ISDIR(st.st_mode) ? c : parent) ? "yes" : "no"));
}

static double page_ouvrir_avec(cairo_t *cr) {
	double y = tete(cr, P_OUVRIR_AVEC);
	y = sous_titre(cr, y, zf_nom(fi.avec), 0);
	if (!fi.n_applis) return rien(cr, y, "no app opens this type of file");
	y = zmc_switch(cr, y, "always use this app for this type", fi.toujours, A_TOUJOURS);
	for (int i = 0; i < fi.n_applis; i++) {
		const struct zc_appli *a = &fi.applis[i];
		couleur(cr, 0xffffff, 1);
		zmc_text_line_raw(cr, a->nom, FONT_SEMILIGHT, 25.5, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN);
		couleur(cr, GRIS, 1);
		zmc_text_line_raw(cr, a->defaut ? ZT_("default") : a->id, FONT_REGULAR, 12, ZMC_MARGIN, y + 31,
			zmc.width - 2 * ZMC_MARGIN);
		zmc_add_hit(0, y - 2, zmc.width, 57, A_APPLI, i);
		y += 59;
	}
	return y;
}

static double page_renommer(cairo_t *cr) {
	double y = tete(cr, P_RENOMMER);
	return zmc_textbox(cr, y, "new name", fi.saisie, fi.saisie_active, A_SAISIE, 0);
}

/* ---- menus et invite, dessinés en dernier ---- */

static const char *cle_menu(enum zf_menu m) {
	switch (m) {
	case ZF_M_TRIER: return "sort by…";
	case ZF_M_CACHES: return fi.dossier[0].montre_caches ? "hide hidden files" : "show hidden files";
	case ZF_M_PROPRIETES_DOSSIER: return "folder properties";
	case ZF_M_CORBEILLE: return "trash";
	case ZF_M_COPIER_VERS: return "copy to…";
	case ZF_M_OUVRIR_AVEC: return "open with…";
	case ZF_M_FAVORI: return "add to favourites";
	case ZF_M_TOUT_SELECTIONNER: return "select all";
	case ZF_M_PROPRIETES: return "properties";
	}
	return "";
}

static void menu(cairo_t *cr) {
	const char *lignes[8];
	int n = 0;
	struct zc_cercle suite = { .picto = "repeter", .etiquette = "same for the rest", .action = A_CERCLE,
		.actif = fi.conflit_suite };
	struct zc_menu m = { .lignes = lignes, .action_ligne = A_MENU_LIGNE, .action_fermer = A_MENU_FERMER };
	switch (fi.menu) {
	case M_PLUS: {
		enum zf_menu s[ZF_MENU_MAX];
		int k = fi_menu_plus(s);
		for (int i = 0; i < k; i++) lignes[n++] = cle_menu(s[i]);
		break;
	}
	case M_TRI:
		lignes[n++] = "name";
		lignes[n++] = "date";
		lignes[n++] = "size";
		lignes[n++] = "type";
		lignes[n++] = fi.dossier[0].decroissant ? "ascending" : "descending";
		break;
	case M_SUPPRIMER: {
		bool corbeille = fi.v.n_coches > 0;
		for (int k = 0; k < fi.v.n_coches && corbeille; k++)
			corbeille = zf_va_a_la_corbeille(&fi.v, fi.v.coches[k].chemin);
		lignes[n++] = corbeille ? "move to the trash" : "delete for good (no trash here)";
		lignes[n++] = "cancel";
		break;
	}
	case M_CONFLIT:
		m.cercles = &suite;
		m.n_cercles = 1;
		lignes[n++] = "replace";
		lignes[n++] = "keep both";
		lignes[n++] = "skip";
		break;
	case M_CORB_SUPPR:
		lignes[n++] = "delete for good";
		lignes[n++] = "cancel";
		break;
	case M_CORB_PLUS:
		lignes[n++] = "select all";
		lignes[n++] = "empty the trash for good";
		break;
	case M_VIDER:
		lignes[n++] = "empty the trash for good";
		lignes[n++] = "cancel";
		break;
	case M_FAVORI:
		lignes[n++] = "remove from favourites";
		break;
	case M_AUCUN: return;
	}
	m.n_lignes = n;
	zc_menu(cr, &m);
	if (fi.menu == M_CONFLIT && fi.avance.conflit_nom[0]) {
		/* le nom en conflit, au-dessus du panneau */
		couleur(cr, 0xffffff, 1);
		char t[400];
		snprintf(t, sizeof(t), ZT_("“%s” is already there"), fi.avance.conflit_nom);
		double pied = fi_hauteur_pied(zmc.page);
		double h = 13 + ZC_CERCLE_D + 10 + n * 41.0 + 16;
		zmc_text_raw(cr, t, FONT_SEMILIGHT, 18, ZMC_MARGIN,
			zmc.scroll + zmc.height - zmc.safe_bottom - pied - h - 34, zmc.width - 2 * ZMC_MARGIN);
	}
}

/* L'invite de la racine : une bande grise au milieu, le reste assombri. */
static void invite(cairo_t *cr) {
	double haut = zmc.scroll + zmc.height * 0.30, h = 200;
	cairo_set_source_rgba(cr, 0, 0, 0, 0.75);
	cairo_paint(cr);
	couleur(cr, 0x2b2b2b, 1);
	cairo_rectangle(cr, 0, haut, zmc.width, h);
	cairo_fill(cr);
	zmc.n_hits = 0;	/* tout le reste ne répond plus */
	couleur(cr, 0xffffff, 1);
	double y = haut + 18;
	y += zmc_text(cr, "access the system files?", FONT_SEMILIGHT, 24, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	couleur(cr, 0xdddddd, 1);
	zmc_text(cr, "The root (/) opens in one more tab. A mistake can stop ztOS from starting.", FONT_REGULAR, 14,
		ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN);
	double bx = ZMC_MARGIN, by = haut + h - 56, bl = (zmc.width - 3 * ZMC_MARGIN) / 2;
	zmc_accent(cr);
	cairo_rectangle(cr, bx, by, bl, 40);
	cairo_fill(cr);
	couleur(cr, 0xffffff, 1);
	zmc_text_centred(cr, "yes", FONT_SEMIBOLD, 16, bx + bl / 2, by + 10);
	zmc_add_hit(bx, by, bl, 40, A_INVITE_OUI, 0);
	cairo_set_line_width(cr, 2);
	cairo_rectangle(cr, bx + bl + ZMC_MARGIN + 1, by + 1, bl - 2, 38);
	cairo_stroke(cr);
	zmc_text_centred(cr, "no", FONT_SEMIBOLD, 16, bx + bl + ZMC_MARGIN + bl / 2, by + 10);
	zmc_add_hit(bx + bl + ZMC_MARGIN, by, bl, 40, A_INVITE_NON, 0);
	zmc_add_hit(0, 0, zmc.width, 1e6, A_INVITE_NON, 0);	/* ailleurs : non */
}

double fi_render(cairo_t *cr, int page) {
	double y;
	switch (page) {
	case P_EXPLORER:
	case P_RACINE: y = page_dossier(cr, page); break;
	case P_PROPRIETES: y = page_proprietes(cr); break;
	case P_RENOMMER: y = page_renommer(cr); break;
	case P_OUVRIR_AVEC: y = page_ouvrir_avec(cr); break;
	default: y = page_lignes(cr, page); break;
	}
	if (fi.v.invite) invite(cr);
	else menu(cr);
	/* pas de marge en plus : le cœur garde déjà la place du pied, et 16
	 * points ajoutés faisaient défiler pour rien une page qui tenait tout
	 * juste (relevé du shell 3, 0314 : explorateur, 680 pour 664) */
	return y;
}

/* ---- le pied : bande, cercles, onglets ---- */

static const char *picto(enum zf_cercle c) {
	switch (c) {
	case ZF_C_AFFICHAGE: return fi.v.tuiles ? "liste" : "tuiles";
	case ZF_C_SELECTION: return "selection";
	case ZF_C_NOUVEAU_DOSSIER: return "dossier";
	case ZF_C_CHERCHER: return "chercher";
	case ZF_C_RENOMMER: return "renommer";
	case ZF_C_DEPLACER: return "deplacer";
	case ZF_C_DUPLIQUER: return "dupliquer";
	case ZF_C_SUPPRIMER: return "supprimer";
	case ZF_C_PLUS: return "plus";
	}
	return "plus";
}

/* Les cercles de la page ; rend leur nombre. */
static int cercles(int page, struct zc_cercle c[ZF_N_CERCLES]) {
	switch (page) {
	case P_CORBEILLE:
		/* dessinés par la page commune (zc_corbeille_vue_cercles) : la
		 * place seulement, avec étiquettes */
		c[0] = c[1] = c[2] = (struct zc_cercle){ .picto = "plus" };
		return 3;
	case P_RENOMMER:
		c[0] = (struct zc_cercle){ .picto = "annuler", .action = A_ABANDON };
		c[1] = (struct zc_cercle){ .picto = "valider", .action = A_VALIDER, .eteint = zf_nom_valide(fi.saisie) != 0 };
		return 2;
	case P_CHOIX:
		c[0] = (struct zc_cercle){ .picto = "retour", .action = A_CHOIX_MONTE, .eteint = !strcmp(fi.choix, "/") };
		c[1] = (struct zc_cercle){ .picto = "valider", .action = A_CHOIX_ICI, .eteint = !zf_inscriptible(fi.choix) };
		return 2;
	case P_PROPRIETES:
	case P_OUVRIR_AVEC:
		return 0;
	}
	struct zf_cercle_vu vu[ZF_N_CERCLES];
	zf_cercles(&fi.v, vu);
	for (int i = 0; i < ZF_N_CERCLES; i++)
		c[i] = (struct zc_cercle){ .picto = picto(vu[i].quoi), .action = A_CERCLE, .arg = vu[i].quoi,
			.eteint = vu[i].eteint, .actif = vu[i].quoi == ZF_C_SELECTION && fi.v.selection };
	return ZF_N_CERCLES;
}

double fi_hauteur_pied(int page) {
	struct zc_cercle c[ZF_N_CERCLES];
	double h = fi.avance.active ? BANDE_H : 0;
	if (cercles(page, c) > 0) h += page == P_CORBEILLE ? ZC_RANGEE_H + 8 : RANG_H;
	if (page < ZF_N_PAGES) h += ZC_ONGLETS_H_PT;
	return h;
}

static void bande(cairo_t *cr, double y) {
	static const char *quoi[] = { "copying", "duplicating", "moving", "to the trash", "deleting" };
	const struct zf_avance *a = &fi.avance;
	couleur(cr, 0x1f1f1f, 1);
	cairo_rectangle(cr, 0, y, zmc.width, BANDE_H);
	cairo_fill(cr);
	zmc_accent(cr);
	cairo_rectangle(cr, 0, y + BANDE_H - 3, zmc.width * a->pour_cent / 100.0, 3);
	cairo_fill(cr);
	char t[160];
	snprintf(t, sizeof(t), ZT_("%s %d of %d · %d %%"), ZT_(quoi[a->op]), a->element, a->elements, a->pour_cent);
	couleur(cr, 0xffffff, 1);
	zmc_text_line_raw(cr, t, FONT_REGULAR, 13, ZMC_MARGIN, y + 6, zmc.width - 2 * ZMC_MARGIN - 70);
	double l = zmc_text_width("cancel", FONT_SEMIBOLD, 13);
	zmc_text(cr, "cancel", FONT_SEMIBOLD, 13, zmc.width - ZMC_MARGIN - l, y + 6, 0);
	zmc_add_hit(zmc.width - ZMC_MARGIN - l - 16, y, l + 32, BANDE_H, A_ANNULER_OP, 0);
}

double fi_footer(cairo_t *cr, int page) {
	double h = fi_hauteur_pied(page);
	if (!cr) return h;
	double y = 0;
	if (fi.avance.active) {
		bande(cr, y);
		y += BANDE_H;
	}
	struct zc_cercle c[ZF_N_CERCLES];
	int n = cercles(page, c);
	if (n > 0 && page == P_CORBEILLE) {
		zc_corbeille_vue_cercles(cr, &fi.corb, zmc.width - ZMC_MARGIN, y + 4, A_CORB_REST, A_CORB_SUPPR, A_CORB_PLUS);
		y += ZC_RANGEE_H + 8;
	} else if (n > 0) {
		zc_cercles(cr, c, n, zmc.width - ZMC_MARGIN, y + (RANG_H - ZC_CERCLE_D) / 2);
		y += RANG_H;
	}
	if (page < ZF_N_PAGES) {
		enum zf_page vus[ZF_ONGLETS_VUS];
		const char *titres[ZF_ONGLETS_VUS];
		int k = zf_onglets_vus(&fi.v, vus), actif = 0;
		for (int i = 0; i < k; i++) {
			titres[i] = fi_titre_page(vus[i]);
			if ((int)vus[i] == page) actif = i;
		}
		zc_onglets(cr, titres, k, actif, y, A_ONGLET);
	}
	return h;
}
