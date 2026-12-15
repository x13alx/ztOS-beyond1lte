// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : le schéma de la base de Musique et ses chemins.
 * L'ouverture, les droits, le WAL et les migrations sont ceux de toutes les
 * bases de ztOS (commun/zc-base.c) ; ce fichier ne donne que le schéma.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "mu.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

/*
 * Version 1 du schéma (étude Musique § 3.5, règles des bases de la synthèse) :
 * noms au singulier sans accents, dates en secondes Unix (_le), booléens
 * contrôlés. Les tables de l'interface désignent un morceau par son CHEMIN :
 * le balayage n'a jamais à les écrire, et un morceau disparu puis revenu (carte
 * SD retirée) retrouve sa place.
 */
static const char schema_1[] =
	"CREATE TABLE meta ("
	"  cle TEXT PRIMARY KEY, valeur TEXT NOT NULL"
	") WITHOUT ROWID;"
	/* dossiers balayés : le dossier Musique, la carte SD, ceux de l'utilisateur */
	"CREATE TABLE dossier ("
	"  id INTEGER PRIMARY KEY, chemin TEXT NOT NULL UNIQUE, balaye_le INTEGER NOT NULL DEFAULT 0);"
	/* tri : clé de tri et de recherche (mu_cle_tri) */
	"CREATE TABLE artiste ("
	"  id INTEGER PRIMARY KEY, nom TEXT NOT NULL, tri TEXT NOT NULL UNIQUE);"
	"CREATE TABLE album ("
	"  id INTEGER PRIMARY KEY, titre TEXT NOT NULL, tri TEXT NOT NULL,"
	"  artiste_id INTEGER NOT NULL REFERENCES artiste(id),"	/* artiste de l'album */
	"  annee INTEGER, pochette TEXT,"			/* nom du fichier dans le cache */
	"  UNIQUE (tri, artiste_id));"
	"CREATE TABLE morceau ("
	"  id INTEGER PRIMARY KEY,"
	"  dossier_id INTEGER NOT NULL REFERENCES dossier(id) ON DELETE CASCADE,"
	"  chemin TEXT NOT NULL UNIQUE, taille INTEGER NOT NULL,"
	"  modifie_le INTEGER NOT NULL,"		/* avec la taille : le balayage voit un fichier changé */
	"  vu_le INTEGER NOT NULL,"			/* marque du dernier balayage qui l'a vu */
	"  titre TEXT NOT NULL, tri TEXT NOT NULL,"
	"  artiste_id INTEGER NOT NULL REFERENCES artiste(id),"
	"  album_id INTEGER REFERENCES album(id),"
	"  disque INTEGER NOT NULL DEFAULT 1, piste INTEGER NOT NULL DEFAULT 0,"
	"  duree_ms INTEGER NOT NULL DEFAULT 0, annee INTEGER, genre TEXT,"
	"  format TEXT, debit INTEGER, frequence INTEGER, canaux INTEGER,"	/* kbit/s, Hz */
	"  ecoutes INTEGER NOT NULL DEFAULT 0, ecoute_le INTEGER,"
	"  ajoute_le INTEGER NOT NULL);"
	"CREATE INDEX morceau_album ON morceau (album_id, disque, piste);"
	"CREATE INDEX morceau_artiste ON morceau (artiste_id, tri);"
	"CREATE INDEX morceau_tri ON morceau (tri);"
	"CREATE INDEX morceau_vu ON morceau (dossier_id, vu_le);"
	"CREATE INDEX morceau_ecoute ON morceau (ecoute_le) WHERE ecoute_le IS NOT NULL;"
	"CREATE INDEX album_artiste ON album (artiste_id, annee);"
	/* file d'attente : rang = ordre choisi, rang_alea = place dans l'ordre de
	 * lecture ; morceau_id NULL pour un fichier hors bibliothèque, dont le
	 * titre est alors gardé ici */
	"CREATE TABLE file ("
	"  rang INTEGER PRIMARY KEY, rang_alea INTEGER NOT NULL,"
	"  morceau_id INTEGER REFERENCES morceau(id) ON DELETE SET NULL,"
	"  chemin TEXT NOT NULL, titre TEXT);"
	/* état de reprise : une seule ligne */
	"CREATE TABLE reprise ("
	"  id INTEGER PRIMARY KEY CHECK (id = 1),"
	"  rang INTEGER NOT NULL DEFAULT -1, position_ms INTEGER NOT NULL DEFAULT 0,"
	"  aleatoire INTEGER NOT NULL DEFAULT 0 CHECK (aleatoire IN (0, 1)),"
	"  repetition INTEGER NOT NULL DEFAULT 0 CHECK (repetition IN (0, 1, 2)),"	/* non, tout, un */
	"  origine TEXT, version INTEGER NOT NULL DEFAULT 0, ecrit_le INTEGER NOT NULL DEFAULT 0);"
	/* tables de l'interface */
	"CREATE TABLE liste ("
	"  id INTEGER PRIMARY KEY, nom TEXT NOT NULL UNIQUE,"
	"  cree_le INTEGER NOT NULL, modifie_le INTEGER NOT NULL);"
	"CREATE TABLE liste_morceau ("
	"  liste_id INTEGER NOT NULL REFERENCES liste(id) ON DELETE CASCADE,"
	"  rang INTEGER NOT NULL, chemin TEXT NOT NULL,"
	"  PRIMARY KEY (liste_id, rang)) WITHOUT ROWID;"
	"CREATE TABLE favori ("
	"  chemin TEXT PRIMARY KEY, ajoute_le INTEGER NOT NULL) WITHOUT ROWID;"
	/* réglages : « dossiers » (un chemin par ligne), « gain » (non, morceau, album) */
	"CREATE TABLE reglage ("
	"  cle TEXT PRIMARY KEY, valeur TEXT NOT NULL) WITHOUT ROWID;"
	"INSERT INTO meta (cle, valeur) VALUES ('schema', '1');"
	"INSERT INTO reprise (id) VALUES (1);";

