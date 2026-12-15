// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : la visionneuse (maquettes B10, B11, B12).
 *
 * Une photo ou une vidéo sur tout l'écran. En haut, le voile gris chaud
 * #2A2623 (zc-voile) avec le nom et « type · poids · date » ; en bas à
 * droite, cinq petits cercles (zc-cercles). Un toucher : tout disparaît
 * (immersif), un autre : tout revient. Glisser : le média suivant ou
 * précédent de la liste d'où l'on vient. Pincer ou toucher deux fois :
 * agrandir. Toucher les informations : le volet des détails glisse depuis
 * la droite, avec « effacer les métadonnées ». Une vidéo a son bouton de
 * lecture au centre, seul à lancer ou arrêter ; pendant la lecture, un
 * toucher fait revenir les informations une demi-seconde, et l'on ne glisse
 * pas vers un autre média.
 *
 * À l'arrêt, la page est dessinée par cairo comme les autres (et rendue en
 * PNG par les essais). Pendant un geste, une animation ou une vidéo, tout
 * est posé sur le GPU depuis .overlay, des images déjà faites : rien n'est
 * redessiné à chaque image. Les photos y ont leurs textures à elles,
 * remplies à l'arrêt (ecran-images.c) : un geste n'envoie rien de gros au GPU.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/stat.h>
#include "ecran.h"
#include "zc-cercles.h"
#include "zc-util.h"
#include "zc-voile.h"

#define VOILE_H		150.0	/* hauteur du voile du haut */
#define INFOS_H		96.0	/* la zone d'informations qui ouvre le volet */
#define CERCLES_BAS	20.0	/* sous la rangée de cercles */
#define VOLET_L_MAX	340.0
#define ZOOM_MAX	4.0
#define ZOOM_DOUBLE	2.5
#define GLISSE_MS	220
#define VOLET_MS	200
#define DIAPO_MS	4000
#define TOUCHER_MS	300	/* un toucher bref ; deux en moins de ça : double toucher */
#define TELEVERSER_MS	4.0	/* par image d'écran, à l'arrêt, pour remplir les textures */
#define FOND_PARAMETRES_MAX 255	/* le plus long chemin que Paramètres prend (0514) */

enum { V_AUCUN, V_PLUS, V_ALBUMS, V_EFFACER, V_ORIGINAL, V_MESSAGE };
enum { A_AUCUNE, A_GLISSE, A_VOLET };

static struct {
	int page;			/* d'où l'on vient */
	struct gal_item *v;
	int n, i;
	uint32_t id;
	bool ouverte;			/* ouverte, même sous la retouche ou la page du nom */
	bool immersif, volet, diaporama;
	int menu;
	/* ce que l'on sait du média courant */
	struct gal_meta meta;
	int64_t octets;
	char nom[256], chemin[4400], copie[4400];
	/* le doigt */
	int doigt;
	double x0, y0, x, y, dx;
	uint32_t t0, t;
	bool bouge, glisse, pan;
	uint32_t dernier_toucher;
	double tx, ty;
	/* l'agrandissement : facteur, et décalage du centre de l'image (points) */
	double zoom, zx, zy, zoom0, zx0, zy0, pcx, pcy;
	bool pince;
	/* une animation */
	int anim;
	double de, vers;
	uint32_t anim_t0;
	int sens;			/* A_GLISSE : -1 précédent, 1 suivant, 0 retour en place */
	double volet_t;			/* 0 fermé, 1 ouvert */
	/* ce qui se pose sur le GPU */
	cairo_surface_t *image_video, *panneau, *hab[3];
	double hab_y[3], hab_h[3], panneau_h;
	int n_hab;
	unsigned rev_video, rev_hab, rev_panneau;
	bool hab_sale, panneau_sale;
	int seconde;			/* la vidéo : la seconde affichée sur la barre */
	int n_entieres, n_textures, n_apercus;	/* comment les photos sont posées (essais) */
	char commande[4500];		/* la dernière commande lancée (essais) */
	const char *message;		/* V_MESSAGE : sa phrase (NULL : le chemin trop long) */
	/* les lignes d'un menu */
	const char *lignes[40];
	char textes[40][100];
	int n_lignes;
	int64_t albums[40];
	int codes[40];		/* V_PLUS : ce que fait chaque ligne (VUE_…) */
} vu = { .doigt = -1, .zoom = 1 };

static struct vue_etat etat_vue;

static bool a_l_ecran(void) {
	return zmc.display != NULL;
}

/* Les essais : un écran simulé (vue_essai_ecran). Les animations et la
 * minuterie suivent alors le chemin du téléphone, mais c'est l'essai qui fait
 * passer les images d'écran (vue_essai_images) et les tics de la minuterie
 * (vue_essai_minuterie), au lieu du cœur. */
static struct {
	bool on;
	void (*image)(void), (*tic)(void);
	int redessins;
} simu;

static bool anime(void) {
	return a_l_ecran() || simu.on;
}

static void sur_image(void (*f)(void)) {
	if (a_l_ecran()) zmc_on_frame(f);
	simu.image = f;
}

static void minuterie(int ms, void (*f)(void)) {
	if (a_l_ecran()) zmc_every(ms, f);
	simu.tic = ms > 0 ? f : NULL;
}

static void redessiner(void) {
	vu.hab_sale = vu.panneau_sale = true;
	if (a_l_ecran()) zmc_redraw();
	simu.redessins++;
}

static void presenter(void) {
	if (a_l_ecran()) zmc_present();
}

static const struct gal_item *courant(void) {
	return vu.i >= 0 && vu.i < vu.n ? &vu.v[vu.i] : NULL;
}

static bool est_video(void) {
	const struct gal_item *it = courant();
	return it && it->genre == GAL_VIDEO;
}

static bool en_lecture(void) {
	return est_video() && video_ouverte() && video_etat()->lecture;
}

/* ---- le média courant ---- */

static void lire_meta(void) {
	char rel[4300];
	struct stat st;
	memset(&vu.meta, 0, sizeof(vu.meta));
	vu.meta.orientation = 1;
	vu.octets = 0;
	vu.nom[0] = vu.chemin[0] = 0;
	const struct gal_item *it = courant();
	struct gal *g = galerie_base();
	if (!it || !g || gal_chemin(g, it->id, rel, sizeof(rel)) < 0) return;
	snprintf(vu.chemin, sizeof(vu.chemin), "%s/%s", g->l.maison, rel);
	const char *b = strrchr(rel, '/');
	snprintf(vu.nom, sizeof(vu.nom), "%.255s", b ? b + 1 : rel);
	int fd = open(vu.chemin, O_RDONLY | O_CLOEXEC);
	if (fd >= 0) {
		if (fstat(fd, &st) == 0) vu.octets = st.st_size;
		gal_format_lire(fd, &vu.meta);
		close(fd);
	}
}

