// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/tests : l'ouverture des bases. Création (droits,
 * WAL, synchronous, clés étrangères, application_id), migration de 0 à N,
 * reprise après une migration refusée, base plus récente en lecture seule,
 * base d'une autre application laissée intacte, quatre programmes qui
 * ouvrent la même base neuve en même temps, changement vu par
 * data_version et par inotify, fermeture (WAL vidé).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "s06-dossier.h"
#include <poll.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include "zc.h"
#include "s06-essai.h"

static int appels[4];
static int refuser_etape = -1;

static int etape0(sqlite3 *db)
{
	appels[0]++;
	return zc_base_faire(db, "CREATE TABLE contact (id INTEGER PRIMARY KEY, nom TEXT NOT NULL)");
}
static int etape1(sqlite3 *db)
{
	appels[1]++;
	return zc_base_faire(db, "CREATE TABLE numero (id INTEGER PRIMARY KEY, "
		"contact INTEGER NOT NULL REFERENCES contact(id) ON DELETE CASCADE, valeur TEXT)");
}
static int etape2(sqlite3 *db)
{
	appels[2]++;
	if (refuser_etape == 2) {
		/* une moitié faite, puis l'échec : tout doit être annulé */
		zc_base_faire(db, "ALTER TABLE contact ADD COLUMN plie TEXT");
		return SQLITE_ERROR;
	}
	return zc_base_faire(db, "ALTER TABLE contact ADD COLUMN plie TEXT");
}

static const zc_migration etapes[] = { etape0, etape1, etape2 };

static int mode_de(const char *chemin)
{
	struct stat st;
	return stat(chemin, &st) == 0 ? (int)(st.st_mode & 07777) : -1;
}

static long taille_de(const char *chemin)
{
	struct stat st;
	return stat(chemin, &st) == 0 ? (long)st.st_size : -1;
}

static int64_t entier(sqlite3 *db, const char *sql)
{
	int64_t v = -999;
	zc_base_entier(db, sql, &v);
	return v;
}

