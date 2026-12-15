// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : ouverture de la base SQLite, schéma, réglages, chemins.
 * Les migrations suivent le contrat de la pièce commune zc-base.h (une
 * fonction par pas de version, version dans PRAGMA user_version, base plus
 * récente ouverte en lecture seule) : quand zc-base.c sera livré (shell 6),
 * gal_ouvrir lui passera ce tableau au lieu d'ouvrir lui-même.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gal.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const char schema_1[] =
	/* réglages de l'appli et repères du balayage */
	"CREATE TABLE reglage ("
	" cle TEXT PRIMARY KEY, valeur TEXT NOT NULL) WITHOUT ROWID;"
	/* un dossier balayé ; chemin en octets, relatif au dossier personnel */
	"CREATE TABLE dossier ("
	" id INTEGER PRIMARY KEY,"
	" chemin BLOB NOT NULL UNIQUE,"
	" mtime_ns INTEGER NOT NULL DEFAULT 0,"
	" genre INTEGER NOT NULL DEFAULT 0,"	/* 0 ordinaire, 1 appareil photo, 2 captures, 3 applis */
	" passe INTEGER NOT NULL);"		/* dernier balayage qui l'a vu */
	/* un média : photo, vidéo ou image animée */
	"CREATE TABLE media ("
	" id INTEGER PRIMARY KEY,"
	" dossier_id INTEGER NOT NULL REFERENCES dossier(id),"
	" nom BLOB NOT NULL,"
	" genre INTEGER NOT NULL,"		/* 1 photo, 2 vidéo, 3 image animée */
	" format TEXT NOT NULL DEFAULT '',"	/* lu dans l'en-tête, pas l'extension */
	" taille INTEGER NOT NULL,"
	" mtime_ns INTEGER NOT NULL,"
	" etat INTEGER NOT NULL DEFAULT 0,"	/* 0 à lire, 1 lu, 2 illisible */
	" version_meta INTEGER NOT NULL DEFAULT 0,"
	" date_tri INTEGER NOT NULL,"		/* secondes vécues (heure locale de la prise de vue) */
	" date_source INTEGER NOT NULL DEFAULT 0,"	/* 0 fichier, 1 EXIF, 2 conteneur, 3 nom */
	" mois INTEGER NOT NULL,"		/* AAAAMM, dérivé de date_tri */
	" largeur INTEGER, hauteur INTEGER,"
	" orientation INTEGER NOT NULL DEFAULT 1,"
	" duree_ms INTEGER,"
	" lat REAL, lon REAL,"
	" mx INTEGER, my INTEGER,"		/* Mercator sur 30 bits, pour le regroupement */
	" paire_id INTEGER REFERENCES media(id) ON DELETE SET NULL,"	/* vidéo d'une photo animée */
	" favori INTEGER NOT NULL DEFAULT 0 CHECK (favori IN (0,1)),"
	" vignettes INTEGER NOT NULL DEFAULT 0,"	/* bits : 1 = 256 présente, 2 = 512 présente */
	" vu_jour INTEGER NOT NULL DEFAULT 0,"	/* dernier jour où la 512 a servi */
	" corbeille_le INTEGER);"		/* NULL = vivant ; sinon secondes UTC */
	/* un nom par dossier parmi les vivants ; un média à la corbeille libère le sien */
	"CREATE UNIQUE INDEX media_chemin ON media (dossier_id, nom) WHERE corbeille_le IS NULL;"
	"CREATE INDEX media_chrono ON media (date_tri DESC, id DESC) WHERE corbeille_le IS NULL;"
	"CREATE INDEX media_lieu ON media (mx, my) WHERE corbeille_le IS NULL AND mx IS NOT NULL;"
	"CREATE INDEX media_a_lire ON media (date_tri DESC) WHERE etat = 0;"
	"CREATE INDEX media_corb ON media (corbeille_le) WHERE corbeille_le IS NOT NULL;"
	"CREATE INDEX media_paire ON media (paire_id) WHERE paire_id IS NOT NULL;"
	/* albums créés par l'utilisateur */
	"CREATE TABLE album ("
	" id INTEGER PRIMARY KEY,"
	" nom TEXT NOT NULL UNIQUE COLLATE NOCASE,"	/* « Vacances » et « vacances » : un seul album */
	" cree_le INTEGER NOT NULL,"
	" couverture INTEGER REFERENCES media(id) ON DELETE SET NULL,"
	" rang INTEGER NOT NULL DEFAULT 0);"
	/* appartenance : un média dans plusieurs albums, sans copie du fichier */
	"CREATE TABLE album_media ("
	" album_id INTEGER NOT NULL REFERENCES album(id) ON DELETE CASCADE,"
	" media_id INTEGER NOT NULL REFERENCES media(id) ON DELETE CASCADE,"
	" ajoute_le INTEGER NOT NULL,"
	" PRIMARY KEY (album_id, media_id)) WITHOUT ROWID;"
	"CREATE INDEX album_media_inverse ON album_media (media_id);"
	/* corbeille : d'où vient le fichier, et son nom dans la corbeille XDG */
	"CREATE TABLE corbeille ("
	" media_id INTEGER PRIMARY KEY REFERENCES media(id) ON DELETE CASCADE,"
	" chemin_origine BLOB NOT NULL,"
	" fichier BLOB NOT NULL);";

