// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : les rappels que nos correctifs ajoutent au cœur
 * (0301 .pinch, 0302 .footer, 0303 .resized), essayés sans écran : la page
 * est posée par zmc_render_png, les doigts sont envoyés par zmc_test_touch.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include "zc.h"
#include "zrnmetrocore.h"

static int ko;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static bool proche(double a, double b) {
	return fabs(a - b) < 0.01;
}

/* ---- la page d'essai : un titre et une ligne à toucher ---- */
enum { ACT_LIGNE = 1 };
static double ligne_y;		/* où la ligne commence */
static int touches;		/* combien de fois la ligne a été touchée */

static double rendre(cairo_t *cr, int page) {
	(void)page;
	double y = zmc_header(cr, "test");
	ligne_y = y;
	return zmc_entry(cr, y, "row", "detail", ACT_LIGNE, 0);
}

static void activer(int action, int arg) {
	(void)arg;
	touches += action == ACT_LIGNE;
}

/* ---- 0301 : le pincement ---- */
static bool pince_accepte;
static int pince_n[4];		/* appels reçus, par phase */
static double pince_rapport, pince_cx, pince_cy;

static bool pincer(int phase, double rapport, double cx, double cy) {
	pince_n[phase]++;
	pince_rapport = rapport;
	pince_cx = cx;
	pince_cy = cy;
	return pince_accepte;
}

static int doigt_n[4];		/* appels de .touch, par phase */
static bool doigt(int phase, int id, double x, double y, uint32_t t) {
	(void)id; (void)x; (void)y; (void)t;
	doigt_n[phase]++;
	return true;
}

static const struct zmc_app sans_pince = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
};
static const struct zmc_app avec_pince = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
	.pinch = pincer,
};
static const struct zmc_app territoire = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
	.pinch = pincer, .touch = doigt,
};

static bool poser(const struct zmc_app *appli, const char *nom) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	touches = 0;
	memset(pince_n, 0, sizeof(pince_n));
	memset(doigt_n, 0, sizeof(doigt_n));
	return zmc_render_png(appli, 0, 664, chemin) == 0;
}

static void essais_pincement(void) {
	double y;
	uint32_t t = 1000;

	/* sans .pinch : un second doigt est ignoré, le premier touche la ligne */
	verifie(poser(&sans_pince, "coeur-page.png"), "page d'essai rendue");
	y = ligne_y + 20;
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_touch(0, 2, 250, y, t + 10);
	zmc_test_touch(1, 2, 300, y, t + 20);
	zmc_test_touch(2, 2, 0, 0, t + 30);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	verifie(touches == 1, "sans .pinch : le second doigt ne change rien, la ligne est touchée");

	/* avec .pinch, accepté */
	poser(&avec_pince, "coeur-page.png");
	pince_accepte = true;
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_touch(0, 2, 200, y, t + 10);
	verifie(pince_n[0] == 1 && proche(pince_rapport, 1) && proche(pince_cx, 150) && proche(pince_cy, y),
		"second doigt : phase 0, rapport 1, milieu des deux doigts");
	zmc_test_touch(1, 2, 300, y, t + 20);
	verifie(pince_n[1] == 1 && proche(pince_rapport, 2) && proche(pince_cx, 200),
		"le second doigt s'écarte : phase 1, rapport 2");
	zmc_test_touch(1, 1, 200, y, t + 30);
	verifie(pince_n[1] == 2 && proche(pince_rapport, 1) && proche(pince_cx, 250),
		"le premier doigt suit : phase 1, rapport 1");
	zmc_test_touch(2, 2, 0, 0, t + 40);
	verifie(pince_n[2] == 1 && pince_n[3] == 0, "premier doigt levé des deux : phase 2");
	zmc_test_touch(1, 1, 100, y + 80, t + 50);
	zmc_test_touch(2, 1, 0, 0, t + 60);
	verifie(touches == 0 && pince_n[1] == 2 && zmc.scroll == 0,
		"le doigt resté ne touche rien et ne fait rien défiler");
	zmc_test_touch(0, 3, 100, y, t + 100);
	zmc_test_touch(2, 3, 0, 0, t + 150);
	verifie(touches == 1, "un toucher simple ensuite touche la ligne");

	/* refusé par l'appli : comme sans .pinch */
	poser(&avec_pince, "coeur-page.png");
	pince_accepte = false;
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_touch(0, 2, 200, y, t + 10);
	zmc_test_touch(1, 2, 300, y, t + 20);
	zmc_test_touch(2, 2, 0, 0, t + 30);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	verifie(pince_n[0] == 1 && pince_n[1] == 0 && pince_n[2] == 0 && touches == 1,
		"pincement refusé : rien d'autre n'est envoyé, la ligne est touchée");

	/* deux doigts trop proches : pas un pincement */
	poser(&avec_pince, "coeur-page.png");
	pince_accepte = true;
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_touch(0, 2, 110, y, t + 10);
	zmc_test_touch(2, 2, 0, 0, t + 30);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	verifie(pince_n[0] == 0 && touches == 1, "doigts à 10 points : pas de pincement");

	/* annulé par le shell */
	poser(&avec_pince, "coeur-page.png");
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_touch(0, 2, 200, y, t + 10);
	zmc_test_touch(3, 0, 0, 0, t + 20);
	verifie(pince_n[0] == 1 && pince_n[3] == 1 && pince_n[2] == 0, "annulation : phase 3");
	zmc_test_touch(0, 1, 100, y, t + 100);
	zmc_test_touch(2, 1, 0, 0, t + 150);
	verifie(touches == 1, "après l'annulation, un toucher simple touche la ligne");

	/* le premier doigt était à l'appli (.touch) : elle reçoit son annulation */
	poser(&territoire, "coeur-page.png");
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_touch(1, 1, 120, y, t + 5);
	zmc_test_touch(0, 2, 220, y, t + 10);
	verifie(doigt_n[0] == 1 && doigt_n[1] == 1 && doigt_n[3] == 1 && pince_n[0] == 1 && proche(pince_cx, 170),
		"doigt pris par .touch : phase 3 pour lui, le pincement part d'où il était");
	zmc_test_touch(1, 1, 20, y, t + 20);
	verifie(doigt_n[1] == 1 && pince_n[1] == 1 && proche(pince_rapport, 2), "ses mouvements vont au pincement");
	zmc_test_touch(2, 1, 0, 0, t + 30);
	zmc_test_touch(2, 2, 0, 0, t + 40);
	verifie(pince_n[2] == 1 && doigt_n[2] == 0, "fin : phase 2, rien de plus pour .touch");
}