static void changer_de_media(void) {
	const struct gal_item *it = courant();
	vu.id = it ? it->id : 0;
	vu.zoom = 1;
	vu.zx = vu.zy = 0;
	vu.dx = 0;
	vu.seconde = -1;
	video_fermer();
	if (vu.image_video) cairo_surface_destroy(vu.image_video);
	vu.image_video = NULL;
	lire_meta();
	if (it && it->genre == GAL_VIDEO && vu.chemin[0]) {
		video_ouvrir(vu.chemin, galerie_muet());
	}
	redessiner();
}

static void copier_liste(void) {
	const struct gal_item *v;
	int n;
	free(vu.v);
	vu.v = NULL;
	vu.n = 0;
	if (!galerie_liste(vu.page, &v, &n) || n <= 0) return;
	vu.v = malloc(sizeof(*v) * (size_t)n);
	if (!vu.v) return;
	memcpy(vu.v, v, sizeof(*v) * (size_t)n);
	vu.n = n;
}

void vue_ouvrir(int page, int i) {
	vu.page = page;
	copier_liste();
	if (i < 0 || i >= vu.n) return;
	vu.i = i;
	vu.ouverte = true;
	vu.immersif = vu.volet = vu.diaporama = false;
	vu.menu = V_AUCUN;
	vu.volet_t = 0;
	changer_de_media();
	if (a_l_ecran()) {
		zmc_go(P_VUE, 1);
	} else {
		zmc.page = P_VUE;
	}
}

void vue_resynchroniser(void) {
	if (!vu.ouverte) return;
	uint32_t id = vu.id;
	int ancien = vu.i;
	copier_liste();
	int trouve = -1;
	for (int k = 0; k < vu.n && trouve < 0; k++) {
		if (vu.v[k].id == id) trouve = k;
	}
	if (trouve >= 0) {
		vu.i = trouve;
		lire_meta();	/* (son nom a pu changer) */
		redessiner();
		return;
	}
	/* parti (corbeille, autre filtre) : le suivant prend sa place */
	if (vu.n == 0) {
		vue_retour();
		return;
	}
	vu.i = ancien < vu.n ? ancien : vu.n - 1;
	changer_de_media();
}

static void arreter_diaporama(void) {
	if (vu.diaporama) {
		vu.diaporama = false;
		if (anime()) minuterie(0, NULL);
	}
}

bool vue_retour(void) {
	if (vu.menu != V_AUCUN) {
		vu.menu = V_AUCUN;
		redessiner();
		return true;
	}
	if (vu.volet) {
		vu.volet = false;
		vu.volet_t = 0;
		redessiner();
		return true;
	}
	arreter_diaporama();
	video_fermer();
	vu.ouverte = false;
	int item = vu.i, page = vu.page;
	galerie_montrer(page, item);
	if (a_l_ecran()) {
		zmc_go(page, -1);
	} else {
		zmc.page = page;
	}
	return true;
}

/* ---- la géométrie ---- */

static int echelle(void) {
	return zmc.scale > 0 ? zmc.scale : 1;
}

/* Le rectangle (points) où se pose une image de lpx × hpx pixels, ajustée à
 * l'écran, agrandie de `zoom` et décalée de (zx + dx, zy). */
static void cadre(int lpx, int hpx, double dx, double *x, double *y, double *w, double *h) {
	double W = zmc.width, H = zmc.height;
	if (lpx <= 0 || hpx <= 0) {
		*x = *y = *w = *h = 0;
		return;
	}
	double k = W / lpx < H / hpx ? W / lpx : H / hpx;
	*w = lpx * k * vu.zoom;
	*h = hpx * k * vu.zoom;
	*x = (W - *w) / 2 + vu.zx + dx;
	*y = (H - *h) / 2 + vu.zy;
}

/* La taille en pixels où rendre une vidéo de l × h : ajustée à l'écran. */
static void taille_video(int *lpx, int *hpx) {
	const struct video_etat *e = video_etat();
	double W = zmc.width * echelle(), H = zmc.height * echelle();
	int l = e->largeur > 0 ? e->largeur : vu.meta.largeur, h = e->hauteur > 0 ? e->hauteur : vu.meta.hauteur;
	if (l <= 0 || h <= 0) {
		*lpx = *hpx = 0;
		return;
	}
	double k = W / l < H / h ? W / l : H / h;
	*lpx = (int)(l * k);
	*hpx = (int)(h * k);
}

/* Le pan reste dans l'image : elle ne quitte jamais un bord de l'écran. */
static void borner_pan(int lpx, int hpx) {
	double x, y, w, h;
	double zx = vu.zx, zy = vu.zy;
	vu.zx = vu.zy = 0;
	cadre(lpx, hpx, 0, &x, &y, &w, &h);
	double mx = w > zmc.width ? (w - zmc.width) / 2 : 0, my = h > zmc.height ? (h - zmc.height) / 2 : 0;
	vu.zx = zx < -mx ? -mx : zx > mx ? mx : zx;
	vu.zy = zy < -my ? -my : zy > my ? my : zy;
}

static void taille_image(int *l, int *h) {
	*l = *h = 0;
	cairo_surface_t *s = vu.id ? vig_entiere(vu.id) : NULL;
	if (s) {
		*l = cairo_image_surface_get_width(s);
		*h = cairo_image_surface_get_height(s);
		cairo_surface_destroy(s);
	} else if (vu.image_video) {
		*l = cairo_image_surface_get_width(vu.image_video);
		*h = cairo_image_surface_get_height(vu.image_video);
	}
}

/* ---- l'habillage : voile, nom, informations, cercles, barre de temps ---- */

static const char *const MOIS_COURTS[12] = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul",
	"Aug", "Sep", "Oct", "Nov", "Dec" };
static const char *const MOIS[12] = { "january", "february", "march", "april", "may", "june",
	"july", "august", "september", "october", "november", "december" };

static void format_de(char *s, size_t n) {
	snprintf(s, n, "%s", vu.meta.format[0] ? vu.meta.format : "?");
	for (char *p = s; *p; p++) {
		if (*p >= 'a' && *p <= 'z') *p -= 32;
	}
}

