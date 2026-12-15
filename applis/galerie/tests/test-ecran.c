// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : essais des pages sans écran. Un dossier personnel neuf,
 * de vraies images (JPEG et PNG), le balayage et les vignettes sur leurs
 * fils, puis les gestes de la chronologie, de la corbeille et des albums par
 * les rappels de l'appli, et chaque page rendue en PNG.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <dirent.h>
#include <math.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <mpv/client.h>
#include "ecran.h"
#include "zc-vignettes-cles.h"

static int ko;
static char maison[4096];

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static void ecrire(const char *rel, const char *contenu) {
	char c[4300];
	snprintf(c, sizeof(c), "%s/%s", maison, rel);
	FILE *f = fopen(c, "w");
	if (f) {
		fputs(contenu, f);
		fclose(f);
	}
}

/* une image de 640 × 480, d'une couleur, en JPEG ou en PNG ; `age` en jours */
static void image(const char *rel, double r, double v, double b, int age) {
	char c[4300];
	snprintf(c, sizeof(c), "%s/%s", maison, rel);
	char *d = strrchr(c, '/');
	*d = 0;
	gal_mkdir_p(c, 0700);
	*d = '/';
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 640, 480);
	cairo_t *cr = cairo_create(s);
	/* un paysage simple, pour que les rendus se lisent : ciel en dégradé de la
	 * couleur donnée, soleil, deux collines */
	cairo_pattern_t *ciel = cairo_pattern_create_linear(0, 0, 0, 480);
	cairo_pattern_add_color_stop_rgb(ciel, 0, r, v, b);
	cairo_pattern_add_color_stop_rgb(ciel, 1, r * 0.35 + 0.5, v * 0.35 + 0.5, b * 0.35 + 0.5);
	cairo_set_source(cr, ciel);
	cairo_paint(cr);
	cairo_pattern_destroy(ciel);
	cairo_set_source_rgb(cr, 1, 0.95, 0.8);
	cairo_arc(cr, 470, 130, 46, 0, 6.2832);
	cairo_fill(cr);
	cairo_set_source_rgb(cr, r * 0.4, v * 0.4 + 0.15, b * 0.4);
	cairo_move_to(cr, 0, 480);
	cairo_curve_to(cr, 120, 300, 260, 290, 380, 400);
	cairo_curve_to(cr, 460, 340, 560, 320, 640, 380);
	cairo_line_to(cr, 640, 480);
	cairo_close_path(cr);
	cairo_fill(cr);
	cairo_destroy(cr);
	if (strstr(rel, ".png")) {
		cairo_surface_write_to_png(s, c);
	} else {
		/* cairo range ses pixels en 0xXXRRGGBB, gdk-pixbuf en R, V, B */
		static guchar rvb[640 * 480 * 3];
		cairo_surface_flush(s);
		const unsigned char *px = cairo_image_surface_get_data(s);
		int pas = cairo_image_surface_get_stride(s);
		for (int y = 0; y < 480; y++) {
			const uint32_t *ligne = (const uint32_t *)(px + (size_t)y * pas);
			for (int x = 0; x < 640; x++) {
				guchar *o = rvb + ((size_t)y * 640 + x) * 3;
				o[0] = ligne[x] >> 16 & 255;
				o[1] = ligne[x] >> 8 & 255;
				o[2] = ligne[x] & 255;
			}
		}
		GdkPixbuf *p = gdk_pixbuf_new_from_data(rvb, GDK_COLORSPACE_RGB, FALSE, 8, 640, 480,
			640 * 3, NULL, NULL);
		gdk_pixbuf_save(p, c, "jpeg", NULL, "quality", "80", NULL);
		g_object_unref(p);
	}
	cairo_surface_destroy(s);
	struct timespec t[2];
	t[0].tv_sec = t[1].tv_sec = time(NULL) - (time_t)age * 86400;
	t[0].tv_nsec = t[1].tv_nsec = 0;
	utimensat(AT_FDCWD, c, t, 0);
}

static int fichiers(const char *rel) {
	char c[4300];
	int n = 0;
	snprintf(c, sizeof(c), "%s/%s", maison, rel);
	DIR *d = opendir(c);
	if (!d) return 0;
	struct dirent *e;
	while ((e = readdir(d))) {
		if (e->d_name[0] == '.') continue;
		if (e->d_type == DT_DIR) {
			char sous[4400];
			snprintf(sous, sizeof(sous), "%s/%s", rel, e->d_name);
			n += fichiers(sous);
		} else {
			n++;
		}
	}
	closedir(d);
	return n;
}

/* Avec GALERIE_RENDUS=1 (tests/rendus.sh), chaque page est aussi rendue à 600
 * points de large (tablette), sous « nom-600.png », vignettes faites. */
