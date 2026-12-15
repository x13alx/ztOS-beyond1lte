// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : le choix d'une heure (fiche d'alarme) ou d'une durée
 * (fiche de minuteur), par le sélecteur à roues commun (zc-roues, shell 6).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Seul point d'entrée : h_planche(sorte). Il remplace la planche de chiffres
 * (zmc_board) des lots 2 à 4 ; l'appli n'a rien d'autre à savoir des roues.
 */
#include <stdio.h>
#include <string.h>

#include "horloge.h"

static struct zc_roues roues;
static int retour = P_ALARME;

void h_planche(int sorte)
{
	bool heure = sorte == PL_HEURE || sorte == PL_MINUTE;

	zc_roues_fermer(&roues);
	if (heure) {
		const struct h_alarme *f = h_fiche_alarme();

		roues = (struct zc_roues){ .colonnes = ZC_ROUE_H | ZC_ROUE_M, .du_jour = true,
			.titre = "choose a time", .action_valider = A_ROUES_OK, .action_annuler = A_ROUES_NON };
		zc_roues_ouvrir(&roues, f->h * 3600 + f->m * 60);
		retour = P_ALARME;
	} else {
		roues = (struct zc_roues){ .colonnes = ZC_ROUE_H | ZC_ROUE_M | ZC_ROUE_S, .du_jour = false,
			.heures_max = 99, .titre = "choose a duration", .action_valider = A_ROUES_OK,
			.action_annuler = A_ROUES_NON };
		zc_roues_ouvrir(&roues, h_fiche_minuteur()->duree);
		retour = P_MINUTEUR;
	}
	if (!h_rendu)
		zmc_go(P_ROUES, 1);
}

double h_page_roues(cairo_t *cr)
{
	return zc_roues_dessiner(cr, &roues);
}

bool h_roues_touche(int phase, int id, double x, double y, uint32_t t)
{
	return zc_roues_toucher(&roues, phase, id, x, y, t);
}

void h_roues_surcouche(void)
{
	zc_roues_overlay(&roues);
}

/* A_ROUES_OK : la valeur va dans la fiche ; A_ROUES_NON (ou retour) : rien ne change */
void h_roues_action(int action)
{
	if (action == A_ROUES_OK) {
		int v = zc_roues_valeur(&roues);

		if (retour == P_ALARME) {
			struct h_alarme *f = h_fiche_alarme();

			f->h = v / 3600 % 24;
			f->m = v / 60 % 60;
		} else {
			h_fiche_minuteur()->duree = v;
		}
	}
	zc_roues_fermer(&roues);
	if (!h_rendu)
		zmc_go(retour, -1);
}

/* pour les essais : la valeur que montrent les roues */
int h_roues_valeur(void)
{
	return zc_roues_valeur(&roues);
}
