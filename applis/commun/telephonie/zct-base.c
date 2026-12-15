// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : ouverture de la base de téléphonie, schéma et versions, réglages
 * (WAL, synchronous=FULL), droits (dossier 0700, fichiers 0600), et la
 * surveillance sans boucle (inotify puis PRAGMA data_version).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "zct-interne.h"
#include "zc-base.h"
#include "zc-util.h"

#define NOM_BASE "telephonie.db"

/* Schéma, version 1 (docs/etudes/etude-06-contacts-telephone-pin.md, 3.1).
 * Noms en français, sans accents, au singulier ; dates en secondes Unix. */
static const char schema_1[] =
	"CREATE TABLE meta ("
	" cle TEXT PRIMARY KEY, valeur TEXT NOT NULL) WITHOUT ROWID;"
	"CREATE TABLE contact ("
	" id INTEGER PRIMARY KEY,"
	" uid TEXT NOT NULL UNIQUE,"
	" source TEXT NOT NULL DEFAULT 'local' CHECK (source IN ('local','google')),"
	" etag TEXT NOT NULL DEFAULT '',"
	" prenom TEXT NOT NULL DEFAULT '',"
	" nom TEXT NOT NULL DEFAULT '',"
	" surnom TEXT NOT NULL DEFAULT '',"
	" societe TEXT NOT NULL DEFAULT '',"
	" affichage TEXT NOT NULL,"
	" tri TEXT NOT NULL,"
	" recherche TEXT NOT NULL,"
	" note TEXT NOT NULL DEFAULT '',"
	" favori INTEGER NOT NULL DEFAULT 0 CHECK (favori IN (0,1)),"
	" photo TEXT NOT NULL DEFAULT '',"
	" photo_source TEXT NOT NULL DEFAULT '' CHECK (photo_source IN ('','local','google')),"
	" cree_le INTEGER NOT NULL,"
	" modifie_le INTEGER NOT NULL,"
	" supprime_le INTEGER);"
	"CREATE INDEX contact_tri ON contact(tri) WHERE supprime_le IS NULL;"
	"CREATE INDEX contact_favori ON contact(favori) WHERE favori = 1 AND supprime_le IS NULL;"
	"CREATE TABLE numero ("
	" id INTEGER PRIMARY KEY,"
	" contact_id INTEGER NOT NULL REFERENCES contact(id) ON DELETE CASCADE,"
	" type TEXT NOT NULL DEFAULT 'mobile' CHECK (type IN ('mobile','domicile','travail','autre')),"
	" numero TEXT NOT NULL,"
	" cle TEXT NOT NULL,"
	" rang INTEGER NOT NULL DEFAULT 0);"
	"CREATE INDEX numero_cle ON numero(cle);"
	"CREATE INDEX numero_contact ON numero(contact_id, rang);"
	"CREATE TABLE courriel ("
	" id INTEGER PRIMARY KEY,"
	" contact_id INTEGER NOT NULL REFERENCES contact(id) ON DELETE CASCADE,"
	" type TEXT NOT NULL DEFAULT 'personnel' CHECK (type IN ('personnel','travail','autre')),"
	" adresse TEXT NOT NULL,"
	" rang INTEGER NOT NULL DEFAULT 0);"
	"CREATE INDEX courriel_contact ON courriel(contact_id, rang);"
	"CREATE TABLE adresse ("
	" id INTEGER PRIMARY KEY,"
	" contact_id INTEGER NOT NULL REFERENCES contact(id) ON DELETE CASCADE,"
	" type TEXT NOT NULL DEFAULT 'domicile' CHECK (type IN ('domicile','travail','autre')),"
	" rue TEXT NOT NULL DEFAULT '',"
	" code_postal TEXT NOT NULL DEFAULT '',"
	" ville TEXT NOT NULL DEFAULT '',"
	" pays TEXT NOT NULL DEFAULT '',"
	" libre TEXT NOT NULL DEFAULT '',"
	" rang INTEGER NOT NULL DEFAULT 0);"
	"CREATE INDEX adresse_contact ON adresse(contact_id, rang);"
	"CREATE TABLE appel_rapide ("
	" rang INTEGER PRIMARY KEY,"
	" numero_id INTEGER REFERENCES numero(id) ON DELETE CASCADE,"
	" numero TEXT NOT NULL DEFAULT '',"
	" CHECK ((numero_id IS NOT NULL) <> (numero <> '')));"
	"CREATE TABLE appel ("
	" id INTEGER PRIMARY KEY,"
	" sens TEXT NOT NULL CHECK (sens IN ('entrant','sortant','manque')),"
	" debut INTEGER NOT NULL,"
	" duree INTEGER NOT NULL DEFAULT 0,"
	" numero TEXT NOT NULL DEFAULT '',"
	" cle TEXT NOT NULL DEFAULT '',"
	" fin TEXT NOT NULL DEFAULT '' CHECK (fin IN ('','ended','busy','drop','noanswer','unassigned','rejected')),"
	" vu INTEGER NOT NULL DEFAULT 0 CHECK (vu IN (0,1)));"
	"CREATE INDEX appel_debut ON appel(debut DESC);"
	"CREATE INDEX appel_cle ON appel(cle, debut DESC);"
	"CREATE TABLE fil ("
	" id INTEGER PRIMARY KEY,"
	" cle TEXT NOT NULL UNIQUE,"
	" adresse TEXT NOT NULL,"
	" dernier INTEGER NOT NULL DEFAULT 0,"
	" lu_jusqu INTEGER NOT NULL DEFAULT 0,"
	" brouillon TEXT NOT NULL DEFAULT '',"
	" brouillon_le INTEGER NOT NULL DEFAULT 0);"
	"CREATE INDEX fil_dernier ON fil(dernier DESC);"
	"CREATE TABLE message ("
	" id INTEGER PRIMARY KEY,"
	" fil_id INTEGER NOT NULL REFERENCES fil(id) ON DELETE CASCADE,"
	" sens TEXT NOT NULL CHECK (sens IN ('recu','envoye')),"
	" etat TEXT NOT NULL CHECK (etat IN ('recu','attente','envoye','echec')),"
	" quand INTEGER NOT NULL,"
	" texte TEXT NOT NULL,"
	" jeton TEXT UNIQUE,"
	" essais INTEGER NOT NULL DEFAULT 0);"
	"CREATE INDEX message_fil ON message(fil_id, quand);"
	"CREATE INDEX message_attente ON message(etat) WHERE etat = 'attente';"
	"CREATE TABLE depot ("
	" nom TEXT PRIMARY KEY, inode INTEGER NOT NULL, decalage INTEGER NOT NULL) WITHOUT ROWID;";

