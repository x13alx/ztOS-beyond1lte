// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : ce que les fichiers de l'interface ztmusique partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Étude : docs/etudes/etude-06-musique.md § 3.6, 3.7 ; maquettes B23 (gen6.py).
 *
 * L'interface lit la base (bibliothèque, file), écrit les listes, les favoris
 * et les réglages, et commande le démon zmusiqued par son socket
 * (../zmusiqued/PROTOCOLE.md). Elle ne joue rien elle-même.
 *
 * Rien ne tourne quand rien ne bouge : la seule minuterie (une seconde) vit
 * tant que le lecteur est devant ET que ça joue ; l'appui long a la sienne,
 * le temps de l'appui.
 */
#ifndef MUSIQUE_H
#define MUSIQUE_H

#include <stdbool.h>
#include <stdint.h>

#include "zc.h"
#include "mu.h"

/* Les quatre onglets du pivot, puis les pages poussées. */
enum {
	P_ALBUMS, P_ARTISTES, P_MORCEAUX, P_LISTES,
	P_ALBUM, P_ARTISTE, P_LISTE, P_LECTEUR, P_FILE, P_RECHERCHE, P_REGLAGES, P_NOUVELLE_LISTE,
	P_NOMBRE
};

enum {
	A_RIEN = 1,
	A_ALBUM, A_ARTISTE, A_MORCEAU, A_LISTE, A_LISTE_NOUVELLE,
	A_LIGNE, A_TOUT_LIRE, A_TOUT_ALEA, A_ARTISTE_ALBUM,
	A_BARRE, A_MINI, A_MINI_BASCULE,
	A_LECT_BASCULE, A_LECT_ALEA, A_LECT_REP, A_LECT_FILE,
	A_FILE_LIGNE, A_FILE_ALEA, A_FILE_ENREGISTRER, A_FILE_VIDER,
	A_MENU_LIGNE, A_MENU_FERMER,
	A_RECH_CHAMP, A_RECH_MORCEAU, A_RECH_ALBUM, A_RECH_ARTISTE,
	A_REG_ACTUALISER, A_REG_GAIN, A_REG_DOSSIER_RETIRER,
	A_NOM_CHAMP, A_NOM_OK,
};

/* ---- donnees.c : la bibliothèque, lue dans la base ---- */

struct m_album { int64_t id; char *titre, *artiste, *pochette; int annee, n; int64_t duree_ms; };
struct m_artiste { int64_t id; char *nom; int albums, morceaux; };
struct m_morceau {
	int64_t id;
	char *titre, *artiste, *album, *chemin;
	int64_t duree_ms;
	int disque, piste;
};
struct m_liste { int64_t id; char *nom; int n; char origine[24]; };

/* Une rangée d'une liste à lettres : une tête (lettre != 0) ou un élément. */
struct m_rang { char lettre[8]; int i; };

struct m_biblio {
	struct m_album *albums; int n_albums;
	struct m_artiste *artistes; int n_artistes;
	struct m_morceau *morceaux; int n_morceaux;
	struct m_rang *rangs_artistes; int n_rangs_artistes;
	struct m_rang *rangs_morceaux; int n_rangs_morceaux;
	struct m_liste *listes; int n_listes;	/* les trois calculées, puis celles de l'utilisateur */
	int64_t duree_ms;
};

/* Le détail d'une page poussée : un album, un artiste, une liste, la file, une recherche. */
struct m_detail {
	char titre[256], sous_titre[256], origine[48], pochette[1024];
	int64_t id;
	struct m_morceau *morceaux; int n;
	struct m_album *albums; int n_albums;	/* page d'un artiste, recherche */
	struct m_artiste *artistes; int n_artistes;	/* recherche */
	int64_t duree_ms;
};

extern sqlite3 *m_base;
extern struct m_biblio m_biblio;
extern struct m_detail m_detail;
extern uint64_t m_revision;		/* change quand la bibliothèque change */

