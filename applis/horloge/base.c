// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : la base de l'appli, horloge.db (villes de l'horloge
 * mondiale, chronomètre et ses tours ; etude-06-horloge.md 3.4).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * ~/.local/share/ztos/zthorloge/horloge.db, dossier 0700, fichier 0600, WAL.
 * L'appli en est le seul écrivain. Ouverte le temps d'une lecture ou d'une
 * écriture, puis refermée. Ouverture par la pièce commune zc-base (shell 6).
 */
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "horloge.h"

#define SCHEMA		1
#define APPLICATION_ID	0x5A48524C	/* « ZHRL » */

struct h_ville h_villes[H_MAX_VILLES];
int h_n_villes;
struct h_chrono h_chrono;

static const char schema_1[] =
	"CREATE TABLE ville ("
	" id INTEGER PRIMARY KEY,"
	" tz TEXT NOT NULL UNIQUE,"
	" nom TEXT NOT NULL,"
	" rang INTEGER NOT NULL DEFAULT 0);"
	"CREATE TABLE chrono ("
	" id INTEGER PRIMARY KEY CHECK (id = 1),"
	" etat INTEGER NOT NULL DEFAULT 0 CHECK (etat BETWEEN 0 AND 2),"
	" cumul_ms INTEGER NOT NULL DEFAULT 0,"
	" depart_boot_ms INTEGER NOT NULL DEFAULT 0,"
	" demarrage TEXT NOT NULL DEFAULT '',"
	" depart_utc_ms INTEGER NOT NULL DEFAULT 0);"
	"CREATE TABLE tour ("
	" n INTEGER PRIMARY KEY,"
	" total_ms INTEGER NOT NULL);";

static int etape_1(sqlite3 *db)
{
	return sqlite3_exec(db, schema_1, NULL, NULL, NULL);
}

static const zc_migration etapes[] = { etape_1 };

static const struct zc_base description = {
	.appli = "zthorloge", .nom = "horloge", .application_id = APPLICATION_ID,
	.durable = false,	/* villes et chronomètre : une seconde perdue n'est rien */
	.etapes = etapes, .n_etapes = SCHEMA,
};

/* La base, par la pièce commune zc-base. Écrite par un programme plus
 * récent : lue seulement, jamais écrite (NULL si `ecrire`). */
static sqlite3 *ouvre(bool ecrire)
{
	sqlite3 *db = NULL;
	enum zc_base_etat e = zc_base_ouvrir(&description, &db);

	if (e == ZC_BASE_OK || (e == ZC_BASE_PLUS_RECENTE && !ecrire))
		return db;
	zc_base_fermer(db);
	return NULL;
}

bool h_base_charge(void)
{
	sqlite3 *db;
	sqlite3_stmt *st = NULL;

	if (h_exemple)
		return true;
	db = ouvre(false);
	h_n_villes = 0;
	memset(&h_chrono, 0, sizeof(h_chrono));
	if (!db)
		return false;
	if (sqlite3_prepare_v2(db, "SELECT id, tz, nom FROM ville ORDER BY rang, id", -1, &st, NULL) == SQLITE_OK)
		while (sqlite3_step(st) == SQLITE_ROW && h_n_villes < H_MAX_VILLES) {
			struct h_ville *v = &h_villes[h_n_villes++];

			v->id = sqlite3_column_int64(st, 0);
			snprintf(v->tz, sizeof(v->tz), "%s", (const char *)sqlite3_column_text(st, 1));
			snprintf(v->nom, sizeof(v->nom), "%s", (const char *)sqlite3_column_text(st, 2));
		}
	sqlite3_finalize(st);
	if (sqlite3_prepare_v2(db, "SELECT etat, cumul_ms, depart_boot_ms, demarrage, depart_utc_ms FROM chrono",
			       -1, &st, NULL) == SQLITE_OK && sqlite3_step(st) == SQLITE_ROW) {
		h_chrono.etat = sqlite3_column_int(st, 0);
		h_chrono.cumul_ms = sqlite3_column_int64(st, 1);
		h_chrono.depart_boot_ms = sqlite3_column_int64(st, 2);
		snprintf(h_chrono.demarrage, sizeof(h_chrono.demarrage), "%s", (const char *)sqlite3_column_text(st, 3));
		h_chrono.depart_utc_ms = sqlite3_column_int64(st, 4);
	}
	sqlite3_finalize(st);
	if (sqlite3_prepare_v2(db, "SELECT total_ms FROM tour ORDER BY n", -1, &st, NULL) == SQLITE_OK)
		while (sqlite3_step(st) == SQLITE_ROW && h_chrono.n_tours < H_MAX_TOURS)
			h_chrono.tours[h_chrono.n_tours++] = sqlite3_column_int64(st, 0);
	sqlite3_finalize(st);
	zc_base_fermer(db);
	return true;
}

