// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : les pages (maquettes B7 à B9). La chronologie, une
 * grille de 3 à 6 tuiles par ligne coupée par mois, que l'on pince ; les
 * albums en tuiles carrées avec leur bandeau noir à 40 % ; les lieux ; les
 * paramètres et la corbeille ; la barre des quatre onglets en bas.
 *
 * Une grille est une zmc_list du cœur, dont toutes les lignes ont la même
 * hauteur : la ligne y est une « tranche » de hauteur u. Un en-tête de mois
 * prend une tranche, une rangée de tuiles en prend k, k choisi pour que u
 * reste près de 34 points. Une tuile se dessine donc en k morceaux, chacun
 * dans la texture de sa tranche, et un en-tête reste épinglé en haut de la
 * liste tant que son mois défile dessous.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "ecran.h"
#include <pango/pangocairo.h>
#include "zc-grille.h"
#include "zc-cercles.h"
#include "zc-corbeille.h"
#include "zc-corbeille-vue.h"
#include "zc-sections.h"
#include "zc-travail.h"
#include "zc-vignettes-cles.h"

#define MARGE		12.0	/* bords de la grille */
#define ECART		3.0	/* entre deux tuiles */
#define TRANCHE		34.0	/* hauteur visée d'une tranche (et d'un en-tête) */
#define ALB_ECART	10.0
#define ALB_BANDEAU	46.0
#define GRIS_TUILE	0x1f1f1f

static const struct zt_pair FR[] = {
#include "langue-fr.h"
};
static const struct zt_pair DE[] = {
#include "langue-de.h"
};

static struct gal g;
static struct gal_lieux lieux;
static bool base_ok, en_recherche = true;
static int colonnes = 4;
static uint64_t revision = 1;
static int64_t aujourdhui;
static int n_lieux;

/* ---- une grille ---- */

struct grille {
	struct gal_liste liste;
	struct gal_page page;		/* seuls les mois servent : leur premier média */
	bool sections;
	struct zc_grille zg;
	struct zc_sections zs;
	double haut;			/* où la grille commence sur la page */
};

static struct grille chrono = { .sections = true }, album = { .sections = true };
/* La corbeille : la page commune, la même que Fichiers (zc-corbeille-vue) ;
 * la base de la galerie suit par gal_corbeille_accorder. */
static struct zc_corbeille_vue cv = { .action = ACT_CV_LIGNE };
static struct gal_album *albums;
static int n_albums;
static struct gal_filtre filtre_album;
static int album_rang = -1;	/* dans `albums`, l'album ouvert */

static void grille_vider(struct grille *gr) {
	gal_page_liberer(&gr->page);
}