/* ---- 0302 : le pied fixe ---- */
enum { ACT_PIED = 2 };
#define PIED_H 72.0
static int pied_touches, pied_mesures;

static double pied(cairo_t *cr, int page) {
	(void)page;
	if (!cr) {
		pied_mesures++;
		return PIED_H;
	}
	cairo_set_source_rgb(cr, 1, 1, 1);
	zmc_round_button(cr, zmc.width / 2.0, 6, "add", NULL, ACT_PIED, 7);
	return PIED_H;
}

static void activer_pied(int action, int arg) {
	touches += action == ACT_LIGNE;
	pied_touches += action == ACT_PIED && arg == 7;
}

static const struct zmc_app avec_pied = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer_pied,
	.footer = pied,
};

/* combien de pixels non noirs dans la bande du bas de l'image (hauteur en points) */
static int clairs_en_bas(const char *nom, double bande) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(s);
		return -1;
	}
	int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
	int pas = cairo_image_surface_get_stride(s), k = w / zmc.width, n = 0;
	const unsigned char *d = cairo_image_surface_get_data(s);
	for (int y = h - (int)(bande * k); y < h; y++) {
		for (int x = 0; x < w; x++) {
			const unsigned char *p = d + (size_t)y * pas + (size_t)x * 4;
			n += p[0] > 40 || p[1] > 40 || p[2] > 40;
		}
	}
	cairo_surface_destroy(s);
	return n;
}