int main(void)
{
	const char *d = dossier_essai();
	char chemin[512], dossier[600];
	sqlite3 *db = NULL, *autre = NULL;

	/* ---- 1. création, à la version 2 ---- */
	struct zc_base b = { .appli = "contacts", .nom = "telephonie", .application_id = 0x7A746C01,
		.durable = true, .etapes = etapes, .n_etapes = 2 };
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_OK && db, "base créée");
	snprintf(chemin, sizeof(chemin), "%s/.local/share/ztos/contacts/telephonie.db", d);
	snprintf(dossier, sizeof(dossier), "%s/.local/share/ztos/contacts", d);
	VRAI(mode_de(chemin) == 0600, "fichier en 0600 (%o)", mode_de(chemin));
	VRAI(mode_de(dossier) == 0700, "dossier en 0700 (%o)", mode_de(dossier));
	VRAI(entier(db, "PRAGMA user_version") == 2, "version 2");
	VRAI(entier(db, "PRAGMA application_id") == 0x7A746C01, "application_id posé");
	VRAI(entier(db, "PRAGMA foreign_keys") == 1, "clés étrangères");
	VRAI(entier(db, "PRAGMA synchronous") == 2, "synchronous FULL pour une base durable");
	VRAI(entier(db, "PRAGMA busy_timeout") == 2000, "busy_timeout 2000");
	sqlite3_stmt *st;
	sqlite3_prepare_v2(db, "PRAGMA journal_mode", -1, &st, NULL);
	VRAI(sqlite3_step(st) == SQLITE_ROW && strcmp((const char *)sqlite3_column_text(st, 0), "wal") == 0, "WAL");
	sqlite3_finalize(st);
	VRAI(appels[0] == 1 && appels[1] == 1 && appels[2] == 0, "deux pas, une fois chacun");
	VRAI(zc_base_faire(db, "INSERT INTO contact (id, nom) VALUES (1, 'Camille')") == SQLITE_OK
		&& zc_base_faire(db, "INSERT INTO numero (contact, valeur) VALUES (1, '0600000000')") == SQLITE_OK, "écriture");
	VRAI(zc_base_faire(db, "INSERT INTO numero (contact, valeur) VALUES (99, 'x')") != SQLITE_OK, "clé étrangère appliquée");
	zc_base_fermer(db);
	snprintf(dossier, sizeof(dossier), "%s-wal", chemin);
	VRAI(taille_de(dossier) <= 0, "fermée : le WAL est vide ou parti (%ld)", taille_de(dossier));

	/* ---- 2. rouverte : rien à migrer ---- */
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_OK && appels[0] == 1 && appels[1] == 1, "rouverte sans migrer");
	VRAI(entier(db, "SELECT count(*) FROM numero") == 1, "données gardées");
	zc_base_fermer(db);

	/* ---- 3. un pas refusé : la base reste à sa version, rien de fait ---- */
	b.n_etapes = 3;
	refuser_etape = 2;
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_ECHEC && db == NULL, "migration refusée : échec");
	b.n_etapes = 2;
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_OK, "rouverte à l'ancienne version");
	VRAI(entier(db, "PRAGMA user_version") == 2, "toujours version 2");
	VRAI(zc_base_entier(db, "SELECT count(plie) FROM contact", NULL) != SQLITE_OK, "la moitié du pas refusé est annulée");
	zc_base_fermer(db);
	/* reprise : le pas passe la fois suivante */
	refuser_etape = -1;
	b.n_etapes = 3;
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_OK && entier(db, "PRAGMA user_version") == 3, "reprise : version 3");
	VRAI(appels[2] == 2 && entier(db, "SELECT count(*) FROM contact WHERE plie IS NULL") == 1, "le pas 2 a tourné (deux essais)");
	zc_base_fermer(db);

	/* ---- 4. un programme plus ancien : lecture seule ---- */
	b.n_etapes = 2;
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_PLUS_RECENTE && db, "base plus récente : ouverte");
	VRAI(sqlite3_db_readonly(db, "main") == 1, "en lecture seule");
	VRAI(entier(db, "SELECT count(*) FROM contact") == 1, "lisible");
	VRAI(zc_base_faire(db, "INSERT INTO contact (nom) VALUES ('x')") != SQLITE_OK, "écriture refusée");
	zc_base_fermer(db);
	b.n_etapes = 3;
	VRAI(zc_base_ouvrir(&b, &db) == ZC_BASE_OK && entier(db, "PRAGMA user_version") == 3, "jamais de retour en arrière");
	zc_base_fermer(db);

	/* ---- 5. une base d'une autre application ---- */
	struct zc_base etrangere = b;
	etrangere.application_id = 0x12345678;
	long avant = taille_de(chemin);
	VRAI(zc_base_ouvrir(&etrangere, &db) == ZC_BASE_ECHEC && db == NULL, "autre application_id : refus");
	VRAI(taille_de(chemin) == avant, "et la base n'est pas touchée");
	/* une base sans application_id mais avec des tables : pas à nous */
	snprintf(chemin, sizeof(chemin), "%s/inconnue.db", d);
	sqlite3_open(chemin, &autre);
	zc_base_faire(autre, "CREATE TABLE t (x)");
	sqlite3_close(autre);
	VRAI(zc_base_ouvrir_chemin(&b, chemin, &db) == ZC_BASE_ECHEC, "base sans id mais pleine : refus");
	/* l'application_id nul est permis à qui le déclare */
	struct zc_base sans_id = { .appli = "essai", .nom = "x", .application_id = 0, .etapes = etapes, .n_etapes = 1 };
	snprintf(chemin, sizeof(chemin), "%s/sans-id.db", d);
	VRAI(zc_base_ouvrir_chemin(&sans_id, chemin, &db) == ZC_BASE_OK, "application_id 0 déclaré");
	VRAI(entier(db, "PRAGMA synchronous") == 1, "synchronous NORMAL pour une base non durable");
	zc_base_fermer(db);
	VRAI(zc_base_ouvrir_chemin(&sans_id, chemin, &db) == ZC_BASE_OK, "et rouverte");
	zc_base_fermer(db);

	/* ---- 6. quatre programmes ouvrent la même base neuve en même temps ---- */
	struct zc_base course = { .appli = "musique", .nom = "musique", .application_id = 0x7A746C02,
		.etapes = etapes, .n_etapes = 3 };
	pid_t enfants[4];
	for (int i = 0; i < 4; i++) {
		enfants[i] = fork();
		if (enfants[i] == 0) {
			sqlite3 *x = NULL;
			int r = zc_base_ouvrir(&course, &x) == ZC_BASE_OK && entier(x, "PRAGMA user_version") == 3;
			zc_base_fermer(x);
			_exit(r ? 0 : 1);
		}
	}
	int reussis = 0;
	for (int i = 0; i < 4; i++) {
		int s;
		waitpid(enfants[i], &s, 0);
		reussis += WIFEXITED(s) && WEXITSTATUS(s) == 0;
	}
	VRAI(reussis == 4, "quatre ouvertures simultanées réussies (%d) : une seule migration", reussis);

	/* la même course, 50 fois sur des bases neuves (relevé du shell 21 :
	 * « PRAGMA journal_mode = WAL » rendait BUSY sans attendre) */
	int ratees = 0;
	for (int tour = 0; tour < 50; tour++) {
		char nom[32];
		snprintf(nom, sizeof(nom), "course-%d", tour);
		struct zc_base b4 = { .appli = "course", .nom = nom, .application_id = 0x7A746C03,
			.etapes = etapes, .n_etapes = 3 };
		for (int i = 0; i < 4; i++) {
			enfants[i] = fork();
			if (enfants[i] == 0) {
				sqlite3 *x = NULL;
				int r = zc_base_ouvrir(&b4, &x) == ZC_BASE_OK && entier(x, "PRAGMA user_version") == 3;
				zc_base_fermer(x);
				_exit(r ? 0 : 1);
			}
		}
		for (int i = 0; i < 4; i++) {
			int s;
			waitpid(enfants[i], &s, 0);
			ratees += !(WIFEXITED(s) && WEXITSTATUS(s) == 0);
		}
	}
	VRAI(ratees == 0, "200 ouvertures simultanées de bases neuves : %d ratée(s)", ratees);

	/* ---- 7. un autre programme écrit : data_version, inotify ---- */
	VRAI(zc_base_ouvrir(&course, &db) == ZC_BASE_OK && zc_base_ouvrir(&course, &autre) == ZC_BASE_OK, "deux connexions");
	int fd = zc_base_surveiller(&course);
	VRAI(fd >= 0, "surveillance");
	VRAI(!zc_base_a_change(db), "rien de changé au départ");
	VRAI(zc_base_faire(db, "INSERT INTO contact (nom) VALUES ('moi')") == SQLITE_OK, "j'écris");
	VRAI(!zc_base_a_change(db), "ma propre écriture ne compte pas");
	char vide[4096];
	while (read(fd, vide, sizeof(vide)) > 0) {
	}
	VRAI(zc_base_faire(autre, "INSERT INTO contact (nom) VALUES ('autre')") == SQLITE_OK, "l'autre écrit");
	struct pollfd p = { .fd = fd, .events = POLLIN };
	VRAI(poll(&p, 1, 1000) == 1, "inotify prévient");
	while (read(fd, vide, sizeof(vide)) > 0) {
	}
	VRAI(zc_base_a_change(db), "data_version : changé");
	VRAI(!zc_base_a_change(db), "puis plus rien");
	VRAI(entier(db, "SELECT count(*) FROM contact") == 2, "et je vois sa ligne");
	close(fd);
	zc_base_fermer(autre);
	zc_base_fermer(db);
	VRAI(!zc_base_a_change(NULL), "NULL : faux");

	/* ---- 8. refus des appels mal formés ---- */
	struct zc_base mauvais = b;
	mauvais.nom = "a/b";
	VRAI(zc_base_ouvrir(&mauvais, &db) == ZC_BASE_ECHEC && db == NULL, "nom avec « / »");
	mauvais = b;
	mauvais.appli = "..";
	VRAI(zc_base_ouvrir(&mauvais, &db) == ZC_BASE_ECHEC, "appli « .. »");
	mauvais = b;
	mauvais.etapes = NULL;
	VRAI(zc_base_ouvrir(&mauvais, &db) == ZC_BASE_ECHEC, "des pas annoncés mais absents");
	VRAI(zc_base_ouvrir(NULL, &db) == ZC_BASE_ECHEC && zc_base_ouvrir(&b, NULL) == ZC_BASE_ECHEC, "NULL");
	VRAI(zc_base_ouvrir_chemin(&b, "/absent/dossier/x.db", &db) == ZC_BASE_ECHEC && db == NULL, "dossier absent");
	VRAI(zc_base_faire(NULL, "x") == SQLITE_MISUSE && zc_base_entier(NULL, "x", NULL) == SQLITE_MISUSE, "aides : NULL");
	zc_base_fermer(NULL);

	fin_dossier_essai();
	BILAN("test-base");
}