/* Un pas par version, au format de zc-base.h (zc_migration). */
static int etape_1(sqlite3 *db)
{
	return sqlite3_exec(db, schema_1, NULL, NULL, NULL);
}

static int (*const migrations[])(sqlite3 *db) = { etape_1 };

int gal_mkdir_p(const char *chemin, int mode)
{
	char t[4096];
	size_t n = strlen(chemin);

	if (n == 0 || n >= sizeof t)
		return -1;
	memcpy(t, chemin, n + 1);
	for (char *p = t + 1; *p; p++) {
		if (*p != '/')
			continue;
		*p = 0;
		if (mkdir(t, mode) < 0 && errno != EEXIST)
			return -1;
		*p = '/';
	}
	if (mkdir(t, mode) < 0 && errno != EEXIST)
		return -1;
	return 0;
}

static char *colle(const char *a, const char *b)
{
	char *s;

	return asprintf(&s, "%s%s", a, b) < 0 ? NULL : s;
}

int gal_lieux_defaut(struct gal_lieux *l)
{
	const char *maison = getenv("HOME");
	const char *donnees = getenv("XDG_DATA_HOME");
	const char *cache = getenv("XDG_CACHE_HOME");
	char *d, *c;

	memset(l, 0, sizeof *l);
	if (!maison || maison[0] != '/')
		return -1;
	d = donnees && donnees[0] == '/' ? strdup(donnees) : colle(maison, "/.local/share");
	c = cache && cache[0] == '/' ? strdup(cache) : colle(maison, "/.cache");
	if (d && c) {
		l->maison = strdup(maison);
		l->donnees = colle(d, "/ztos/galerie");
		l->cache = colle(c, "/ztos/galerie");
		l->corbeille = colle(d, "/Trash");
	}
	free(d);
	free(c);
	if (!l->maison || !l->donnees || !l->cache || !l->corbeille) {
		gal_lieux_liberer(l);
		return -1;
	}
	return 0;
}

void gal_lieux_liberer(struct gal_lieux *l)
{
	free(l->maison);
	free(l->donnees);
	free(l->cache);
	free(l->corbeille);
	memset(l, 0, sizeof *l);
}

int gal_exec(struct gal *g, const char *sql)
{
	char *err = NULL;

	if (sqlite3_exec(g->db, sql, NULL, NULL, &err) != SQLITE_OK) {
		fprintf(stderr, "galerie: base: %s\n", err ? err : "erreur");
		sqlite3_free(err);
		return -1;
	}
	return 0;
}

static int version_lue(sqlite3 *db)
{
	sqlite3_stmt *st;
	int v = -1;

	if (sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &st, NULL) != SQLITE_OK)
		return -1;
	if (sqlite3_step(st) == SQLITE_ROW)
		v = sqlite3_column_int(st, 0);
	sqlite3_finalize(st);
	return v;
}