static int etape_1(sqlite3 *db)
{
	return mu_sql(db, schema_1);
}

static const zc_migration etapes[MU_SCHEMA] = { etape_1 };

const struct zc_base mu_base = {
	.appli = MU_APPLI,
	.nom = "musique",
	.application_id = 0x5A4D5553,	/* « ZMUS » */
	.durable = false,		/* un index que l'on peut refaire : synchronous NORMAL */
	.etapes = etapes,
	.n_etapes = MU_SCHEMA,
};

int64_t mu_maintenant(void)
{
	return (int64_t)time(NULL);
}

int64_t mu_mono_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

int mu_sql(sqlite3 *db, const char *sql)
{
	int r = zc_base_faire(db, sql);
	if (r != SQLITE_OK)
		fprintf(stderr, "musique : base : %s\n", db ? sqlite3_errmsg(db) : "pas de base");
	return r;
}

const char *mu_dossier_pochettes(void)
{
	static char d[PATH_MAX];
	if (!d[0] && (!zc_chemin_cache(d, sizeof(d), MU_APPLI, "pochettes") || !zc_creer_dossier(d))) {
		d[0] = 0;
		return NULL;
	}
	return d;
}

const char *mu_dossier_execution(void)
{
	static char d[256];
	const char *x = getenv("XDG_RUNTIME_DIR");
	if (!x || x[0] != '/')
		return NULL;
	if (!d[0]) {
		if (snprintf(d, sizeof(d), "%s/ztmusique", x) >= (int)sizeof(d)) {
			d[0] = 0;
			return NULL;
		}
		mkdir(d, 0700);
	}
	return d;
}

const char *mu_chemin_socket(void)
{
	static char c[300];
	const char *d = mu_dossier_execution();
	if (!d)
		return NULL;
	snprintf(c, sizeof(c), "%s/moteur.sock", d);
	return c;
}