static void essais_pied(void) {
	uint32_t t = 5000;
	double y = ligne_y + 20, bas = 664 - PIED_H;

	poser(&sans_pince, "coeur-sans-pied.png");
	verifie(clairs_en_bas("coeur-sans-pied.png", PIED_H) == 0, "sans .footer : le bas de la page est noir");
	zmc_test_touch(0, 1, 180, bas + 28, t);
	zmc_test_touch(2, 1, 0, 0, t + 50);
	verifie(touches == 0 && pied_touches == 0, "sans .footer : un toucher en bas ne donne rien");

	pied_touches = 0;
	verifie(poser(&avec_pied, "coeur-pied.png"), "page avec pied rendue");
	verifie(clairs_en_bas("coeur-pied.png", PIED_H) > 100, "le pied est dessiné en bas de l'image");
	verifie(pied_mesures > 0, "la hauteur du pied est demandée (cr NULL)");
	zmc_test_touch(0, 1, 180, bas + 28, t + 100);
	zmc_test_touch(2, 1, 0, 0, t + 150);
	verifie(pied_touches == 1 && touches == 0, "un toucher sur le cercle du pied donne son action");
	zmc_test_touch(0, 1, 180, bas + 28, t + 200);
	zmc_test_touch(1, 1, 180, bas - 100, t + 220);
	zmc_test_touch(2, 1, 0, 0, t + 250);
	verifie(pied_touches == 1 && touches == 0 && zmc.scroll == 0,
		"un glissement parti du pied ne touche rien et ne fait rien défiler");
	zmc_test_touch(0, 1, 20, bas + 28, t + 300);
	zmc_test_touch(2, 1, 0, 0, t + 350);
	verifie(pied_touches == 1 && touches == 0, "un toucher dans le pied hors du cercle ne donne rien");
	zmc_test_touch(0, 1, 100, y, t + 400);
	zmc_test_touch(2, 1, 0, 0, t + 450);
	verifie(touches == 1 && pied_touches == 1, "la ligne de la page répond toujours");

	poser(&sans_pince, "coeur-sans-pied.png");
	zmc_test_touch(0, 1, 180, bas + 28, t + 500);
	zmc_test_touch(2, 1, 0, 0, t + 550);
	verifie(pied_touches == 1, "une appli sans pied ensuite : plus de pied");
}

/* ---- 0303 : une nouvelle taille ---- */
static int tailles, taille_l, taille_h;

static void retaille(void) {
	tailles++;
	taille_l = zmc.width;
	taille_h = zmc.height;
}

static const struct zmc_app avec_taille = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
	.pinch = pincer, .resized = retaille,
};

static int largeur_png(const char *nom) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	int w = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS ? cairo_image_surface_get_width(s) : -1;
	cairo_surface_destroy(s);
	return w;
}

static void essais_taille(void) {
	uint32_t t = 9000;
	double y = ligne_y + 20;

	poser(&avec_taille, "coeur-taille.png");
	zmc_test_resize(zmc.width, zmc.height);
	verifie(tailles == 0, "même taille : .resized n'est pas appelé");

	/* un doigt posé sur la ligne quand la taille change : il est lâché */
	zmc_test_touch(0, 1, 100, y, t);
	zmc_test_resize(600, 800);
	verifie(tailles == 1 && taille_l == 600 && taille_h == 800 && zmc.width == 600 && zmc.height == 800,
		"nouvelle taille : .resized appelé une fois, zmc.width et zmc.height à jour");
	zmc_test_touch(2, 1, 0, 0, t + 50);
	verifie(touches == 0, "le doigt posé avant le changement ne touche rien en se levant");

	/* un pincement en cours : annulé */
	poser(&avec_taille, "coeur-taille.png");
	verifie(largeur_png("coeur-taille.png") == 2400, "la page se dessine à la nouvelle largeur (600 points)");
	pince_accepte = true;
	zmc_test_touch(0, 1, 100, y, t + 100);
	zmc_test_touch(0, 2, 300, y, t + 110);
	zmc_test_resize(360, 664);
	verifie(pince_n[0] == 1 && pince_n[3] == 1 && tailles == 2, "pincement en cours : phase 3, puis .resized");
	zmc_test_touch(2, 1, 0, 0, t + 150);
	zmc_test_touch(2, 2, 0, 0, t + 160);
	verifie(pince_n[2] == 0 && touches == 0, "les deux doigts ne donnent plus rien");
	poser(&avec_taille, "coeur-taille.png");
	zmc_test_touch(0, 1, 100, y, t + 200);
	zmc_test_touch(2, 1, 0, 0, t + 250);
	verifie(touches == 1, "après le retour à 360 points, la ligne répond");

	/* rendus de grand écran pour le banc */
	setenv("ZMC_RENDER_WIDTH", "1280", 1);
	setenv("ZMC_RENDER_SCALE", "1", 1);
	poser(&sans_pince, "coeur-1280.png");
	verifie(largeur_png("coeur-1280.png") == 1280, "rendu à 1280 points, échelle 1 (ZMC_RENDER_SCALE)");
	/* (le rendu fixe zmc.width et zmc.scale : on revient au téléphone) */
	setenv("ZMC_RENDER_WIDTH", "360", 1);
	setenv("ZMC_RENDER_SCALE", "4", 1);
	poser(&sans_pince, "coeur-taille.png");
	unsetenv("ZMC_RENDER_WIDTH");
	unsetenv("ZMC_RENDER_SCALE");
	verifie(zmc.width == 360 && zmc.scale == 4, "retour à 360 points, échelle 4");
}