static int migrer(struct gal *g)
{
	int total = (int)(sizeof migrations / sizeof migrations[0]);
	int v = version_lue(g->db);
	char fin[96];

	if (v < 0)
		return -1;
	if (v > total) {
		fprintf(stderr, "galerie: base en version %d, programme en version %d :"
			" ouverte en lecture seule\n", v, total);
		g->lecture_seule = true;
		return gal_exec(g, "PRAGMA query_only=ON");
	}
	for (; v < total; v++) {
		snprintf(fin, sizeof fin, "PRAGMA user_version=%d; COMMIT", v + 1);
		if (gal_exec(g, "BEGIN IMMEDIATE") < 0)
			return -1;
		if (migrations[v](g->db) != SQLITE_OK || gal_exec(g, fin) < 0) {
			fprintf(stderr, "galerie: migration %d: %s\n", v + 1, sqlite3_errmsg(g->db));
			gal_exec(g, "ROLLBACK");
			return -1;
		}
	}
	return 0;
}

int gal_ouvrir(struct gal *g, const struct gal_lieux *l)
{
	char chemin[4096];
	mode_t ancien;

	memset(g, 0, sizeof *g);
	g->maison_fd = -1;
	g->l.maison = strdup(l->maison);
	g->l.donnees = strdup(l->donnees);
	g->l.cache = strdup(l->cache);
	g->l.corbeille = strdup(l->corbeille);
	if (!g->l.maison || !g->l.donnees || !g->l.cache || !g->l.corbeille)
		goto echec;
	g->maison_fd = open(g->l.maison, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (g->maison_fd < 0) {
		fprintf(stderr, "galerie: %s: %s\n", g->l.maison, strerror(errno));
		goto echec;
	}
	ancien = umask(077);
	if (gal_mkdir_p(g->l.donnees, 0700) < 0) {
		fprintf(stderr, "galerie: %s: %s\n", g->l.donnees, strerror(errno));
		umask(ancien);
		goto echec;
	}
	snprintf(chemin, sizeof chemin, "%s/galerie.db", g->l.donnees);
	if (sqlite3_open_v2(chemin, &g->db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
			| SQLITE_OPEN_FULLMUTEX, NULL) != SQLITE_OK) {
		fprintf(stderr, "galerie: %s: %s\n", chemin, g->db ? sqlite3_errmsg(g->db) : "?");
		umask(ancien);
		goto echec;
	}
	sqlite3_busy_timeout(g->db, 2000);
	if (gal_exec(g, "PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL;"
			" PRAGMA foreign_keys=ON") < 0) {
		umask(ancien);
		goto echec;
	}
	if (version_lue(g->db) == 0) {
		char id[64];

		snprintf(id, sizeof id, "PRAGMA application_id=%d", GAL_ID_APPLICATION);
		gal_exec(g, id);
	}
	if (migrer(g) < 0) {
		umask(ancien);
		goto echec;
	}
	umask(ancien);
	return 0;
echec:
	gal_fermer(g);
	return -1;
}

void gal_fermer(struct gal *g)
{
	if (g->db) {
		if (!g->lecture_seule)
			sqlite3_exec(g->db, "PRAGMA wal_checkpoint(TRUNCATE)", NULL, NULL, NULL);
		sqlite3_close(g->db);
	}
	if (g->maison_fd >= 0)
		close(g->maison_fd);
	gal_lieux_liberer(&g->l);
	g->db = NULL;
	g->maison_fd = -1;
}

int gal_reglage_entier(struct gal *g, const char *cle, int defaut)
{
	sqlite3_stmt *st;
	int v = defaut;

	if (sqlite3_prepare_v2(g->db, "SELECT valeur FROM reglage WHERE cle=?", -1, &st, NULL)
			!= SQLITE_OK)
		return defaut;
	sqlite3_bind_text(st, 1, cle, -1, SQLITE_STATIC);
	if (sqlite3_step(st) == SQLITE_ROW)
		v = sqlite3_column_int(st, 0);
	sqlite3_finalize(st);
	return v;
}

int gal_reglage_poser(struct gal *g, const char *cle, int valeur)
{
	sqlite3_stmt *st;
	int r;

	if (sqlite3_prepare_v2(g->db, "INSERT INTO reglage (cle, valeur) VALUES (?, ?)"
			" ON CONFLICT (cle) DO UPDATE SET valeur=excluded.valeur", -1, &st, NULL)
			!= SQLITE_OK)
		return -1;
	sqlite3_bind_text(st, 1, cle, -1, SQLITE_STATIC);
	sqlite3_bind_int(st, 2, valeur);
	r = sqlite3_step(st) == SQLITE_DONE ? 0 : -1;
	sqlite3_finalize(st);
	return r;
}

void (*gal_vignette_oubli)(int64_t id);

void gal_vignettes_oter(const struct gal *g, int64_t id)
{
	(void)g;
	if (gal_vignette_oubli)
		gal_vignette_oubli(id);
}

int gal_chemin(struct gal *g, int64_t id, char *sortie, size_t n)
{
	sqlite3_stmt *st;
	int r = -1;

	if (sqlite3_prepare_v2(g->db, "SELECT d.chemin, m.nom FROM media m"
			" JOIN dossier d ON d.id = m.dossier_id WHERE m.id=?", -1, &st, NULL)
			!= SQLITE_OK)
		return -1;
	sqlite3_bind_int64(st, 1, id);
	if (sqlite3_step(st) == SQLITE_ROW) {
		int nd = sqlite3_column_bytes(st, 0), nn = sqlite3_column_bytes(st, 1);

		if ((size_t)(nd + nn + 2) <= n) {
			memcpy(sortie, sqlite3_column_blob(st, 0), nd);
			sortie[nd] = '/';
			memcpy(sortie + nd + 1, sqlite3_column_blob(st, 1), nn);
			sortie[nd + 1 + nn] = 0;
			r = nd + 1 + nn;
		}
	}
	sqlite3_finalize(st);
	return r;
}

static bool commence(const char *c, size_t n, const char *debut)
{
	size_t d = strlen(debut);

	return n >= d && memcmp(c, debut, d) == 0 && (n == d || c[d] == '/');
}

/* Le genre d'un dossier d'après son chemin. « Médias des applis » : la
 * convention de dossier n'est pas encore fixée (question 2 de l'étude) ;
 * aucun dossier n'a ce genre tant qu'elle ne l'est pas. */
int gal_genre_dossier(const char *chemin, size_t n)
{
	if (commence(chemin, n, "Pictures/ztCamera") || commence(chemin, n, "DCIM"))
		return GAL_DOSSIER_APPAREIL;
	if (commence(chemin, n, "Pictures/Screenshots"))
		return GAL_DOSSIER_CAPTURES;
	return GAL_DOSSIER_ORDINAIRE;
}

int64_t gal_dossier(struct gal *g, const char *chemin, size_t n, int64_t passe)
{
	sqlite3_stmt *st;
	int64_t id = -1;

	if (sqlite3_prepare_v2(g->db, "SELECT id FROM dossier WHERE chemin=?", -1, &st, NULL)
			!= SQLITE_OK)
		return -1;
	sqlite3_bind_blob(st, 1, chemin, (int)n, SQLITE_STATIC);
	if (sqlite3_step(st) == SQLITE_ROW)
		id = sqlite3_column_int64(st, 0);
	sqlite3_finalize(st);
	if (id >= 0)
		return id;
	if (sqlite3_prepare_v2(g->db, "INSERT INTO dossier (chemin, genre, passe) VALUES (?, ?, ?)",
			-1, &st, NULL) != SQLITE_OK)
		return -1;
	sqlite3_bind_blob(st, 1, chemin, (int)n, SQLITE_STATIC);
	sqlite3_bind_int(st, 2, gal_genre_dossier(chemin, n));
	sqlite3_bind_int64(st, 3, passe);
	if (sqlite3_step(st) == SQLITE_DONE)
		id = sqlite3_last_insert_rowid(g->db);
	sqlite3_finalize(st);
	return id;
}