/* Une fonction par pas de version, données à zc_base (applis/commun/zc-base.c,
 * shell 6) qui ouvre, crée, marque et migre ; etapes[v] mène de v à v + 1. */
static int etape_0(sqlite3 *db)
{
	return sqlite3_exec(db, schema_1, NULL, NULL, NULL);
}

/* version 2 (revue du shell 2, défaut 4) : l'empreinte de la tête d'un dépôt,
 * pour voir qu'il a été raccourci sur place puis a regrandi */
static int etape_1(sqlite3 *db)
{
	return sqlite3_exec(db, "ALTER TABLE depot ADD COLUMN tete INTEGER NOT NULL DEFAULT 0", NULL, NULL, NULL);
}

static const zc_migration etapes[ZCT_VERSION] = { etape_0, etape_1 };

static const struct zc_base base_telephonie = {
	.appli = "telephonie", .nom = "telephonie", .application_id = ZCT_APPLICATION_ID,
	.durable = true,	/* synchronous=FULL : un SMS reçu ou une fiche enregistrée survit à une coupure */
	.etapes = etapes, .n_etapes = ZCT_VERSION,
};

/* ---- petits outils -------------------------------------------------------- */

int zct__echec(zct *t, const char *ou)
{
	snprintf(t->erreur, sizeof(t->erreur), "%s : %s", ou,
			t->db ? sqlite3_errmsg(t->db) : strerror(errno));
	return ZCT_ERREUR;
}

/* Hors transaction, « base verrouillée » se retente : quand deux programmes
 * ouvrent ensemble une base neuve, le passage en WAL et le premier BEGIN
 * rendent BUSY sans attendre le délai de busy_timeout (trouvé au banc, essai
 * de concurrence). Deux secondes au plus, par pas de 10 ms. Dans une
 * transaction on ne retente pas : c'est à l'appelant de l'annuler. */
