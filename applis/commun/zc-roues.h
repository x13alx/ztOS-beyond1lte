// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le sélecteur d'heure et de durée à roues, comme
 * celui de Windows Phone 8.1 : une page entière, un titre en petites
 * capitales, des colonnes de cases carrées qui défilent (et bouclent), la
 * case retenue de la couleur d'accent, les cercles « valider » et
 * « annuler » en bas. Heures, minutes, secondes au choix ; pour une heure
 * du jour, 12 ou 24 heures selon les réglages (zt_clock24, zt_ampm_of).
 * En-tête écrit par le shell 6 (pièce nouvelle demandée par x13alx le
 * 2026-12-14), pour l'Horloge (shell 23) d'abord.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Mode d'emploi, dans l'appli :
 *   static struct zc_roues roues = { .colonnes = ZC_ROUE_H | ZC_ROUE_M,
 *       .du_jour = true, .titre = "choose a time",
 *       .action_valider = A_ROUES_OK, .action_annuler = A_ROUES_NON };
 *   ouvrir :     zc_roues_ouvrir(&roues, 7 * 3600 + 30 * 60); zmc_go(PAGE_ROUES, 1);
 *   .render :    return zc_roues_dessiner(cr, &roues);       (la page entière)
 *   .touch :     return page == PAGE_ROUES && zc_roues_toucher(&roues, phase, id, x, y, t);
 *   .overlay :   zc_roues_overlay(&roues);
 *   .activate :  A_ROUES_OK -> secondes = zc_roues_valeur(&roues); zmc_go(retour, -1);
 *   en quittant : zc_roues_fermer(&roues);
 * Au repos rien ne tourne : la pièce ne demande des images (zmc_on_frame)
 * que tant qu'un doigt est posé ou qu'une colonne glisse encore, et prend
 * pour cela le rappel zmc_on_frame de l'appli.
 */
#ifndef ZC_ROUES_H
#define ZC_ROUES_H

#include <stdbool.h>
#include <stdint.h>
#include <cairo.h>

#define ZC_ROUE_H	1
#define ZC_ROUE_M	2
#define ZC_ROUE_S	4
#define ZC_ROUES_MAX	4	/* heures, minutes, secondes, AM/PM */

struct zc_roue {		/* une colonne ; à la pièce */
	int sorte;		/* 0 heures, 1 minutes, 2 secondes, 3 AM/PM */
	int n;			/* nombre de cases */
	bool boucle;		/* les heures, minutes, secondes bouclent ; AM/PM non */
	double p;		/* position : la case au centre, fractionnaire en mouvement */
	double de, vers;	/* glissement en cours, de p = de à p = vers */
	uint32_t debut, duree;	/* ms ; duree 0 : à l'arrêt */
	double x;		/* bord gauche, noté au dessin */
};

struct zc_roues {
	/* réglages, par l'appli */
	unsigned colonnes;	/* ZC_ROUE_H | ZC_ROUE_M | ZC_ROUE_S */
	bool du_jour;		/* une heure du jour (12/24 h) ; sinon une durée */
	int heures_max;		/* durée : heures de 0 à heures_max (0 : 23) */
	const char *titre;	/* clé de langue, écrite en petites capitales */
	int action_valider, action_annuler;
	/* état, à la pièce */
	struct zc_roue roue[ZC_ROUES_MAX];
	int n;
	int doigt;		/* id du doigt qui tient une colonne, -1 sinon */
	int doigt_roue;
	double doigt_y0, doigt_p0, doigt_y, vitesse;	/* vitesse : cases par seconde */
	uint32_t doigt_t0, doigt_t;
	bool doigt_bouge;
	double cote, pas, haut, bas, centre;	/* géométrie notée au dessin */
};

/* Prépare les colonnes et les place sur `secondes` (depuis minuit pour une
 * heure du jour, ou la durée). À appeler à chaque ouverture : la règle
 * 12/24 h est relue. */
void zc_roues_ouvrir(struct zc_roues *r, int secondes);
/* La valeur retenue, en secondes (les colonnes absentes comptent 0). */
int zc_roues_valeur(const struct zc_roues *r);
/* Depuis .render : la page entière ; rend sa hauteur (zmc.height). */
double zc_roues_dessiner(cairo_t *cr, struct zc_roues *r);
/* Depuis .touch : vrai si le doigt est pris (posé sur une colonne). */
bool zc_roues_toucher(struct zc_roues *r, int phase, int id, double x, double y, uint32_t t);
/* Depuis .overlay : les colonnes en mouvement, collées par le GPU. */
void zc_roues_overlay(struct zc_roues *r);
/* En quittant la page : arrête tout, rend zmc_on_frame. */
void zc_roues_fermer(struct zc_roues *r);

/* La position d'une colonne à l'instant ms (pour les essais et le dessin). */
double zc_roue_position(const struct zc_roue *c, uint32_t ms);
/* La valeur affichée par une case de rang i (0..n-1) d'une colonne :
 * « 07 », « 7 », « AM »... */
void zc_roue_texte(const struct zc_roues *r, int col, int i, char *sortie, int n);

#endif