/* ---- 0304 : bordures grises ---- */
static double rendre_bordures(cairo_t *cr, int page) {
	(void)page;
	zmc_button(cr, 20, 200, 160, "button", 9, 0);
	zmc_textbox(cr, 300, "caption", "text", false, 9, 1);
	return 664;
}

static const struct zmc_app bordures = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre_bordures,
};

/* la valeur (0-255) du vert du pixel au point x, y de l'image */
static int pixel(const char *nom, double x, double y) {
	char c[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(c, sizeof(c), "%s/%s", sortie ? sortie : ".", nom);
	cairo_surface_t *s = cairo_image_surface_create_from_png(c);
	int v = -1;
	if (cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) {
		int k = cairo_image_surface_get_width(s) / zmc.width;
		const unsigned char *d = cairo_image_surface_get_data(s);
		v = d[(size_t)(y * k) * cairo_image_surface_get_stride(s) + (size_t)(x * k) * 4 + 1];
	}
	cairo_surface_destroy(s);
	return v;
}

static void essais_bordures(void) {
	verifie(poser(&bordures, "coeur-bordures.png"), "page de bouton et de saisie rendue");
	int bord = pixel("coeur-bordures.png", 20.5, 220), dedans = pixel("coeur-bordures.png", 30, 205);
	verifie(bord >= 0x80 && bord <= 0x94, "bord d'un bouton : gris #8a8a8a, pas blanc");
	verifie(dedans < 0x10, "dedans d'un bouton au repos : noir");
}

/* ---- 0305 : champ neuf et genre de champ, dits au clavier du shell ---- */
static int champ_focus = 0;	/* 1 : la boîte de texte, 2 : celle des chiffres */

static double rendre_champs(cairo_t *cr, int page) {
	(void)page;
	double y = zmc_header(cr, "test");
	y = zmc_textbox(cr, y, "name", "", champ_focus == 1, 5, 0);
	y = zmc_textbox_kind(cr, y, "pin", "", champ_focus == 2, 5, 1, ZMC_KIND_DIGITS);
	return y;
}

static const struct zmc_app champs = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre_champs,
};

static int tube = -1;

/* ce que le cœur a écrit dans le tube du shell depuis la dernière lecture */
static const char *dit(void) {
	static char lu[512];
	ssize_t n = read(tube, lu, sizeof(lu) - 1);
	lu[n > 0 ? n : 0] = 0;
	return lu;
}

static void essais_clavier(void) {
	char dossier[] = "/tmp/zc-osk-XXXXXX", fifo[64];
	if (!mkdtemp(dossier)) {
		verifie(false, "dossier d'essai du tube");
		return;
	}
	snprintf(fifo, sizeof(fifo), "%s/ztmetro.ctl", dossier);
	mkfifo(fifo, 0600);
	tube = open(fifo, O_RDONLY | O_NONBLOCK);
	setenv("XDG_RUNTIME_DIR", dossier, 1);

	champ_focus = 1;
	poser(&champs, "coeur-champs.png");
	verifie(!strcmp(dit(), ""), "clavier non demandé : rien n'est dit");
	zmc_keyboard(true);
	verifie(!strcmp(dit(), "osk show\n"), "zmc_keyboard(true) : « osk show »");
	poser(&champs, "coeur-champs.png");
	const char *l = dit();
	verifie(!strncmp(l, "osk show ", 9) && strstr(l, " new\n") && !strstr(l, "kind="),
		"première boîte : « osk show N new », sans genre (texte)");
	poser(&champs, "coeur-champs.png");
	verifie(!strcmp(dit(), ""), "même boîte redessinée : rien");
	champ_focus = 2;
	poser(&champs, "coeur-champs.png");
	verifie(strstr(dit(), " new kind=digits\n") != NULL, "autre boîte, à chiffres : « new kind=digits »");
	poser(&champs, "coeur-champs.png");
	verifie(!strcmp(dit(), ""), "redessinée : rien");
	champ_focus = 1;
	poser(&champs, "coeur-champs.png");
	l = dit();
	verifie(strstr(l, " new\n") && !strstr(l, "kind="), "retour à la boîte de texte : « new », sans genre");
	zmc_keyboard_kind(ZMC_KIND_PHONE);
	zmc_osk_box(500);
	verifie(!strcmp(dit(), "osk show 500 new kind=phone\n"), "champ à soi (zmc_keyboard_kind) : « osk show 500 new kind=phone »");
	zmc_osk_box(500);
	verifie(!strcmp(dit(), ""), "même champ, même place : rien");
	zmc_osk_box(480);
	verifie(!strcmp(dit(), "osk show 480 kind=phone\n"), "il a bougé : la place, sans « new »");
	zmc_keyboard(false);
	verifie(!strcmp(dit(), "osk hide\n"), "zmc_keyboard(false) : « osk hide »");
	champ_focus = 0;
	close(tube);
	unlink(fifo);
	rmdir(dossier);
	unsetenv("XDG_RUNTIME_DIR");
}