static void duree(char *s, size_t n, double sec) {
	int t = sec > 0 ? (int)sec : 0;
	if (t >= 3600) snprintf(s, n, "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60);
	else snprintf(s, n, "%d:%02d", t / 60, t % 60);
}

static void ligne_infos(char *s, size_t n) {
	const struct gal_item *it = courant();
	char f[16], t[32], d[64], du[24] = "";
	int an, mo, jo, h, mi, se;
	if (!it) {
		s[0] = 0;
		return;
	}
	format_de(f, sizeof(f));
	zc_taille_lisible(t, sizeof(t), (uint64_t)vu.octets);
	gal_civil_inverse(it->date, &an, &mo, &jo, &h, &mi, &se);
	snprintf(d, sizeof(d), "%d %s %d, %d:%02d", jo, ZT_(MOIS_COURTS[(mo + 11) % 12]), an, h, mi);
	if (it->genre == GAL_VIDEO) {
		char x[16];
		duree(x, sizeof(x), vu.meta.duree_ms > 0 ? vu.meta.duree_ms / 1000.0 : it->duree_s);
		snprintf(du, sizeof(du), " · %s", x);
	}
	snprintf(s, n, "%s · %s%s · %s", f, t, du, d);
}

static double cercles_y(void) {
	return zmc.height - zmc.safe_bottom - CERCLES_BAS - ZC_CERCLE_D;
}

static void les_cercles(struct zc_cercle c[5]) {
	const struct gal_item *it = courant();
	bool fav = it && (it->bits & GAL_BIT_FAVORI);
	c[0] = (struct zc_cercle){ .picto = "partager", .action = ACT_V_PARTAGER, .eteint = true };
	c[1] = (struct zc_cercle){ .picto = fav ? "favori-plein" : "favori", .action = ACT_V_FAVORI };
	c[2] = (struct zc_cercle){ .picto = "modifier", .action = ACT_V_MODIFIER,
		.eteint = !it || it->genre == GAL_VIDEO || !retouche_possible(vu.meta.format) };
	c[3] = (struct zc_cercle){ .picto = "supprimer", .action = ACT_V_SUPPRIMER };
	c[4] = (struct zc_cercle){ .picto = "plus", .action = ACT_V_PLUS };
}

static void bouton_lecture(cairo_t *cr) {
	struct zc_cercle c = { .picto = en_lecture() ? "pause" : "lecture" };
	cairo_save(cr);
	zc_cercle(cr, &c, zmc.width / 2, zmc.height / 2, ZC_GRAND_CERCLE_D);
	cairo_restore(cr);
}

static void barre_temps(cairo_t *cr) {
	const struct video_etat *e = video_etat();
	char a[16], b[16];
	double y = cercles_y() - 26, x0 = ZMC_MARGIN + 44, x1 = zmc.width - ZMC_MARGIN - 44;
	double d = e->duree > 0 ? e->duree : vu.meta.duree_ms / 1000.0, p = e->position;
	duree(a, sizeof(a), p);
	duree(b, sizeof(b), d);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, a, FONT_REGULAR, 12, ZMC_MARGIN, y - 8, 40);
	zmc_text_line_raw(cr, b, FONT_REGULAR, 12, x1 + 8, y - 8, 40);
	cairo_set_source_rgba(cr, 1, 1, 1, 0.35);
	cairo_rectangle(cr, x0, y, x1 - x0, 2);
	cairo_fill(cr);
	zmc_accent(cr);
	cairo_rectangle(cr, x0, y, d > 0 ? (x1 - x0) * (p / d < 1 ? p / d : 1) : 0, 2);
	cairo_fill(cr);
}

static void habiller(cairo_t *cr) {
	char infos[160];
	struct zc_cercle c[5];
	zc_voile_haut(cr, zmc.width, VOILE_H);
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_text_line_raw(cr, vu.nom, FONT_SEMILIGHT, 20, ZMC_MARGIN, 36, zmc.width - 2 * ZMC_MARGIN);
	ligne_infos(infos, sizeof(infos));
	cairo_set_source_rgb(cr, 0.87, 0.87, 0.87);
	zmc_text_line_raw(cr, infos, FONT_REGULAR, 13, ZMC_MARGIN, 64, zmc.width - 2 * ZMC_MARGIN);
	zmc_add_hit(0, 0, zmc.width, INFOS_H, ACT_V_INFOS, 0);
	if (est_video()) {
		bouton_lecture(cr);
		barre_temps(cr);
	}
	les_cercles(c);
	zc_cercles(cr, c, 5, zmc.width - ZMC_MARGIN, cercles_y());
}

/* ---- le volet des détails (B11) ---- */

static double volet_l(void) {
	double l = zmc.width - 48;
	return l < VOLET_L_MAX ? l : VOLET_L_MAX;
}

static double rangee(cairo_t *cr, double x, double y, double l, const char *titre, const char *valeur) {
	if (!valeur || !valeur[0]) return y;	/* une rangée sans valeur n'est pas affichée */
	zmc_set_rgb(cr, 0x999999);
	zmc_text(cr, titre, FONT_REGULAR, 12, x, y, l);
	cairo_set_source_rgb(cr, 1, 1, 1);
	return y + 18 + zmc_text_raw(cr, valeur, FONT_SEMILIGHT, 16, x, y + 17, l) + 10;
}

static bool effacable(void) {
	return !est_video() && gal_nettoyable(vu.meta.format);
}

