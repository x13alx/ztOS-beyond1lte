// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : les petits cercles, leurs pictogrammes et le menu
 * « ... » (maquettes B10, B18 ; gen6.py : cercle, .pcc, .fbar, .menuplus).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Une rangée de cercles se dessine dans la page ou dans le pied fixe du cœur
 * (rappel .footer de struct zmc_app, correctif 0302) : c'est le pied qui la
 * garde en bas pendant que la liste défile.
 */
#ifndef ZC_CERCLES_H
#define ZC_CERCLES_H

#include <stdbool.h>
#include <cairo.h>

#define ZC_CERCLE_D		44.0	/* diamètre du petit cercle */
#define ZC_GRAND_CERCLE_D	70.0	/* diamètre du grand (lecture, appel) */
#define ZC_CERCLE_ECART		10.0	/* entre deux cercles d'une rangée */
#define ZC_CERCLE_TOUCHER	68.0	/* côté de la zone de toucher d'un cercle */
#define ZC_RANGEE_H		72.0	/* hauteur d'une rangée avec étiquettes */

struct zc_cercle {
	const char *picto;	/* un nom de la table ci-dessous */
	const char *etiquette;	/* affichée dessous (clé de langue), ou NULL */
	int action, arg;	/* ce qu'un toucher donne à .activate */
	bool actif;		/* rempli de la couleur d'accent (un mode en service) */
	bool eteint;		/* grisé, ne répond pas */
};

/* Les pictogrammes : tracés cairo à nous, dans un carré de 24, blancs.
 * Table figée (on y ajoute, on n'y renomme rien) :
 *   plus (...), partager, favori, favori-plein, affichage, selection, dossier,
 *   deplacer, dupliquer, renommer, supprimer, restaurer, corbeille, infos,
 *   chercher, ajouter, enregistrer, modifier, annuler, valider, fermer,
 *   retour, actualiser, trier, filtrer, liste, tuiles, telecharger,
 *   lecture, pause, precedent, suivant, aleatoire, repeter, repeter-un,
 *   volume, muet, file, reglages, appeler, raccrocher, message, envoyer,
 *   personnes, pave, effacer, micro, micro-coupe, haut-parleur, bluetooth,
 *   rogner, pivoter, retourner, lieu, image, video, musique, alarme,
 *   minuteur, chrono, monde, tour, onglets, accueil, verrou, terminal,
 *   calendrier, aujourdhui (version 1.2, pour le shell 2).
 * « muet » : le haut-parleur barré (le pendant de « volume ») ; « micro-coupe » :
 * le micro barré (version 1.1, précisé à la demande du shell 6).
 * Un nom inconnu se dessine comme un cercle vide (et zc_picto_existe rend faux). */
void zc_picto(cairo_t *cr, const char *nom, double x, double y, double cote);
bool zc_picto_existe(const char *nom);
const char *const *zc_pictos(int *n);	/* toute la table, pour la planche */

/* Un cercle, son centre en cx, cy ; pose sa zone de toucher. */
void zc_cercle(cairo_t *cr, const struct zc_cercle *c, double cx, double cy, double diametre);
/* Une rangée de petits cercles calée à droite sur `droite`, son haut en y.
 * Rend la hauteur occupée (ZC_RANGEE_H avec étiquettes, ZC_CERCLE_D sans). */
double zc_cercles(cairo_t *cr, const struct zc_cercle *c, int n, double droite, double y);
/* La même, centrée sur cx (lecteur : précédent, lecture, suivant). */
double zc_cercles_centres(cairo_t *cr, const struct zc_cercle *c, int n, double cx, double y);

/* Le menu « ... » : un panneau #1f1f1f qui monte du bas, la rangée de cercles
 * en haut du panneau, des lignes de texte léger dessous. Le reste de la page
 * est voilé ; un toucher ailleurs donne (action_fermer, 0). À appeler EN
 * DERNIER dans .render (comme zmc_menu : il reprend toutes les zones). */
struct zc_menu {
	const struct zc_cercle *cercles;
	int n_cercles;
	const char *const *lignes;	/* clés de langue */
	int n_lignes;
	int action_ligne;		/* une ligne donne (action_ligne, son rang) */
	int action_fermer;
};
void zc_menu(cairo_t *cr, const struct zc_menu *m);
/* La montée du menu (version 1.1, demande de x13alx ; repris de zc-mouvements.h
 * du shell 6). Pendant le mouvement la page n'est pas redessinée : une image
 * faite une fois est collée par le GPU ; la pièce prend le rappel
 * zmc_on_frame de l'appli 250 ms. Sans l'appel depuis .overlay, l'état final
 * paraît d'un coup au bout de 250 ms. */
void zc_menu_monter(void);	/* à l'ouverture, avant zmc_redraw : il montera du bas */
void zc_menu_overlay(void);	/* depuis .overlay, sur la page du menu */

#endif