/* ---- 0306 : un doigt qui glisse sur le pied va à .touch ---- */
static bool prend_glisse = true;
static int glisse_n[4];
static double glisse_x0, glisse_x;

static bool glisse(int phase, int id, double x, double y, uint32_t t) {
	(void)id; (void)y; (void)t;
	glisse_n[phase]++;
	if (phase == 0) glisse_x0 = x;
	if (phase == 1) glisse_x = x;
	return phase == 0 ? prend_glisse : true;
}

static const struct zmc_app pied_glisse = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer_pied,
	.footer = pied, .touch = glisse,
};

static void essais_pied_glisse(void) {
	uint32_t t = 20000;
	double bas = 664 - PIED_H;
	poser(&pied_glisse, "coeur-pied.png");
	memset(glisse_n, 0, sizeof(glisse_n));
	pied_touches = 0;
	zmc_test_touch(0, 1, 180, bas + 28, t);
	verifie(glisse_n[0] == 0, "un doigt posé sur le pied : rien pour .touch tant qu'il ne bouge pas");
	zmc_test_touch(2, 1, 0, 0, t + 40);
	verifie(pied_touches == 1 && glisse_n[0] == 0, "levé sans bouger : le toucher du pied");
	zmc_test_touch(0, 1, 300, bas + 28, t + 100);
	zmc_test_touch(1, 1, 250, bas + 30, t + 120);
	verifie(glisse_n[0] == 1 && proche(glisse_x0, 300) && glisse_n[1] == 1 && proche(glisse_x, 250),
		"il glisse : .touch reçoit la pose (où il s'est posé) puis le mouvement");
	zmc_test_touch(1, 1, 120, bas + 30, t + 140);
	zmc_test_touch(2, 1, 0, 0, t + 160);
	verifie(glisse_n[1] == 2 && glisse_n[2] == 1 && pied_touches == 1, "ses mouvements et son lever vont à .touch, pas de toucher du pied");
	prend_glisse = false;
	memset(glisse_n, 0, sizeof(glisse_n));
	zmc_test_touch(0, 1, 300, bas + 28, t + 200);
	zmc_test_touch(1, 1, 250, bas + 30, t + 220);
	zmc_test_touch(2, 1, 0, 0, t + 240);
	verifie(glisse_n[0] == 1 && glisse_n[1] == 0 && glisse_n[2] == 0 && pied_touches == 1,
		"refusé par .touch : le doigt reste au pied, sans toucher");
	prend_glisse = true;
}

/* ---- 0307 : une cible de rendu GL (sans GPU au banc : tout refuse proprement) ---- */
static int remplie;
static void remplir(void *data, int fbo, int w, int h) {
	(void)data; (void)fbo; (void)w; (void)h;
	remplie++;
}

static void essais_cible(void) {
	struct zmc_gpu_target *t = zmc_gpu_target_new(640, 360);
	verifie(t == NULL && zmc_gpu_proc("glClear") == NULL, "sans GPU : pas de cible, pas de get_proc_address");
	verifie(!zmc_gpu_target_fill(t, remplir, NULL) && remplie == 0, "sans GPU : rien n'est rempli");
	const double c[4][3] = { { 0, 0, 0 }, { 10, 0, 0 }, { 0, 10, 0 }, { 10, 10, 0 } };
	zmc_gpu_target(t, c, 1);
	zmc_gpu_target_free(t);
	verifie(true, "sans GPU : poser et libérer ne font rien");
}

/* ---- 0308 : zmc_list_show après un changement de hauteur de ligne ---- */
static double ligne_h = 40;
static double haut_liste;