static void rendu_600(int page, const char *chemin) {
	char autre[1100], rien[1100];
	snprintf(autre, sizeof(autre), "%.*s-600.png", (int)(strlen(chemin) - 4), chemin);
	snprintf(rien, sizeof(rien), "%.*s-rien.png", (int)(strlen(chemin) - 4), chemin);
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	zmc_render_png(&galerie_appli, page, 664, autre);
	vig_attendre();
	zmc_render_png(&galerie_appli, page, 664, autre);
	/* et la largeur d'avant, pour la suite des essais */
	setenv("ZMC_RENDER_WIDTH", "360", 1);
	zmc_render_png(&galerie_appli, page, 664, rien);
	remove(rien);
	unsetenv("ZMC_RENDER_WIDTH");
}

static bool rendu(int page, const char *nom) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	if (zmc_render_png(&galerie_appli, page, 664, chemin) != 0) return false;
	if (getenv("GALERIE_RENDUS") && zmc.width < 500) rendu_600(page, chemin);
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) > 0;
	cairo_surface_destroy(s);
	return bon;
}

/* Une vidéo de 2 s écrite par libmpv depuis une mire (pour les essais). */
static bool mire_video(const char *chemin) {
	mpv_handle *m = mpv_create();
	bool fini = false;
	if (!m) return false;
	mpv_set_option_string(m, "o", chemin);
	mpv_set_option_string(m, "ao", "null");
	mpv_set_option_string(m, "config", "no");
	if (mpv_initialize(m) < 0) {
		mpv_terminate_destroy(m);
		return false;
	}
	const char *cmd[] = { "loadfile", "av://lavfi:testsrc=size=320x240:rate=10:duration=2", NULL };
	mpv_command(m, cmd);
	for (int k = 0; k < 100 && !fini; k++) {
		mpv_event *e = mpv_wait_event(m, 0.1);
		fini = e->event_id == MPV_EVENT_END_FILE;
	}
	mpv_terminate_destroy(m);
	struct stat st;
	return fini && stat(chemin, &st) == 0 && st.st_size > 1000;
}

static void taper(const char *s) {
	char un[2] = { 0, 0 };
	for (; *s; s++) {
		un[0] = *s;
		galerie_appli.text(un);
	}
}

