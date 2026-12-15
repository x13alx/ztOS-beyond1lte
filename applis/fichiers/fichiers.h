// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : ce que main.c, vue.c, fichiers.c et les tests partagent.
// L'appli sur ZrnMetroCore : pages, actions, état global. Le modèle (zf-*.c)
// ne dépend pas du cœur ; ceci, oui.
#ifndef FICHIERS_H
#define FICHIERS_H

#include <stdbool.h>
#include <stdint.h>

#include "zc.h"
#include "zc-applis.h"
#include "zf-chemin.h"
#include "zc-corbeille-vue.h"
#include "zf-supprime.h"
#include "zf-dossier.h"
#include "zf-etat.h"
#include "zf-instance.h"
#include "zf-listes.h"
#include "zf-ops.h"
#include "zf-recherche.h"

/* Les pages du cœur. Les cinq premières sont les onglets (enum zf_page). */
enum {
	P_FAVORIS = ZF_FAVORIS, P_RECENTS = ZF_RECENTS, P_EXPLORER = ZF_EXPLORER,
	P_RECHERCHE = ZF_RECHERCHE, P_RACINE = ZF_RACINE,
	P_CORBEILLE, P_PROPRIETES, P_CHOIX, P_RENOMMER, P_OUVRIR_AVEC, P_N
};

/* Ce qu'un toucher donne à .activate. */
enum {
	A_RIEN = 1, A_ONGLET, A_CERCLE, A_LIGNE, A_COCHE, A_MENU_LIGNE, A_MENU_FERMER,
	A_SAISIE, A_ANNULER_OP, A_INVITE_OUI, A_INVITE_NON, A_CORB_LIGNE, A_CORB_REST, A_CORB_SUPPR, A_CORB_PLUS, A_CHOIX_ICI,
	A_CHOIX_MONTE, A_VALIDER, A_ABANDON, A_MONTE, A_APPLI, A_TOUJOURS,
};

/* Ce que montre le menu ouvert. */
enum fi_menu { M_AUCUN, M_PLUS, M_TRI, M_SUPPRIMER, M_CONFLIT, M_CORB_SUPPR, M_CORB_PLUS, M_VIDER, M_FAVORI };

/* Une ligne affichée : ce qu'il faut pour la dessiner et pour agir dessus. */
struct fi_ligne {
	char *chemin;		/* absolu */
	const char *nom;	/* dans chemin */
	char detail[160];	/* seconde ligne, déjà écrite (texte brut, non traduit) */
	bool dossier, attenue, manque;
	int64_t taille;
};

struct fichiers {
	struct zf_vue v;
	struct zf_dossier dossier[2];		/* 0 : explorer ; 1 : racine */
	struct zf_chargeur *chargeur;
	struct zf_veille veille;
	int veille_de;				/* quel dossier la veille suit : 0, 1, -1 */
	struct zf_favoris favoris;
	struct zf_recherche *recherche;
	struct zf_resultats res;
	char mots[256];				/* la saisie de la recherche */
	struct zf_ops *ops;
	struct zf_avance avance;
	unsigned finies_vues;
	char message[256];			/* une ligne sous la tête (bilan, refus) */
	struct zf_mesure *mesure;
	struct zf_mesure_resultat mesure_r;
	char proprietes[ZF_CHEMIN_MAX];
	/* la corbeille : la page commune (zc-corbeille-vue, shell 6) sur la
	 * corbeille commune (zc-corbeille, shell 3), la même que la Galerie */
	struct zc_corbeille_vue corb;
	int jete_choisi;			/* la ligne d'un favori, pour son menu */
	/* les lignes de la page affichée (favoris, récents, recherche, corbeille, choix) */
	struct fi_ligne *lignes;
	int n_lignes, cap_lignes;
	uint64_t revision;
	/* saisie : celle du renommage (la recherche a fi.mots) */
	char saisie[256];
	bool saisie_active;
	char renomme[ZF_CHEMIN_MAX];
	/* choix du dossier d'arrivée (copier vers…, déplacer) */
	enum zf_op choix_op;
	char choix[ZF_CHEMIN_MAX];
	struct zf_dossier choix_d;
	/* « ouvrir avec… » : le fichier, son type, les applis (zc-applis) */
	char avec[ZF_CHEMIN_MAX];
	char avec_mime[128];
	struct zc_appli *applis;
	int n_applis;
	bool toujours;				/* « toujours utiliser cette appli pour ce type » */
	enum fi_menu menu;
	bool conflit_suite;			/* « faire de même pour la suite » */
	int instance;				/* descripteur d'écoute, ou < 0 */
};

extern struct fichiers fi;
extern const struct zmc_app fichiers_appli;

/* fichiers.c */
void fichiers_init(const char *depart);	/* zc_init, langue, modèle, fils de travail */
void fichiers_fin(void);
void fichiers_instance(int fd);
void fi_echeance_racine(void);
void fichiers_attend_lecture(int ms);	/* --render : le dossier lu avant de dessiner */		/* l'échéance unique du geste de la racine (zmc_every) */		/* la socket d'écoute de l'instance unique */
/* Le menu « … » montré (celui de zf_menu). Rend le nombre. */
int fi_menu_plus(enum zf_menu s[ZF_MENU_MAX]);
void fi_ouvre_page(int page, int dir);
void fi_recharge(void);			/* relit ce que montre la page active */
const struct zf_dossier *fi_dossier(void);	/* celui de l'onglet de dossier actif, ou NULL */
void fi_lignes_vide(void);
void fi_ligne_ajoute(const char *chemin, bool dossier, int64_t taille, const char *detail, bool manque);
void fi_chemin_court(char *sortie, size_t taille, const char *chemin);	/* « ~/Documents » */
const char *fi_titre_page(int page);	/* clé de langue */

/* vue.c */
double fi_render(cairo_t *cr, int page);
double fi_footer(cairo_t *cr, int page);
double fi_hauteur_pied(int page);

#endif