int zct__exec(zct *t, const char *sql)
{
	for (int essai = 0;; essai++) {
		int rc = sqlite3_exec(t->db, sql, NULL, NULL, NULL);
		if (rc == SQLITE_OK)
			return ZCT_OK;
		if ((rc & 0xff) != SQLITE_BUSY || !sqlite3_get_autocommit(t->db) || essai >= 200)
			return zct__echec(t, "exec");
		usleep(10000);
	}
}

int zct__debut(zct *t)
{
	if (t->lecture_seule) {
		snprintf(t->erreur, sizeof(t->erreur), "base en lecture seule");
		return ZCT_REFUS;
	}
	return zct__exec(t, "BEGIN IMMEDIATE");
}

int zct__fin(zct *t, int rc)
{
	if (rc == ZCT_OK) {
		if (sqlite3_exec(t->db, "COMMIT", NULL, NULL, NULL) == SQLITE_OK)
			return ZCT_OK;
		rc = zct__echec(t, "commit");
	}
	char garde[sizeof(t->erreur)];
	memcpy(garde, t->erreur, sizeof(garde));
	sqlite3_exec(t->db, "ROLLBACK", NULL, NULL, NULL);
	memcpy(t->erreur, garde, sizeof(garde));
	return rc;
}

int zct__entier(zct *t, const char *sql, int64_t *v)
{
	sqlite3_stmt *s;
	for (int essai = 0;; essai++) {
		int rc;
		if (sqlite3_prepare_v2(t->db, sql, -1, &s, NULL) != SQLITE_OK)
			return zct__echec(t, sql);
		rc = sqlite3_step(s);
		if (rc == SQLITE_ROW)
			*v = sqlite3_column_int64(s, 0);
		sqlite3_finalize(s);
		if (rc == SQLITE_ROW)
			return ZCT_OK;
		if (rc == SQLITE_DONE)
			return ZCT_ABSENT;
		if ((rc & 0xff) != SQLITE_BUSY || !sqlite3_get_autocommit(t->db) || essai >= 200)
			return zct__echec(t, sql);
		usleep(10000);
	}
}

sqlite3_stmt *zct__prep(zct *t, const char *sql)
{
	sqlite3_stmt *s = NULL;
	if (sqlite3_prepare_v2(t->db, sql, -1, &s, NULL) != SQLITE_OK) {
		zct__echec(t, sql);
		return NULL;
	}
	return s;
}

int zct__faire(zct *t, sqlite3_stmt *s)
{
	int rc;
	if (!s)
		return ZCT_ERREUR;
	do
		rc = sqlite3_step(s);
	while (rc == SQLITE_ROW);
	rc = rc == SQLITE_DONE ? ZCT_OK : zct__echec(t, "requête");
	sqlite3_finalize(s);
	return rc;
}

void zct__copie(char *out, size_t n, const char *in)
{
	if (!n)
		return;
	if (!in)
		in = "";
	size_t l = strlen(in);
	if (l >= n) {
		l = n - 1;
		/* jamais un caractère UTF-8 coupé en deux */
		while (l > 0 && ((unsigned char)in[l] & 0xc0) == 0x80)
			l--;
	}
	memcpy(out, in, l);
	out[l] = 0;
}

void zct__colonne(char *out, size_t n, sqlite3_stmt *s, int col)
{
	zct__copie(out, n, (const char *)sqlite3_column_text(s, col));
}

static void hasard(unsigned char *b, size_t n)
{
	size_t fait = 0;
	while (fait < n) {
		ssize_t r = getrandom(b + fait, n - fait, 0);
		if (r <= 0) {
			/* sans le noyau : l'horloge fine, mieux que rien pour un identifiant */
			struct timespec ts;
			clock_gettime(CLOCK_MONOTONIC, &ts);
			for (; fait < n; fait++)
				b[fait] = (unsigned char)((ts.tv_nsec >> (fait % 4 * 8)) ^ (fait * 131u) ^ (unsigned)getpid());
			return;
		}
		fait += (size_t)r;
	}
}

void zct__uid_local(char out[24])
{
	unsigned char b[8];
	hasard(b, sizeof(b));
	snprintf(out, 24, "l:%02x%02x%02x%02x%02x%02x%02x%02x", b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]);
}

