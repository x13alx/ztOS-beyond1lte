// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : l'ouverture d'une base SQLite, la même pour toutes
 * (etude-06-applis-synthese.md, section 2.2).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Emplacement : ~/.local/share/ztos/<appli>/<nom>.db (dossier 0700, fichier
 * 0600). À l'ouverture : WAL, foreign_keys, busy_timeout 2000 ms. Version du
 * schéma dans PRAGMA user_version. Un seul écrivain par table.
 *
 * Cette pièce ne dépend ni du cœur ni de cairo : un démon peut s'y lier.
 * SQLite du banc natif : 3.46 ; ne rien exiger de plus récent.
 */
#ifndef ZC_BASE_H
#define ZC_BASE_H

#include <stdbool.h>
#include <stdint.h>
#include <sqlite3.h>

/* Un pas de migration : de la version i à i + 1. Il tourne dans une
 * transaction ouverte par la pièce, qui écrit user_version elle-même.
 * Rend SQLITE_OK, ou un code d'erreur : tout le pas est alors annulé. */
typedef int (*zc_migration)(sqlite3 *db);

struct zc_base {
	const char *appli;		/* dossier : ~/.local/share/ztos/<appli>/ */
	const char *nom;		/* fichier : <nom>.db */
	int32_t application_id;		/* propre à chaque base ; refus si la base en porte un autre */
	bool durable;			/* synchronous=FULL (téléphonie, alarmes) ; sinon NORMAL */
	const zc_migration *etapes;	/* etapes[i] mène de la version i à i + 1 */
	int n_etapes;			/* la version que ce programme connaît */
};

enum zc_base_etat {
	ZC_BASE_OK,		/* ouverte en écriture, à la version n_etapes */
	ZC_BASE_PLUS_RECENTE,	/* écrite par un programme plus récent : ouverte en LECTURE SEULE */
	ZC_BASE_ECHEC,		/* rien d'ouvert (dossier, fichier, autre application_id, migration) */
};

/* Ouvre, crée ou migre. *db reçoit la connexion (NULL si ZC_BASE_ECHEC). */
enum zc_base_etat zc_base_ouvrir(const struct zc_base *b, sqlite3 **db);
/* Le même sur un chemin donné (bancs, base d'essai). */
enum zc_base_etat zc_base_ouvrir_chemin(const struct zc_base *b, const char *chemin, sqlite3 **db);
/* Point de contrôle du WAL puis fermeture. */
void zc_base_fermer(sqlite3 *db);

/* Se prévenir entre programmes : vrai si un AUTRE programme a écrit dans la
 * base depuis le dernier appel sur cette connexion (PRAGMA data_version).
 * À appeler quand l'appli revient devant, ou depuis zc_base_surveiller. */
bool zc_base_a_change(sqlite3 *db);
/* Un descripteur inotify sur le dossier de la base, à donner à zmc_watch_fd
 * (ou à poll dans un démon) ; à sa lecture, vider le descripteur puis appeler
 * zc_base_a_change. -1 : impossible. À fermer par close(). */
int zc_base_surveiller(const struct zc_base *b);

/* Petites aides : une requête sans résultat ; un entier ; rendent SQLITE_OK. */
int zc_base_faire(sqlite3 *db, const char *sql);
int zc_base_entier(sqlite3 *db, const char *sql, int64_t *valeur);

#endif
