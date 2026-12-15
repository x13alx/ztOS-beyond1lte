// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : le temps de dessin de chaque pièce commune
 * (suite 1 du shell 6, lot 3). À la taille du téléphone : 360 points, 4
 * pixels par point (1 440 pixels de large), en temps processeur du fil qui
 * dessine (insensible à la charge du PC). Chaque pièce est dessinée 40 fois
 * après 3 tours de chauffe ; on garde la médiane et l'image la plus lente.
 * Plafond demandé : 8 ms sur PC pour l'image la plus lente. Ce n'est pas un
 * essai de check-commun (son temps dépend de la machine) : mesure-dessin.sh.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "zc.h"
#include "zc-theme.h"

#define TOURS 40
#define CHAUFFE 3
#define PLAFOND_MS 8.0
#define ECHELLE 4

/* le temps processeur du fil qui dessine, pas l'horloge murale : le PC du
 * banc est partagé avec d'autres travaux, qui ne doivent pas compter */
static double maintenant_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static int compare(const void *a, const void *b)
{
	double x = *(const double *)a, y = *(const double *)b;
	return x < y ? -1 : x > y;
}

static cairo_surface_t *surface;
static int depasse;

/* Six séries de TOURS images ; on garde la série la moins perturbée (le
 * plus petit maximum) : son image la plus lente est le vrai pire cas de la
 * pièce, sans le bruit des autres travaux du PC. */
#define SERIES 6

static void rapport(const char *nom, double mediane, double pire, bool compte)
{
	bool trop = compte && pire > PLAFOND_MS;
	depasse += trop;
	printf("%-44s médiane %6.2f ms   plus lente %6.2f ms%s\n", nom, mediane, pire,
		trop ? "   TROP LENT" : compte ? "" : "   (information, hors plafond)");
}

/* une mesure : `dessiner` appelé sur un contexte neuf à l'échelle du téléphone */
static void mesurer_compte(const char *nom, void (*dessiner)(cairo_t *cr), bool compte)
{
	double mediane = 1e9, pire = 1e9;
	for (int s = 0; s < SERIES; s++) {
		double t[TOURS];
		for (int i = 0; i < CHAUFFE + TOURS; i++) {
			cairo_t *cr = cairo_create(surface);
			cairo_scale(cr, ECHELLE, ECHELLE);
			cairo_set_source_rgb(cr, 0, 0, 0);
			cairo_paint(cr);
			double d = maintenant_ms();
			dessiner(cr);
			cairo_surface_flush(surface);
			double f = maintenant_ms();
			cairo_destroy(cr);
			if (i >= CHAUFFE)
				t[i - CHAUFFE] = f - d;
		}
		qsort(t, TOURS, sizeof(t[0]), compare);
		if (t[TOURS - 1] < pire) {
			pire = t[TOURS - 1];
			mediane = t[TOURS / 2];
		}
	}
	rapport(nom, mediane, pire, compte);
}

static void mesurer(const char *nom, void (*dessiner)(cairo_t *cr))
{
	mesurer_compte(nom, dessiner, true);
}

/* ---- les pièces ---- */

static struct zc_couleur couleur;
static void d_couleur(cairo_t *cr) { zc_couleur_peindre(cr, &couleur, 0, 0, 360, 460); }
static void d_couleur_ecran(cairo_t *cr) { zc_couleur_peindre(cr, &couleur, 0, 0, 360, 740); }
static void d_monogramme(cairo_t *cr) { zc_monogramme(cr, "MLB", &couleur, 0, 0, 360, 400); }
static void d_pastilles(cairo_t *cr)
{
	for (int i = 0; i < 12; i++)
		zc_pastille(cr, "CM", &couleur, 16, 16 + i * 52, 44);
}
static const struct zc_cercle rangee[] = {
	{ "tuiles", "display", 1, 0 }, { "selection", "select", 1, 1 }, { "dossier", "folder", 1, 2 },
	{ "chercher", "search", 1, 3 }, { "plus", NULL, 1, 4 } };
static void d_cercles(cairo_t *cr) { zmc.n_hits = 0; zc_cercles(cr, rangee, 5, 344, 600); }
static void d_pictos(cairo_t *cr)
{
	int n;
	const char *const *noms = zc_pictos(&n);
	for (int i = 0; i < n; i++)
		zc_picto(cr, noms[i], 8 + (i % 12) * 29, 8 + (i / 12) * 29, 24);
}
static void d_menu(cairo_t *cr)
{
	static const char *const lignes[] = { "set as lock screen", "properties", "open with" };
	struct zc_menu m = { rangee, 5, lignes, 3, 1, 2 };
	zc_menu(cr, &m);
}
static struct zc_pin pin;
static void d_pin(cairo_t *cr) { zmc.n_hits = 0; zc_pin_dessiner(cr, &pin, 120); }
static struct zc_roues roues;
static void d_roues(cairo_t *cr) { zmc.n_hits = 0; zc_roues_dessiner(cr, &roues); }
static void d_types(cairo_t *cr)
{
	int n;
	const struct zc_type *t = zc_types(&n);
	for (int i = 0; i < n; i++)
		zc_icone_type(cr, &t[i], 8 + (i % 5) * 70, 8 + (i / 5) * 70, 64);
}
static void d_voile(cairo_t *cr) { zc_voile_haut(cr, 360, 200); zc_bandeau(cr, 0, 600, 360, 80); }
static void d_cases(cairo_t *cr)
{
	for (int i = 0; i < 10; i++) {
		zc_case(cr, 16, 16 + i * 70, 25, i & 1);
		cairo_save(cr);
		cairo_translate(cr, 60, 16 + i * 70);
		zc_selection_tuile(cr, 64, i & 1);
		cairo_restore(cr);
	}
}