bool m_base_ouvrir(void);
void m_biblio_charger(void);		/* sur le fil de travail ; la page est redessinée à l'arrivée */
void m_biblio_charger_maintenant(void);	/* même chose, tout de suite (rendus, tests) */
void m_biblio_liberer(struct m_biblio *b);
void m_detail_vider(void);
void m_detail_album(int64_t id);
void m_detail_artiste(int64_t id);
void m_detail_liste(const struct m_liste *l);
void m_detail_file(void);
void m_detail_recherche(const char *mots);
bool m_favori(const char *chemin);
void m_favori_basculer(const char *chemin);
int64_t m_liste_creer(const char *nom);		/* 0 : refusée (nom vide ou déjà pris) */
void m_liste_ajouter(int64_t liste, const char *origine);	/* origine du protocole, ou « chemin:… » */
void m_liste_retirer(int64_t liste, int rang);
void m_liste_supprimer(int64_t liste);
char *m_reglage(const char *cle);		/* à libérer ; NULL : absent */
void m_reglage_ecrire(const char *cle, const char *valeur);
void m_texte_duree(char *sortie, size_t n, int64_t ms);	/* « 3:41 », « 1 h 02 » */

/* ---- lien.c : le démon de lecture ---- */

enum m_etat { E_ARRET, E_CHARGEMENT, E_LECTURE, E_PAUSE };
struct m_lecture {
	bool joint;			/* un démon répond */
	enum m_etat etat;
	int rang, n;			/* place dans la file, longueur */
	int64_t morceau;		/* 0 : hors bibliothèque */
	int64_t pos, a, duree;		/* position (ms) à l'instant a (CLOCK_MONOTONIC, ms) */
	bool alea;
	int repetition;			/* 0 non, 1 tout, 2 un */
	int vitesse, volume;
	int64_t version_file;
	/* le morceau courant, lu dans la base */
	char titre[256], artiste[256], album[256], pochette[1024];
	int64_t album_id;
	char erreur[200];
};
extern struct m_lecture m_lec;

void m_lien_init(void);			/* se joint au démon s'il tourne ; ne le lance pas */
bool m_commande(const char *format, ...) __attribute__((format(printf, 1, 2)));	/* lance le démon au besoin */
int64_t m_position(void);		/* calculée de pos et a : pas de tic */
bool m_joue(void);
bool m_a_un_morceau(void);
void m_lien_ligne(const char *ligne);	/* une ligne du démon (exposée pour les tests) */
void m_lec_fiche(void);			/* relit titre, artiste… du morceau courant */

/* ---- appui.c : l'appui long sur précédent et suivant ---- */

enum { APPUI_RIEN, APPUI_COURT, APPUI_LACHE };
struct m_appui {
	int sens;		/* -1 précédent, +1 suivant, 0 aucun */
	int64_t debut;
	int vitesse;		/* celle envoyée au démon (1 : aucune) */
};
/* À l'appui ; rend dans combien de ms rappeler appui_temps. */
int m_appui_debut(struct m_appui *a, int sens, int64_t maintenant);
/* Rend la vitesse à envoyer (0 : rien de neuf) et, dans *suite, le prochain délai (-1 : plus rien). */
int m_appui_temps(struct m_appui *a, int64_t maintenant, int *suite);
/* À la levée : APPUI_COURT (un précédent ou suivant ordinaire), APPUI_LACHE (revenir à ×1). */
int m_appui_fin(struct m_appui *a);

/* ---- les pages ---- */

double m_page_albums(cairo_t *cr);
double m_page_artistes(cairo_t *cr);
double m_page_morceaux(cairo_t *cr);
double m_page_listes(cairo_t *cr);
double m_page_album(cairo_t *cr);
double m_page_artiste(cairo_t *cr);
double m_page_liste(cairo_t *cr);
double m_page_nouvelle_liste(cairo_t *cr);
double m_page_lecteur(cairo_t *cr);
double m_page_file(cairo_t *cr);
double m_page_recherche(cairo_t *cr);
double m_page_reglages(cairo_t *cr);