int main(void) {
	const char *base = getenv("HOME");
	snprintf(maison, sizeof(maison), "%s/galerie-XXXXXX", base ? base : "/tmp");
	gal_mkdir_p(base ? base : "/tmp", 0700);
	if (!mkdtemp(maison)) {
		perror("mkdtemp");
		return 1;
	}
	setenv("HOME", maison, 1);
	setenv("TZ", "UTC", 1);
	tzset();
	gal_mkdir_p(maison, 0700);
	char cfg[4300];
	snprintf(cfg, sizeof(cfg), "%s/.config/ztmetro", maison);
	gal_mkdir_p(cfg, 0700);
	ecrire(".config/ztmetro/config", "language = fr\n");

	image("Pictures/ztCamera/IMG_20261208_143210.jpg", 0.1, 0.4, 0.8, 6);
	image("Pictures/ztCamera/IMG_20261130_101010.jpg", 0.8, 0.3, 0.1, 14);
	image("Pictures/ztCamera/IMG_20261129_090000.jpg", 0.2, 0.7, 0.3, 15);
	image("Pictures/Screenshots/Screenshot_20261213_090000.png", 0.5, 0.5, 0.5, 1);
	image("Downloads/affiche.png", 0.9, 0.8, 0.1, 0);

	verifie(galerie_init() == 0, "galerie_init");
	verifie(!strcmp(ZT_("gallery"), "galerie"), "les phrases de l'appli sont traduites");
	travail_attendre();
	galerie_recharger();
	verifie(galerie_compte(P_CHRONO) == 5, "la chronologie montre les cinq images");
	verifie(galerie_compte(P_ALBUMS) >= 2, "albums automatiques (appareil photo, captures) et dossiers");

	verifie(rendu(P_CHRONO, "galerie-chrono-attente.png"), "chronologie rendue, vignettes demandées");
	vig_attendre();
	verifie(fichiers(".cache/ztos/galerie/vignettes") == 5, "cinq vignettes fabriquées et gardées sur le disque");
	verifie(rendu(P_CHRONO, "galerie-chrono.png"), "chronologie rendue avec ses vignettes (B7)");
	rendu(P_ALBUMS, "galerie-albums.png");
	vig_attendre();
	verifie(rendu(P_ALBUMS, "galerie-albums.png"), "albums rendus, bandeau à 40 % (B7)");
	verifie(rendu(P_LIEUX, "galerie-lieux.png"), "lieux rendus");
	verifie(rendu(P_PARAMS, "galerie-parametres.png"), "paramètres rendus (B8)");

	/* les captures d'écran hors de la chronologie (réglage de B8) */
	zmc.page = P_PARAMS;
	galerie_appli.activate(ACT_CAPTURES, 0);
	verifie(galerie_compte(P_CHRONO) == 4, "réglage : captures d'écran retirées de la chronologie");
	galerie_appli.activate(ACT_CAPTURES, 0);
	verifie(galerie_compte(P_CHRONO) == 5, "réglage : captures d'écran remises");

	/* pincer : 4 -> 3 colonnes, puis 6 au plus */
	zmc.page = P_CHRONO;
	verifie(galerie_appli.pinch == galerie_pincer, "le pincement est branché sur le cœur (0301)");
	verifie(galerie_appli.footer && galerie_appli.footer(NULL, P_CHRONO) == BARRE_H &&
		galerie_appli.footer(NULL, P_ALBUM) == 0, "la barre est le pied fixe des quatre onglets (0302)");
	verifie(galerie_pincer(0, 1, 180, 300), "le pincement est pris sur la chronologie");
	galerie_pincer(1, 1.3, 180, 300);
	verifie(galerie_colonnes() == 3, "écarter les doigts : 3 tuiles par ligne");
	galerie_pincer(1, 1.4, 180, 300);
	verifie(galerie_colonnes() == 3, "pas moins de 3");
	galerie_pincer(1, 1.0, 180, 300);
	galerie_pincer(1, 0.75, 180, 300);
	galerie_pincer(1, 0.55, 180, 300);
	galerie_pincer(1, 0.40, 180, 300);
	galerie_pincer(1, 0.30, 180, 300);
	verifie(galerie_colonnes() == 6, "rapprocher les doigts : jusqu'à 6, un cran à la fois");
	galerie_pincer(2, 0.30, 180, 300);
	vig_attendre();
	rendu(P_CHRONO, "galerie-chrono-6.png");
	vig_attendre();
	verifie(rendu(P_CHRONO, "galerie-chrono-6.png"), "chronologie à 6 par ligne (B9)");
	galerie_pincer(0, 1, 180, 300);
	galerie_pincer(1, 1.3, 180, 300);
	galerie_pincer(1, 1.7, 180, 300);
	galerie_pincer(2, 1.7, 180, 300);
	verifie(galerie_colonnes() == 4, "retour à 4");

	/* un appui long sur une tuile : le menu ; mettre à la corbeille */
	verifie(galerie_appli.hold(ACT_TUILE, 0), "appui long sur une tuile : le menu s'ouvre");
	galerie_appli.activate(ACT_MENU, MENU_JETER);
	verifie(galerie_compte(P_CHRONO) == 4 && galerie_compte(P_CORBEILLE) == 1,
		"mise à la corbeille : quatre dans la chronologie, un dans la corbeille");
	verifie(fichiers(".local/share/Trash/files") == 1 && fichiers(".local/share/Trash/info") == 1,
		"le fichier est dans la corbeille XDG avec sa fiche");
	/* la page de la corbeille est la page commune (zc-corbeille-vue), la même que Fichiers */
	zmc.page = P_PARAMS;
	galerie_appli.activate(ACT_CORBEILLE, 0);
	verifie(zmc.page == P_CORBEILLE && galerie_compte(P_CORBEILLE) == 1, "paramètres > corbeille : la page commune");
	verifie(galerie_appli.footer(NULL, P_CORBEILLE) > 0, "ses cercles au pied : restaurer, supprimer, « … »");
	verifie(rendu(P_CORBEILLE, "galerie-corbeille.png"), "corbeille rendue (liste commune)");
	galerie_appli.activate(ACT_CV_LIGNE, 0);
	galerie_appli.activate(ACT_CV_RESTAURER, 0);
	verifie(galerie_compte(P_CHRONO) == 5 && galerie_compte(P_CORBEILLE) == 0, "restaurée depuis la page commune");
	verifie(fichiers(".local/share/Trash/files") == 0, "la corbeille XDG est vide");

	/* jeter puis vider (« … », puis confirmer) */
	zmc.page = P_CHRONO;
	galerie_appli.hold(ACT_TUILE, 1);
	galerie_appli.activate(ACT_MENU, MENU_JETER);
	zmc.page = P_PARAMS;
	galerie_appli.activate(ACT_CORBEILLE, 0);
	galerie_appli.activate(ACT_CV_PLUS, 0);
	galerie_appli.activate(ACT_MENU, CV_VIDER);
	galerie_appli.activate(ACT_MENU, 0);
	verifie(galerie_compte(P_CORBEILLE) == 0 && galerie_compte(P_CHRONO) == 4 &&
		fichiers(".local/share/Trash/files") == 0, "vider la corbeille : supprimé pour de bon");
	/* une photo posée exprès : jetée, choisie, supprimée (confirmer) */
	image("Pictures/a-jeter.jpg", 0.3, 0.3, 0.3, 0);
	travail_balayer();
	travail_attendre();
	galerie_recharger();
	verifie(galerie_compte(P_CHRONO) == 5, "une photo de plus");
	{
		char c[4400];
		snprintf(c, sizeof(c), "%s/Pictures/a-jeter.jpg", maison);
		const struct gal_item *v;
		int n, k = -1;
		galerie_liste(P_CHRONO, &v, &n);
		for (int i = 0; i < n && k < 0; i++) {
			char rel[4400];
			if (gal_chemin(galerie_base(), v[i].id, rel, sizeof(rel)) > 0 && !strcmp(rel, "Pictures/a-jeter.jpg")) k = i;
		}
		zmc.page = P_CHRONO;
		galerie_appli.hold(ACT_TUILE, k);
		galerie_appli.activate(ACT_MENU, MENU_JETER);
		zmc.page = P_PARAMS;
		galerie_appli.activate(ACT_CORBEILLE, 0);
		galerie_appli.activate(ACT_CV_PLUS, 0);
		galerie_appli.activate(ACT_MENU, CV_TOUT);
		galerie_appli.activate(ACT_CV_SUPPRIMER, 0);
		galerie_appli.activate(ACT_MENU, 0);
		verifie(k >= 0 && galerie_compte(P_CORBEILLE) == 0 && galerie_compte(P_CHRONO) == 4 &&
			access(c, F_OK) != 0, "tout choisir, supprimer : parti pour de bon");
	}

	/* un nouvel album depuis le menu d'une tuile */
	zmc.page = P_CHRONO;
	int avant = galerie_compte(P_ALBUMS);
	galerie_appli.hold(ACT_TUILE, 0);
	galerie_appli.activate(ACT_MENU, MENU_DANS_ALBUM);
	galerie_appli.activate(ACT_MENU, 0);	/* aucun album : la seule ligne, « nouvel album… » */
	verifie(zmc.page == P_NOM, "« nouvel album… » ouvre la page du nom");
	verifie(rendu(P_NOM, "galerie-nom.png"), "page du nom rendue");
	taper("Vacances");
	galerie_appli.text("\b");
	taper("s\n");
	verifie(zmc.page == P_CHRONO && galerie_compte(P_ALBUMS) == avant + 1, "album « Vacances » créé, retour");
	/* même nom : refusé */
	zmc.page = P_ALBUMS;
	galerie_appli.activate(ACT_NOUVEL, 0);
	taper("vacances\n");
	verifie(zmc.page == P_NOM && galerie_compte(P_ALBUMS) == avant + 1, "un nom déjà pris est refusé");
	verifie(rendu(P_NOM, "galerie-nom-pris.png"), "page du nom rendue avec l'erreur");
	galerie_appli.back();
	verifie(zmc.page == P_ALBUMS, "retour aux albums");
	/* ouvrir l'album : un média */
	galerie_appli.activate(ACT_ALBUM, galerie_compte(P_ALBUMS) - 1);
	verifie(zmc.page == P_ALBUM && galerie_compte(P_ALBUM) == 1, "l'album contient le média");
	vig_attendre();
	verifie(rendu(P_ALBUM, "galerie-album.png"), "album rendu");
	galerie_appli.hold(ACT_TUILE, 0);
	galerie_appli.activate(ACT_MENU, MENU_RETIRER);
	verifie(galerie_compte(P_ALBUM) == 0 && galerie_compte(P_CHRONO) == 4, "retiré de l'album, pas de la galerie");
	galerie_appli.back();
	verifie(zmc.page == P_ALBUMS, "retour : albums");
	galerie_appli.back();
	verifie(zmc.page == P_CHRONO, "retour : chronologie");
	verifie(!galerie_appli.back(), "retour depuis la chronologie : l'appli se ferme");
	galerie_appli.activate(ACT_ONGLET, P_PARAMS);
	verifie(zmc.page == P_PARAMS, "onglet « paramètres » de la barre");
	galerie_appli.activate(ACT_ONGLET, P_CHRONO);
	verifie(zmc.page == P_CHRONO, "onglet « galerie » de la barre");

	/* un fichier arrive pendant que l'appli est ouverte */
	image("Pictures/ztCamera/IMG_20261214_080000.jpg", 0.6, 0.1, 0.6, 0);
	travail_balayer();
	travail_attendre();
	galerie_recharger();
	verifie(galerie_compte(P_CHRONO) == 5, "nouveau fichier vu au balayage suivant");

	/* ---- la visionneuse (B10, B11) ---- */
	zmc.page = P_CHRONO;
	galerie_appli.activate(ACT_TUILE, 1);
	verifie(zmc.page == P_VUE && vue_etat()->i == 1 && vue_etat()->n == 5, "toucher une tuile ouvre la visionneuse");
	rendu(P_VUE, "galerie-vue.png");
	vig_attendre();
	verifie(rendu(P_VUE, "galerie-vue.png"), "visionneuse rendue : photo, voile #2A2623, cercles (B10)");
	{
		/* les octets d'une texture : R, V, B, A (l'ordre de GL), pas celui de cairo */
		cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 2, 2);
		cairo_surface_flush(s);
		uint32_t *px = (uint32_t *)cairo_image_surface_get_data(s);
		int pas = cairo_image_surface_get_stride(s) / 4;
		px[0] = 0x00112233u;
		px[1] = 0xff445566u;
		px[pas] = 0x00778899u;
		px[pas + 1] = 0x00aabbccu;
		cairo_surface_mark_dirty(s);
		unsigned char o[8];
		vig_bande_rgba(s, 1, 1, o);
		verifie(o[0] == 0x77 && o[1] == 0x88 && o[2] == 0x99 && o[3] == 255 && o[4] == 0xaa && o[7] == 255,
			"texture d'une photo : octets R, V, B, A, ligne voulue");
		vig_bande_rgba(s, 0, 1, o);
		verifie(o[0] == 0x11 && o[2] == 0x33 && o[4] == 0x44 && o[6] == 0x66, "texture : première ligne");
		cairo_surface_destroy(s);
	}
	verifie(galerie_appli.touch(0, 7, 180, 360, 1000) && galerie_appli.touch(2, 7, 0, 0, 1080) &&
		vue_etat()->immersif, "un toucher : immersif");
	verifie(rendu(P_VUE, "galerie-vue-immersif.png"), "visionneuse immersive rendue");
	galerie_appli.touch(0, 7, 180, 360, 3000);
	galerie_appli.touch(2, 7, 0, 0, 3050);
	verifie(!vue_etat()->immersif, "un autre toucher : tout revient");
	/* glisser vers la gauche : la suivante ; vers la droite : la précédente */
	galerie_appli.touch(0, 7, 300, 400, 5000);
	galerie_appli.touch(1, 7, 200, 402, 5050);
	galerie_appli.touch(1, 7, 80, 404, 5100);
	galerie_appli.touch(2, 7, 0, 0, 5150);
	verifie(vue_etat()->i == 2, "glisser à gauche : le média suivant");
	galerie_appli.touch(0, 7, 60, 400, 7000);
	galerie_appli.touch(1, 7, 200, 402, 7050);
	galerie_appli.touch(1, 7, 300, 404, 7100);
	galerie_appli.touch(2, 7, 0, 0, 7150);
	verifie(vue_etat()->i == 1, "glisser à droite : le précédent");
	galerie_appli.touch(0, 7, 300, 400, 9000);
	galerie_appli.touch(1, 7, 280, 401, 9300);
	galerie_appli.touch(1, 7, 260, 401, 9600);
	galerie_appli.touch(2, 7, 0, 0, 9900);
	verifie(vue_etat()->i == 1, "un petit glissement lent : retour en place");
	/* double toucher, pincement */
	galerie_appli.touch(0, 7, 120, 300, 12000);
	galerie_appli.touch(2, 7, 0, 0, 12050);
	galerie_appli.touch(0, 7, 122, 302, 12200);
	galerie_appli.touch(2, 7, 0, 0, 12250);
	verifie(vue_etat()->zoom > 2 && !vue_etat()->immersif, "double toucher : agrandi, habillage inchangé");
	galerie_appli.touch(0, 7, 122, 302, 14000);
	galerie_appli.touch(2, 7, 0, 0, 14050);
	galerie_appli.touch(0, 7, 122, 302, 14200);
	galerie_appli.touch(2, 7, 0, 0, 14250);
	verifie(vue_etat()->zoom == 1, "double toucher encore : taille normale");
	verifie(galerie_appli.pinch(0, 1, 180, 300) && galerie_appli.pinch(1, 2, 180, 300) &&
		galerie_appli.pinch(2, 2, 180, 300) && fabs(vue_etat()->zoom - 2) < 0.01, "pincer : agrandi deux fois");
	galerie_appli.pinch(0, 1, 180, 300);
	galerie_appli.pinch(1, 0.3, 180, 300);
	galerie_appli.pinch(2, 0.3, 180, 300);
	verifie(vue_etat()->zoom == 1, "pincer : jamais plus petit que l'écran");
	/* favori depuis le cercle */
	galerie_appli.activate(ACT_V_FAVORI, 0);
	{
		struct gal_filtre f = { .type = GAL_F_FAVORIS };
		int n = 0;
		uint32_t r;
		gal_compter(galerie_base(), &f, &n, &r);
		verifie(n == 1, "cercle favori : la photo est dans les favoris");
	}
	/* le volet des détails et « effacer les métadonnées » (B11) */
	galerie_appli.activate(ACT_V_INFOS, 0);
	verifie(vue_etat()->volet, "toucher les informations : le volet");
	verifie(rendu(P_VUE, "galerie-vue-volet.png"), "volet des détails rendu (B11)");
	galerie_appli.activate(ACT_V_EFFACER, 0);
	verifie(vue_etat()->menu, "effacer : demande de confirmation");
	galerie_appli.activate(ACT_V_LIGNE, 0);
	verifie(fichiers("Pictures/ztCamera") == 4 + 1, "une copie sans métadonnées est écrite à côté");
	verifie(vue_etat()->menu, "puis : mettre l'original à la corbeille ou le garder");
	galerie_appli.activate(ACT_V_LIGNE, 1);
	verifie(!vue_etat()->menu && fichiers(".local/share/Trash/files") == 0, "garder l'original : rien à la corbeille");
	galerie_appli.back();
	verifie(!vue_etat()->volet && zmc.page == P_VUE, "retour : le volet se ferme");
	/* le menu « … », puis supprimer depuis la visionneuse */
	galerie_appli.activate(ACT_V_PLUS, 0);
	verifie(vue_etat()->menu, "cercle « … » : le menu");
	verifie(rendu(P_VUE, "galerie-vue-menu.png"), "menu « … » rendu");
	galerie_appli.activate(ACT_V_FERMER, 0);
	travail_attendre();
	galerie_recharger();
	int avant_v = vue_etat()->n;
	galerie_appli.activate(ACT_V_SUPPRIMER, 0);
	verifie(vue_etat()->n == avant_v - 1 && fichiers(".local/share/Trash/files") == 1,
		"supprimer : à la corbeille, le suivant prend la place");
	galerie_appli.back();
	verifie(zmc.page == P_CHRONO, "retour : la chronologie");
	zmc.page = P_PARAMS;
	galerie_appli.activate(ACT_CORBEILLE, 0);
	galerie_appli.activate(ACT_CV_LIGNE, 0);
	galerie_appli.activate(ACT_CV_RESTAURER, 0);
	zmc.page = P_CHRONO;

	/* ---- la retouche (B13) ---- */
	{
		char src[4400] = "", dossier[4400], copie[4600];
		struct gal_meta m;
		for (int i = 0; i < galerie_compte(P_CHRONO) && !src[0]; i++) {
			zmc.page = P_CHRONO;
			galerie_appli.activate(ACT_TUILE, i);
			galerie_appli.activate(ACT_V_MODIFIER, 0);
			if (zmc.page == P_EDIT && strstr(retouche_chemin(), ".jpg")) {
				snprintf(src, sizeof(src), "%s", retouche_chemin());
			} else {
				if (zmc.page == P_EDIT) galerie_appli.back();
				galerie_appli.back();
			}
		}
		verifie(src[0] && zmc.page == P_EDIT, "cercle « modifier » : l'écran de retouche");
		rendu(P_EDIT, "galerie-retouche.png");
		vig_attendre();
		verifie(rendu(P_EDIT, "galerie-retouche.png"), "écran de retouche rendu (B13)");
		snprintf(dossier, sizeof(dossier), "%s", src);
		*strrchr(dossier, '/') = 0;
		struct stat a, b;
		stat(src, &a);
		/* pivoter, enregistrer une copie : sans perte, l'orientation seule change */
		galerie_appli.activate(ACT_E_PIVOTER, 0);
		verifie(retouche_etat()->quarts == 1, "pivoter : un quart de tour");
		galerie_appli.activate(ACT_E_ENREGISTRER, 0);
		galerie_appli.activate(ACT_E_LIGNE, EDIT_COPIE);
		verifie(zmc.page == P_VUE, "enregistré : retour à la visionneuse");
		snprintf(copie, sizeof(copie), "%.*s (modifié).jpg", (int)(strlen(src) - 4), src);
		int fd = open(copie, O_RDONLY);
		memset(&m, 0, sizeof(m));
		if (fd >= 0) {
			gal_format_lire(fd, &m);
			close(fd);
		}
		verifie(fd >= 0 && m.orientation == 6 && m.largeur == 640 && m.hauteur == 480,
			"copie pivotée sans perte : orientation 6, pixels inchangés");
		stat(copie, &b);
		verifie(stat(copie, &b) == 0 && b.st_size == a.st_size + 36 && b.st_mtime == a.st_mtime,
			"copie : l'image d'origine plus un segment EXIF de 36 octets, même date");
		/* rogner de moitié par le coin haut gauche : réenregistrée */
		galerie_appli.activate(ACT_V_MODIFIER, 0);
		double x, y, w, h;
		retouche_cadre(&x, &y, &w, &h);
		verifie(w > 0 && galerie_appli.touch(0, 3, x, y, 100), "un coin du cadre se prend au doigt");
		galerie_appli.touch(1, 3, x + w / 2, y + h / 2, 150);
		galerie_appli.touch(2, 3, 0, 0, 200);
		verifie(fabs(retouche_etat()->x0 - 0.5) < 0.02 && fabs(retouche_etat()->y0 - 0.5) < 0.02, "cadre rogné de moitié");
		verifie(rendu(P_EDIT, "galerie-retouche-rognee.png"), "retouche rognée rendue");
		galerie_appli.activate(ACT_E_ENREGISTRER, 0);
		galerie_appli.activate(ACT_E_LIGNE, EDIT_COPIE);
		snprintf(copie, sizeof(copie), "%.*s (modifié 2).jpg", (int)(strlen(src) - 4), src);
		fd = open(copie, O_RDONLY);
		memset(&m, 0, sizeof(m));
		if (fd >= 0) {
			gal_format_lire(fd, &m);
			close(fd);
		}
		verifie(fd >= 0 && abs(m.largeur - 320) <= 1 && abs(m.hauteur - 240) <= 1, "copie rognée : 320 × 240");
		/* retourner et remplacer l'original : l'original part à la corbeille */
		int corb_avant = fichiers(".local/share/Trash/files");
		galerie_appli.activate(ACT_V_MODIFIER, 0);
		galerie_appli.activate(ACT_E_RETOURNER, 0);
		galerie_appli.activate(ACT_E_ENREGISTRER, 0);
		galerie_appli.activate(ACT_E_LIGNE, EDIT_REMPLACER);
		fd = open(src, O_RDONLY);
		memset(&m, 0, sizeof(m));
		if (fd >= 0) {
			gal_format_lire(fd, &m);
			close(fd);
		}
		verifie(fd >= 0 && m.orientation == 2 && fichiers(".local/share/Trash/files") == corb_avant + 1,
			"remplacer : la retouche a le nom d'origine, l'original est à la corbeille");
		/* « remplacer » qui ne peut pas mettre l'original à la corbeille : la
		 * copie reste, l'original aussi, et l'écran le dit (revue du shell 6, défaut 6) */
		{
			/* La corbeille ne peut pas écrire sa fiche : son dossier « info » est
			 * mis de côté et un fichier ordinaire prend sa place. Pas de chmod :
			 * root l'ignore (racine arm64 émulée, où l'essai tourne en root) et
			 * la corbeille y aurait réussi (suite 3 du shell 25). */
			char info[4400], cote[4450];
			snprintf(info, sizeof(info), "%s/.local/share/Trash/info", maison);
			snprintf(cote, sizeof(cote), "%s.de-cote", info);
			verifie(rename(info, cote) == 0, "dossier info de la corbeille mis de côté");
			int bouche = open(info, O_WRONLY | O_CREAT | O_EXCL, 0600);
			if (bouche >= 0) close(bouche);
			int avant_corb = fichiers(".local/share/Trash/files");
			galerie_appli.activate(ACT_V_MODIFIER, 0);
			galerie_appli.activate(ACT_E_PIVOTER, 0);
			galerie_appli.activate(ACT_E_ENREGISTRER, 0);
			galerie_appli.activate(ACT_E_LIGNE, EDIT_REMPLACER);
			verifie(retouche_avis() != NULL && zmc.page == P_EDIT && access(src, F_OK) == 0 &&
				fichiers(".local/share/Trash/files") == avant_corb,
				"remplacer manqué : l'écran le dit, l'original reste");
			verifie(rendu(P_EDIT, "galerie-retouche-avis.png"), "l'avis rendu");
			galerie_appli.activate(ACT_E_FERMER, 0);
			verifie(zmc.page == P_VUE && retouche_avis() == NULL, "l'avis lu : retour à la visionneuse");
			unlink(info);
			verifie(rename(cote, info) == 0, "dossier info de la corbeille remis");
		}
		/* annuler ne change rien */
		galerie_appli.activate(ACT_V_MODIFIER, 0);
		galerie_appli.activate(ACT_E_PIVOTER, 0);
		galerie_appli.activate(ACT_E_ANNULER, 0);
		verifie(zmc.page == P_VUE, "annuler : retour sans rien écrire");
		galerie_appli.back();
		travail_attendre();
		galerie_recharger();
	}

	/* ---- renommer et fond d'écran, depuis le menu « … » de la visionneuse ---- */
	{
		char rel[4400], avant[4400], apres[4600], conf[4400], l[600];
		zmc.page = P_CHRONO;
		galerie_appli.activate(ACT_TUILE, 0);
		uint32_t id = vue_etat()->id;
		verifie(gal_chemin(galerie_base(), id, rel, sizeof(rel)) > 0, "le média a un chemin");
		snprintf(avant, sizeof(avant), "%s/%s", maison, rel);
		const char *ext = strrchr(rel, '.');
		galerie_appli.activate(ACT_V_PLUS, 0);
		galerie_appli.activate(ACT_V_LIGNE, VUE_RENOMMER);
		verifie(zmc.page == P_NOM, "« renommer » : la page du nom");
		verifie(rendu(P_NOM, "galerie-renommer.png"), "page « renommer » rendue");
		for (int k = 0; k < 80; k++) galerie_appli.text("\b");
		taper("Coucher de soleil");
		taper(ext);
		taper("\n");
		*strrchr(rel, '/') = 0;
		snprintf(apres, sizeof(apres), "%s/%s/Coucher de soleil%s", maison, rel, ext);
		verifie(zmc.page == P_VUE && access(apres, F_OK) == 0 && access(avant, F_OK) != 0,
			"renommé dans son dossier, retour à la visionneuse");
		verifie(vue_etat()->id == id, "la visionneuse reste sur le même média");
		/* un nom pris : refusé, on reste sur la page */
		galerie_appli.activate(ACT_V_PLUS, 0);
		galerie_appli.activate(ACT_V_LIGNE, VUE_RENOMMER);
		for (int k = 0; k < 80; k++) galerie_appli.text("\b");
		taper("a/b.jpg\n");
		verifie(zmc.page == P_NOM, "un nom avec « / » est refusé");
		galerie_appli.back();
		verifie(zmc.page == P_VUE, "retour à la visionneuse");
		/* fond d'Accueil et fond de verrouillage : par l'aperçu de Paramètres
		 * (0514 du shell 5), qui écrit lui-même la configuration */
		char att[4700];
		galerie_appli.activate(ACT_V_PLUS, 0);
		galerie_appli.activate(ACT_V_LIGNE, VUE_FOND);
		snprintf(att, sizeof(att), "ztsettings --wallpaper start %s", apres);
		verifie(!strcmp(vue_essai_commande(), att) && !vue_etat()->menu,
			"fond d'Accueil : l'aperçu de Paramètres, sur cette photo");
		galerie_appli.activate(ACT_V_PLUS, 0);
		galerie_appli.activate(ACT_V_LIGNE, VUE_FOND_VERROU);
		snprintf(att, sizeof(att), "ztsettings --wallpaper lock %s", apres);
		verifie(!strcmp(vue_essai_commande(), att), "fond de verrouillage : l'aperçu de Paramètres");
		snprintf(conf, sizeof(conf), "%s/.config/ztmetro/config", maison);
		FILE *f = fopen(conf, "r");
		int fonds = 0, langue = 0;
		while (f && fgets(l, sizeof(l), f)) {
			fonds += strstr(l, "wallpaper") != NULL;
			langue += !strcmp(l, "language = fr\n");
		}
		if (f) fclose(f);
		verifie(fonds == 0 && langue == 1, "la Galerie n'écrit plus la configuration (Paramètres le fait)");
		galerie_appli.back();
		travail_balayer();
		travail_attendre();
		galerie_recharger();
	}

	/* ---- la vidéo par libmpv (B12) : une mire de lavfi, sans carte son ---- */
	setenv("GALERIE_SANS_SON", "1", 1);
	verifie(video_ouvrir("av://lavfi:testsrc=size=320x240:rate=25:duration=3", true), "libmpv : vidéo ouverte");
	{
		cairo_surface_t *img = NULL;
		bool vue = false;
		for (int k = 0; k < 500 && !vue; k++) {
			video_pomper();
			if (video_etat()->largeur > 0) vue = video_image(&img, 320, 240);
			if (!vue) usleep(10000);
		}
		verifie(vue && video_etat()->largeur == 320 && video_etat()->hauteur == 240,
			"première image rendue en pause, dimensions lues");
		bool couleur = false;
		if (img) {
			cairo_surface_flush(img);
			const uint32_t *px = (const uint32_t *)cairo_image_surface_get_data(img);
			for (int k = 0; k < 320 * 240 && !couleur; k += 97) couleur = (px[k] & 0xffffff) != 0;
		}
		verifie(couleur, "l'image n'est pas noire");
		verifie(!video_etat()->lecture, "chargée en pause");
		video_lecture(true);
		for (int k = 0; k < 300 && video_etat()->position < 0.5; k++) {
			video_pomper();
			video_image(&img, 320, 240);
			usleep(10000);
		}
		verifie(video_etat()->lecture && video_etat()->position >= 0.5, "lecture : le temps avance");
		video_lecture(false);
		for (int k = 0; k < 100 && video_etat()->lecture; k++) {
			video_pomper();
			usleep(10000);
		}
		verifie(!video_etat()->lecture, "pause");
		if (img) cairo_surface_destroy(img);
		video_fermer();
		verifie(!video_ouverte(), "vidéo fermée");
	}

	/* ---- la vignette d'une vidéo, par libmpv sur le fil des vignettes ---- */
	{
		char c[4400];
		snprintf(c, sizeof(c), "%s/Pictures/ztCamera/VID_20261212_101010.mp4", maison);
		verifie(mire_video(c), "une vidéo d'essai écrite par libmpv");
		travail_balayer();
		travail_attendre();
		galerie_recharger();
		const struct gal_item *v;
		int n;
		uint32_t id = 0, version = 0;
		galerie_liste(P_CHRONO, &v, &n);
		for (int k = 0; k < n; k++) {
			if (v[k].genre == GAL_VIDEO) {
				id = v[k].id;
				version = v[k].version;
			}
		}
		verifie(id != 0, "la vidéo est dans la chronologie");
		cairo_surface_t *s = zc_vignette_cle(id, 256, version);
		if (s) cairo_surface_destroy(s);
		vig_attendre();
		s = zc_vignette_cle(id, 256, version);
		bool couleur = false;
		if (s) {
			cairo_surface_flush(s);
			const uint32_t *px = (const uint32_t *)cairo_image_surface_get_data(s);
			int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
			for (int k = 0; k < w * h && !couleur; k += 61) couleur = (px[k] & 0xffffff) != 0;
			verifie(w == 240 && h == 240, "vignette de la vidéo carrée (240 : jamais agrandie)");
			cairo_surface_destroy(s);
		}
		verifie(s && couleur, "vignette de la vidéo : une image, pas du noir");
		rendu(P_CHRONO, "galerie-chrono-video.png");
		vig_attendre();
		rendu(P_CHRONO, "galerie-chrono-video.png");
	}

	setenv("ZMC_RENDER_WIDTH", "600", 1);
	rendu(P_CHRONO, "galerie-chrono-600.png");
	vig_attendre();
	verifie(rendu(P_CHRONO, "galerie-chrono-600.png"), "chronologie à 600 points (tablette)");
	unsetenv("ZMC_RENDER_WIDTH");

	galerie_fin();
	printf("%s test-ecran (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