/* Le volet, son coin haut gauche en 0, 0. */
static double volet(cairo_t *cr, bool zones) {
	char a[200], b[64];
	const struct gal_item *it = courant();
	double L = volet_l(), x = 20, l = L - 40, y = 22;
	int an, mo, jo, h, mi, se;
	cairo_set_source_rgb(cr, 0x1f / 255.0, 0x1f / 255.0, 0x1f / 255.0);
	cairo_rectangle(cr, 0, 0, L, zmc.height);
	cairo_fill(cr);
	zmc_set_rgb(cr, 0x999999);
	zmc_text(cr, "DETAILS", FONT_SEMIBOLD, 11.5, x, y, l);
	cairo_set_source_rgb(cr, 1, 1, 1);
	y += 22 + zmc_text_raw(cr, vu.nom, FONT_LIGHT, 26, x, y + 18, l) + 14;
	format_de(b, sizeof(b));
	zc_taille_lisible(a, sizeof(a), (uint64_t)vu.octets);
	{
		char t[200];
		int w = vu.meta.largeur, hh = vu.meta.hauteur;
		if (vu.meta.orientation >= 5) {
			int k = w;
			w = hh;
			hh = k;
		}
		if (w > 0 && hh > 0) snprintf(t, sizeof(t), "%.20s · %.40s · %d × %d", b, a, w, hh);
		else snprintf(t, sizeof(t), "%.20s · %.40s", b, a);
		y = rangee(cr, x, y, l, "type and size", t);
	}
	if (it) {
		gal_civil_inverse(it->date, &an, &mo, &jo, &h, &mi, &se);
		snprintf(a, sizeof(a), "%d %s %d, %d:%02d:%02d", jo, ZT_(MOIS[(mo + 11) % 12]), an, h, mi, se);
		y = rangee(cr, x, y, l, vu.meta.date ? "taken on" : "date", a);
	}
	if (it && it->genre == GAL_VIDEO) {
		const struct video_etat *e = video_etat();
		duree(a, sizeof(a), e->duree > 0 ? e->duree : vu.meta.duree_ms / 1000.0);
		y = rangee(cr, x, y, l, "length", a);
	}
	snprintf(a, sizeof(a), "%s%s%s", vu.meta.marque, vu.meta.marque[0] && vu.meta.modele[0] ? " " : "",
		vu.meta.modele);
	y = rangee(cr, x, y, l, "camera", a);
	y = rangee(cr, x, y, l, "lens", vu.meta.objectif);
	{
		char t[200] = "";
		size_t n = 0;
		if (vu.meta.ouverture > 0) n += snprintf(t + n, sizeof(t) - n, "f/%.1f", vu.meta.ouverture);
		if (vu.meta.pose > 0 && n < sizeof(t)) {
			if (vu.meta.pose < 1) n += snprintf(t + n, sizeof(t) - n, "%s1/%.0f s", n ? " · " : "", 1 / vu.meta.pose);
			else n += snprintf(t + n, sizeof(t) - n, "%s%.1f s", n ? " · " : "", vu.meta.pose);
		}
		if (vu.meta.iso > 0 && n < sizeof(t)) n += snprintf(t + n, sizeof(t) - n, "%sISO %d", n ? " · " : "", vu.meta.iso);
		if (vu.meta.focale > 0 && n < sizeof(t)) snprintf(t + n, sizeof(t) - n, "%s%.1f mm", n ? " · " : "", vu.meta.focale);
		y = rangee(cr, x, y, l, "exposure", t);
	}
	if (vu.meta.a_lieu) {
		snprintf(a, sizeof(a), "%.2f° %s · %.2f° %s", fabs(vu.meta.lat), ZT_(vu.meta.lat >= 0 ? "N" : "S"),
			fabs(vu.meta.lon), ZT_(vu.meta.lon >= 0 ? "E" : "W"));
		y = rangee(cr, x, y, l, "place", a);
	}
	if (effacable()) {
		y += 8;
		cairo_set_source_rgb(cr, 0x8a / 255.0, 0x8a / 255.0, 0x8a / 255.0);
		cairo_set_line_width(cr, 2);
		cairo_rectangle(cr, x + 1, y + 1, l - 2, 42);
		cairo_stroke(cr);
		cairo_set_source_rgb(cr, 1, 1, 1);
		zmc_text_centred(cr, "erase the metadata", FONT_SEMILIGHT, 16, x + l / 2, y + 11);
		if (zones) zmc_add_hit(x, y, l, 44, ACT_V_EFFACER, 0);
		y += 44;
	}
	return y + 16;	/* où le contenu finit (le fond continue jusqu'en bas) */
}

/* ---- les menus ---- */

static void ligne(const char *s) {
	if (vu.n_lignes >= 40) return;
	snprintf(vu.textes[vu.n_lignes], sizeof(vu.textes[0]), "%s", s);
	vu.lignes[vu.n_lignes] = vu.textes[vu.n_lignes];
	vu.n_lignes++;
}

static void menu_ouvrir(int sorte) {
	vu.menu = sorte;
	vu.n_lignes = 0;
	if (sorte == V_PLUS) {
		/* (une vidéo n'est pas un fond d'écran) */
		static const struct { int code; const char *texte; bool photo; } L[] = {
			{ VUE_DETAILS, "details", false }, { VUE_ALBUM, "add to an album", false },
			{ VUE_RENOMMER, "rename", false }, { VUE_FOND, "set as Start wallpaper", true },
			{ VUE_FOND_VERROU, "set as lock screen wallpaper", true }, { VUE_DIAPORAMA, "slideshow", false },
		};
		for (size_t k = 0; k < sizeof(L) / sizeof(L[0]); k++) {
			if (L[k].photo && est_video()) continue;
			vu.codes[vu.n_lignes] = L[k].code;
			ligne(L[k].texte);
		}
	} else if (sorte == V_ALBUMS) {
		int n;
		const struct gal_album *a = galerie_albums(&n);
		for (int k = 0; k < n && vu.n_lignes < 39; k++) {
			if (a[k].type == GAL_ALB_PERSO) {
				vu.albums[vu.n_lignes] = a[k].ref;
				ligne(a[k].nom);
			}
		}
		vu.albums[vu.n_lignes] = -1;
		ligne("new album…");
	} else if (sorte == V_EFFACER) {
		ligne("make a copy without metadata");
	} else if (sorte == V_ORIGINAL) {
		ligne("move the original to the trash");
		ligne("keep the original");
	} else if (sorte == V_MESSAGE) {
		ligne(vu.message ? vu.message : "This photo's path is too long for a wallpaper.");
	}
	redessiner();
}

static void dessiner_menu(cairo_t *cr) {
	struct zc_cercle c[5];
	les_cercles(c);
	struct zc_menu m = { .cercles = vu.menu == V_PLUS ? c : NULL, .n_cercles = vu.menu == V_PLUS ? 5 : 0,
		.lignes = vu.lignes, .n_lignes = vu.n_lignes, .action_ligne = ACT_V_LIGNE,
		.action_fermer = ACT_V_FERMER };
	zc_menu(cr, &m);
}

/* ---- la page à l'arrêt ---- */

static void poser(cairo_t *cr, cairo_surface_t *s, double dx) {
	double x, y, w, h;
	int sw = cairo_image_surface_get_width(s), sh = cairo_image_surface_get_height(s);
	cadre(sw, sh, dx, &x, &y, &w, &h);
	cairo_save(cr);
	double dw = w, dh = h;
	cairo_user_to_device_distance(cr, &dw, &dh);
	if (fabs(dw - sw) < 0.5 && fabs(dh - sh) < 0.5) {
		/* L'image entière est décodée à la taille du cadre : pixel pour pixel,
		 * posée sur des pixels entiers, une simple copie. Sinon, à un
		 * demi-pixel près, cairo la filtrait en entier (4,4 millions de
		 * points) à chaque page. */
		double dx0 = x, dy0 = y;
		cairo_user_to_device(cr, &dx0, &dy0);
		cairo_identity_matrix(cr);
		cairo_set_source_surface(cr, s, round(dx0), round(dy0));
		cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_FAST);
	} else {
		cairo_translate(cr, x, y);
		cairo_scale(cr, w / sw, h / sh);
		cairo_set_source_surface(cr, s, 0, 0);
		cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
	}
	cairo_paint(cr);
	cairo_restore(cr);
}

/* Demande les voisines d'abord : la dernière demandée est faite la première. */
static void demander_voisines(void) {
	vig_cadre(zmc.width * echelle(), zmc.height * echelle());
	for (int k = -1; k <= 1; k += 2) {
		int j = vu.i + k;
		if (j >= 0 && j < vu.n && vu.v[j].genre != GAL_VIDEO) {
			cairo_surface_t *s = vig_entiere(vu.v[j].id);
			if (s) cairo_surface_destroy(s);
		}
	}
}

