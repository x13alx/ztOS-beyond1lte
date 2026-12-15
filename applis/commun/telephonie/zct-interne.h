// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct, partie interne : la structure de la connexion et les petits outils
 * que les fichiers de la bibliothèque se partagent. Pas pour les applis.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef ZCT_INTERNE_H
#define ZCT_INTERNE_H

#include "zct.h"

struct zct {
	sqlite3 *db;
	bool lecture_seule;
	char dossier[400];
	char base[440];
	char depot_appels[300], depot_sms[300], ancien[400];
	char indicatif[8];
	long maintenant;		/* 0 : time(NULL) */
	char erreur[240];
	int ino;			/* inotify, -1 */
	int wd_base, wd_appels, wd_sms;

};

/* zct-base.c */
int zct__echec(zct *t, const char *ou);
int zct__exec(zct *t, const char *sql);
int zct__debut(zct *t);			/* BEGIN IMMEDIATE ; ZCT_REFUS en lecture seule */
int zct__fin(zct *t, int rc);		/* COMMIT si rc == ZCT_OK, sinon ROLLBACK ; rend rc */
int zct__entier(zct *t, const char *sql, int64_t *v);
sqlite3_stmt *zct__prep(zct *t, const char *sql);
/* step jusqu'au bout ; finalise ; ZCT_OK ou ZCT_ERREUR */
int zct__faire(zct *t, sqlite3_stmt *s);
#define ZCT__TXT(s, i, v) sqlite3_bind_text((s), (i), (v), -1, SQLITE_TRANSIENT)
void zct__copie(char *out, size_t n, const char *in);
void zct__colonne(char *out, size_t n, sqlite3_stmt *s, int col);
void zct__uid_local(char out[24]);
void zct__jeton(char out[24]);

/* zct-contact.c : sans transaction, pour la reprise */
int zct__contact_ecrire(zct *t, struct zct_contact *c);
int zct__rapide_poser(zct *t, int rang, int64_t numero_id, const char *numero);
int zct__cles_a_jour(zct *t);	/* clés refaites si la base vient d'une version d'avant */

/* zct-fichier.c : lecture d'un fichier ligne par ligne, sans limite de longueur */
struct zct__lignes {
	FILE *f;
	char *ligne;
	size_t cap;
	long fin;		/* octets lus jusqu'à la fin de la dernière ligne entière */
	uint64_t inode;
	bool reparee;		/* la dernière ligne avait un octet nul, remplacé par une espace */
};
bool zct__lignes_ouvrir(struct zct__lignes *l, const char *chemin, long depuis);
/* Rend la ligne suivante, sans sa fin de ligne ; NULL à la fin. Une dernière
 * ligne sans « \n » n'est rendue que si `entieres` est faux. */
char *zct__ligne(struct zct__lignes *l, bool entieres);
void zct__lignes_fermer(struct zct__lignes *l);
/* Découpe sur la tabulation : rend le champ, avance le curseur ("" à la fin). */
char *zct__champ(char **curseur);

/* zct-message.c */
int zct__fil(zct *t, const char *adresse, bool creer, int64_t *id);
int zct__message_inserer(zct *t, int64_t fil, const char *sens, const char *etat, long quand,
		const char *texte, const char *jeton);
int zct__fil_recaler(zct *t, int64_t fil);

/* zct-depot.c */
int zct__depot_lire(zct *t, const char *nom, uint64_t *inode, long *decalage, uint64_t *tete);
int zct__depot_ecrire(zct *t, const char *nom, const char *chemin, uint64_t inode, long decalage);
int zct__appel_inserer(zct *t, const char *sens, long debut, long duree, const char *numero,
		const char *fin, bool si_absent);
/* Verdict sans jeton : le plus ancien message en attente vers ce numéro, envoyé au plus 2 s après. */
int zct__verdict_ancien(zct *t, const char *numero, long quand, bool envoye);

#endif
