// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : le modèle d'un dossier. Entrées compactes, lecture par
// getdents64 (dans le fil appelant, ou par lots sur un fil de lecture),
// tri, fichiers cachés, surveillance par un seul inotify.
// Aucune dépendance au cœur ni à cairo : tout se teste sans écran.
#ifndef ZF_DOSSIER_H
#define ZF_DOSSIER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum zf_etat {
	ZF_CHARGEMENT,	/* la lecture est en cours */
	ZF_PRET,
	ZF_VIDE,	/* lu, rien à montrer (rendu par zf_dossier_etat seulement) */
	ZF_ILLISIBLE,	/* EACCES */
	ZF_ABSENT,	/* ENOENT, ENOTDIR, ou disparu pendant qu'on le montrait */
	ZF_ERREUR,	/* autre erreur de lecture */
};

enum zf_genre { ZF_FICHIER, ZF_DOSSIER, ZF_AUTRE /* tube, prise, périphérique */ };

enum {
	ZF_D_CACHE = 1,		/* le nom commence par un point */
	ZF_D_LIEN = 2,		/* lien symbolique ; le genre est celui de sa cible */
	ZF_D_LIEN_MORT = 4,	/* lien dont la cible n'existe pas */
};

enum zf_tri { ZF_TRI_NOM, ZF_TRI_DATE, ZF_TRI_TAILLE, ZF_TRI_TYPE };

/* 32 octets, plus le nom et sa clé de tri dans le bloc de chaînes du dossier. */
struct zf_entree {
	uint32_t nom;		/* décalage du nom dans le bloc de chaînes */
	uint16_t nom_len;
	uint8_t genre;		/* enum zf_genre */
	uint8_t drapeaux;	/* ZF_D_* */
	int32_t n_elements;	/* dossier : nombre d'éléments ; -1 : pas compté */
	uint32_t cle;		/* décalage de la clé de tri (zc_cle_nom), juste après le nom */
	int64_t taille;
	int64_t modifie;	/* secondes Unix */
};

/* Un paquet d'entrées avec leurs noms : le stock d'un dossier, ou un lot
 * que le fil de lecture livre. */
struct zf_lot {
	struct zf_entree *e;
	int n, cap;
	char *noms;
	size_t noms_len, noms_cap;
};

struct zf_dossier {
	char *chemin;		/* absolu ; NULL tant que rien n'est demandé */
	enum zf_etat etat;	/* jamais ZF_VIDE : voir zf_dossier_etat */
	int erreur;		/* errno de la lecture, pour ZF_ERREUR */
	struct zf_lot tout;	/* toutes les entrées, cachées comprises */
	uint32_t *ordre;	/* indices dans tout.e des entrées montrées, triées */
	int n_montrees, ordre_cap;
	/* réglages : valables pour toute l'appli, pas par dossier */
	enum zf_tri tri;
	bool decroissant;
	bool dossiers_dabord;
	bool montre_caches;
	/* change chaque fois qu'une ligne serait dessinée autrement */
	uint64_t revision;
	/* date du dossier à la dernière lecture : au retour au premier plan, on
	 * ne relit que si elle a bougé */
	int64_t date_s, date_ns;
};

/* ---- le dossier ---- */
void zf_dossier_init(struct zf_dossier *d);	/* nom, croissant, dossiers d'abord, sans cachés */
void zf_dossier_libere(struct zf_dossier *d);
/* Lit le dossier dans le fil appelant (petits usages, tests). Rend l'état. */
enum zf_etat zf_dossier_lis(struct zf_dossier *d, const char *chemin);
/* L'état à montrer : ZF_VIDE quand le dossier est lu et que rien n'est montré. */
enum zf_etat zf_dossier_etat(const struct zf_dossier *d);
/* Refait l'ordre après un changement de tri ou de réglage des cachés. */
void zf_dossier_trie(struct zf_dossier *d);
/* La ligne `rang` de la liste montrée (0 à n_montrees - 1), ou NULL. */
const struct zf_entree *zf_dossier_ligne(const struct zf_dossier *d, int rang);
const char *zf_dossier_nom(const struct zf_dossier *d, const struct zf_entree *e);
/* Le rang d'un nom dans la liste montrée, ou -1. */
int zf_dossier_rang(const struct zf_dossier *d, const char *nom);
/* Chemin complet d'une entrée ; faux s'il ne tient pas dans `taille`. */
bool zf_dossier_chemin(const struct zf_dossier *d, const struct zf_entree *e, char *sortie, size_t taille);
/* Compte les éléments du sous-dossier de la ligne `rang` (pour « 14 éléments »)
 * s'ils ne le sont pas encore ; à n'appeler que pour les lignes visibles.
 * Rend le nombre, ou -1 si le sous-dossier ne se lit pas. */
int zf_dossier_compte(struct zf_dossier *d, int rang);
/* Vrai si la date du dossier a changé depuis la dernière lecture (ou s'il a
 * disparu) : il faut relire. */
bool zf_dossier_a_change(const struct zf_dossier *d);

/* Compte les entrées d'un dossier, sans « . » ni « .. », cachées ou non. */
int zf_compte_elements(const char *chemin, bool avec_caches);

/* ---- le fil de lecture ---- */
/* Un fil permanent, qui dort tant qu'on ne lui demande rien. Il lit et livre
 * par lots (le premier dès 200 entrées ou 50 ms) ; il prévient par un
 * descripteur à donner à zmc_watch_fd. Une nouvelle demande annule la
 * lecture en cours. */
struct zf_chargeur;
struct zf_chargeur *zf_chargeur_cree(void);
void zf_chargeur_detruit(struct zf_chargeur *c);
int zf_chargeur_fd(const struct zf_chargeur *c);
/* Vide `d`, le met en ZF_CHARGEMENT et lance la lecture de `chemin`. */
void zf_chargeur_demande(struct zf_chargeur *c, struct zf_dossier *d, const char *chemin);
/* Depuis le fil d'interface, quand le descripteur est lisible : range dans
 * `d` les lots arrivés. Vrai si `d` a changé (à redessiner). */
bool zf_chargeur_recolte(struct zf_chargeur *c, struct zf_dossier *d);

/* ---- la surveillance ---- */
/* Un seul inotify, sur le dossier montré. Posée quand l'appli est devant,
 * retirée quand elle passe en fond : aucun réveil quand rien ne bouge. */
enum zf_veille_effet {
	ZF_V_RIEN,	/* rien qui change ce qu'on montre */
	ZF_V_CHANGE,	/* le modèle a été corrigé : redessiner */
	ZF_V_RELIRE,	/* trop d'événements, ou file débordée : relire le dossier */
	ZF_V_DISPARU,	/* le dossier lui-même a été supprimé ou déplacé */
};
struct zf_veille { int fd, wd; };
bool zf_veille_init(struct zf_veille *v);	/* v->fd est à donner à zmc_watch_fd */
void zf_veille_ferme(struct zf_veille *v);
bool zf_veille_pose(struct zf_veille *v, const char *chemin);
void zf_veille_retire(struct zf_veille *v);
/* Vide le descripteur et corrige `d` entrée par entrée, sans relire le
 * dossier ; une rafale ne donne qu'un seul tri et un seul redessin.
 * Tant que `d` est en ZF_CHARGEMENT rien n'est corrigé : la réponse est
 * ZF_V_RELIRE, à honorer une fois la lecture finie. */
enum zf_veille_effet zf_veille_traite(struct zf_veille *v, struct zf_dossier *d);

#endif