double vue_dessiner(cairo_t *cr) {
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	const struct gal_item *it = courant();
	if (!it) return zmc.height;
	demander_voisines();
	if (it->genre == GAL_VIDEO) {
		int l, h;
		taille_video(&l, &h);
		video_image(&vu.image_video, l, h);
		if (vu.image_video) poser(cr, vu.image_video, 0);
	} else {
		cairo_surface_t *s = vig_entiere(it->id);
		if (s) {
			poser(cr, s, 0);
			cairo_surface_destroy(s);
		}
	}
	if (vu.volet) {
		cairo_set_source_rgba(cr, 0, 0, 0, 0.55);
		cairo_paint(cr);
	} else if (!vu.immersif) {
		habiller(cr);
	}
	if (vu.volet) {
		double L = volet_l();
		/* la zone de son bouton d'abord : le premier trouvé l'emporte */
		cairo_save(cr);
		cairo_translate(cr, zmc.width - L, 0);
		int avant = zmc.n_hits;
		volet(cr, true);
		for (int k = avant; k < zmc.n_hits; k++) zmc.hits[k].x += zmc.width - L;
		cairo_restore(cr);
		zmc_add_hit(zmc.width - L, 0, L, zmc.height, 0, 0);	/* le volet lui-même : rien */
		zmc_add_hit(0, 0, zmc.width, zmc.height, ACT_V_VOLET_FERMER, 0);
	}
	if (vu.menu != V_AUCUN) dessiner_menu(cr);
	return zmc.height;
}

/* ---- sur le GPU : gestes, animations, vidéo ---- */

/* (essais) ce qu'une image d'écran donne de neuf au cœur, qui l'envoie au GPU
 * en entier à sa première image : compté par surface et révision */
struct deja_vu { const void *s; unsigned rev; };
static struct deja_vu deja[8];
static int n_deja;
static double octets_image, octets_image_max;

static void quad(cairo_surface_t *s, unsigned rev, double x, double y, double w, double h, double a) {
	const double c[4][3] = { { x, y, 0 }, { x + w, y, 0 }, { x, y + h, 0 }, { x + w, y + h, 0 } };
	bool connu = false;
	for (int k = 0; k < 8 && !connu; k++) connu = deja[k].s == s && deja[k].rev == rev;
	if (!connu) {
		octets_image += (double)cairo_image_surface_get_stride(s) * cairo_image_surface_get_height(s);
		deja[n_deja++ % 8] = (struct deja_vu){ s, rev };
	}
	zmc_gpu_quad(s, rev, c, a);
}

/* Une surface ARGB : la bande [y0, y0 + h) de ce que `f` dessine, l points de
 * large, à `e` pixels par point ; ses zones de toucher ne comptent pas (ce
 * sont celles de la page qui servent). Des bandes, pas tout l'écran : ce
 * qu'une image d'écran envoie au GPU reste petit (suite de 20 h 50). */
static cairo_surface_t *surface_de(void (*f)(cairo_t *), double y0, double l, double h, int e) {
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)ceil(l * e), (int)ceil(h * e));
	cairo_t *cr = cairo_create(s);
	cairo_scale(cr, e, e);
	cairo_translate(cr, 0, -y0);
	int n = zmc.n_hits;
	f(cr);
	zmc.n_hits = n;
	cairo_destroy(cr);
	return s;
}

static void habiller_seul(cairo_t *cr) {
	habiller(cr);
}

static void volet_seul(cairo_t *cr) {
	volet(cr, false);
}

/* La hauteur du contenu du volet (mesurée sur une surface d'un pixel). */
static double volet_contenu_h(void) {
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1);
	cairo_t *cr = cairo_create(s);
	int n = zmc.n_hits;
	double h = volet(cr, false);
	zmc.n_hits = n;
	cairo_destroy(cr);
	cairo_surface_destroy(s);
	return h < zmc.height ? h : zmc.height;
}

/* Les bandes de l'habillage : le voile du haut, le bouton de lecture d'une
 * vidéo, le bas (cercles, barre du temps). Le reste est transparent. */
static int bandes_habillage(double y0[3], double h[3]) {
	int n = 0;
	y0[n] = 0;
	h[n++] = VOILE_H;
	if (est_video()) {
		y0[n] = zmc.height / 2 - ZC_GRAND_CERCLE_D / 2 - 6;
		h[n++] = ZC_GRAND_CERCLE_D + 12;
	}
	double bas = cercles_y() - (est_video() ? 48 : 8);
	y0[n] = bas;
	h[n++] = zmc.height - bas;
	return n;
}

static bool en_mouvement(void) {
	return vu.glisse || vu.pan || vu.pince || vu.anim != A_AUCUNE || (est_video() && video_ouverte());
}

/* Une photo pendant un geste : sa texture, déjà pleine ; sinon son aperçu au
 * quart (une petite image) ; jamais l'image entière, qui ferait passer 17,5 Mo
 * au GPU dans cette image d'écran. Sans textures à nous (le GPU les a
 * refusées), l'image entière par le cœur, comme avant. */
static void poser_gpu(uint32_t id, double dx) {
	double x, y, w, h;
	int tl, th;
	unsigned t = vig_texture(id, &tl, &th);
	if (t) {
		cadre(tl, th, dx, &x, &y, &w, &h);
		const double c[4][3] = { { x, y, 0 }, { x + w, y, 0 }, { x, y + h, 0 }, { x + w, y + h, 0 } };
		zmc_gpu_texture_draw(t, c, 1);
		vu.n_textures++;
		return;
	}
	bool apercu = vig_gpu_textures();
	cairo_surface_t *s = apercu ? vig_apercu(id) : vig_entiere(id);
	if (!s) return;
	if (apercu) vu.n_apercus++;
	else vu.n_entieres++;
	cadre(cairo_image_surface_get_width(s), cairo_image_surface_get_height(s), dx, &x, &y, &w, &h);
	quad(s, id * 2 + 1, x, y, w, h, 1);
	cairo_surface_destroy(s);
}

/* À l'arrêt : les textures de la photo et de ses voisines, par bandes, peu à
 * la fois ; une image d'écran de plus tant qu'il en reste. */
static void preparer(void) {
	uint32_t ids[3];
	int n = 0;
	const int ordre[3] = { 0, 1, -1 };
	for (int k = 0; k < 3; k++) {
		int j = vu.i + ordre[k];
		if (j >= 0 && j < vu.n && vu.v[j].genre != GAL_VIDEO) ids[n++] = vu.v[j].id;
	}
	if (n && vig_televerser(ids, n, TELEVERSER_MS)) presenter();
}

