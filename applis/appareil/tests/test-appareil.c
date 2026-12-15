// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/appareil/tests : la visée rendue sur la fausse source (les
 * deux capteurs, avant et après une photo, à 360 et à 600 points), le
 * déclencheur (fichier enregistré où la Galerie le cherche, sous un nom
 * qu'elle sait dater, deux photos de la même seconde), la bascule, la
 * dernière photo vers la Galerie, et sans caméra.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <regex.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include "appareil.h"
#include "zc-forme.h"
#include "zc-travail.h"
#include "zc-vignettes.h"

static int ko;
static char ouvert[1200];

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
}

static bool faux_ouvrir(const char *chemin) {
	snprintf(ouvert, sizeof(ouvert), "%s", chemin);
	return true;
}

static bool rendu(const char *nom, int largeur_px) {
	char chemin[1024];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	int rc = zmc_render_png(&appareil_appli, PAGE_VISEE, 664, chemin);
	if (rc != 0) { printf("rendu %s : code %d\n", nom, rc); return false; }
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS &&
		cairo_image_surface_get_width(s) == largeur_px && cairo_image_surface_get_height(s) > 0;
	cairo_surface_destroy(s);
	return bon;
}

static bool nom_galerie(const char *chemin) {
	regex_t re;
	regcomp(&re, "/Pictures/ztCamera/IMG_[0-9]{6}_[0-9]{6}_[0-9]+\\.png$", REG_EXTENDED);
	bool bon = regexec(&re, chemin, 0, NULL, 0) == 0;
	regfree(&re);
	return bon;
}

/* la langue du shell, par son fichier de configuration (comme test-util) */
static bool langue(const char *code) {
	char d[1024], c[1100], texte[64];
	const char *home = getenv("HOME");
	if (!home) return false;
	snprintf(d, sizeof(d), "%s/.config/ztmetro", home);
	zc_creer_dossier(d);
	snprintf(c, sizeof(c), "%s/config", d);
	int n = snprintf(texte, sizeof(texte), "language = %s\n", code);
	if (!zc_ecrire_atomique(c, texte, (size_t)n, 0600)) return false;
	zt_lang_reload();
	return zt_lang() == (!strcmp(code, "de") ? ZT_DE : ZT_FR);
}

/* une source qui n'a pas de caméra */
static bool sans_ouvrir(int c) { (void)c; return false; }
static cairo_surface_t *sans_image(void) { return NULL; }
static void sans_rien(void) {}
static const struct source source_vide = {
	.nom = "vide", .ouvrir = sans_ouvrir, .image = sans_image, .avancer = sans_rien, .fermer = sans_rien,
};