static void duree(char *sortie, size_t n, int s) {
	if (s >= 3600) {
		snprintf(sortie, n, "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60);
	} else {
		snprintf(sortie, n, "%d:%02d", s / 60, s % 60);
	}
}

static int taille_vignette(double cote) {
	return cote * (zmc.scale > 0 ? zmc.scale : 1) <= 288 ? 256 : 512;
}

/* un triangle de lecture, son centre en cx, cy */
static void triangle(cairo_t *cr, double cx, double cy, double r) {
	cairo_move_to(cr, cx - r * 0.5, cy - r * 0.8);
	cairo_line_to(cr, cx + r * 0.9, cy);
	cairo_line_to(cr, cx - r * 0.5, cy + r * 0.8);
	cairo_close_path(cr);
	cairo_fill(cr);
}

/* Un texte d'une ligne par pango, sans le cœur (fil de dessin d'avance) ;
 * rend sa largeur. `x` négatif : calé à droite sur -x. */
static double texte_brut(cairo_t *cr, const char *t, const char *police, double taille, double x, double y) {
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(police);
	pango_font_description_set_absolute_size(d, taille * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, t, -1);
	int l, h;
	pango_layout_get_pixel_size(pl, &l, &h);
	cairo_move_to(cr, x < 0 ? -x - l : x, y);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
	return l;
}

/* Une tuile, son coin haut gauche à l'origine (zc-grille la découpe). */
static void tuile(struct grille *gr, cairo_t *cr, int i, double c) {
	if (i < 0 || i >= gr->liste.n) return;
	const struct gal_item *it = &gr->liste.v[i];
	cairo_surface_t *s = zc_vignette_cle(it->id, taille_vignette(c), it->version);
	if (s) {
		double k = c / cairo_image_surface_get_width(s);
		cairo_save(cr);
		cairo_scale(cr, k, k);
		cairo_set_source_surface(cr, s, 0, 0);
		cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
		cairo_paint(cr);
		cairo_restore(cr);
		cairo_surface_destroy(s);
	} else {
		cairo_set_source_rgb(cr, 0x1f / 255.0, 0x1f / 255.0, 0x1f / 255.0);
		cairo_rectangle(cr, 0, 0, c, c);
		cairo_fill(cr);
		if (it->genre == GAL_VIDEO) {
			cairo_set_source_rgba(cr, 1, 1, 1, 0.85);
			triangle(cr, c / 2, c / 2, c * 0.14);
		}
	}
	char t[32];
	if (it->genre == GAL_VIDEO) {
		duree(t, sizeof(t), it->duree_s);
	} else {
		return;
	}
	double taille = c < 70 ? 10 : 12;
	cairo_set_source_rgba(cr, 0, 0, 0, 0.45);
	cairo_rectangle(cr, c - taille * 0.62 * (double)strlen(t) - 10, c - taille - 8, taille * 0.62 * (double)strlen(t) + 10,
		taille + 8);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	texte_brut(cr, t, FONT_SEMIBOLD, taille, -(c - 5), c - taille - 7);
}

static const char *const MOIS[12] = { "january", "february", "march", "april", "may", "june",
	"july", "august", "september", "october", "november", "december" };

/* L'en-tête d'un mois, opaque, sur toute la largeur (zc-sections). */
static void entete(struct grille *gr, cairo_t *cr, int section, double largeur, double hauteur) {
	char t[64];
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_rectangle(cr, 0, 0, largeur, hauteur);
	cairo_fill(cr);
	if (section < 0 || section >= gr->page.n_sections) return;
	int cle = gr->page.sections[section].cle;
	if (cle == 0) {
		snprintf(t, sizeof(t), "%s", ZT_("today"));
	} else {
		snprintf(t, sizeof(t), "%s %d", ZT_(MOIS[(cle % 100 + 11) % 12]), cle / 100);
	}
	double y = (hauteur - 27) / 2;
	cairo_set_source_rgb(cr, 0xdd / 255.0, 0xdd / 255.0, 0xdd / 255.0);
	texte_brut(cr, t, FONT_LIGHT, 20, ZMC_MARGIN, y > 0 ? y : 0);
}

static int premier_de(struct grille *gr, int s) {
	return s >= 0 && s < gr->page.n_sections ? gr->page.sections[s].debut : gr->liste.n;
}

/* zc-grille ne passe que l'index : une série de fonctions par grille. */
#define FONCTIONS(gr) \
	static void gr##_tuile(cairo_t *cr, int i, double c) { tuile(&gr, cr, i, c); } \
	static int gr##_premier(int s) { return premier_de(&gr, s); } \
	static void gr##_titre(cairo_t *cr, int s, double l, double h) { entete(&gr, cr, s, l, h); }
FONCTIONS(chrono)
FONCTIONS(album)

static void grille_brancher(void) {
	chrono.zg.dessiner = chrono_tuile;
	chrono.zs = (struct zc_sections){ 0, chrono_premier, chrono_titre };
	album.zg.dessiner = album_tuile;
	album.zs = (struct zc_sections){ 0, album_premier, album_titre };
}

static double grille_dessiner(cairo_t *cr, double y, struct grille *gr) {
	gr->zg.n = gr->liste.n;
	gr->zg.colonnes = colonnes;
	gr->zg.ecart = ECART;
	gr->zg.revision = revision;
	gr->zg.action = ACT_TUILE;
	gr->zs.n = gr->page.n_sections;
	gr->haut = y;
	return gr->sections ? zc_grille_sections(cr, y, &gr->zg, &gr->zs) : zc_grille(cr, y, &gr->zg);
}

static struct grille *grille_de(int page) {
	return page == P_CHRONO ? &chrono : page == P_ALBUM ? &album : NULL;
}

/* La hauteur d'une ligne de la liste de cette grille, et la ligne d'un média. */
static double grille_u(struct grille *gr) {
	return gr->sections ? zc_grille_sections_titre_h(&gr->zg, zmc.width) :
		zc_grille_cote(&gr->zg, zmc.width - 2 * ZMC_MARGIN) + ECART;
}

static int grille_ligne(struct grille *gr, int i) {
	return gr->sections ? zc_grille_sections_ligne(&gr->zg, &gr->zs, i) : zc_grille_ligne(&gr->zg, i);
}

/* ---- relire la base ---- */

static void relire(struct grille *gr, const struct gal_filtre *f) {
	struct gal_liste l = {0};
	if (gal_lister(&g, f, &l) < 0) {
		return;
	}
	gal_liste_liberer(&gr->liste);
	gr->liste = l;
	/* seuls les mois servent (zc-grille dispose les tuiles) */
	gal_page_liberer(&gr->page);
	gal_page_calculer(&gr->liste, ZC_GRILLE_MAX, aujourdhui, gr->sections, &gr->page);
}

static void filtre_chrono(struct gal_filtre *f) {
	*f = (struct gal_filtre){ .type = GAL_F_TOUT,
		.sans_captures = !gal_reglage_entier(&g, "chrono_captures", 1),
		.sans_applis = !gal_reglage_entier(&g, "chrono_applis", 0) };
}

void galerie_recharger(void) {
	struct gal_filtre f;
	sqlite3_stmt *st;
	if (!base_ok) return;
	zmc_list_lock(true);
	aujourdhui = gal_local((int64_t)time(NULL));
	filtre_chrono(&f);
	relire(&chrono, &f);
	if (album_rang >= 0) {
		relire(&album, &filtre_album);
	}
	zc_corbeille_vue_charger(&cv);
	struct gal_album *v = NULL;
	int n = 0;
	if (gal_albums(&g, &v, &n) == 0) {
		free(albums);
		albums = v;
		n_albums = n;
	}
	n_lieux = 0;
	if (sqlite3_prepare_v2(g.db, "SELECT count(*) FROM media WHERE lat IS NOT NULL"
			" AND corbeille_le IS NULL AND etat = 1", -1, &st, NULL) == SQLITE_OK) {
		if (sqlite3_step(st) == SQLITE_ROW) n_lieux = sqlite3_column_int(st, 0);
		sqlite3_finalize(st);
	}
	revision++;
	zmc_list_lock(false);
	vue_resynchroniser();
}

/* Sans fenêtre (tests, --render) rien n'est à l'écran : ni animation ni clavier. */
static bool a_l_ecran(void) {
	return zmc.display != NULL;
}

static void redessiner(void) {
	if (a_l_ecran()) zmc_redraw();
}

static void aller(int page, int sens) {
	vig_oublier();
	if (a_l_ecran()) {
		zmc_go(page, sens);
	} else {
		zmc.page = page;
	}
}

/* ---- menus ---- */

enum { M_AUCUN, M_TUILE, M_CHOIX_ALBUM, M_CV_SUPPR, M_CV_PLUS, M_VIDER, M_ALBUM_PERSO };
static struct {
	int sorte;
	int i;			/* tuile ou album concerné */
	double y;		/* où le poser, sur la page */
	const char *lignes[40];
	char textes[40][100];
	int n;
	int64_t albums[40];	/* M_CHOIX_ALBUM : l'album de chaque ligne (-1 : nouveau) */
} menu;

static void menu_ligne(const char *s, bool traduire) {
	if (menu.n >= 40) return;
	snprintf(menu.textes[menu.n], sizeof(menu.textes[0]), "%s", traduire ? ZT_(s) : s);
	menu.lignes[menu.n] = menu.textes[menu.n];
	menu.n++;
}

static void menu_ouvrir(int sorte, int i, double y) {
	struct grille *gr = grille_de(zmc.page);
	menu.sorte = sorte;
	menu.i = i;
	menu.y = y;
	menu.n = 0;
	if (sorte == M_TUILE) {
		menu_ligne(gr->liste.v[i].bits & GAL_BIT_FAVORI ? "remove from favourites" : "add to favourites", true);
		menu_ligne("add to an album", true);
		menu_ligne("move to the trash", true);
		if (zmc.page == P_ALBUM && album_rang >= 0 && albums[album_rang].type == GAL_ALB_PERSO) {
			menu_ligne("remove from the album", true);
		}
	} else if (sorte == M_CHOIX_ALBUM) {
		for (int a = 0; a < n_albums && menu.n < 39; a++) {
			if (albums[a].type == GAL_ALB_PERSO) {
				menu.albums[menu.n] = albums[a].ref;
				menu_ligne(albums[a].nom, false);
			}
		}
		menu.albums[menu.n] = -1;
		menu_ligne("new album…", true);
	} else if (sorte == M_CV_SUPPR) {
		char t[100];
		int64_t octets;
		int n = zc_corbeille_vue_choisis(&cv, &octets);
		snprintf(t, sizeof(t), ZT_(n == 1 ? "delete %d item for good" : "delete %d items for good"), n);
		menu_ligne(t, false);
	} else if (sorte == M_CV_PLUS) {
		menu_ligne("select all", true);
		menu_ligne("empty the trash", true);
	} else if (sorte == M_VIDER) {
		menu_ligne("empty the trash", true);
	} else if (sorte == M_ALBUM_PERSO) {
		menu_ligne("rename", true);
		menu_ligne("delete the album", true);
	}
	zmc_list_freeze(grille_de(zmc.page) != NULL);
	redessiner();
}

static void menu_fermer(void) {
	menu.sorte = M_AUCUN;
	zmc_list_freeze(false);
	redessiner();
}

/* le bas d'une tuile, sur la page */
static double bas_de(struct grille *gr, int i) {
	int r = gal_page_rangee_de(&gr->page, i);
	(void)r;
	return gr->haut + grille_ligne(gr, i) * grille_u(gr) + zc_grille_cote(&gr->zg, zmc.width - 2 * ZMC_MARGIN);
}

/* ---- la page du nom d'un album ---- */

static struct {
	char texte[256];
	int64_t album;		/* -1 : un nouvel album */
	int64_t media;		/* à y mettre une fois créé ; 0 : aucun */
	int64_t fichier;	/* un média à renommer ; 0 : c'est un album */
	int retour;
	int erreur;		/* 0 ; 1 : nom pris ; 2 : nom impossible */
	/* Le champ a un nouvel argument à chaque ouverture : le cœur (0315)
	 * reconnaît le champ en saisie à son action et son argument, et garde
	 * son curseur ; le même champ rouvert le reprendrait au milieu du nom
	 * suivant, au lieu de la fin. */
	int seance;
} nom;

static void nom_ouvrir(int64_t album_id, const char *actuel, int64_t media) {
	snprintf(nom.texte, sizeof(nom.texte), "%s", actuel ? actuel : "");
	nom.seance++;
	nom.album = album_id;
	nom.media = media;
	nom.fichier = 0;
	nom.retour = zmc.page;
	nom.erreur = 0;
	aller(P_NOM, 1);
	if (a_l_ecran()) zmc_keyboard(true);
}

static void nom_valider(void) {
	char t[256];
	size_t a = 0, b = strlen(nom.texte);
	while (a < b && nom.texte[a] == ' ') a++;
	while (b > a && nom.texte[b - 1] == ' ') b--;
	snprintf(t, sizeof(t), "%.*s", (int)(b - a), nom.texte + a);
	if (!t[0]) return;
	if (nom.fichier) {
		int r = gal_renommer(&g, nom.fichier, t);
		nom.erreur = r == -2 ? 1 : r < 0 ? 2 : 0;
	} else if (nom.album < 0) {
		int64_t id = gal_album_creer(&g, t);
		nom.erreur = id < 0;
		if (id >= 0 && nom.media > 0 && gal_album_ajouter(&g, id, nom.media) == 0)
			galerie_noter("added to the album %s", t);
	} else {
		nom.erreur = gal_album_renommer(&g, nom.album, t) < 0;
	}
	if (nom.erreur) return;
	if (a_l_ecran()) zmc_keyboard(false);
	galerie_recharger();
	aller(nom.retour, -1);
}

/* Ce qui est tapé va au curseur du champ (zmc_edit, 0315 du shell 3 : il
 * insère au curseur, efface avant lui, remplace la sélection) ; « entrée »
 * valide le nom. */
static void texte(const char *tape) {
	if (zmc.page != P_NOM) return;
	nom.erreur = 0;
	if (!strcmp(tape, "\n")) {
		nom_valider();
		return;
	}
	zmc_edit(nom.texte, sizeof(nom.texte), tape);
}

/* ---- ce que font les menus ---- */

static void sur_media(int ligne) {
	struct grille *gr = grille_de(zmc.page);
	const struct gal_item *it = &gr->liste.v[menu.i];
	uint32_t id = it->id;
	if (menu.sorte == M_TUILE) {
		if (ligne == MENU_FAVORI) {
			gal_favori(&g, id, !(it->bits & GAL_BIT_FAVORI));
		} else if (ligne == MENU_DANS_ALBUM) {
			menu_ouvrir(M_CHOIX_ALBUM, menu.i, menu.y);
			return;
		} else if (ligne == MENU_JETER) {
			gal_corbeille_jeter(&g, id);
		} else if (ligne == MENU_RETIRER && album_rang >= 0) {
			gal_album_retirer(&g, albums[album_rang].ref, id);
		}
	} else if (menu.sorte == M_CHOIX_ALBUM) {
		if (menu.albums[ligne] < 0) {
			menu_fermer();
			nom_ouvrir(-1, NULL, id);
			return;
		}
		if (gal_album_ajouter(&g, menu.albums[ligne], id) == 0)
			galerie_noter("added to the album %s", menu.textes[ligne]);
	}
	menu_fermer();
	galerie_recharger();
}

/* La corbeille commune a changé depuis cette page : la base suit tout de
 * suite (le fil de travail le ferait aussi, par Trash/files surveillé). */
static void corbeille_suivre(void) {
	if (base_ok) gal_corbeille_accorder(&g);
	galerie_recharger();
	redessiner();
}

static void sur_menu(int ligne) {
	if (ligne < 0 || ligne >= menu.n) {
		menu_fermer();
		return;
	}
	if (menu.sorte == M_TUILE || menu.sorte == M_CHOIX_ALBUM) {
		struct grille *gr = grille_de(zmc.page);
		if (gr && menu.i >= 0 && menu.i < gr->liste.n) {
			sur_media(ligne);
		} else {
			menu_fermer();
		}
		return;
	}
	int sorte = menu.sorte, i = menu.i;
	menu_fermer();
	if (sorte == M_CV_SUPPR) {
		zc_corbeille_vue_supprimer(&cv);
		corbeille_suivre();
	} else if (sorte == M_CV_PLUS) {
		if (ligne == CV_TOUT) {
			zc_corbeille_vue_tout(&cv);
			redessiner();
		} else {
			menu_ouvrir(M_VIDER, 0, zmc.scroll + ZMC_HEADER_H + 60);
		}
	} else if (sorte == M_VIDER) {
		zc_corbeille_vue_vider(&cv);
		corbeille_suivre();
	} else if (sorte == M_ALBUM_PERSO && i >= 0 && i < n_albums) {
		if (ligne == 0) {
			nom_ouvrir(albums[i].ref, albums[i].nom, 0);
		} else {
			gal_album_supprimer(&g, albums[i].ref);
			galerie_recharger();
		}
	}
}

static void album_ouvrir(int i) {
	if (i < 0 || i >= n_albums) return;
	album_rang = i;
	gal_album_filtre(&albums[i], &filtre_album);
	zmc_list_lock(true);
	relire(&album, &filtre_album);
	revision++;
	zmc_list_lock(false);
	aller(P_ALBUM, 1);
}

/* ---- les pages ---- */

static double message(cairo_t *cr, double y, const char *s) {
	zmc_set_rgb(cr, 0x999999);
	return y + zmc_text(cr, s, FONT_REGULAR, 15, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 14;
}

static double page_chrono(cairo_t *cr) {
	double y = zmc_header(cr, "gallery");
	if (!base_ok) return message(cr, y, "The gallery's database cannot be opened.");
	if (chrono.liste.n == 0) {
		if (en_recherche) return message(cr, y, "Looking for photos and videos…");
		y = message(cr, y, "No photos or videos yet.");
		return message(cr, y, "Photos from the camera, screenshots, and the images and videos in Pictures, Videos, Downloads and DCIM appear here.");
	}
	return grille_dessiner(cr, y, &chrono) + 8;
}

static const char *nom_album(const struct gal_album *a) {
	switch (a->type) {
	case GAL_ALB_APPAREIL: return ZT_("Camera");
	case GAL_ALB_CAPTURES: return ZT_("Screenshots");
	case GAL_ALB_APPLIS: return ZT_("App media");
	case GAL_ALB_VIDEOS: return ZT_("Videos");
	case GAL_ALB_FAVORIS: return ZT_("Favourites");
	default: return a->nom;
	}
}

/* Une ligne de texte coupée par « … » à `largeur`, par pango directement :
 * les lignes de liste se dessinent aussi sur le fil du cœur qui dessine
 * d'avance, où les fonctions zmc_ de texte n'ont pas leur place. */
static void texte_coupe(cairo_t *cr, uint32_t rgb, const char *t, const char *police, double taille,
		double x, double y, double largeur) {
	PangoLayout *pl = pango_cairo_create_layout(cr);
	PangoFontDescription *d = pango_font_description_from_string(police);
	pango_font_description_set_absolute_size(d, taille * PANGO_SCALE);
	pango_layout_set_font_description(pl, d);
	pango_font_description_free(d);
	pango_layout_set_text(pl, t, -1);
	pango_layout_set_width(pl, (int)(largeur * PANGO_SCALE));
	pango_layout_set_ellipsize(pl, PANGO_ELLIPSIZE_END);
	cairo_set_source_rgb(cr, (rgb >> 16 & 255) / 255.0, (rgb >> 8 & 255) / 255.0, (rgb & 255) / 255.0);
	cairo_move_to(cr, x, y);
	pango_cairo_show_layout(cr, pl);
	g_object_unref(pl);
}

/* Un album, son coin haut gauche à l'origine, de côté c (fil du cœur possible). */
static void tuile_album(cairo_t *cr, int i, double c) {
	if (i < 0 || i >= n_albums) return;
	const struct gal_album *a = &albums[i];
	cairo_surface_t *s = a->couverture ? zc_vignette_cle(a->couverture, 512, a->couv_version) : NULL;
	if (s) {
		double k = c / cairo_image_surface_get_width(s);
		cairo_save(cr);
		cairo_scale(cr, k, k);
		cairo_set_source_surface(cr, s, 0, 0);
		cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
		cairo_paint(cr);
		cairo_restore(cr);
		cairo_surface_destroy(s);
	} else {
		cairo_set_source_rgb(cr, (GRIS_TUILE >> 16 & 255) / 255.0, (GRIS_TUILE >> 8 & 255) / 255.0,
			(GRIS_TUILE & 255) / 255.0);
		cairo_rectangle(cr, 0, 0, c, c);
		cairo_fill(cr);
	}
	/* le bandeau noir à 40 % (B7, retenu) */
	cairo_set_source_rgba(cr, 0, 0, 0, 0.40);
	cairo_rectangle(cr, 0, c - ALB_BANDEAU, c, ALB_BANDEAU);
	cairo_fill(cr);
	char n[32];
	snprintf(n, sizeof(n), ZT_(a->n == 1 ? "%d item" : "%d items"), a->n);
	texte_coupe(cr, 0xffffff, nom_album(a), FONT_SEMILIGHT, 16, 8, c - ALB_BANDEAU + 4, c - 16);
	texte_coupe(cr, 0xcccccc, n, FONT_REGULAR, 12, 8, c - ALB_BANDEAU + 26, c - 16);
}

/* La page des albums est une liste du cœur (demande du shell 3, suite de
 * 20 h 10) : une page dessinée d'un bloc fait, pour quelques dizaines de
 * dossiers, une image de 1440 × 10 000 pixels et plus, envoyée en entier au
 * GPU à chaque dessin. Ici, des lignes de même hauteur `u` : l'en-tête d'une
 * section en est une, une rangée de deux albums en fait `k` (une tranche de
 * la rangée chacune), comme la grille à sections de zc-grille (qui commence à
 * trois colonnes). Rempli dans .render, liste tenue ; lu par draw_row. */
static struct {
	int *ordre;				/* rangs dans `albums`, section par section */
	int place;
	int de[3], n[3];			/* où chaque section commence dans `ordre`, combien */
	bool vue[3];				/* section montrée */
	int debut[4];				/* première ligne de chaque section ; [3] : le total */
	double c, u;
	int k;
} alb;

static void alb_disposer(void) {
	alb.c = (zmc.width - 2 * MARGE - ALB_ECART) / 2;
	double pas = alb.c + ALB_ECART;
	alb.k = (int)lround(pas / TRANCHE);
	if (alb.k < 1) alb.k = 1;
	alb.u = pas / alb.k;
	memset(alb.n, 0, sizeof(alb.n));
	if (n_albums > alb.place) {
		int *o = realloc(alb.ordre, (size_t)n_albums * sizeof(int));
		if (o) {
			alb.ordre = o;
			alb.place = n_albums;
		}
	}
	int m = 0;
	for (int s = 0; s < 3; s++) {
		alb.de[s] = m;
		for (int i = 0; i < n_albums && m < alb.place; i++) {
			int sec = albums[i].type == GAL_ALB_PERSO ? 2 : albums[i].type == GAL_ALB_DOSSIER ? 1 : 0;
			if (sec == s) alb.ordre[m++] = i;
		}
		alb.n[s] = m - alb.de[s];
	}
	int ligne = 0;
	for (int s = 0; s < 3; s++) {
		alb.debut[s] = ligne;
		alb.vue[s] = alb.n[s] > 0 || s == 2;	/* « mes albums » toujours, même vide */
		if (alb.vue[s]) ligne += 1 + (alb.n[s] + 1) / 2 * alb.k;
	}
	alb.debut[3] = ligne;
}

static int alb_section(int ligne) {
	int s = 2;
	while (s > 0 && (!alb.vue[s] || alb.debut[s] > ligne)) s--;
	return s;
}

static void alb_ligne(cairo_t *cr, int ligne) {
	static const char *const titres[3] = { "photos and videos", "folders", "my albums" };
	int s = alb_section(ligne), dedans = ligne - alb.debut[s];
	if (dedans == 0) {
		double y = (alb.u - 27) / 2;
		cairo_set_source_rgb(cr, 0xdd / 255.0, 0xdd / 255.0, 0xdd / 255.0);
		texte_brut(cr, ZT_(titres[s]), FONT_LIGHT, 20, MARGE, y > 0 ? y : 0);
		return;
	}
	int r = (dedans - 1) / alb.k, j = (dedans - 1) % alb.k;
	/* la part de la tuile dans cette tranche, élargie d'un point (pas de couture) */
	double haut = j * alb.u - 1 < 0 ? 0 : j * alb.u - 1;
	double bas = (j + 1) * alb.u + 1 > alb.c ? alb.c : (j + 1) * alb.u + 1;
	if (bas <= haut) return;	/* la tranche n'est que l'écart */
	for (int col = 0; col < 2; col++) {
		int q = r * 2 + col;
		if (q >= alb.n[s]) break;
		cairo_save(cr);
		cairo_translate(cr, MARGE + col * (alb.c + ALB_ECART), -j * alb.u);
		cairo_rectangle(cr, 0, haut, alb.c, bas - haut);
		cairo_clip(cr);
		tuile_album(cr, alb.ordre[alb.de[s] + q], alb.c);
		cairo_restore(cr);
	}
}

static bool alb_toucher(int ligne, double x, double y, struct zmc_hit *hit) {
	int s = alb_section(ligne), dedans = ligne - alb.debut[s];
	if (dedans == 0) return false;
	int r = (dedans - 1) / alb.k, j = (dedans - 1) % alb.k;
	double yt = j * alb.u + y, dx = x - MARGE;
	if (yt >= alb.c || dx < 0) return false;
	int col = (int)(dx / (alb.c + ALB_ECART));
	if (col > 1 || dx - col * (alb.c + ALB_ECART) >= alb.c) return false;
	int q = r * 2 + col;
	if (q >= alb.n[s]) return false;
	*hit = (struct zmc_hit){ MARGE + col * (alb.c + ALB_ECART), 0, alb.c, alb.u, ACT_ALBUM, alb.ordre[alb.de[s] + q], false, false };
	return true;
}

static double page_albums(cairo_t *cr) {
	double y = zmc_header(cr, "albums");
	if (!base_ok) return message(cr, y, "The gallery's database cannot be opened.");
	alb_disposer();
	struct zmc_list l = {
		.count = alb.debut[3],
		.row_h = alb.u,
		.revision = ((revision * 31 + (uint64_t)n_albums) * 1000003 + (uint64_t)zmc.width) * 7 + 3,
		.draw_row = alb_ligne,
		.row_hit = alb_toucher,
	};
	y = zmc_list(cr, y, &l);
	y = zmc_entry(cr, y + 4, "new album", "", ACT_NOUVEL, 0);
	return y + 8;
}

static double page_lieux(cairo_t *cr) {
	char t[96];
	double y = zmc_header(cr, "places");
	snprintf(t, sizeof(t), ZT_(n_lieux == 1 ? "%d photo has a place" : "%d photos have a place"), n_lieux);
	zmc_set_rgb(cr, 0xffffff);
	y += zmc_text_raw(cr, t, FONT_SEMILIGHT, 21, ZMC_MARGIN, y, zmc.width - 2 * ZMC_MARGIN) + 10;
	return message(cr, y, "The offline map comes in a later version.");
}

static double page_params(cairo_t *cr) {
	char t[96];
	double y = zmc_header(cr, "settings");
	if (!base_ok) return message(cr, y, "The gallery's database cannot be opened.");
	snprintf(t, sizeof(t), ZT_(cv.n <= 1 ? "%d item · emptied after 30 days" :
		"%d items · emptied after 30 days"), cv.n);
	y = zmc_entry(cr, y, "trash", t, ACT_CORBEILLE, 0);
	y = zmc_switch(cr, y, "screenshots in the timeline", gal_reglage_entier(&g, "chrono_captures", 1), ACT_CAPTURES);
	y = zmc_switch(cr, y, "app media in the timeline", gal_reglage_entier(&g, "chrono_applis", 0), ACT_APPLIS);
	y = zmc_switch(cr, y, "start videos muted", gal_reglage_entier(&g, "video_muet", 0), ACT_VIDEO_MUET);
	return y;
}

static double page_corbeille(cairo_t *cr) {
	double y = zmc_header(cr, "trash");
	y = message(cr, y, "Items are deleted for good after 30 days.");
	return zc_corbeille_vue(cr, y, &cv) + 16;
}

static double page_album(cairo_t *cr) {
	char titre[96];
	if (album_rang < 0 || album_rang >= n_albums) return zmc_header(cr, "albums");
	/* le titre est un nom : en minuscules comme les autres titres, jamais traduit */
	snprintf(titre, sizeof(titre), "%s", nom_album(&albums[album_rang]));
	double y = zmc_header(cr, titre);
	return grille_dessiner(cr, y, &album) + 16;
}

static double page_nom(cairo_t *cr) {
	double y = zmc_header(cr, nom.fichier ? "rename" : nom.album < 0 ? "new album" : "rename the album");
	y = zmc_textbox(cr, y, nom.fichier ? "file name" : "album name", nom.texte, true, ACT_NOM_CHAMP, nom.seance);
	if (nom.erreur) {
		zmc_set_rgb(cr, 0xe51400);
		y += zmc_text(cr, nom.erreur == 1 ? "This name is already taken." : "This name cannot be used.",
			FONT_REGULAR, 14, ZMC_MARGIN, y, 0) + 8;
	}
	return zmc_button(cr, ZMC_MARGIN, y + 8, 140, nom.fichier || nom.album >= 0 ? "rename" : "create",
		ACT_NOM_OK, 0);
}

static double dessiner(cairo_t *cr, int page) {
	double h;
	switch (page) {
	case P_ALBUMS: h = page_albums(cr); break;
	case P_LIEUX: h = page_lieux(cr); break;
	case P_PARAMS: h = page_params(cr); break;
	case P_ALBUM: h = page_album(cr); break;
	case P_CORBEILLE: h = page_corbeille(cr); break;
	case P_NOM: h = page_nom(cr); break;
	case P_VUE: h = vue_dessiner(cr); break;
	case P_EDIT: h = retouche_dessiner(cr); break;
	default: h = page_chrono(cr); break;
	}
	if (menu.sorte != M_AUCUN) {
		zmc_menu(cr, menu.y, menu.lignes, menu.n, ACT_MENU, ACT_MENU_FERME);
	}
	return h;
}

static void activer(int action, int arg) {
	switch (action) {
	case ACT_TUILE:
		if ((zmc.page == P_CHRONO || zmc.page == P_ALBUM) && arg >= 0) {
			vue_ouvrir(zmc.page, arg);
		}
		break;
	case ACT_VIDEO_MUET:
		gal_reglage_poser(&g, "video_muet", !gal_reglage_entier(&g, "video_muet", 0));
		break;
	case ACT_MENU: sur_menu(arg); break;
	case ACT_MENU_FERME: menu_fermer(); break;
	case ACT_ALBUM: album_ouvrir(arg); break;
	case ACT_NOUVEL: nom_ouvrir(-1, NULL, 0); break;
	case ACT_CORBEILLE:
		/* en arrivant : la purge des 30 jours de toute la corbeille, comme Fichiers */
		zc_corbeille_purger(GAL_JOURS_CORBEILLE);
		corbeille_suivre();
		aller(P_CORBEILLE, 1);
		break;
	case ACT_CV_LIGNE:
		zc_corbeille_vue_toucher(&cv, arg);
		redessiner();
		break;
	case ACT_CV_RESTAURER:
		zc_corbeille_vue_restaurer(&cv);
		corbeille_suivre();
		break;
	case ACT_CV_SUPPRIMER:
		if (zc_corbeille_vue_choisis(&cv, NULL) > 0) menu_ouvrir(M_CV_SUPPR, 0, zmc.scroll + ZMC_HEADER_H + 60);
		break;
	case ACT_CV_PLUS: menu_ouvrir(M_CV_PLUS, 0, zmc.scroll + ZMC_HEADER_H + 60); break;
	case ACT_CAPTURES:
		gal_reglage_poser(&g, "chrono_captures", !gal_reglage_entier(&g, "chrono_captures", 1));
		galerie_recharger();
		break;
	case ACT_APPLIS:
		gal_reglage_poser(&g, "chrono_applis", !gal_reglage_entier(&g, "chrono_applis", 0));
		galerie_recharger();
		break;
	case ACT_NOM_CHAMP: if (a_l_ecran()) zmc_keyboard(true); break;
	case ACT_NOM_OK: nom_valider(); break;
	default:
		if (action >= ACT_E_ROGNER) retouche_activer(action, arg);
		else if (action >= ACT_V_PARTAGER) vue_activer(action, arg);
		break;
	case ACT_ONGLET:
		if (arg >= 0 && arg <= P_PARAMS && arg != zmc.page) {
			if (menu.sorte != M_AUCUN) menu_fermer();
			aller(arg, arg > zmc.page ? 1 : -1);
		}
		break;
	}
}

static bool tenir(int action, int arg) {
	struct grille *gr = grille_de(zmc.page);
	if (action == ACT_TUILE && gr && arg >= 0 && arg < gr->liste.n) {
		menu_ouvrir(M_TUILE, arg, bas_de(gr, arg));
		return true;
	}
	if (action == ACT_ALBUM && arg >= 0 && arg < n_albums && albums[arg].type == GAL_ALB_PERSO) {
		menu_ouvrir(M_ALBUM_PERSO, arg, zmc.scroll + ZMC_HEADER_H + 60);
		return true;
	}
	return false;
}

static bool retour(void) {
	if (menu.sorte != M_AUCUN) {
		menu_fermer();
		return true;
	}
	switch (zmc.page) {
	case P_VUE: return vue_retour();
	case P_EDIT: return retouche_retour();
	case P_NOM:
		if (a_l_ecran()) zmc_keyboard(false);
		aller(nom.retour, -1);
		return true;
	case P_ALBUM: aller(P_ALBUMS, -1); return true;
	case P_CORBEILLE: aller(P_PARAMS, -1); return true;
	case P_ALBUMS: case P_LIEUX: case P_PARAMS: aller(P_CHRONO, -1); return true;
	default: return false;
	}
}

/* ---- pincer la grille (B9) : 3 à 6 tuiles par ligne, un cran à la fois ----
 * Le pincement et le réarrangement en 250 ms, tuiles et en-têtes de mois,
 * sont ceux de zc-grille (le shell 6 a repris les en-têtes glissants que la
 * galerie posait elle-même). */

/* Le premier média dont la ligne est au haut de l'écran (ou plus bas). */
static int item_du_haut(struct grille *gr) {
	double u = grille_u(gr);
	if (gr->liste.n <= 0 || u <= 0) return 0;
	int ligne = (int)floor((zmc.scroll + ZMC_HEADER_H - gr->haut) / u);
	int a = 0, b = gr->liste.n - 1;
	while (a < b) {
		int m = (a + b) / 2;
		if (grille_ligne(gr, m) < ligne) a = m + 1;
		else b = m;
	}
	return a;
}

bool galerie_pincer(int phase, double rapport, double cx, double cy) {
	if (zmc.page == P_VUE) return vue_pincer(phase, rapport, cx, cy);
	struct grille *gr = grille_de(zmc.page);
	if (!gr || menu.sorte != M_AUCUN) return false;
	gr->zg.colonnes = colonnes;
	if (phase == 0) {
		zc_grille_pincer(&gr->zg, 0, rapport);
		return true;
	}
	int item = item_du_haut(gr);
	if (zc_grille_pincer(&gr->zg, phase, rapport)) {
		zmc_list_lock(true);
		colonnes = gr->zg.colonnes;
		revision++;
		zmc_list_lock(false);
		/* la même photo en haut (zmc_list_show compterait avec l'ancienne
		 * hauteur de ligne : le défilement est posé ici, demande au shell 3) */
		int ligne = grille_ligne(gr, item);
		if (gr->sections) {
			for (int k = 0; k < gr->page.n_sections; k++) {
				if (premier_de(gr, k) == item) ligne--;	/* le premier de son mois : son en-tête avec lui */
			}
		}
		double haut = gr->haut + ligne * grille_u(gr) - ZMC_HEADER_H;
		zmc.scroll = haut > 0 ? haut : 0;
		redessiner();
	}
	if (phase >= 2) gal_reglage_poser(&g, "colonnes", colonnes);
	return true;
}

/* ---- la barre des onglets ---- */

static void picto(cairo_t *cr, int quoi, double cx, double cy, double t) {
	double s = t / 24;
	cairo_save(cr);
	cairo_translate(cr, cx - t / 2, cy - t / 2);
	cairo_scale(cr, s, s);
	cairo_set_line_width(cr, 1.8);
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
	switch (quoi) {
	case P_CHRONO:	/* un cadre, une montagne et le soleil */
		cairo_rectangle(cr, 2.5, 4.5, 19, 15);
		cairo_stroke(cr);
		cairo_arc(cr, 16, 9, 2, 0, 2 * M_PI);
		cairo_fill(cr);
		cairo_move_to(cr, 3.5, 18.5);
		cairo_line_to(cr, 9.5, 11);
		cairo_line_to(cr, 14, 16);
		cairo_line_to(cr, 16.5, 13.5);
		cairo_line_to(cr, 20.5, 18.5);
		cairo_close_path(cr);
		cairo_fill(cr);
		break;
	case P_ALBUMS:	/* deux photos posées l'une sur l'autre */
		cairo_rectangle(cr, 6.5, 2.5, 15, 12);
		cairo_stroke(cr);
		cairo_rectangle(cr, 2.5, 8.5, 15, 12);
		cairo_fill(cr);
		break;
	case P_LIEUX:	/* l'épingle */
		cairo_move_to(cr, 12, 22);
		cairo_curve_to(cr, 7, 15.5, 4.5, 12.5, 4.5, 9.5);
		cairo_arc(cr, 12, 9.5, 7.5, M_PI, 2 * M_PI);
		cairo_curve_to(cr, 19.5, 12.5, 17, 15.5, 12, 22);
		cairo_close_path(cr);
		cairo_new_sub_path(cr);
		cairo_arc_negative(cr, 12, 9.5, 2.8, 2 * M_PI, 0);
		cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
		cairo_fill(cr);
		break;
	default:	/* la roue crantée, simple et mécanique (B8) : huit dents carrées */
		for (int d = 0; d < 8; d++) {
			cairo_save(cr);
			cairo_translate(cr, 12, 12);
			cairo_rotate(cr, d * M_PI / 4);
			cairo_rectangle(cr, -2, -11, 4, 4);
			cairo_fill(cr);
			cairo_restore(cr);
		}
		cairo_arc(cr, 12, 12, 8, 0, 2 * M_PI);
		cairo_new_sub_path(cr);
		cairo_arc_negative(cr, 12, 12, 3.2, 2 * M_PI, 0);
		cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
		cairo_fill(cr);
		break;
	}
	cairo_restore(cr);
}

void galerie_barre(cairo_t *cr, double largeur, int actif) {
	static const char *const titres[4] = { "gallery", "albums", "places", "settings" };
	double l = largeur / 4;
	cairo_set_source_rgb(cr, 0x1a / 255.0, 0x1a / 255.0, 0x1a / 255.0);
	cairo_rectangle(cr, 0, 0, largeur, BARRE_H);
	cairo_fill(cr);
	for (int i = 0; i < 4; i++) {
		uint32_t c = i == actif ? 0xffffff : 0x888888;
		zmc_set_rgb(cr, c);
		picto(cr, i, l * i + l / 2, 22, 26);
		zmc_set_rgb(cr, c);
		zmc_text_centred(cr, titres[i], FONT_REGULAR, 11, l * i + l / 2, 38);
	}
}

/* Le pied fixe du cœur (correctif 0302) : la barre reste en bas pendant que
 * la page défile ; ses touchers arrivent par .activate. */
#define PIED_CERCLES	(ZC_RANGEE_H + 16)	/* une rangée avec étiquettes */

static double pied(cairo_t *cr, int page) {
	if (page == P_CORBEILLE) {	/* restaurer, supprimer, « … » (zc-corbeille-vue) */
		if (cr) zc_corbeille_vue_cercles(cr, &cv, zmc.width - ZMC_MARGIN, 6, ACT_CV_RESTAURER,
			ACT_CV_SUPPRIMER, ACT_CV_PLUS);
		return PIED_CERCLES;
	}
	if (page > P_PARAMS) return 0;
	if (!cr) return BARRE_H;
	galerie_barre(cr, zmc.width, page);
	for (int i = 0; i < 4; i++) {
		zmc_add_hit(zmc.width / 4 * i, 0, zmc.width / 4, BARRE_H, ACT_ONGLET, i);
	}
	return BARRE_H;
}

/* ---- l'appli ---- */

static void vignettes_pretes(void) {
	zmc_list_lock(true);
	revision++;
	zmc_list_lock(false);
	/* la visionneuse ne montre pas de vignettes : sa page (17,5 Mo renvoyés
	 * au GPU) n'est pas redessinée pour elles */
	if (zmc.page != P_VUE) redessiner();
}

static void nouvelles(bool change, bool fini) {
	if (change) {
		vig_echecs_oublier();
		galerie_recharger();
	}
	if (fini) {
		en_recherche = false;
		travail_surveiller(&g);
	}
	redessiner();
}

static void par_dessus(int page) {
	if (page == P_VUE) vue_par_dessus();
	else if (page == P_EDIT) retouche_par_dessus();
	else if (grille_de(page)) {
		zc_grille_overlay();
	}
	note_par_dessus();
}

/* Les pages qui tiennent dans l'écran et prennent les gestes pour elles (la
 * visionneuse, la retouche) ne défilent jamais : le cœur ne connaît `fixed`
 * que pour toute l'appli, et le relit à chaque geste ; il est donc posé ici,
 * à chaque doigt posé, d'après la page devant (suite de 20 h 50, point 4). */
bool galerie_page_fixe(int page) {
	return page == P_VUE || page == P_EDIT;
}

static bool doigt(int phase, int id, double x, double y, uint32_t quand) {
	if (phase == 0) galerie_appli.fixed = galerie_page_fixe(zmc.page);
	if (zmc.page == P_VUE) return vue_doigt(phase, id, x, y, quand);
	if (zmc.page == P_EDIT) return retouche_doigt(phase, id, x, y, quand);
	return false;
}

struct gal *galerie_base(void) {
	return base_ok ? &g : NULL;
}

bool galerie_liste(int page, const struct gal_item **v, int *n) {
	struct grille *gr = grille_de(page);
	if (!gr) return false;
	*v = gr->liste.v;
	*n = gr->liste.n;
	return true;
}

const struct gal_album *galerie_albums(int *n) {
	*n = n_albums;
	return albums;
}

void galerie_nouvel_album(int64_t media, int retour_page) {
	nom_ouvrir(-1, NULL, media);
	nom.retour = retour_page;
}

void galerie_renommer_media(int64_t media, const char *actuel, int retour_page) {
	nom_ouvrir(-1, actuel, 0);
	nom.fichier = media;
	nom.retour = retour_page;
}

void galerie_montrer(int page, int item) {
	struct grille *gr = grille_de(page);
	if (gr && item >= 0 && item < gr->liste.n && a_l_ecran()) zmc_list_show(page, grille_ligne(gr, item));
}

bool galerie_muet(void) {
	return base_ok && gal_reglage_entier(&g, "video_muet", 0);
}

int galerie_compte(int page) {
	if (page == P_ALBUMS) return n_albums;
	if (page == P_CORBEILLE) return cv.n;
	struct grille *gr = grille_de(page);
	return gr ? gr->liste.n : 0;
}

int galerie_colonnes(void) {
	return colonnes;
}

int galerie_init(void) {
	zc_init("galerie");
	zt_lang_add(ZT_FR, FR, sizeof(FR) / sizeof(FR[0]));
	zt_lang_add(ZT_DE, DE, sizeof(DE) / sizeof(DE[0]));
	zc_travail_init();	/* le fil commun : vignettes et images entières */
	grille_brancher();
	if (gal_lieux_defaut(&lieux) < 0 || gal_ouvrir(&g, &lieux) < 0) {
		en_recherche = false;
		return -1;
	}
	base_ok = true;
	colonnes = gal_reglage_entier(&g, "colonnes", 4);
	if (colonnes < ZC_GRILLE_MIN || colonnes > ZC_GRILLE_MAX) colonnes = 4;
	galerie_recharger();
	vig_init(&lieux, vignettes_pretes);
	vue_init();
	if (travail_init(&lieux, nouvelles) == 0) {
		travail_surveiller(&g);
		travail_balayer();
	} else {
		en_recherche = false;
	}
	return 0;
}

void galerie_fin(void) {
	vue_fin();
	travail_fin();
	vig_fin();
	zc_corbeille_vue_liberer(&cv);
	struct grille *gs[2] = { &chrono, &album };
	for (int i = 0; i < 2; i++) {
		grille_vider(gs[i]);
		gal_liste_liberer(&gs[i]->liste);
	}
	free(albums);
	albums = NULL;
	n_albums = 0;
	free(alb.ordre);
	alb.ordre = NULL;
	alb.place = 0;
	if (base_ok) gal_fermer(&g);
	base_ok = false;
	gal_lieux_liberer(&lieux);
}

struct zmc_app galerie_appli = {	/* (non constante : `fixed` suit la page devant) */
	.app_id = "ztgalerie", .title = "Gallery", .caps = "GALLERY",
	.render = dessiner, .activate = activer, .back = retour, .hold = tenir, .text = texte,
	.footer = pied, .pinch = galerie_pincer,
	.overlay = par_dessus, .touch = doigt, .overlay_above_header = true,
};
