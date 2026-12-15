// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : l'état de l'interface, partagé par pages.c,
 * reglages.c et navigateur.c.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef NAV_UI_H
#define NAV_UI_H

#include "nav.h"
#include "vueweb.h"
#include "zc.h"

/* les pages ; P_ONGLETS et P_PRIVES forment le pivot des onglets */
enum {
	P_PAGE, P_ONGLETS, P_PRIVES, P_REGLAGES, P_MOTEURS, P_FAVORIS, P_HISTORIQUE, P_TELECH,
	P_NOMBRE
};

/* les actions (activate) */
enum {
	A_RIEN = 1,
	/* la barre d'adresse et la page */
	A_BARRE_ADRESSE, A_BARRE_ONGLETS, A_BARRE_PLUS, A_BARRE_ANNULER, A_BARRE_EFFACER,
	A_SUGGESTION, A_FAVORI_ACCUEIL, A_PRECEDENT, A_SUIVANT, A_RECHARGER,
	/* le menu « … » de la page */
	A_MENU_CERCLE, A_MENU_LIGNE, A_MENU_FERMER,
	/* rechercher dans la page */
	A_CHERCHE_PRECEDENT, A_CHERCHE_SUIVANT, A_CHERCHE_FIN,
	/* les onglets */
	A_ONGLET_MONTRER, A_ONGLET_FERMER, A_ONGLET_NOUVEAU, A_ONGLET_PRIVE, A_ONGLETS_TOUS,
	A_ONGLETS_PLUS,
	/* listes */
	A_LIGNE_OUVRIR, A_TELECH_TOUCHE,
	/* paramètres */
	A_REG_MOTEUR, A_REG_MOTEUR_CHOIX, A_REG_SUGGESTIONS, A_REG_DEMARRAGE, A_REG_BARRE,
	A_REG_PISTEURS, A_REG_PUBS, A_REG_JAVASCRIPT, A_REG_MOBILE, A_REG_TEXTE, A_REG_EFFACER,
};

/* un menu « … » ouvert : lequel */
enum { M_AUCUN, M_PAGE, M_ONGLETS, M_EFFACER, M_LIGNE };

#define NAV_SUGGESTIONS	6
#define NAV_LISTE_MAX	200

struct nav_ui {
	struct nav_onglets o;
	struct nav_reglages r;
	int menu;			/* M_* */
	bool saisie;			/* la barre d'adresse a le clavier */
	bool tout_choisi;		/* au premier toucher, toute l'adresse est choisie */
	char texte[NAV_ADRESSE_MAX];	/* ce qui est tapé */
	struct nav_ligne sugg[NAV_SUGGESTIONS];
	int n_sugg;
	bool recherche;			/* rechercher dans la page */
	char mots[128];
	int trouves;
	struct nav_ligne liste[NAV_LISTE_MAX];	/* favoris ou historique montrés */
	int n_liste;
	int ligne_tenue;		/* rang tenu dans la liste (menu M_LIGNE) */
	bool rendu;			/* --render et essais : rien n'est écrit pour de vrai */
	bool ordinateur;		/* version ordinateur demandée pour l'onglet courant */
	char externe[80];		/* le dernier lien donné à une appli (« ztphone 0600… ») */
	bool champ_web;			/* un champ de la page a le clavier */
	bool telech_change;		/* un téléchargement a bougé : la page se relit */
	struct nav_telech telech[32];	/* la page des téléchargements */
	int n_telech;
};
extern struct nav_ui nav;
extern const struct zmc_app nav_appli;

/* ---- navigateur.c ---- */
void nav_init(const char *base);	/* base NULL : la vraie */
void nav_demarrer(const char *adresse);	/* session, ou un onglet sur `adresse` */
void nav_fin(void);			/* session écrite, tout libéré */
struct nav_onglet *nav_courant(void);	/* NULL si aucun */
void nav_aller(const char *saisie);	/* ce qu'on a tapé, dans l'onglet courant */
void nav_onglet_neuf(bool prive);
void nav_fermer_onglet(int rang);
void nav_montrer_onglet(int rang);
void nav_saisie_debut(void);
void nav_saisie_fin(void);
void nav_suggestions(void);
int nav_page_par_nom(const char *nom);
void nav_telechargements_relire(void);	/* la page des téléchargements, depuis la base */
void nav_exemple(void);			/* données d'exemple des rendus */

/* ---- pages.c ---- */
double nav_barre_h(void);		/* la hauteur de la barre d'adresse */
bool nav_barre_en_haut(void);		/* tablette, ou réglage « en haut » */
bool nav_bande_onglets(void);		/* tablette : la bande d'onglets au-dessus */
double nav_page_web(cairo_t *cr);
double nav_page_onglets(cairo_t *cr, bool prives);
double nav_page_liste(cairo_t *cr, int page);
double nav_pied(cairo_t *cr, int page);
void nav_menu_dessiner(cairo_t *cr, int page);
void nav_menu_choisir(int ligne);
void nav_menu_cercle(int rang);
void nav_vignettes_oublier(void);	/* la taille a changé */
/* le rectangle de la page web dans la fenêtre */
void nav_zone_web(double *x, double *y, double *l, double *h);

/* ---- reglages.c ---- */
double nav_page_reglages(cairo_t *cr);
double nav_page_moteurs(cairo_t *cr);
void nav_action_reglage(int action, int arg);

#endif