static void dessiner_ligne(cairo_t *cr, int row) {
	(void)row;
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_rectangle(cr, 16, 4, 100, ligne_h - 8);
	cairo_fill(cr);
}

static double rendre_liste(cairo_t *cr, int page) {
	(void)page;
	double y = zmc_header(cr, "test");
	haut_liste = y;
	struct zmc_list l = { .count = 200, .row_h = ligne_h, .revision = (uint64_t)ligne_h, .draw_row = dessiner_ligne };
	return zmc_list(cr, y, &l);
}

static const struct zmc_app liste = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre_liste,
};

static void essais_liste(void) {
	ligne_h = 40;
	poser(&liste, "coeur-liste.png");
	zmc_list_show(0, 50);
	verifie(proche(zmc.scroll, haut_liste + 50 * 40 - ZMC_HEADER_H), "zmc_list_show : la ligne 50 en haut (rangs de 40)");
	ligne_h = 80;	/* la grille change de colonnes : rangs deux fois plus hauts */
	zmc_list_show(0, 50);
	verifie(proche(zmc.scroll, haut_liste + 50 * 40 - ZMC_HEADER_H), "avant le dessin : la place d'avant (rangs encore à 40)");
	poser(&liste, "coeur-liste.png");
	verifie(proche(zmc.scroll, haut_liste + 50 * 80 - ZMC_HEADER_H), "au dessin suivant : la ligne 50 en haut avec les rangs de 80");
	double garde = zmc.scroll;
	poser(&liste, "coeur-liste.png");
	verifie(proche(zmc.scroll, garde), "un dessin de plus ne bouge rien");
	zmc.scroll = 0;
	ligne_h = 40;
}

/* ---- 0309 : un pivot à deux onglets sur un écran large ---- */
static double rendre_pivot(cairo_t *cr, int page) {
	(void)page;
	return zmc_pivot_next(cr, "tabs", "private", ZMC_ACT_PIVOT, 1);
}

static const struct zmc_app pivot2 = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre_pivot,
};

/* pixels clairs de l'image entre x0 et x1 (points), dans la bande des titres */
static int clairs_titres(const char *nom, double x0, double x1) {
	char c[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(c, sizeof(c), "%s/%s", sortie ? sortie : ".", nom);
	cairo_surface_t *s = cairo_image_surface_create_from_png(c);
	int n = -1;
	if (cairo_surface_status(s) == CAIRO_STATUS_SUCCESS) {
		int k = cairo_image_surface_get_width(s) / zmc.width, pas = cairo_image_surface_get_stride(s);
		const unsigned char *d = cairo_image_surface_get_data(s);
		n = 0;
		for (int y = 40 * k; y < 80 * k; y++)
			for (int x = (int)(x0 * k); x < (int)(x1 * k) && x < cairo_image_surface_get_width(s); x++)
				n += d[(size_t)y * pas + (size_t)x * 4 + 1] > 40;
	}
	cairo_surface_destroy(s);
	return n;
}

static void essais_pivot(void) {
	double w1 = zmc_text_width("tabs", FONT_SEMILIGHT, 48), w2 = zmc_text_width("private", FONT_SEMILIGHT, 48);
	double x3 = ZMC_MARGIN - 3 + w1 + 16 + w2 + 16;
	setenv("ZMC_RENDER_WIDTH", "900", 1);
	setenv("ZMC_RENDER_SCALE", "2", 1);
	verifie(poser(&pivot2, "coeur-pivot-900.png"), "pivot à deux onglets rendu à 900 points");
	verifie(clairs_titres("coeur-pivot-900.png", x3, x3 + w1) == 0, "900 points : pas de troisième titre (« tabs » ne revient pas)");
	verifie(clairs_titres("coeur-pivot-900.png", ZMC_MARGIN, ZMC_MARGIN + w1) > 50, "900 points : le premier titre est là");
	setenv("ZMC_RENDER_WIDTH", "360", 1);
	setenv("ZMC_RENDER_SCALE", "4", 1);
	poser(&pivot2, "coeur-pivot-360.png");
	verifie(x3 >= 360 || clairs_titres("coeur-pivot-360.png", x3, 360) > 50,
		"360 points : le titre qui revient déborde de l'écran, comme avant");
	unsetenv("ZMC_RENDER_WIDTH");
	unsetenv("ZMC_RENDER_SCALE");
}

/* ---- 0311 : une colonne qui défile seule ---- */
enum { ACT_COL = 11 };
static int col_touchee = -1;

static double rendre_long(cairo_t *cr, int page) {
	(void)page;
	zmc_header(cr, "test");
	return 3000;	/* une page plus haute que l'écran : elle défile */
}

static double colonne(cairo_t *cr, int page, double *x, double *w) {
	(void)page;
	*x = 0;
	*w = 200;
	if (!cr) return 1;
	for (int i = 0; i < 100; i++) {
		cairo_set_source_rgb(cr, 1, 1, 1);
		cairo_rectangle(cr, 16, i * 40 + 8, 100, 24);
		cairo_fill(cr);
		zmc_add_hit(0, i * 40, 200, 40, ACT_COL, i);
	}
	return 4000;
}

static void activer_col(int action, int arg) {
	if (action == ACT_COL) col_touchee = arg;
}

static const struct zmc_app avec_colonne = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre_long, .activate = activer_col,
	.pane = colonne,
};

