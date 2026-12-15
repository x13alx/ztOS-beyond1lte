// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : l'état de l'interface, sans dessin. Pages et onglets à butée,
// historique de chaque onglet de dossier, sélection qui tient d'un dossier à
// l'autre, les deux jeux de cercles et ce qui y est éteint, le menu « … »,
// le geste caché de la racine. Ni cairo ni cœur : tout se teste à part.
// Étude : docs/etudes/etude-06-fichiers.md, §§ 3.2, 3.3, 3.9 ; questions
// 4, 12, 14, 15 (recommandations prises).
#ifndef ZF_ETAT_H
#define ZF_ETAT_H

#include <stdbool.h>
#include <stdint.h>

#include "zf-chemin.h"

/* Les pages, dans l'ordre des onglets. RACINE n'existe qu'après l'invite. */
enum zf_page { ZF_FAVORIS, ZF_RECENTS, ZF_EXPLORER, ZF_RECHERCHE, ZF_RACINE, ZF_N_PAGES };

#define ZF_ONGLETS_VUS 4	/* la bande montre quatre onglets au plus */
#define ZF_HISTOIRE 64		/* dossiers gardés pour « retour », par onglet */

/* Ce que fait un cercle. Les noms des dessins sont ceux de zc-cercles.h. */
enum zf_cercle {
	ZF_C_AFFICHAGE, ZF_C_SELECTION, ZF_C_NOUVEAU_DOSSIER, ZF_C_CHERCHER,
	ZF_C_RENOMMER, ZF_C_DEPLACER, ZF_C_DUPLIQUER, ZF_C_SUPPRIMER,
	ZF_C_PLUS,	/* « … » */
};
#define ZF_N_CERCLES 5

struct zf_cercle_vu {
	enum zf_cercle quoi;
	bool eteint;
};

/* Les lignes du menu « … ». */
enum zf_menu {
	ZF_M_TRIER, ZF_M_CACHES, ZF_M_PROPRIETES_DOSSIER, ZF_M_CORBEILLE,
	ZF_M_COPIER_VERS, ZF_M_OUVRIR_AVEC, ZF_M_FAVORI, ZF_M_TOUT_SELECTIONNER, ZF_M_PROPRIETES,
};
#define ZF_MENU_MAX 6

struct zf_coche {
	char *chemin;
	int64_t taille;	/* 0 pour un dossier */
	bool dossier;
};

/* Un onglet de dossier (explorer, racine) : le dossier affiché et d'où l'on vient. */
struct zf_onglet_dossier {
	char chemin[ZF_CHEMIN_MAX];
	char *histoire[ZF_HISTOIRE];
	int n_histoire;
};

/* Geste de la racine : ce que l'interface doit faire de l'échéance unique. */
enum zf_geste { ZF_G_RIEN, ZF_G_ARMER, ZF_G_COUPER, ZF_G_INVITE };
#define ZF_GESTE_MS 5000	/* doigt maintenu 5 s */
#define ZF_GESTE_BORD 40.0	/* à 40 points du bord gauche ou moins */

struct zf_vue {
	enum zf_page page;
	bool racine;			/* l'onglet racine existe (en mémoire seulement) */
	bool tuiles;			/* affichage : liste ou tuiles */
	bool selection;			/* jeu de cercles « sélection » */
	struct zf_coche *coches;
	int n_coches, cap_coches;
	struct zf_onglet_dossier explorer, systeme;
	bool geste_arme, invite;
};

void zf_etat_init(struct zf_vue *e, const char *depart);	/* depart : explorer, ou NULL : HOME */
void zf_etat_libere(struct zf_vue *e);

/* ---- onglets ---- */
int zf_pages_ouvertes(const struct zf_vue *e);		/* 4, ou 5 avec la racine */
/* Les onglets montrés, de gauche à droite (quatre au plus : avec la racine
 * active, « favoris » sort à gauche). Rend leur nombre. */
int zf_onglets_vus(const struct zf_vue *e, enum zf_page vus[ZF_ONGLETS_VUS]);
/* La page voisine (sens -1 : à gauche, +1 : à droite), ou -1 à la butée :
 * les onglets ne tournent pas en rond. */
