// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur/tests : les onglets en calcul pur (ouverture,
 * fermeture, courant, sortes, onglets vivants et déchargés).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdint.h>

#include "nav.h"
#include "essai.h"

#define VUE ((struct vueweb *)(uintptr_t)1)

int main(void)
{
	struct nav_onglets o;
	int r[NAV_MAX_ONGLETS];

	nav_onglets_init(&o);
	verifie(o.n == 0 && o.courant == -1, "au départ : aucun onglet, aucun courant");
	int a = nav_onglet_ouvrir(&o, false, "https://a.org");
	int b = nav_onglet_ouvrir(&o, false, "https://b.org");
	int p = nav_onglet_ouvrir(&o, true, "https://p.org");
	int c = nav_onglet_ouvrir(&o, false, "https://c.org");
	verifie(a == 0 && b == 1 && p == 2 && c == 3 && o.courant == 3, "ouvrir : à la fin, et il devient courant");
	verifie(nav_onglets_compte(&o, false) == 3 && nav_onglets_compte(&o, true) == 1, "compte par sorte");
	verifie(nav_onglet_de_sorte(&o, false, 2) == 3 && nav_onglet_de_sorte(&o, true, 0) == 2 &&
		nav_onglet_de_sorte(&o, true, 1) == -1, "k-ième onglet d'une sorte");
	int id_b = o.t[1].id;
	nav_onglet_fermer(&o, 3);
	verifie(o.courant == 1 && o.t[1].id == id_b, "fermer le courant : le voisin de même sorte à gauche (pas le privé)");
	nav_onglet_montrer(&o, 2);
	nav_onglet_fermer(&o, 0);
	verifie(o.courant == 1 && o.t[o.courant].prive, "fermer un autre : le courant suit son rang");
	nav_onglet_fermer(&o, 1);
	verifie(o.n == 1 && o.courant == 0 && !o.t[0].prive, "dernier privé fermé : un onglet ordinaire devient courant");
	nav_onglet_fermer(&o, 0);
	verifie(o.n == 0 && o.courant == -1, "plus rien : aucun courant");
	nav_onglet_fermer(&o, 5);
	verifie(o.n == 0, "fermer un rang absent : rien");

	nav_onglets_init(&o);
	for (int i = 0; i < NAV_MAX_ONGLETS; i++)
		nav_onglet_ouvrir(&o, false, "x.org");
	verifie(nav_onglet_ouvrir(&o, false, "y.org") == -1 && o.n == NAV_MAX_ONGLETS, "plein : refus, rien d'écrasé");
	verifie(nav_onglet_par_id(&o, o.t[5].id) == 5 && nav_onglet_par_id(&o, 9999) == -1, "par identifiant");

	/* les vivants : cinq onglets avec une vue, trois gardés */
	nav_onglets_init(&o);
	for (int i = 0; i < 5; i++) {
		nav_onglet_ouvrir(&o, false, "v.org");
		o.t[i].vue = VUE;
	}
	nav_onglet_montrer(&o, 1);	/* vus : 0, 2, 3, 4 avant ; 1 en dernier */
	int n = nav_onglets_a_decharger(&o, NAV_VIVANTS, r, NAV_MAX_ONGLETS);
	verifie(n == 2 && r[0] == 0 && r[1] == 2, "trois vivants : les deux moins récemment vus sont déchargés");
	o.t[0].son = true;
	n = nav_onglets_a_decharger(&o, NAV_VIVANTS, r, NAV_MAX_ONGLETS);
	verifie(n == 2 && r[0] == 2 && r[1] == 3, "un onglet qui joue du son n'est jamais déchargé");
	o.t[2].telechargement = true;
	o.t[3].telechargement = true;
	o.t[4].son = true;
	n = nav_onglets_a_decharger(&o, NAV_VIVANTS, r, NAV_MAX_ONGLETS);
	verifie(n == 0, "tous gardés (son, téléchargement, courant) : on dépasse plutôt que couper");
	o.t[0].son = o.t[2].telechargement = o.t[3].telechargement = o.t[4].son = false;
	n = nav_onglets_a_decharger(&o, 0, r, NAV_MAX_ONGLETS);
	verifie(n == 4, "même à zéro vivant, le courant reste");
	for (int i = 0; i < n; i++)
		verifie(r[i] != o.courant, "le courant n'est jamais dans la liste");
	o.t[3].vue = NULL;
	n = nav_onglets_a_decharger(&o, NAV_VIVANTS, r, NAV_MAX_ONGLETS);
	verifie(n == 1, "un onglet déjà déchargé ne compte pas");
	return essai_fin("test-onglets");
}