static int taper_col(double x, double y, uint32_t t) {
	col_touchee = -1;
	zmc_test_touch(0, 1, x, y, t);
	zmc_test_touch(2, 1, 0, 0, t + 30);
	return col_touchee;
}

static void glisser(double x, double y0, double y1, uint32_t t) {
	zmc_test_touch(0, 1, x, y0, t);
	for (int i = 1; i <= 10; i++) zmc_test_touch(1, 1, x, y0 + (y1 - y0) * i / 10, t + 20 * i);
	zmc_test_touch(2, 1, 0, 0, t + 1000);	/* (arrêté longtemps avant le lever : pas d'élan) */
}

static void essais_colonne(void) {
	double haut = ZMC_HEADER_H;
	zmc.scroll = 0;
	verifie(poser(&avec_colonne, "coeur-colonne.png"), "page avec une colonne rendue");
	verifie(taper_col(50, haut + 60, 40000) == 1, "un toucher dans la colonne : sa ligne 1");
	glisser(50, haut + 400, haut + 200, 41000);
	verifie(zmc.scroll == 0, "un glissement dans la colonne ne fait pas défiler la page");
	verifie(taper_col(50, haut + 60, 43000) == 6, "la colonne a défilé de 200 points : la ligne 6 sous le même doigt");
	verifie(taper_col(300, haut + 60, 44000) == -1, "un toucher hors de la colonne ne la touche pas");
	glisser(300, haut + 400, haut + 200, 45000);
	verifie(zmc.scroll > 150, "un glissement hors de la colonne fait défiler la page (3000 points)");
	verifie(taper_col(50, haut + 60, 47000) == 6, "et la colonne n'a pas bougé");
	zmc.scroll = 0;
	/* 0313 : le rendu d'une autre page que la page 0 a sa colonne */
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/coeur-colonne-page3.png", sortie ? sortie : ".");
	verifie(zmc_render_png(&avec_colonne, 3, 664, chemin) == 0 && zmc.page == 3,
		"0313 : zmc_render_png pose la page rendue (3)");
	verifie(taper_col(50, haut + 60, 48000) == 1, "la colonne de la page 3 est là et répond (ligne 1)");
	zmc_render_png(&avec_colonne, 0, 664, chemin);

	/* 0314 : une page qui tient à l'écran ne bouge pas, même pas en rebond */
	zmc.scroll = 0;
	poser(&sans_pince, "coeur-page.png");
	verifie(zmc.content_h <= 664, "la page d'essai tient à l'écran");
	glisser(200, haut + 400, haut + 100, 50000);
	verifie(zmc.scroll == 0, "0314 : un glissement sur une page qui tient ne la fait pas bouger");
	glisser(200, haut + 100, haut + 400, 52000);
	verifie(zmc.scroll == 0, "0314 : ni vers le bas (pas de rebond)");
}

/* ---- 0315 : le curseur d'un champ de saisie ---- */
enum { ACT_CHAMP = 21 };
static char champ1[64] = "abcdef", champ2[64] = "uvwxyz";
static int champ_actif = 0;
static double champ_y[2];

static double rendre_champs_saisie(cairo_t *cr, int page) {
	(void)page;
	double y = zmc_header(cr, "test");
	champ_y[0] = y + 22;	/* le haut de la boîte */
	y = zmc_textbox(cr, y, "one", champ1, champ_actif == 0, ACT_CHAMP, 0);
	champ_y[1] = y + 22;
	y = zmc_textbox(cr, y, "two", champ2, champ_actif == 1, ACT_CHAMP, 1);
	return 3000;	/* une page longue : un glissement la ferait défiler */
}

