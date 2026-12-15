// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : l'ouverture d'une base SQLite (voir zc-base.h ;
 * étude des applis, synthèse § 2.2). Emplacement, droits, WAL, version du
 * schéma et migrations, base plus récente ouverte en lecture seule,
 * changements faits par un autre programme.
 * Ni le cœur ni cairo : un démon s'y lie.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include "zc-base.h"
#include "zc-util.h"

#define ATTENTE_MS 2000

int zc_base_faire(sqlite3 *db, const char *sql)
{
	if (!db || !sql)
		return SQLITE_MISUSE;
	return sqlite3_exec(db, sql, NULL, NULL, NULL);
}

int zc_base_entier(sqlite3 *db, const char *sql, int64_t *valeur)
{
	if (!db || !sql)
		return SQLITE_MISUSE;
	sqlite3_stmt *st;
	int r = sqlite3_prepare_v2(db, sql, -1, &st, NULL);
	if (r != SQLITE_OK)
		return r;
	r = sqlite3_step(st);
	if (r == SQLITE_ROW) {
		if (valeur)
			*valeur = sqlite3_column_int64(st, 0);
		r = SQLITE_OK;
	} else if (r == SQLITE_DONE) {
		r = SQLITE_NOTFOUND;    /* aucune ligne : la valeur n'est pas touchée */
	}
	sqlite3_finalize(st);
	return r;
}

/* « PRAGMA journal_mode = WAL » ne passe pas par le busy_timeout : quand
 * plusieurs programmes ouvrent ensemble une base neuve, il rend SQLITE_BUSY
 * sur-le-champ (relevé du shell 21 : 56 ouvertures ratées sur 800). Il est
 * donc repris toutes les 10 ms, ATTENTE_MS au plus. */
static int passer_en_wal(sqlite3 *db)
{
	int r = SQLITE_BUSY;
	for (int essai = 0; essai <= ATTENTE_MS / 10; essai++) {
		r = zc_base_faire(db, "PRAGMA journal_mode = WAL");
		if ((r & 0xff) != SQLITE_BUSY && (r & 0xff) != SQLITE_LOCKED)
			return r;
		usleep(10 * 1000);
	}
	return r;
}

static int pragma_entier(sqlite3 *db, const char *nom, int64_t valeur)
{
	char sql[96];
	snprintf(sql, sizeof(sql), "PRAGMA %s = %lld", nom, (long long)valeur);
	return zc_base_faire(db, sql);
}

/* Vrai si le fichier est une base vierge (créée à l'instant ou vide) */
static bool vierge(sqlite3 *db)
{
	int64_t n = 0;
	return zc_base_entier(db, "SELECT count(*) FROM sqlite_schema", &n) == SQLITE_OK && n == 0;
}

/* Sous le verrou d'écriture (BEGIN IMMEDIATE), pour que deux programmes qui
 * ouvrent la même base neuve en même temps ne se trompent pas : la base est
 * à nous (application_id), ou neuve et alors marquée à nous ; puis les pas
 * de migration, chacun dans sa transaction avec user_version. Le second
 * programme relit tout une fois le verrou obtenu. */
static bool marquer_et_migrer(const struct zc_base *b, sqlite3 *db, const char *chemin)
{
	for (;;) {
		if (zc_base_faire(db, "BEGIN IMMEDIATE") != SQLITE_OK)
			return false;
		int64_t id = 0, v = -1;
		if (zc_base_entier(db, "PRAGMA application_id", &id) != SQLITE_OK ||
		    zc_base_entier(db, "PRAGMA user_version", &v) != SQLITE_OK || v < 0) {
			zc_base_faire(db, "ROLLBACK");
			return false;
		}
		if (id != b->application_id &&
		    (id != 0 || v != 0 || !vierge(db) ||
		     pragma_entier(db, "application_id", b->application_id) != SQLITE_OK)) {
			zc_base_faire(db, "ROLLBACK");
			fprintf(stderr, "zc_base %s : application_id %lld, attendu %d : base laissée intacte\n",
				chemin, (long long)id, b->application_id);
			return false;
		}
		if (v >= b->n_etapes)
			return zc_base_faire(db, "COMMIT") == SQLITE_OK;
		int r = SQLITE_ERROR;
		if (!b->etapes || !b->etapes[v] || (r = b->etapes[v](db)) != SQLITE_OK ||
		    (r = pragma_entier(db, "user_version", v + 1)) != SQLITE_OK ||
		    (r = zc_base_faire(db, "COMMIT")) != SQLITE_OK) {
			zc_base_faire(db, "ROLLBACK");
			fprintf(stderr, "zc_base %s : migration %lld -> %lld refusée (code %d)\n", chemin,
				(long long)v, (long long)v + 1, r);
			return false;
		}
	}
}

enum zc_base_etat zc_base_ouvrir_chemin(const struct zc_base *b, const char *chemin, sqlite3 **db)
{
	if (!db)
		return ZC_BASE_ECHEC;
	*db = NULL;
	if (!b || !chemin || b->n_etapes < 0 || (b->n_etapes > 0 && !b->etapes))
		return ZC_BASE_ECHEC;

