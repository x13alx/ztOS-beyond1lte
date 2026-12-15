// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le sélecteur à roues. Valeurs aller-retour
 * (24 h, 12 h avec AM/PM, durée avec ou sans secondes, plus de 23 heures),
 * textes des cases, glissement au doigt (zmc_test_touch, vrai cœur),
 * lancer, toucher d'une case, bouts de la colonne AM/PM, doigt hors des
 * colonnes, arrêt ; rendu par le cœur et la planche des trois usages de
 * l'Horloge (alarme 24 h, alarme 12 h, minuteur).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <math.h>
#include "zc.h"
#include "zc-roues.h"
#include "s06-essai.h"

enum { A_OK = 1, A_NON = 2 };
static struct zc_roues roues;
static int recu = -1;

static double rendre(cairo_t *cr, int page)
{
	(void)page;
	return zc_roues_dessiner(cr, &roues);
}
static void activer(int action, int arg) { (void)arg; recu = action; }
static bool toucher(int phase, int id, double x, double y, uint32_t t)
{
	return zc_roues_toucher(&roues, phase, id, x, y, t);
}
static void survol(int page) { (void)page; zc_roues_overlay(&roues); }

static const struct zmc_app appli = {
	.app_id = "zttest", .title = "Test", .caps = "TEST", .render = rendre, .activate = activer,
	.touch = toucher, .overlay = survol, .fixed = true,
};

static void reglages(const char *texte)
{
	char c[600];
	snprintf(c, sizeof(c), "%s/.config/ztmetro", essai_dossier);
	zc_creer_dossier(c);
	snprintf(c, sizeof(c), "%s/.config/ztmetro/config", essai_dossier);
	zc_ecrire_atomique(c, texte, strlen(texte), 0600);
}

/* laisser finir les glissements (on recule leur début) */
static void finir(void)
{
	for (int k = 0; k < roues.n; k++)
		roues.roue[k].debut -= 5000;
	zc_roues_fermer(&roues);
}

static uint32_t pixel(cairo_surface_t *s, double x, double y, double e)
{
	unsigned char *d = cairo_image_surface_get_data(s);
	uint32_t v;
	memcpy(&v, d + (int)(y * e) * cairo_image_surface_get_stride(s) + (int)(x * e) * 4, 4);
	return v & 0xffffff;
}

static bool rendre_png(const char *nom, char *chemin, size_t n)
{
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(chemin, n, "%s/%s", sortie ? sortie : essai_dossier, nom);
	return zmc_render_png(&appli, 0, 664, chemin) == 0;
}