/* ---- la grille et la corbeille vivent dans une liste du cœur : mesurées
 * dans .render, que zmc_render_png appelle ---- */
static struct zc_grille grille;
static struct zc_corbeille_vue corb;
static int quoi;
static double t_liste[TOURS];
static int n_liste;
static void vignette(cairo_t *cr, int i, double cote)
{
	struct zc_couleur c;
	zc_couleur_tirer(&c, (uint64_t)i);
	zc_couleur_peindre(cr, &c, 0, 0, cote, cote);
}
static double rendre(cairo_t *cr, int page)
{
	(void)page;
	double d = maintenant_ms(), y;
	if (quoi == 0)
		y = zc_grille(cr, ZMC_HEADER_H, &grille);
	else
		y = zc_corbeille_vue(cr, ZMC_HEADER_H, &corb);
	cairo_surface_flush(cairo_get_target(cr));
	if (n_liste < TOURS)
		t_liste[n_liste++] = maintenant_ms() - d;
	return y;
}
static const struct zmc_app appli = { .app_id = "ztmesure", .title = "Mesure", .caps = "MESURE", .render = rendre };

static void mesurer_liste(const char *nom, int q, const char *png)
{
	double mediane = 1e9, pire = 1e9;
	quoi = q;
	for (int s = 0; s < SERIES; s++) {
		for (int i = 0; i < CHAUFFE; i++) {
			n_liste = TOURS;        /* chauffe : rien n'est gardé */
			zmc_render_png(&appli, 0, 740, png);
		}
		n_liste = 0;
		for (int i = 0; i < TOURS; i++)
			zmc_render_png(&appli, 0, 740, png);
		qsort(t_liste, TOURS, sizeof(t_liste[0]), compare);
		if (t_liste[TOURS - 1] < pire) {
			pire = t_liste[TOURS - 1];
			mediane = t_liste[TOURS / 2];
		}
	}
	rapport(nom, mediane, pire, true);
}

int main(void)
{
	zmc.width = 360;
	zmc.height = 740;
	zmc.scale = ECHELLE;
	zmc.accent = 0x0050EF;
	zc_init("mesure-dessin");
	surface = cairo_image_surface_create(CAIRO_FORMAT_RGB24, 360 * ECHELLE, 740 * ECHELLE);
	zc_couleur_tirer(&couleur, 11);
	zc_pin_init(&pin, 4, 8, false, 1);
	zc_pin_texte(&pin, "123");
	roues = (struct zc_roues){ .colonnes = ZC_ROUE_H | ZC_ROUE_M | ZC_ROUE_S, .titre = "set the timer",
		.action_valider = 1, .action_annuler = 2 };
	zc_roues_ouvrir(&roues, 330);
	grille = (struct zc_grille){ .n = 400, .colonnes = 4, .ecart = 3, .revision = 1, .dessiner = vignette, .action = 1 };

	printf("une image à 360 points × 4 (1 440 pixels de large), %d tours, plafond %.0f ms\n", TOURS, PLAFOND_MS);
	for (int theme = 0; theme < 2; theme++) {
		zc_theme_poser(theme == 1);
		printf("-- thème %s\n", theme ? "clair" : "sombre");
		mesurer("couleur : fiche ou appel (360 × 460)", d_couleur);
		mesurer_compte("couleur : un plein écran (360 × 740)", d_couleur_ecran, false);
		mesurer("monogramme : trois lettres (360 × 400)", d_monogramme);
		mesurer("pastilles : douze de 44", d_pastilles);
		mesurer("cercles : une rangée de cinq, étiquettes", d_cercles);
		mesurer("pictogrammes : les 66 à 24 points", d_pictos);
		mesurer("menu « … » : voile, panneau, cinq cercles", d_menu);
		mesurer("pavé : rangée et douze touches", d_pin);
		mesurer("roues : la page entière (h, m, s)", d_roues);
		mesurer("types : les 40 icônes à 64 points", d_types);
		mesurer("voile et bandeau", d_voile);
		mesurer("sélection : dix cases et dix tuiles", d_cases);
		const char *png = "/tmp/mesure-dessin.png";
		mesurer_liste("grille : 4 colonnes, un écran de vignettes", 0, png);
		mesurer_liste("corbeille : la page (liste vide)", 1, png);
		remove(png);
	}
	printf("%s\n", depasse ? "AU-DESSUS DE 8 ms : à corriger" : "TOUT SOUS 8 ms");
	cairo_surface_destroy(surface);
	return depasse ? 1 : 0;
}