	/* le fichier naît en 0600 : umask le temps de l'ouverture (rien d'autre
	 * ne crée de fichier pendant ces quelques lignes dans nos applis) */
	mode_t ancien = umask(077);
	sqlite3 *d = NULL;
	int r = sqlite3_open_v2(chemin, &d, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, NULL);
	umask(ancien);
	if (r != SQLITE_OK) {
		sqlite3_close(d);
		return ZC_BASE_ECHEC;
	}
	sqlite3_busy_timeout(d, ATTENTE_MS);
	sqlite3_extended_result_codes(d, 1);

	/* une base d'une autre application : on ne la touche pas (une base à
	 * l'id nul est jugée sous le verrou, plus bas : elle est peut-être neuve) */
	int64_t id = 0, version = 0;
	if (zc_base_entier(d, "PRAGMA application_id", &id) != SQLITE_OK ||
	    zc_base_entier(d, "PRAGMA user_version", &version) != SQLITE_OK) {
		sqlite3_close(d);
		return ZC_BASE_ECHEC;
	}
	if (id != b->application_id && id != 0) {
		fprintf(stderr, "zc_base %s : application_id %lld, attendu %d : base laissée intacte\n",
			chemin, (long long)id, b->application_id);
		sqlite3_close(d);
		return ZC_BASE_ECHEC;
	}

	/* plus récente que ce programme : lecture seule, jamais d'écriture */
	if (version > b->n_etapes) {
		sqlite3_close(d);
		d = NULL;
		if (sqlite3_open_v2(chemin, &d, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, NULL) != SQLITE_OK) {
			sqlite3_close(d);
			return ZC_BASE_ECHEC;
		}
		sqlite3_busy_timeout(d, ATTENTE_MS);
		zc_base_faire(d, "PRAGMA foreign_keys = ON");
		fprintf(stderr, "zc_base %s : version %lld, ce programme connaît %d : lecture seule\n",
			chemin, (long long)version, b->n_etapes);
		*db = d;
		return ZC_BASE_PLUS_RECENTE;
	}

	if (passer_en_wal(d) != SQLITE_OK ||
	    zc_base_faire(d, b->durable ? "PRAGMA synchronous = FULL" : "PRAGMA synchronous = NORMAL") != SQLITE_OK ||
	    zc_base_faire(d, "PRAGMA foreign_keys = ON") != SQLITE_OK ||
	    !marquer_et_migrer(b, d, chemin)) {
		sqlite3_close(d);
		return ZC_BASE_ECHEC;
	}
	/* le -wal et le -shm suivent les droits de la base (SQLite le fait), et
	 * une base qui existait avant garde sa place : on resserre les droits */
	chmod(chemin, 0600);
	zc_base_a_change(d);            /* le point de départ de data_version */
	*db = d;
	return ZC_BASE_OK;
}

enum zc_base_etat zc_base_ouvrir(const struct zc_base *b, sqlite3 **db)
{
	char nom[NAME_MAX + 1], chemin[PATH_MAX];
	if (db)
		*db = NULL;
	if (!b || !b->nom || !b->nom[0] || strchr(b->nom, '/') ||
	    snprintf(nom, sizeof(nom), "%s.db", b->nom) >= (int)sizeof(nom) ||
	    !zc_chemin_donnees(chemin, sizeof(chemin), b->appli, nom))
		return ZC_BASE_ECHEC;
	return zc_base_ouvrir_chemin(b, chemin, db);
}

static void oublier(sqlite3 *db);

void zc_base_fermer(sqlite3 *db)
{
	if (!db)
		return;
	oublier(db);                    /* une prochaine connexion peut avoir la même adresse */
	if (!sqlite3_db_readonly(db, "main"))
		sqlite3_wal_checkpoint_v2(db, NULL, SQLITE_CHECKPOINT_TRUNCATE, NULL, NULL);
	sqlite3_close_v2(db);
}

/* data_version change quand une AUTRE connexion a écrit ; on garde la
 * dernière valeur vue par connexion (quelques bases par programme au plus) */
#define SUIVIES 16
static struct { sqlite3 *db; int64_t vu; } suivies[SUIVIES];

static void oublier(sqlite3 *db)
{
	for (int i = 0; i < SUIVIES; i++)
		if (suivies[i].db == db)
			suivies[i].db = NULL;
}

bool zc_base_a_change(sqlite3 *db)
{
	int64_t v = 0;
	if (!db || zc_base_entier(db, "PRAGMA data_version", &v) != SQLITE_OK)
		return false;
	int libre = -1;
	for (int i = 0; i < SUIVIES; i++) {
		if (suivies[i].db == db) {
			bool change = suivies[i].vu != v;
			suivies[i].vu = v;
			return change;
		}
		if (!suivies[i].db && libre < 0)
			libre = i;
	}
	if (libre >= 0) {
		suivies[libre].db = db;
		suivies[libre].vu = v;
	}
	return false;                   /* premier appel : le point de départ */
}

int zc_base_surveiller(const struct zc_base *b)
{
	char dossier[PATH_MAX];
	if (!b || !zc_chemin_donnees(dossier, sizeof(dossier), b->appli, NULL))
		return -1;
	int fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (fd < 0)
		return -1;
	/* le WAL reçoit chaque écriture ; IN_CLOSE_WRITE et IN_MOVED_TO pour la
	 * base elle-même (point de contrôle, remplacement) */
	if (inotify_add_watch(fd, dossier, IN_MODIFY | IN_CLOSE_WRITE | IN_MOVED_TO | IN_CREATE) < 0) {
		close(fd);
		return -1;
	}
	return fd;
}