/* Un jeton d'envoi : un mot [a-z0-9], comme le veut le tube de zmodemd. */
void zct__jeton(char out[24])
{
	unsigned char b[8];
	hasard(b, sizeof(b));
	snprintf(out, 24, "j%02x%02x%02x%02x%02x%02x%02x%02x", b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7]);
}

long zct_maintenant(const zct *t)
{
	return t->maintenant ? t->maintenant : (long)time(NULL);
}

sqlite3 *zct_sqlite(zct *t) { return t->db; }
bool zct_lecture_seule(const zct *t) { return t->lecture_seule; }
const char *zct_erreur(const zct *t) { return t ? t->erreur : "pas de base"; }
const char *zct_dossier(const zct *t) { return t->dossier; }
const char *zct_indicatif(zct *t) { return t->indicatif; }

int zct_meta_lire(zct *t, const char *cle, char *valeur, size_t n)
{
	sqlite3_stmt *s;
	int rc = ZCT_ABSENT;
	if (n)
		valeur[0] = 0;
	if (sqlite3_prepare_v2(t->db, "SELECT valeur FROM meta WHERE cle = ?", -1, &s, NULL) != SQLITE_OK)
		return zct__echec(t, "meta");
	sqlite3_bind_text(s, 1, cle, -1, SQLITE_STATIC);
	if (sqlite3_step(s) == SQLITE_ROW) {
		zct__colonne(valeur, n, s, 0);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

int zct_meta_ecrire(zct *t, const char *cle, const char *valeur)
{
	sqlite3_stmt *s;
	if (t->lecture_seule)
		return ZCT_REFUS;
	if (sqlite3_prepare_v2(t->db, "INSERT INTO meta(cle, valeur) VALUES(?, ?) "
			"ON CONFLICT(cle) DO UPDATE SET valeur = excluded.valeur", -1, &s, NULL) != SQLITE_OK)
		return zct__echec(t, "meta");
	sqlite3_bind_text(s, 1, cle, -1, SQLITE_STATIC);
	sqlite3_bind_text(s, 2, valeur, -1, SQLITE_STATIC);
	int rc = sqlite3_step(s) == SQLITE_DONE ? ZCT_OK : zct__echec(t, "meta");
	sqlite3_finalize(s);
	return rc;
}

/* ---- ouverture ------------------------------------------------------------- */

static void chemin_par_defaut(char *out, size_t n)
{
	const char *xdg = getenv("XDG_DATA_HOME"), *home = getenv("HOME");
	if (xdg && xdg[0] == '/')
		snprintf(out, n, "%s/ztos/telephonie", xdg);
	else
		snprintf(out, n, "%s/.local/share/ztos/telephonie", home ? home : "");
}

static void surveiller(zct *t)
{
	char dir[400];
	t->wd_base = t->wd_appels = t->wd_sms = -1;
	t->ino = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (t->ino < 0)
		return;
	t->wd_base = inotify_add_watch(t->ino, t->dossier, IN_MODIFY | IN_CREATE | IN_MOVED_TO);
	if (t->depot_appels[0]) {
		snprintf(dir, sizeof(dir), "%s", t->depot_appels);
		char *b = strrchr(dir, '/');
		if (b && b != dir) {
			*b = 0;
			t->wd_appels = inotify_add_watch(t->ino, dir, IN_MODIFY | IN_CREATE | IN_MOVED_TO);
		}
	}
	if (t->depot_sms[0]) {
		snprintf(dir, sizeof(dir), "%s", t->depot_sms);
		char *b = strrchr(dir, '/');
		if (b && b != dir) {
			*b = 0;
			t->wd_sms = inotify_add_watch(t->ino, dir, IN_MODIFY | IN_CREATE | IN_MOVED_TO);
		}
	}
}

/* Ce qu'est un fichier que zc_base a refusé : à une autre application (on n'y
 * touche pas), abîmé (mis de côté, jamais effacé), ou bien le nôtre et lisible
 * mais pas inscriptible (droits, système en lecture seule). */
enum examen { EX_ETRANGERE, EX_ABIMEE, EX_LISIBLE };

static enum examen examiner(const char *chemin)
{
	sqlite3 *d = NULL;
	sqlite3_stmt *s = NULL;
	enum examen e = EX_ABIMEE;
	if (sqlite3_open_v2(chemin, &d, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) {
		sqlite3_close(d);
		return access(chemin, F_OK) == 0 ? EX_ABIMEE : EX_ETRANGERE;
	}
	sqlite3_busy_timeout(d, 2000);
	if (sqlite3_prepare_v2(d, "PRAGMA application_id", -1, &s, NULL) == SQLITE_OK && sqlite3_step(s) == SQLITE_ROW) {
		int64_t id = sqlite3_column_int64(s, 0);
		e = id != 0 && id != ZCT_APPLICATION_ID ? EX_ETRANGERE : EX_LISIBLE;
	}
	sqlite3_finalize(s);
	if (e == EX_LISIBLE) {
		s = NULL;
		/* lisible en tête ; le reste aussi ? */
		if (sqlite3_prepare_v2(d, "PRAGMA quick_check", -1, &s, NULL) != SQLITE_OK || sqlite3_step(s) != SQLITE_ROW ||
				strcmp((const char *)sqlite3_column_text(s, 0), "ok"))
			e = EX_ABIMEE;
		sqlite3_finalize(s);
	}
	sqlite3_close(d);
	return e;
}

/* La base abîmée et ses fichiers WAL, renommés à côté ; jamais effacés. */
static bool mettre_de_cote(zct *t, char *nom, size_t n)
{
	char date[32], de[480], vers[520];
	time_t maintenant = time(NULL);
	struct tm tm;
	localtime_r(&maintenant, &tm);
	strftime(date, sizeof(date), "%Y%m%d-%H%M%S", &tm);
	snprintf(nom, n, NOM_BASE ".abimee-%s", date);
	static const char *const suffixes[] = { "", "-wal", "-shm" };
	for (int i = 0; i < 3; i++) {
		snprintf(de, sizeof(de), "%s%s", t->base, suffixes[i]);
		snprintf(vers, sizeof(vers), "%s/%s%s", t->dossier, nom, suffixes[i]);
		if (access(de, F_OK) == 0 && rename(de, vers) != 0)
			return false;
	}
	return true;
}

int zct_ouvrir(zct **out, const struct zct_options *o)
{
	static const struct zct_options defauts;
	zct *t = calloc(1, sizeof(*t));
	int rc;

	*out = NULL;
	if (!t)
		return ZCT_ERREUR;
	if (!o)
		o = &defauts;
	t->ino = -1;
	t->maintenant = o->maintenant;
	if (o->dossier)
		snprintf(t->dossier, sizeof(t->dossier), "%s", o->dossier);
	else
		chemin_par_defaut(t->dossier, sizeof(t->dossier));
	snprintf(t->depot_appels, sizeof(t->depot_appels), "%s", o->depot_appels ? o->depot_appels : ZCT_DEPOT_APPELS);
	snprintf(t->depot_sms, sizeof(t->depot_sms), "%s", o->depot_sms ? o->depot_sms : ZCT_DEPOT_SMS);
	if (o->ancien)
		snprintf(t->ancien, sizeof(t->ancien), "%s", o->ancien);
	else
		snprintf(t->ancien, sizeof(t->ancien), "%s/.local/share/ztmetro", getenv("HOME") ? getenv("HOME") : "");

	mode_t masque = umask(077);	/* base, -wal et -shm naissent en 0600 */
	rc = ZCT_ERREUR;
	if (!zc_creer_dossier(t->dossier) || chmod(t->dossier, 0700) != 0) {
		snprintf(t->erreur, sizeof(t->erreur), "dossier %.150s : %s", t->dossier, strerror(errno));
		goto rate;
	}
	snprintf(t->base, sizeof(t->base), "%s/" NOM_BASE, t->dossier);
	/* En attendant la correction de zc_base (docs/versions/06-s21-zc-base-course.diff,
	 * demandée au shell 6) : journal_mode = WAL rend BUSY sans attendre quand
	 * plusieurs programmes ouvrent ensemble une base neuve (56 ouvertures sur 800
	 * au banc). Le mode WAL est gardé dans le fichier : passé ici avec reprise,
	 * zc_base le trouve déjà fait. À RETIRER dès que zc_base reprend lui-même. */
	{
		sqlite3 *pre = NULL;
		if (sqlite3_open_v2(t->base, &pre, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL) == SQLITE_OK) {
			for (int i = 0; i <= 200; i++) {
				int r = sqlite3_exec(pre, "PRAGMA journal_mode = WAL", NULL, NULL, NULL);
				if ((r & 0xff) != SQLITE_BUSY)
					break;
				usleep(10000);
			}
		}
		sqlite3_close(pre);
	}
	switch (zc_base_ouvrir_chemin(&base_telephonie, t->base, &t->db)) {
	case ZC_BASE_OK:
		break;
	case ZC_BASE_PLUS_RECENTE:
		/* jamais d'écriture dans une base que ce programme ne connaît pas */
		t->lecture_seule = true;
		zct__exec(t, "PRAGMA query_only = ON");
		snprintf(t->erreur, sizeof(t->erreur), "base plus récente que ce programme (version %d) : lecture seule",
				ZCT_VERSION);
		zct_meta_lire(t, "indicatif", t->indicatif, sizeof(t->indicatif));
		umask(masque);
		surveiller(t);
		*out = t;
		return ZCT_TROP_RECENTE;
	default:
		switch (examiner(t->base)) {
		case EX_ABIMEE: {
			/* revue du shell 2, défaut 2 : mise de côté, base neuve, reprise refaite
			 * depuis les fichiers de la 0.5 et les dépôts de zmodemd */
			char nom[96];
			if (!mettre_de_cote(t, nom, sizeof(nom)) ||
					zc_base_ouvrir_chemin(&base_telephonie, t->base, &t->db) != ZC_BASE_OK) {
				snprintf(t->erreur, sizeof(t->erreur), "base abîmée, pas remplacée");
				goto rate;
			}
			sqlite3_extended_result_codes(t->db, 1);
			zct_meta_ecrire(t, "abimee", nom);	/* l'appli le dit une fois (zct_base_abimee) */
			break;
		}
		case EX_LISIBLE:
			/* revue du shell 2, défaut 3 : la nôtre, mais pas inscriptible : lue quand même */
			if (sqlite3_open_v2(t->base, &t->db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) {
				snprintf(t->erreur, sizeof(t->erreur), "base illisible");
				goto rate;
			}
			sqlite3_busy_timeout(t->db, 2000);
			sqlite3_extended_result_codes(t->db, 1);
			t->lecture_seule = true;
			zct__exec(t, "PRAGMA foreign_keys = ON");
			snprintf(t->erreur, sizeof(t->erreur), "base pas inscriptible : lecture seule");
			zct_meta_lire(t, "indicatif", t->indicatif, sizeof(t->indicatif));
			umask(masque);
			surveiller(t);
			*out = t;
			return ZCT_OK;
		default:
			snprintf(t->erreur, sizeof(t->erreur), "%.180s n'est pas une base de téléphonie", t->base);
			goto rate;
		}
		break;
	}
	if (t->db)
		sqlite3_extended_result_codes(t->db, 1);
	if (t->db && sqlite3_db_readonly(t->db, "main") == 1) {
		/* SQLite l'a ouverte en lecture sans le dire (fichier pas inscriptible) */
		t->lecture_seule = true;
		zct__exec(t, "PRAGMA query_only = ON");
		snprintf(t->erreur, sizeof(t->erreur), "base pas inscriptible : lecture seule");
		zct_meta_lire(t, "indicatif", t->indicatif, sizeof(t->indicatif));
		umask(masque);
		surveiller(t);
		*out = t;
		return ZCT_OK;
	}

	/* L'indicatif par défaut (question 6 de l'étude) : celui demandé ; sinon le
	 * pays de la carte, que zmodemd publie (sim_country, ou mcc), qui remplace
	 * celui pris de la région du système ; sinon celui que la base a déjà (ses
	 * clés en dépendent) ; sinon la région du système. D'où il vient est gardé
	 * (meta indicatif_source). */
	char garde[8] = "", source[12] = "";
	bool connu = zct_meta_lire(t, "indicatif", garde, sizeof(garde)) == ZCT_OK;
	zct_meta_lire(t, "indicatif_source", source, sizeof(source));
	const char *voulu = o->indicatif, *depuis = "option";
	if (!voulu) {
		struct zct_modem m;
		zct_modem_lire(&m, NULL);
		const char *carte = m.pays[0] ? zct_indicatif_de(m.pays) : "";
		if (carte[0] && (!connu || strcmp(source, "carte") || strcmp(carte, garde))) {
			voulu = carte;
			depuis = "carte";
		} else if (!connu) {
			const char *l = getenv("LC_ALL");
			if (!l || !l[0])
				l = getenv("LANG");
			voulu = zct_indicatif_de(l);
			depuis = "region";
		}
	}
	snprintf(t->indicatif, sizeof(t->indicatif), "%s", connu ? garde : "");
	/* Les écritures de l'ouverture (indicatif, clés, reprise, rangement) ne
	 * l'empêchent jamais : ce qui est déjà rangé reste lisible ; l'erreur
	 * reste dans zct_erreur, la reprise se refait à la prochaine ouverture et
	 * le rangement au prochain changement d'un dépôt (revue du shell 2, défaut 3). */
	char erreur[sizeof(t->erreur)] = "";
	if (voulu && (!connu || strcmp(voulu, garde) || strcmp(source, depuis))) {
		if ((!connu || strcmp(voulu, garde)) && zct_indicatif_poser(t, voulu) != ZCT_OK)
			snprintf(erreur, sizeof(erreur), "%s", t->erreur);
		else if (!t->lecture_seule)
			zct_meta_ecrire(t, "indicatif_source", depuis);
	}
	if (zct__cles_a_jour(t) != ZCT_OK && !erreur[0])
		snprintf(erreur, sizeof(erreur), "%s", t->erreur);
	if (t->ancien[0] && !zct_reprise_faite(t) && zct_reprendre(t, NULL) != ZCT_OK && !erreur[0])
		snprintf(erreur, sizeof(erreur), "%s", t->erreur);
	if (zct_ranger(t, NULL) == ZCT_ERREUR && !erreur[0])
		snprintf(erreur, sizeof(erreur), "%s", t->erreur);
	snprintf(t->erreur, sizeof(t->erreur), "%s", erreur);
	if (erreur[0])
		fprintf(stderr, "zct : %s\n", erreur);
	umask(masque);
	surveiller(t);
	zc_base_a_change(t->db);	/* ce qui vient d'être écrit ici ne compte pas */
	*out = t;
	return ZCT_OK;
rate:
	umask(masque);
	fprintf(stderr, "zct : %s\n", t->erreur);
	if (t->db)
		zc_base_fermer(t->db);
	free(t);
	return rc;
}

void zct_fermer(zct *t)
{
	if (!t)
		return;
	if (t->ino >= 0)
		close(t->ino);
	if (t->db)
		zc_base_fermer(t->db);	/* point de contrôle du WAL, puis fermeture */
	free(t);
}

int zct_fd(zct *t)
{
	return t->ino;
}

static const char *nom_de(const char *chemin)
{
	const char *b = strrchr(chemin, '/');
	return b ? b + 1 : chemin;
}

int zct_evenements(zct *t)
{
	char tampon[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
	bool base = false;
	int ev = 0;
	if (t->ino < 0)
		return 0;
	for (;;) {
		ssize_t n = read(t->ino, tampon, sizeof(tampon));
		if (n <= 0)
			break;
		for (char *p = tampon; p < tampon + n;) {
			const struct inotify_event *e = (const struct inotify_event *)p;
			const char *nom = e->len ? e->name : "";
			if (e->wd == t->wd_base && !strncmp(nom, NOM_BASE, sizeof(NOM_BASE) - 1))
				base = true;
			if (e->wd == t->wd_appels && !strcmp(nom, nom_de(t->depot_appels)))
				ev |= ZCT_EV_DEPOT;
			if (e->wd == t->wd_sms && !strcmp(nom, nom_de(t->depot_sms)))
				ev |= ZCT_EV_DEPOT;
			p += sizeof(*e) + e->len;
		}
	}
	if (base) {
		/* ne change que si une AUTRE connexion a validé une écriture */
		if (zc_base_a_change(t->db))
			ev |= ZCT_EV_BASE;
	}
	return ev;
}

bool zct_base_abimee(zct *t, char *nom, size_t n)
{
	char v[96] = "";
	if (zct_meta_lire(t, "abimee", v, sizeof(v)) != ZCT_OK || !v[0])
		return false;
	if (nom && n)
		snprintf(nom, n, "%s", v);
	return true;
}

int zct_base_abimee_vue(zct *t)
{
	sqlite3_stmt *s;
	if (t->lecture_seule)
		return ZCT_REFUS;
	s = zct__prep(t, "DELETE FROM meta WHERE cle = 'abimee'");
	return zct__faire(t, s);
}