double m_pied(cairo_t *cr, int page);	/* le mini-lecteur et la barre basse */
void m_surcouche_lecteur(void);		/* la barre de progression et les temps, au GPU */
bool m_toucher_lecteur(int phase, double x, double y);
void m_appui_minuterie(void);		/* la minuterie de l'appui long est échue */
bool m_pincer_albums(int phase, double rapport);
void m_tics(void);			/* arme ou coupe la minuterie d'une seconde */

/* grand écran (pages-lecture.c) : la bibliothèque à gauche, le lecteur en volet fixe à droite */
bool m_page_a_volet(int page);
bool m_deux_volets(int page);		/* écran large, page de bibliothèque, un morceau en cours */
double m_largeur_gauche(void);
void m_volet_dans_page(cairo_t *cr);	/* rendus : le volet dessiné dans la page */
extern double m_l;			/* largeur de la colonne des pages de bibliothèque (rangées comprises) */

/* pages-*.c : ce que les actions et les menus font */
void m_action_biblio(int action, int arg);
bool m_tenir_biblio(int action, int arg);
void m_action_lecture(int action, int arg);
bool m_tenir_lecture(int action, int arg);
void m_action_autres(int action, int arg);
void m_taper(const char *t);

/* le menu « … » d'une ligne tenue (musique.c) */
#define M_MENU_LIGNES 12
struct m_menu {
	bool ouvert;
	const char *lignes[M_MENU_LIGNES];
	int quoi[M_MENU_LIGNES];
	int n;
	char origine[64];		/* pour le démon : « morceaux:12 », « album:3 » */
	char pour_liste[1100];		/* pour une liste : « chemin:… », « album:3 » */
	char chemin[1024];		/* le fichier, pour les favoris ; vide pour un album */
	int64_t liste;			/* liste d'où vient la ligne (retirer), 0 sinon */
	int rang;
};
extern struct m_menu m_menu;
void m_menu_ouvrir_morceau(const char *origine, const char *chemin, int64_t liste, int rang);
void m_menu_ouvrir_file(int rang);
void m_menu_ouvrir_album(int64_t album);
void m_menu_choisir(int i);
void m_menu_fermer(void);
void m_menu_dessiner(cairo_t *cr);

/* une liste neuve ; `a_ajouter` (origine pour une liste, ou NULL) la remplit à sa création */
void m_nouvelle_liste(const char *a_ajouter);
extern char m_a_ajouter[1100];
extern int m_retour;			/* la page d'où l'on est venu à la nouvelle liste */

/* petits dessins communs aux pages (pages-biblio.c) */
double m_entete_brut(cairo_t *cr, const char *petit, const char *titre);
double m_chapeau(cairo_t *cr, double y, const char *texte);
void m_pochette(cairo_t *cr, const char *chemin, const char *nom, double x, double y, double cote);
void m_rang_morceau(cairo_t *cr, const struct m_morceau *m, bool courant, bool avec_piste);
void m_vignette_prete(const char *chemin);

/* musique.c */
extern bool m_rendu;			/* dessin vers un PNG : ni démon, ni minuterie */
extern char m_saisie[128];		/* le champ en cours (recherche, nom de liste) */
extern int m_champ;			/* A_RECH_CHAMP, A_NOM_CHAMP ou 0 */
void m_init(void);
void m_aller(int page);			/* vers une page, dans le bon sens */
void m_ouvrir_fichiers(int n, char **chemins);	/* ztmusique FICHIER… (Fichiers, xdg-open) */
void m_balayer(void);			/* lance zmusiqued --balayage, suit sa sortie */
extern bool m_balayage_en_cours;
extern const struct zmc_app m_appli;

/* exemple.c : une bibliothèque et une lecture inventées, pour les rendus */
void m_exemple(void);

#endif