void vue_par_dessus(void) {
	const struct gal_item *it = courant();
	if (zmc.page != P_VUE || !it) return;
	if (!en_mouvement()) {
		preparer();
		return;
	}
	double W = zmc.width, H = zmc.height;
	zmc_gpu_rect(0, 0, W, H, 0, 0, 0);
	if (it->genre == GAL_VIDEO && video_gl()) {
		int l, h;
		double x, y, w, hh;
		taille_video(&l, &h);
		video_gl_rendre(l, h);	/* remplie ici même, le cœur remet son état après (0307) */
		cadre(l, h, vu.dx, &x, &y, &w, &hh);
		const double coins[4][3] = { { x, y, 0 }, { x + w, y, 0 }, { x, y + hh, 0 }, { x + w, y + hh, 0 } };
		video_gl_poser(coins);
	} else if (it->genre == GAL_VIDEO) {
		int l, h;
		taille_video(&l, &h);
		if (video_image(&vu.image_video, l, h)) vu.rev_video++;
		if (vu.image_video) {
			double x, y, w, hh;
			cadre(cairo_image_surface_get_width(vu.image_video), cairo_image_surface_get_height(vu.image_video),
				vu.dx, &x, &y, &w, &hh);
			quad(vu.image_video, vu.rev_video, x, y, w, hh, 1);
		}
	} else {
		poser_gpu(it->id, vu.dx);
	}
	if (vu.dx < 0 && vu.i + 1 < vu.n && vu.v[vu.i + 1].genre != GAL_VIDEO) poser_gpu(vu.v[vu.i + 1].id, vu.dx + W);
	if (vu.dx > 0 && vu.i > 0 && vu.v[vu.i - 1].genre != GAL_VIDEO) poser_gpu(vu.v[vu.i - 1].id, vu.dx - W);
	if (!vu.immersif && !vu.glisse && vu.anim != A_GLISSE && !vu.volet) {
		int s = video_ouverte() ? (int)video_etat()->position : -1;
		if (s != vu.seconde) {
			vu.seconde = s;
			vu.hab_sale = true;
		}
		if (vu.hab_sale || !vu.n_hab) {
			for (int k = 0; k < vu.n_hab; k++) cairo_surface_destroy(vu.hab[k]);
			vu.n_hab = bandes_habillage(vu.hab_y, vu.hab_h);
			for (int k = 0; k < vu.n_hab; k++)
				vu.hab[k] = surface_de(habiller_seul, vu.hab_y[k], W, vu.hab_h[k], echelle());
			vu.rev_hab++;
			vu.hab_sale = false;
		}
		for (int k = 0; k < vu.n_hab; k++) quad(vu.hab[k], vu.rev_hab, 0, vu.hab_y[k], W, vu.hab_h[k], 1);
	}
	if (vu.volet || vu.anim == A_VOLET) {
		/* le fond du volet uni, par le GPU ; son contenu seul en image, à
		 * deux pixels par point le temps qu'il glisse (la page, à l'arrêt,
		 * le redessine net) */
		double L = volet_l(), x = W - L * vu.volet_t;
		if (vu.panneau_sale || !vu.panneau) {
			if (vu.panneau) cairo_surface_destroy(vu.panneau);
			vu.panneau_h = volet_contenu_h();
			vu.panneau = surface_de(volet_seul, 0, L, vu.panneau_h, 2);
			vu.rev_panneau++;
			vu.panneau_sale = false;
		}
		zmc_gpu_rect(x, 0, L, H, 0x1f / 255.0, 0x1f / 255.0, 0x1f / 255.0);
		quad(vu.panneau, vu.rev_panneau, x, 0, L, vu.panneau_h, 1);
	}
	if (octets_image > octets_image_max) octets_image_max = octets_image;
	octets_image = 0;
	if (vu.anim != A_AUCUNE || vu.glisse || vu.pan || vu.pince || en_lecture()) presenter();
}

/* ---- animations ---- */

static double adouci(double t) {
	t = t < 0 ? 0 : t > 1 ? 1 : t;
	return 1 - (1 - t) * (1 - t) * (1 - t);
}

static void pas(void) {
	uint32_t ms = zmc_now_ms() - vu.anim_t0;
	if (vu.anim == A_GLISSE) {
		double t = ms / (double)GLISSE_MS;
		vu.dx = vu.de + (vu.vers - vu.de) * adouci(t);
		if (t >= 1) {
			vu.anim = A_AUCUNE;
			sur_image(NULL);
			vu.dx = 0;
			if (vu.sens) {
				vu.i += vu.sens;
				changer_de_media();
			}
			redessiner();
		}
	} else if (vu.anim == A_VOLET) {
		double t = ms / (double)VOLET_MS;
		vu.volet_t = vu.de + (vu.vers - vu.de) * adouci(t);
		if (t >= 1) {
			vu.anim = A_AUCUNE;
			sur_image(NULL);
			vu.volet = vu.vers > 0.5;
			vu.volet_t = vu.volet ? 1 : 0;
			redessiner();
		}
	}
}

static void animer(int sorte, double de, double vers) {
	vu.anim = sorte;
	vu.de = de;
	vu.vers = vers;
	vu.anim_t0 = zmc_now_ms();
	if (anime()) {
		sur_image(pas);
		presenter();
	} else {	/* sans écran : tout de suite au bout */
		vu.anim_t0 -= 10000;
		pas();
	}
}

/* Vers le média suivant (+1) ou précédent (-1), en glissant depuis dx. */
static void aller_vers(int sens) {
	if (sens && (vu.i + sens < 0 || vu.i + sens >= vu.n)) sens = 0;	/* au bout : retour en place */
	vu.sens = sens;
	animer(A_GLISSE, vu.dx, -sens * zmc.width);
}

static void volet_ouvrir(bool ouvrir) {
	vu.panneau_sale = true;
	if (ouvrir) vu.volet = true;
	animer(A_VOLET, vu.volet_t, ouvrir ? 1 : 0);
}

/* ---- le diaporama et le délai des informations d'une vidéo ---- */

static void diapo(void) {
	if (!vu.diaporama || zmc.page != P_VUE) {
		arreter_diaporama();
		return;
	}
	if (vu.i + 1 >= vu.n) {
		arreter_diaporama();
		return;
	}
	aller_vers(1);
}

static void cacher_infos(void) {
	minuterie(0, NULL);
	if (en_lecture()) {
		vu.immersif = true;
		redessiner();
		presenter();
	}
}

/* ---- touchers ---- */