static void activer_champ(int action, int arg) {
	if (action == ACT_CHAMP) champ_actif = arg;
}

static const struct zmc_app avec_champs = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre_champs_saisie,
	.activate = activer_champ,
};

/* l'abscisse (points) juste après les n premiers caractères d'un texte du champ */
static double apres(const char *texte, int n) {
	char t[64];
	snprintf(t, sizeof(t), "%.*s", n, texte);
	return ZMC_MARGIN + 8 + zmc_text_width_raw(t, FONT_REGULAR, 17);
}

static void essais_champ(void) {
	uint32_t t = 60000;
	zmc.scroll = 0;
	champ_actif = 0;
	poser(&avec_champs, "coeur-champs-saisie.png");
	/* un toucher après « abc » : le curseur y va, « X » s'y insère */
	zmc_test_touch(0, 1, apres(champ1, 3) + 1, champ_y[0] + 19, t);
	zmc_test_touch(2, 1, 0, 0, t + 40);
	poser(&avec_champs, "coeur-champs-saisie.png");
	verifie(zmc_edit(champ1, sizeof(champ1), "X") && !strcmp(champ1, "abcXdef"),
		"0315 : un toucher place le curseur, zmc_edit insère là (abcXdef)");
	verifie(zmc_edit(champ1, sizeof(champ1), "\b") && !strcmp(champ1, "abcdef"),
		"« \\b » efface le caractère avant le curseur");
	verifie(!zmc_edit(champ1, sizeof(champ1), "\n") && !strcmp(champ1, "abcdef"), "« \\n » : rien, faux");
	/* glisser le long du champ : le curseur suit, la page ne défile pas */
	zmc_test_touch(0, 1, apres(champ1, 3) + 1, champ_y[0] + 19, t + 100);
	for (int i = 1; i <= 5; i++) zmc_test_touch(1, 1, apres(champ1, 3) + 1 - i * 8, champ_y[0] + 19 + i * 6, t + 100 + i * 20);
	zmc_test_touch(1, 1, apres(champ1, 1) + 1, champ_y[0] + 60, t + 220);
	zmc_test_touch(2, 1, 0, 0, t + 240);
	verifie(zmc.scroll == 0, "0315 : un glissement parti du champ en saisie ne fait pas défiler la page");
	poser(&avec_champs, "coeur-champs-saisie.png");
	verifie(zmc_edit(champ1, sizeof(champ1), "Y") && !strcmp(champ1, "aYbcdef"),
		"le curseur a suivi le doigt (aYbcdef)");
	/* un toucher sur l'autre champ, au milieu : le curseur y est quand il passe en saisie */
	zmc_test_touch(0, 1, apres(champ2, 2) + 1, champ_y[1] + 19, t + 300);
	zmc_test_touch(2, 1, 0, 0, t + 340);
	verifie(champ_actif == 1, "le toucher met l'autre champ en saisie (l'appli le fait)");
	poser(&avec_champs, "coeur-champs-saisie.png");
	verifie(zmc_edit(champ2, sizeof(champ2), "Z") && !strcmp(champ2, "uvZwxyz"),
		"0315 : le curseur est où le doigt a touché le champ pas encore en saisie (uvZwxyz)");
	/* plus de place : rien n'entre */
	char petit[4] = "abc";
	verifie(!zmc_edit(petit, sizeof(petit), "d") && !strcmp(petit, "abc"), "un texte plein : rien n'entre");
	/* 0317 : le clavier fermé, le champ est oublié ; rouvert (même action,
	 * même argument, autre texte), son curseur est à la fin */
	zmc_keyboard(false);
	snprintf(champ2, sizeof(champ2), "%s", "nouveau");
	poser(&avec_champs, "coeur-champs-saisie.png");
	verifie(zmc_edit(champ2, sizeof(champ2), "!") && !strcmp(champ2, "nouveau!"),
		"0317 : un champ rouvert après le clavier fermé a son curseur à la fin (nouveau!)");
	champ_actif = 0;
}

int main(void) {
	zc_init("test");
	essais_pincement();
	essais_pied();
	essais_taille();
	essais_bordures();
	essais_clavier();
	essais_pied_glisse();
	essais_cible();
	essais_liste();
	essais_pivot();
	essais_colonne();
	essais_champ();
	printf("%s test-coeur (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