bool h_base_ville_ajoute(const char *tz, const char *nom)
{
	sqlite3 *db;
	sqlite3_stmt *st = NULL;
	bool bon = false;

	if (h_exemple)
		return true;
	db = ouvre(true);
	if (!db)
		return false;
	if (sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO ville (tz, nom, rang)"
			       " VALUES (?, ?, (SELECT COALESCE(MAX(rang), 0) + 1 FROM ville))", -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_text(st, 1, tz, -1, SQLITE_STATIC);
		sqlite3_bind_text(st, 2, nom, -1, SQLITE_STATIC);
		bon = sqlite3_step(st) == SQLITE_DONE;
	}
	sqlite3_finalize(st);
	zc_base_fermer(db);
	return bon;
}

bool h_base_ville_supprime(long long id)
{
	sqlite3 *db;
	sqlite3_stmt *st = NULL;
	bool bon = false;

	if (h_exemple)
		return true;
	db = ouvre(true);
	if (!db)
		return false;
	if (sqlite3_prepare_v2(db, "DELETE FROM ville WHERE id = ?", -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(st, 1, id);
		bon = sqlite3_step(st) == SQLITE_DONE;
	}
	sqlite3_finalize(st);
	zc_base_fermer(db);
	return bon;
}

bool h_base_chrono_ecrit(void)
{
	sqlite3 *db;
	sqlite3_stmt *st = NULL;
	bool bon;

	if (h_exemple)
		return true;
	db = ouvre(true);
	if (!db)
		return false;
	bon = sqlite3_exec(db, "BEGIN; DELETE FROM tour;", NULL, NULL, NULL) == SQLITE_OK;
	if (bon && sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO chrono (id, etat, cumul_ms, depart_boot_ms,"
				      " demarrage, depart_utc_ms) VALUES (1, ?, ?, ?, ?, ?)", -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_int(st, 1, h_chrono.etat);
		sqlite3_bind_int64(st, 2, h_chrono.cumul_ms);
		sqlite3_bind_int64(st, 3, h_chrono.depart_boot_ms);
		sqlite3_bind_text(st, 4, h_chrono.demarrage, -1, SQLITE_STATIC);
		sqlite3_bind_int64(st, 5, h_chrono.depart_utc_ms);
		bon = sqlite3_step(st) == SQLITE_DONE;
	} else {
		bon = false;
	}
	sqlite3_finalize(st);
	st = NULL;
	if (bon && sqlite3_prepare_v2(db, "INSERT INTO tour (n, total_ms) VALUES (?, ?)", -1, &st, NULL) == SQLITE_OK) {
		for (int i = 0; i < h_chrono.n_tours && bon; i++) {
			sqlite3_bind_int(st, 1, i + 1);
			sqlite3_bind_int64(st, 2, h_chrono.tours[i]);
			bon = sqlite3_step(st) == SQLITE_DONE;
			sqlite3_reset(st);
		}
	}
	sqlite3_finalize(st);
	sqlite3_exec(db, bon ? "COMMIT" : "ROLLBACK", NULL, NULL, NULL);
	zc_base_fermer(db);
	return bon;
}