void vue_activer(int action, int arg) {
	const struct gal_item *it = courant();
	struct gal *g = galerie_base();
	arreter_diaporama();
	switch (action) {
	case ACT_V_FAVORI:
		if (it && g) {
			gal_favori(g, it->id, !(it->bits & GAL_BIT_FAVORI));
			vu.menu = V_AUCUN;
			galerie_recharger();
		}
		break;
	case ACT_V_SUPPRIMER:
		if (it && g) {
			vu.menu = V_AUCUN;
			video_fermer();
			gal_corbeille_jeter(g, it->id);
			galerie_recharger();
		}
		break;
	case ACT_V_PLUS: menu_ouvrir(V_PLUS); break;
	case ACT_V_MODIFIER:
		if (it && it->genre != GAL_VIDEO && retouche_possible(vu.meta.format) && vu.chemin[0]) {
			vu.menu = V_AUCUN;
			retouche_ouvrir(it->id, vu.chemin, vu.meta.format, P_VUE);
		}
		break;
	case ACT_V_INFOS: volet_ouvrir(true); break;
	case ACT_V_VOLET_FERMER: volet_ouvrir(false); break;
	case ACT_V_EFFACER: menu_ouvrir(V_EFFACER); break;
	case ACT_V_FERMER:
		vu.menu = V_AUCUN;
		redessiner();
		break;
	case ACT_V_LIGNE: {
		int sorte = vu.menu;
		vu.menu = V_AUCUN;
		if (sorte == V_PLUS) {
			arg = arg >= 0 && arg < vu.n_lignes ? vu.codes[arg] : -1;
			if (arg == VUE_RENOMMER && it) {
				galerie_renommer_media(it->id, vu.nom, P_VUE);
				return;
			}
			if ((arg == VUE_FOND || arg == VUE_FOND_VERROU) && vu.chemin[0]) {
				/* l'aperçu de Paramètres (0514 du shell 5) : l'écran d'accueil ou
				 * de verrouillage avec cette photo, valider ou annuler là-bas ;
				 * c'est Paramètres qui écrit la configuration. Paramètres
				 * refuse un chemin de plus de 255 octets (code 2, sans fenêtre) :
				 * il est refusé ici d'abord, pour le dire. */
				struct stat st;
				vu.message = NULL;
				if (strlen(vu.chemin) > FOND_PARAMETRES_MAX || stat(vu.chemin, &st) != 0 || !S_ISREG(st.st_mode)) {
					menu_ouvrir(V_MESSAGE);
					return;
				}
				const char *const av[] = { "ztsettings", "--wallpaper", arg == VUE_FOND_VERROU ? "lock" : "start",
					vu.chemin, NULL };
				snprintf(vu.commande, sizeof(vu.commande), "%s %s %s %s", av[0], av[1], av[2], av[3]);
				if (a_l_ecran() && !zc_lancer(av)) {
					vu.message = "Settings could not be opened.";
					menu_ouvrir(V_MESSAGE);
					return;
				}
			}
			if (arg == VUE_DETAILS) volet_ouvrir(true);
			else if (arg == VUE_ALBUM) menu_ouvrir(V_ALBUMS);
			else if (arg == VUE_DIAPORAMA) {
				vu.diaporama = true;
				vu.immersif = true;
				if (anime()) minuterie(DIAPO_MS, diapo);
			}
		} else if (sorte == V_ALBUMS && it && g && arg >= 0 && arg < vu.n_lignes) {
			if (vu.albums[arg] < 0) {
				galerie_nouvel_album(it->id, P_VUE);
				return;
			}
			if (gal_album_ajouter(g, vu.albums[arg], it->id) == 0)
				galerie_noter("added to the album %s", vu.textes[arg]);
			galerie_recharger();
		} else if (sorte == V_EFFACER && arg == 0 && vu.chemin[0]) {
			if (gal_nettoyer(vu.chemin, ZT_("without metadata"), vu.copie, sizeof(vu.copie)) == 0) {
				travail_balayer();	/* la copie entre dans la galerie */
				menu_ouvrir(V_ORIGINAL);
				return;
			}
		} else if (sorte == V_ORIGINAL && arg == 0 && it && g) {
			vu.volet = false;
			vu.volet_t = 0;
			video_fermer();
			gal_corbeille_jeter(g, it->id);
			galerie_recharger();
		}
		redessiner();
		break;
	}
	default: break;
	}
}

static bool sur_bouton_lecture(double x, double y) {
	double dx = x - zmc.width / 2, dy = y - zmc.height / 2, r = ZC_GRAND_CERCLE_D / 2 + 12;
	return est_video() && (!vu.immersif || !en_lecture()) && dx * dx + dy * dy <= r * r;
}

static void toucher_bref(double x, double y, uint32_t quand) {
	if (sur_bouton_lecture(x, y)) {
		bool lire = !en_lecture();
		video_lecture(lire);
		vu.immersif = lire;
		redessiner();
		return;
	}
	if (en_lecture()) {	/* les informations et le bouton pause, une demi-seconde */
		vu.immersif = false;
		redessiner();
		if (anime()) minuterie(500, cacher_infos);
		return;
	}
	bool double_toucher = !est_video() && quand - vu.dernier_toucher < TOUCHER_MS &&
		fabs(x - vu.tx) < 40 && fabs(y - vu.ty) < 40;
	vu.dernier_toucher = double_toucher ? 0 : quand;
	vu.tx = x;
	vu.ty = y;
	if (double_toucher) {
		/* le premier toucher a basculé l'habillage : on le remet */
		vu.immersif = !vu.immersif;
		int l, h;
		taille_image(&l, &h);
		if (vu.zoom > 1.01) {
			vu.zoom = 1;
			vu.zx = vu.zy = 0;
		} else {
			/* le point touché reste sous le doigt */
			vu.zx = (zmc.width / 2 - x) * (ZOOM_DOUBLE - 1);
			vu.zy = (zmc.height / 2 - y) * (ZOOM_DOUBLE - 1);
			vu.zoom = ZOOM_DOUBLE;
			borner_pan(l, h);
		}
	} else {
		vu.immersif = !vu.immersif;
	}
	redessiner();
}

