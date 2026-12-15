// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la page de la corbeille commune (Fichiers, Galerie),
 * posée sur zc-corbeille (shell 3, norme XDG). En-tête du shell 6 (lot 9,
 * demande de x13alx du 2026-12-14). Pas de maquette : dessinée comme la liste
 * de B18 (case à cocher, icône du type, nom, ligne grise), cercles
 * « restaurer », « supprimer » et « ... » (vider).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Usage :
 *   static struct zc_corbeille_vue corb = { .action = A_CORB_LIGNE };
 *   en arrivant :  zc_corbeille_purger(30); zc_corbeille_vue_charger(&corb);
 *   .render :      y = zc_corbeille_vue(cr, y, &corb);
 *   pied (.footer) : zc_corbeille_vue_cercles(cr, &corb, zmc.width - ZMC_MARGIN, 0, A_REST, A_SUPPR, A_PLUS);
 *   .activate :    A_CORB_LIGNE -> zc_corbeille_vue_toucher(&corb, arg);
 *                  A_REST -> zc_corbeille_vue_restaurer(&corb);  A_SUPPR -> (confirmer) zc_corbeille_vue_supprimer(&corb);
 *   menu « ... » : « tout choisir », « vider la corbeille » (confirmer) -> zc_corbeille_vue_vider(&corb).
 */
#ifndef ZC_CORBEILLE_VUE_H
#define ZC_CORBEILLE_VUE_H

#include <stdint.h>
#include <cairo.h>
#include "zc-corbeille.h"
#include "zc-selection.h"

struct zc_corbeille_vue {
	int action;			/* toucher la ligne i donne (action, i) */
	int64_t maintenant;		/* pour les dates ; 0 : l'heure du chargement */
	/* facultatif : ne montrer que ce que ce filtre garde (NULL : tout,
	 * pour Fichiers ; zc_corbeille_garder_medias pour la Galerie, qui voit
	 * alors aussi les photos jetées depuis Fichiers) */
	bool (*garder)(const struct zc_jete *j);
	/* à la pièce */
	struct zc_jete *liste;
	char (*sous)[192];		/* la ligne grise de chaque élément, faite au chargement */
	int n;
	struct zc_selection sel;	/* toujours active sur cette page */
	uint64_t revision;
};

/* Relit la corbeille ; la sélection garde les éléments encore là. Rend n. */
int zc_corbeille_vue_charger(struct zc_corbeille_vue *v);
/* Depuis .render : la liste (ou « la corbeille est vide ») ; rend sa fin. */
double zc_corbeille_vue(cairo_t *cr, double y, struct zc_corbeille_vue *v);
void zc_corbeille_vue_toucher(struct zc_corbeille_vue *v, int i);
void zc_corbeille_vue_tout(struct zc_corbeille_vue *v);
/* Les éléments choisis : combien, et leur poids. */
int zc_corbeille_vue_choisis(const struct zc_corbeille_vue *v, int64_t *octets);
/* Restaurer, supprimer (pour de bon) les choisis ; vider toute la corbeille.
 * Un nom repris à l'origine : restauré en « nom (2).ext ». Rechargent la
 * liste ; rendent combien d'éléments ont été traités. */
int zc_corbeille_vue_restaurer(struct zc_corbeille_vue *v);
int zc_corbeille_vue_supprimer(struct zc_corbeille_vue *v);
int zc_corbeille_vue_vider(struct zc_corbeille_vue *v);
/* La rangée de cercles : restaurer, supprimer (éteints sans choix), « ... ». */
double zc_corbeille_vue_cercles(cairo_t *cr, const struct zc_corbeille_vue *v, double droite, double y,
                                int action_restaurer, int action_supprimer, int action_plus);
void zc_corbeille_vue_liberer(struct zc_corbeille_vue *v);
/* Le filtre de la Galerie : les images et les vidéos (d'après le nom
 * d'origine, zc_type_de), pas les dossiers. */
bool zc_corbeille_garder_medias(const struct zc_jete *j);

#endif