int main(void) {
	/* un dossier personnel neuf à chaque passage : pas de photo d'avant */
	char maison[1024];
	snprintf(maison, sizeof(maison), "%s/appareil-XXXXXX", getenv("HOME") ? getenv("HOME") : "/tmp");
	if (!mkdtemp(maison)) return 2;
	setenv("HOME", maison, 1);
	langue("fr");	/* le banc lance les essais en français */
	appareil_init(&source_fausse);
	verifie(appareil_derniere()[0] == 0, "dossier neuf : aucune dernière photo");
	appareil_ouvrir = faux_ouvrir;
	verifie(!strcmp(ZT_("ultra-wide"), "ultra grand-angle"), "phrases de l'appli traduites");
	verifie(appareil_capteur() == CAPTEUR_PRINCIPAL, "le principal par défaut");
	verifie(rendu("appareil-visee.png", 1440), "visée, grand-angle, sans photo (360 points)");

	char nom[64];
	struct tm t = { .tm_year = 126, .tm_mon = 11, .tm_mday = 8, .tm_hour = 14, .tm_min = 32, .tm_sec = 10 };
	time_t q = mktime(&t);
	verifie(photo_nom(nom, sizeof(nom), q, 0) && !strcmp(nom, "IMG_261208_143210_0.png"),
		"nom : IMG_AAMMJJ_hhmmss_N.png, celui que la Galerie date (gal-temps)");

	verifie(appareil_declencher(), "déclencheur : photo enregistrée");
	char premiere[1200];
	snprintf(premiere, sizeof(premiere), "%s", appareil_derniere());
	struct stat st;
	verifie(nom_galerie(premiere) && stat(premiere, &st) == 0 && st.st_size > 1000,
		"dans ~/Pictures/ztCamera, où la Galerie la cherche (gal-base.c)");
	cairo_surface_t *p = cairo_image_surface_create_from_png(premiere);
	verifie(cairo_surface_status(p) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(p) == 768 &&
		cairo_image_surface_get_height(p) == 1024, "la photo est l'image entière du capteur, redressée (768 x 1024)");
	/* redressée : le ciel en haut (bleu), l'herbe en bas (vert) */
	unsigned char *px = cairo_image_surface_get_data(p);
	int pas = cairo_image_surface_get_stride(p);
	uint32_t haut = *(uint32_t *)(px + 10 * pas + 384 * 4), bas = *(uint32_t *)(px + 1010 * pas + 384 * 4);
	verifie(((haut & 0xff) > ((haut >> 8) & 0xff)) && (((bas >> 8) & 0xff) > (bas & 0xff)),
		"debout : ciel en haut, herbe en bas");
	cairo_surface_destroy(p);
	verifie(appareil_declencher() && strcmp(appareil_derniere(), premiere) != 0,
		"deux photos de la même seconde : deux fichiers, aucune écrasée");
	char seconde[1200];
	snprintf(seconde, sizeof(seconde), "%s", appareil_derniere());
	/* la vignette vient du cache commun, sur le fil de travail : un premier
	 * dessin la demande, elle arrive, le second la montre */
	struct stat sv;
	stat(seconde, &sv);
	bool v = false;
	for (int essai = 0; essai < 20 && !v; essai++) {
		rendu("appareil-visee-photo.png", 1440);	/* demande la vignette */
		zc_travail_attendre(500);
		v = zc_vignette(seconde, sv.st_mtime) != NULL;
	}
	verifie(v, "vignette de la dernière photo faite par le cache commun (zc-vignettes)");
	verifie(rendu("appareil-visee-photo.png", 1440), "visée avec la vignette de la dernière photo");

	appareil_basculer();
	verifie(appareil_capteur() == CAPTEUR_ULTRA, "bascule : ultra grand-angle");
	verifie(rendu("appareil-visee-ultra.png", 1440), "visée, ultra grand-angle (0,5×)");
	appareil_basculer();
	verifie(appareil_capteur() == CAPTEUR_PRINCIPAL, "bascule : retour au principal");

	/* la dernière photo vers la Galerie (l'action du pied, par .activate) */
	appareil_appli.activate(3, 0);
	verifie(!strcmp(ouvert, appareil_derniere()), "toucher la vignette : la dernière photo ouverte (Galerie)");

	appareil_fin();
	appareil_init(&source_fausse);
	if (strcmp(appareil_derniere(), seconde)) printf("  retrouvée [%s], attendue [%s]\n", appareil_derniere(), seconde);
	verifie(!strcmp(appareil_derniere(), seconde), "relancée : la dernière photo retrouvée dans ~/Pictures/ztCamera");
	verifie(langue("de") && !strcmp(ZT_("ultra-wide"), "Ultraweitwinkel") && !strcmp(ZT_("no camera"), "keine Kamera"),
		"phrases de l'appli en allemand (langue-de.h)");
	verifie(langue("fr") && !strcmp(ZT_("ultra-wide"), "ultra grand-angle"), "retour au français");
	appareil_fin();
	appareil_init(&source_vide);
	verifie(!appareil_declencher(), "sans caméra : pas de photo");
	verifie(rendu("appareil-sans-camera.png", 1440), "sans caméra : « aucune caméra »");
	appareil_fin();

	/* en dernier : le cœur garde la largeur du banc d'un rendu à l'autre */
	appareil_init(&source_fausse);
	setenv("ZMC_RENDER_WIDTH", "600", 1);
	rendu("appareil-visee-600.png", 2400);
	zc_travail_attendre(5000);
	verifie(zc_forme() == ZC_TABLETTE, "600 points : forme tablette (zc-forme)");
	verifie(rendu("appareil-visee-600.png", 2400), "visée à 600 points (tablette), boutons autour du déclencheur");
	appareil_basculer();
	verifie(rendu("appareil-visee-ultra-600.png", 2400), "visée à 600 points, ultra grand-angle");
	appareil_fin();

	printf("%s test-appareil (%d KO)\n", ko ? "ECHEC" : "REUSSI", ko);
	return ko != 0;
}