bool vue_doigt(int phase, int id, double x, double y, uint32_t quand) {
	if (zmc.page != P_VUE) return false;
	if (phase == 0) {
		if (vu.doigt >= 0 || vu.menu != V_AUCUN || vu.volet || vu.anim != A_AUCUNE) return false;
		/* les informations et les cercles sont aux zones de la page */
		bool habille = !vu.immersif;
		double cy = cercles_y();
		if (habille && (y < INFOS_H || (y > cy - 12 && x > zmc.width - ZMC_MARGIN - 5 * (ZC_CERCLE_D + ZC_CERCLE_ECART))))
			return false;
		arreter_diaporama();
		vu.doigt = id;
		vu.x0 = vu.x = x;
		vu.y0 = vu.y = y;
		vu.t0 = vu.t = quand;
		vu.bouge = false;
		vu.zx0 = vu.zx;
		vu.zy0 = vu.zy;
		return true;
	}
	if (id != vu.doigt) return false;
	if (phase == 1) {
		double ddx = x - vu.x0, ddy = y - vu.y0;
		if (!vu.bouge && ddx * ddx + ddy * ddy > 100) {
			vu.bouge = true;
			if (vu.zoom > 1.01) vu.pan = true;
			else if (!en_lecture() && fabs(ddx) > fabs(ddy)) vu.glisse = true;
		}
		vu.t = quand;
		if (vu.pan) {
			int l, h;
			taille_image(&l, &h);
			vu.zx = vu.zx0 + ddx;
			vu.zy = vu.zy0 + ddy;
			borner_pan(l, h);
			presenter();
		} else if (vu.glisse) {
			/* au bout de la liste, le geste résiste */
			bool bout = (ddx > 0 && vu.i == 0) || (ddx < 0 && vu.i == vu.n - 1);
			vu.dx = bout ? ddx / 3 : ddx;
			presenter();
		}
		vu.x = x;
		vu.y = y;
		return true;
	}
	vu.doigt = -1;
	if (phase == 3) {	/* annulé : tout revient en place */
		vu.pan = false;
		if (vu.glisse) {
			vu.glisse = false;
			aller_vers(0);
		}
		return true;
	}
	if (vu.pan) {
		vu.pan = false;
		redessiner();
	} else if (vu.glisse) {
		vu.glisse = false;
		double duree_ms = quand > vu.t0 ? (double)(quand - vu.t0) : 1;
		double vitesse = (vu.x - vu.x0) / duree_ms;	/* points par ms */
		int sens = vu.dx < -zmc.width / 4 || vitesse < -0.5 ? 1 : vu.dx > zmc.width / 4 || vitesse > 0.5 ? -1 : 0;
		aller_vers(sens);
	} else if (!vu.bouge && quand - vu.t0 < 600) {
		toucher_bref(vu.x0, vu.y0, quand);
	}
	return true;
}

bool vue_pincer(int phase, double rapport, double cx, double cy) {
	if (zmc.page != P_VUE || est_video() || vu.menu != V_AUCUN || vu.volet) return false;
	int l, h;
	taille_image(&l, &h);
	if (phase == 0) {
		arreter_diaporama();
		vu.pince = true;
		vu.glisse = vu.pan = false;
		vu.dx = 0;
		vu.zoom0 = vu.zoom;
		vu.zx0 = vu.zx;
		vu.zy0 = vu.zy;
		vu.pcx = cx;
		vu.pcy = cy;
		return true;
	}
	if (phase == 1) {
		double z = vu.zoom0 * rapport;
		z = z < 1 ? 1 : z > ZOOM_MAX ? ZOOM_MAX : z;
		/* le point entre les doigts reste entre les doigts */
		double k = z / vu.zoom0;
		vu.zx = (cx - zmc.width / 2) - (vu.pcx - zmc.width / 2 - vu.zx0) * k;
		vu.zy = (cy - zmc.height / 2) - (vu.pcy - zmc.height / 2 - vu.zy0) * k;
		vu.zoom = z;
		borner_pan(l, h);
		presenter();
		return true;
	}
	vu.pince = false;
	if (vu.zoom < 1.05) {
		vu.zoom = 1;
		vu.zx = vu.zy = 0;
	}
	redessiner();
	return true;
}

/* ---- l'écran simulé, pour les essais ---- */

bool galerie_ecran_simule;

void vue_essai_ecran(bool on) {
	simu.on = on;
	galerie_ecran_simule = on;
	simu.image = simu.tic = NULL;
	simu.redessins = 0;
}

/* Les images d'écran tant qu'une animation en demande (au plus `max`) : le
 * pas de l'animation, puis .overlay, comme le cœur les enchaîne. Chacune est
 * mesurée ; rend le nombre d'images, et le pire temps dans *pire_ms. */
int vue_essai_images(int max, double *pire_ms) {
	int n = 0;
	double pire = 0;
	while (simu.image && n < max) {
		/* (le temps processeur du fil : le banc est partagé) */
		struct timespec a, b;
		clock_gettime(CLOCK_THREAD_CPUTIME_ID, &a);
		simu.image();
		vue_par_dessus();
		clock_gettime(CLOCK_THREAD_CPUTIME_ID, &b);
		double ms = (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6;
		if (ms > pire) pire = ms;
		n++;
		struct timespec p = { 0, 4 * 1000 * 1000 };	/* le temps passe entre deux images */
		nanosleep(&p, NULL);
	}
	if (pire_ms) *pire_ms = pire;
	return n;
}

bool vue_essai_minuterie(void) {
	if (!simu.tic) return false;
	simu.tic();
	return true;
}

int vue_essai_redessins(void) {
	return simu.redessins;
}

const char *vue_essai_commande(void) {
	return vu.commande;
}

/* le plus gros envoi au GPU d'une image d'écran en mouvement, depuis la
 * dernière fois (puis remis à zéro) */
double vue_essai_octets_max(void) {
	double m = octets_image_max;
	octets_image_max = 0;
	return m;
}

/* ---- l'état, pour les essais ---- */

const struct vue_etat *vue_etat(void) {
	etat_vue = (struct vue_etat){ .id = vu.id, .i = vu.i, .n = vu.n, .immersif = vu.immersif,
		.volet = vu.volet, .menu = vu.menu != V_AUCUN, .diaporama = vu.diaporama, .zoom = vu.zoom,
		.entieres_au_coeur = vu.n_entieres, .textures = vu.n_textures, .apercus = vu.n_apercus };
	return &etat_vue;
}

static void video_nouvelle(void) {
	if (en_lecture() && !zmc.active && a_l_ecran()) video_lecture(false);	/* l'appli n'est plus devant */
	if (zmc.page == P_VUE) presenter();
}

/* Une image entière décodée. La page n'est redessinée (et renvoyée en entier
 * au GPU par le cœur) que pour celle que l'on voit ; une voisine ne demande
 * qu'une image d'écran, où .overlay remplira sa texture. Avant, chaque arrivée
 * redessinait la page : deux pages de 17,5 Mo de plus par glissement. */
static void entiere_arrivee(uint32_t id) {
	if (zmc.page != P_VUE) {
		if (a_l_ecran()) zmc_redraw();	/* la retouche montre l'image entière */
		return;
	}
	if (id == vu.id) redessiner();
	else presenter();
}

void vue_init(void) {
	video_rappel(video_nouvelle);
	vig_entieres_rappel(entiere_arrivee);
}

void vue_fin(void) {
	video_fermer();
	free(vu.v);
	vu.v = NULL;
	vu.n = 0;
	if (vu.image_video) cairo_surface_destroy(vu.image_video);
	for (int k = 0; k < vu.n_hab; k++) cairo_surface_destroy(vu.hab[k]);
	vu.n_hab = 0;
	if (vu.panneau) cairo_surface_destroy(vu.panneau);
	vu.image_video = vu.panneau = NULL;
}