int main(void)
{
	dossier_essai();
	char chemin[1024], t[16];
	zmc.accent = 0x0050EF;

	/* ---- 1. valeurs en 24 h ---- */
	reglages("language = en\nclock = 24\n");
	roues = (struct zc_roues){ .colonnes = ZC_ROUE_H | ZC_ROUE_M, .du_jour = true, .titre = "choose a time",
		.action_valider = A_OK, .action_annuler = A_NON };
	zc_roues_ouvrir(&roues, 7 * 3600 + 30 * 60);
	VRAI(roues.n == 2 && roues.roue[0].n == 24 && roues.roue[1].n == 60, "24 h : deux colonnes, 24 et 60");
	VRAI(zc_roues_valeur(&roues) == 27000, "7:30 aller-retour (%d)", zc_roues_valeur(&roues));
	zc_roue_texte(&roues, 0, 7, t, sizeof(t));
	VRAI(strcmp(t, "07") == 0, "heure « %s »", t);
	zc_roue_texte(&roues, 1, 5, t, sizeof(t));
	VRAI(strcmp(t, "05") == 0, "minute « %s »", t);
	zc_roue_texte(&roues, 1, -1, t, sizeof(t));
	VRAI(strcmp(t, "59") == 0, "les colonnes bouclent (-1 : « %s »)", t);
	zc_roues_ouvrir(&roues, 23 * 3600 + 59 * 60 + 59);
	VRAI(zc_roues_valeur(&roues) == 23 * 3600 + 59 * 60, "23:59, les secondes absentes comptent 0");
	zc_roues_ouvrir(&roues, 25 * 3600);
	VRAI(zc_roues_valeur(&roues) == 3600, "heure du jour : modulo 24");

	/* ---- 2. en 12 h ---- */
	reglages("language = en\nclock = 12\n");
	zc_roues_ouvrir(&roues, 19 * 3600 + 45 * 60);
	VRAI(roues.n == 3 && roues.roue[0].n == 12 && roues.roue[2].n == 2 && !roues.roue[2].boucle, "12 h : heures, minutes, AM/PM");
	VRAI(zc_roues_valeur(&roues) == 19 * 3600 + 45 * 60, "19:45 aller-retour (%d)", zc_roues_valeur(&roues));
	zc_roue_texte(&roues, 0, 0, t, sizeof(t));
	VRAI(strcmp(t, "12") == 0, "minuit et midi s'écrivent 12 (« %s »)", t);
	zc_roue_texte(&roues, 0, 7, t, sizeof(t));
	VRAI(strcmp(t, "7") == 0, "« 7 », sans zéro");
	zc_roue_texte(&roues, 2, 1, t, sizeof(t));
	VRAI(strcmp(t, "PM") == 0, "« PM »");
	static const int cas12[] = { 0, 15 * 60, 12 * 3600, 12 * 3600 + 60, 23 * 3600 + 59 * 60, 3600 };
	int bons = 0;
	for (int i = 0; i < 6; i++) {
		zc_roues_ouvrir(&roues, cas12[i]);
		bons += zc_roues_valeur(&roues) == cas12[i];
	}
	VRAI(bons == 6, "12 h : six heures aller-retour (%d)", bons);

	/* ---- 3. durées ---- */
	struct zc_roues d = { .colonnes = ZC_ROUE_H | ZC_ROUE_M | ZC_ROUE_S };
	zc_roues_ouvrir(&d, 3723);
	VRAI(d.n == 3 && d.roue[0].n == 24 && zc_roues_valeur(&d) == 3723, "durée 1:02:03 (%d)", zc_roues_valeur(&d));
	zc_roue_texte(&d, 0, 1, t, sizeof(t));
	VRAI(strcmp(t, "01") == 0, "durée : « 01 » même en 12 h");
	d.heures_max = 99;
	zc_roues_ouvrir(&d, 75 * 3600 + 5);
	VRAI(d.roue[0].n == 100 && zc_roues_valeur(&d) == 75 * 3600 + 5, "jusqu'à 99 heures");
	d.heures_max = 0;
	zc_roues_ouvrir(&d, 30 * 3600);
	VRAI(zc_roues_valeur(&d) == 23 * 3600, "au-delà du maximum : ramenée à 23 h");
	struct zc_roues ms = { .colonnes = ZC_ROUE_M | ZC_ROUE_S };
	zc_roues_ouvrir(&ms, 5 * 60 + 30);
	VRAI(ms.n == 2 && zc_roues_valeur(&ms) == 330, "minutes et secondes seules");
	VRAI(zc_roues_valeur(NULL) == 0, "NULL : 0");

	/* ---- 4. au doigt, par le vrai cœur (24 h) ---- */
	reglages("language = en\nclock = 24\n");
	zc_roues_ouvrir(&roues, 7 * 3600 + 30 * 60);
	VRAI(rendre_png("commun-roues-24.png", chemin, sizeof(chemin)), "rendue");
	VRAI(roues.cote > 80 && roues.bas > roues.haut + 3 * roues.pas, "géométrie notée (côté %.0f)", roues.cote);
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	double e = cairo_image_surface_get_width(s) / (double)zmc.width;
	double cx = roues.roue[0].x + roues.cote / 2;
	VRAI(pixel(s, cx, roues.centre, e) == 0x0050ef, "la case du centre : accent");
	VRAI(pixel(s, cx, roues.centre - roues.pas, e) == 0, "la case au-dessus : noire au milieu");
	VRAI(pixel(s, roues.roue[0].x + 0.5, roues.centre - roues.pas, e) == 0x3a3a3a, "et bordée de gris");
	cairo_surface_destroy(s);
	/* glisser vers le haut de trois cases, lentement : 07 -> 10 */
	uint32_t tm = 50000;
	double y = roues.centre;
	zmc_test_touch(0, 1, cx, y, tm);
	VRAI(roues.doigt == 1 && roues.doigt_roue == 0, "le doigt tient la colonne des heures");
	for (int i = 1; i <= 10; i++)
		zmc_test_touch(1, 1, cx, y - roues.pas * 3 * i / 10, tm + i * 30);
	VRAI(fabs(roues.roue[0].p - 10) < 0.01, "suit le doigt (%.2f)", roues.roue[0].p);
	zmc_test_touch(2, 1, 0, 0, tm + 500);           /* posé longtemps : pas de lancer */
	VRAI(roues.doigt == -1 && roues.roue[0].duree > 0 && fabs(roues.roue[0].vers - 10) < 0.01, "lâché : se pose sur 10");
	finir();
	VRAI(zc_roues_valeur(&roues) == 10 * 3600 + 30 * 60, "10:30 (%d)", zc_roues_valeur(&roues));
	/* un lancer : vite vers le bas, lâché aussitôt */
	tm += 2000;
	zmc_test_touch(0, 1, cx, y, tm);
	for (int i = 1; i <= 4; i++)
		zmc_test_touch(1, 1, cx, y + roues.pas * i / 2, tm + i * 16);
	zmc_test_touch(2, 1, 0, 0, tm + 70);
	double vers = roues.roue[0].vers;
	VRAI(vers < 10 - 2 - 2, "lancé vers le bas : file au-delà du doigt (vers %.0f)", vers);
	VRAI(vers == floor(vers), "se pose sur une case entière");
	finir();
	VRAI(roues.roue[0].p >= 0 && roues.roue[0].p < 24, "rangé dans 0..23 après la boucle (%.0f)", roues.roue[0].p);
	/* toucher la case sous le centre : elle vient au centre */
	int avant = zc_roues_valeur(&roues) / 60 % 60;
	double mx = roues.roue[1].x + roues.cote / 2;
	tm += 2000;
	zmc_test_touch(0, 1, mx, roues.centre + roues.pas, tm);
	zmc_test_touch(2, 1, 0, 0, tm + 60);
	VRAI(roues.roue[1].duree == 250, "toucher : glisse en 250 ms");
	finir();
	VRAI(zc_roues_valeur(&roues) / 60 % 60 == (avant + 1) % 60, "la minute suivante (%d)", zc_roues_valeur(&roues) / 60 % 60);
	/* hors des colonnes : le doigt n'est pas pris, les cercles répondent */
	VRAI(!zc_roues_toucher(&roues, 0, 5, 2, roues.centre, tm) && !zc_roues_toucher(&roues, 0, 5, cx, 10, tm), "hors des colonnes : pas pris");
	recu = -1;
	zmc_test_touch(0, 2, zmc.width - ZMC_MARGIN - ZC_CERCLE_D - ZC_CERCLE_ECART - ZC_CERCLE_D / 2, roues.bas + 20 + 22, tm + 100);
	zmc_test_touch(2, 2, 0, 0, tm + 140);
	VRAI(recu == A_OK, "le cercle « valider » (%d)", recu);
	/* au repos, plus rien ne bouge */
	zc_roues_overlay(&roues);
	VRAI(roues.doigt == -1 && roues.roue[0].duree == 0 && roues.roue[1].duree == 0, "au repos");

	/* ---- 5. la colonne AM/PM ne boucle pas ---- */
	reglages("language = en\nclock = 12\n");
	zc_roues_ouvrir(&roues, 9 * 3600);
	rendre_png("commun-roues-12.png", chemin, sizeof(chemin));
	double ax = roues.roue[2].x + roues.cote / 2;
	tm += 2000;
	zmc_test_touch(0, 1, ax, roues.centre, tm);
	zmc_test_touch(1, 1, ax, roues.centre - roues.pas * 5, tm + 400);
	VRAI(roues.roue[2].p > 1 && roues.roue[2].p < 3, "au-delà du bout : résistance (%.2f)", roues.roue[2].p);
	zmc_test_touch(2, 1, 0, 0, tm + 900);
	VRAI(roues.roue[2].vers == 1, "se pose sur PM");
	finir();
	VRAI(zc_roues_valeur(&roues) == 21 * 3600, "9 PM = 21:00 (%d)", zc_roues_valeur(&roues));

	/* ---- 6. annulation du doigt, fermer ---- */
	tm += 2000;
	zmc_test_touch(0, 1, roues.roue[1].x + 10, roues.centre, tm);
	zmc_test_touch(1, 1, roues.roue[1].x + 10, roues.centre - roues.pas * 0.4, tm + 30);
	zmc_test_touch(3, 0, 0, 0, tm + 60);
	VRAI(roues.doigt == -1, "annulé : le doigt est lâché");
	zc_roues_fermer(&roues);
	VRAI(roues.roue[1].duree == 0 && roues.roue[1].p == floor(roues.roue[1].p), "fermer : tout s'arrête sur une case");

	/* ---- 7. la planche : alarme 24 h, alarme 12 h, minuteur ---- */
	const char *sortie = getenv("ZC_TEST_SORTIE");
	if (sortie) {
		cairo_surface_t *p = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 3 * 3 * 370, 3 * 664);
		cairo_t *cr = cairo_create(p);
		cairo_set_source_rgb(cr, 0.2, 0.2, 0.2);
		cairo_paint(cr);
		const char *noms[3] = { "commun-roues-24.png", "commun-roues-12.png", "commun-roues-duree.png" };
		reglages("language = en\nclock = 24\n");
		zc_roues_ouvrir(&roues, 7 * 3600 + 30 * 60);
		rendre_png(noms[0], chemin, sizeof(chemin));
		reglages("language = en\nclock = 12\n");
		zc_roues_ouvrir(&roues, 19 * 3600 + 30 * 60);
		rendre_png(noms[1], chemin, sizeof(chemin));
		roues = (struct zc_roues){ .colonnes = ZC_ROUE_H | ZC_ROUE_M | ZC_ROUE_S, .titre = "set the timer",
			.action_valider = A_OK, .action_annuler = A_NON };
		zc_roues_ouvrir(&roues, 5 * 60 + 30);
		rendre_png(noms[2], chemin, sizeof(chemin));
		for (int i = 0; i < 3; i++) {
			snprintf(chemin, sizeof(chemin), "%s/%s", sortie, noms[i]);
			cairo_surface_t *r = cairo_image_surface_create_from_png(chemin);
			double re = cairo_image_surface_get_width(r) / 360.0;
			cairo_save(cr);
			cairo_scale(cr, 3 / re, 3 / re);
			cairo_set_source_surface(cr, r, i * 370 * re, 0);
			cairo_paint(cr);
			cairo_restore(cr);
			cairo_surface_destroy(r);
		}
		cairo_destroy(cr);
		snprintf(chemin, sizeof(chemin), "%s/commun-roues.png", sortie);
		VRAI(cairo_surface_write_to_png(p, chemin) == CAIRO_STATUS_SUCCESS, "planche %s", chemin);
		cairo_surface_destroy(p);
	}

	fin_dossier_essai();
	BILAN("test-roues");
}