int zf_page_voisine(const struct zf_vue *e, int sens);
/* Change de page ; faux si elle n'existe pas. La sélection reste. */
bool zf_va_page(struct zf_vue *e, enum zf_page p);

/* ---- dossiers ---- */
/* L'onglet de dossier de la page active, ou NULL (favoris, récents, recherche). */
struct zf_onglet_dossier *zf_onglet(struct zf_vue *e);
const char *zf_dossier_affiche(const struct zf_vue *e);	/* ou NULL */
/* Ouvre un dossier dans l'onglet de dossier actif ; depuis favoris, récents
 * ou recherche, c'est l'explorateur qui l'ouvre (et devient actif). Dans
 * l'onglet racine, seul ce qui est sous « / » ; ailleurs, tout dossier. */
void zf_ouvre_dossier(struct zf_vue *e, const char *chemin);
/* Remonte au dossier parent dans l'onglet actif (histoire gardée). Faux à « / ». */
bool zf_monte(struct zf_vue *e);
/* Un renommage ou un déplacement fait dans l'appli : les dossiers affichés,
 * leur histoire et la sélection suivent. */
void zf_etat_deplace(struct zf_vue *e, const char *ancien, const char *nouveau);

/* « Retour » : sort de l'invite, puis de la sélection, puis revient au dossier
 * précédent de l'onglet, puis à l'explorateur. Faux : rien à faire ici, le
 * shell ferme l'appli. */
bool zf_retour(struct zf_vue *e);

/* ---- sélection ---- */
bool zf_coche(const struct zf_vue *e, const char *chemin);
/* Coche ou décoche ; entre en sélection au premier coché, en sort au dernier
 * décoché. */
void zf_coche_bascule(struct zf_vue *e, const char *chemin, int64_t taille, bool dossier);
void zf_coche_ajoute(struct zf_vue *e, const char *chemin, int64_t taille, bool dossier);
void zf_selection_entre(struct zf_vue *e);	/* le cercle « sélection » : rien de coché encore */
void zf_selection_sort(struct zf_vue *e);	/* tout décoché */
int64_t zf_coches_octets(const struct zf_vue *e);	/* fichiers seulement */
/* Retire de la sélection ce qui n'existe plus (après une opération). */
void zf_coches_verifie(struct zf_vue *e);

/* ---- droits ---- */
/* Peut-on écrire dans ce dossier ? Jamais sous /dev, /proc, /sys. */
bool zf_inscriptible(const char *dossier);
/* Ce qui est supprimé ici va-t-il à la corbeille ? Jamais dans l'onglet racine. */
bool zf_va_a_la_corbeille(const struct zf_vue *e, const char *chemin);

/* ---- cercles et menu ---- */
/* Les cinq cercles de la page active (cinq places partout, Q14). */
void zf_cercles(const struct zf_vue *e, struct zf_cercle_vu sortie[ZF_N_CERCLES]);
/* Les lignes du menu « … » ; rend leur nombre. */
int zf_menu(const struct zf_vue *e, enum zf_menu sortie[ZF_MENU_MAX]);

/* ---- geste de la racine (§ 3.9) ----
 * L'interface appelle zf_geste_tire tant que le doigt tire au-delà du dernier
 * onglet (x : position du doigt depuis le bord gauche, en points), et
 * zf_geste_leve au lever. ZF_G_ARMER : armer l'échéance unique de
 * ZF_GESTE_MS ; ZF_G_COUPER : la couper. Quand l'échéance tombe :
 * zf_geste_echeance, qui rend ZF_G_INVITE si l'invite s'ouvre. */
enum zf_geste zf_geste_tire(struct zf_vue *e, double x);
enum zf_geste zf_geste_leve(struct zf_vue *e);
enum zf_geste zf_geste_echeance(struct zf_vue *e);
/* Réponse à l'invite « accéder aux fichiers système ? ». Oui : l'onglet
 * racine s'ouvre sur « / » et devient actif. */
void zf_invite_repond(struct zf_vue *e, bool oui);

#endif
