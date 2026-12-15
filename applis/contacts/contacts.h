// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/contacts : Contacts (ztcontacts), ce que les fichiers de
 * l'appli, main.c et les tests partagent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef CONTACTS_H
#define CONTACTS_H

#include "zc.h"
#include "telephonie/zct.h"
#include "telephonie/photo-contact.h"

enum { P_LISTE, P_FICHE, P_MODIF, P_RECHERCHE, P_GOOGLE };

enum {
	ACT_OUVRIR = 1,		/* arg : rang dans la liste affichée */
	ACT_NOUVEAU, ACT_CHERCHER, ACT_GOOGLE, ACT_SAUTER, ACT_LETTRE,
	ACT_MENU, ACT_MENU_FERMER,
	/* fiche */
	ACT_APPELER,		/* arg : rang du numéro */
	ACT_SMS, ACT_COURRIEL, ACT_RAPIDE, ACT_FAVORI, ACT_MODIFIER, ACT_SUPPRIMER,
	ACT_EXPORTER, ACT_PLUS, ACT_MENU_FICHE, ACT_MENU_FICHE_FERMER,
	ACT_ABIMEE_VUE,
	ACT_TRANCHE,		/* tablette : tranche précédente (-1) ou suivante (1) de la liste */
	/* modification */
	ACT_CHAMP,		/* arg : CH_… ou CH_NUMERO + rang */
	ACT_TYPE,		/* arg : rang du numéro dont on change le type */
	ACT_AJOUTER_NUMERO, ACT_RETIRER_NUMERO, ACT_FAVORI_MODIF, ACT_PHOTO,
	ACT_ENREGISTRER, ACT_ANNULER,
	/* recherche, Google */
	ACT_REQUETE, ACT_SYNCHRO, ACT_CONNEXION, ACT_DECONNEXION,
};

/* Les cases de la modification. Les numéros suivent CH_NUMERO. */
enum { CH_PRENOM, CH_NOM, CH_SURNOM, CH_SOCIETE, CH_COURRIEL, CH_ADRESSE, CH_NOTE, CH_NUMERO };
#define MAX_NUMEROS 8

struct contacts {
	zct *t;
	/* la liste : favoris en tête, puis une lettre par groupe */
	struct zct_ligne *lignes;
	int n_lignes, cap_lignes;
	int *rangs;		/* rangée de la liste -> ligne (>= 0) ou tête (-1 - lettre, -1000 : favoris) */
	int n_rangs;
	uint64_t revision;
	int menu_pour;		/* ligne dont le menu est ouvert, -1 */
	/* la fiche ouverte */
	struct zct_contact fiche;
	int fiche_depuis;
	bool confirmer;		/* « supprimer » touché une fois */
	bool menu_fiche;	/* le menu « … » de la fiche est ouvert */
	char note[160];		/* une phrase sous la fiche (export fait…) */
	/* la modification */
	struct zct_contact brouillon;
	char numeros[MAX_NUMEROS][48];
	char types[MAX_NUMEROS][12];
	int64_t ids[MAX_NUMEROS];	/* identifiant en base de chaque numéro, 0 : neuf */
	int n_numeros;
	char courriel[160], adresse[320];
	int focus;		/* case qui a le clavier, -1 */
	char erreur[120];
	/* la recherche */
	char requete[64];
	struct zct_ligne *trouves;
	int n_trouves;
	bool rendu;		/* dessin dans un PNG : pas de lancement */
};

extern struct contacts ct;
extern const struct zmc_app contacts_appli;

/* Ouvre la base (chemin par défaut, ou `dossier` pour les tests) et lit la liste. */
bool contacts_init(const char *dossier);
bool contacts_large(void);		/* deux volets (tablette) : d'après zc_colonnes */
void contacts_suivre(void);		/* inotify sur la base et sur l'état de Google */
void contacts_recharger(void);		/* relit la liste */
bool contacts_ouvrir_fiche(int64_t id, int depuis);
void contacts_activer(int action, int arg);
void contacts_taper(const char *typed);
void contacts_nouveau(const char *numero);	/* --add NUMÉRO */

/* edition.c */
void edition_commencer(const struct zct_contact *depuis, const char *numero);
double edition_dessiner(cairo_t *cr);
void edition_activer(int action, int arg);
void edition_taper(const char *typed);
bool edition_enregistrer(void);
const char *contacts_type_affiche(const char *type);	/* « mobile », « domicile »… */

#endif
