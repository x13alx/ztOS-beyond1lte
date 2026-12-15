// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, la base SQLite (etude-06-horloge.md 3.4 et § 9 ; règles communes
 * de etude-06-applis-synthese.md 2.2).
 *
 * zalarmd en est le seul écrivain ; les applis passent par le socket. La
 * base est ouverte le temps d'une écriture puis refermée : aucune base
 * ouverte au repos. Ouverture par la pièce commune zc-base (shell 6).
 *
 *   ~/.local/share/ztos/zalarmd/zalarmd.db   dossier 0700, fichier 0600
 *   WAL, synchronous=FULL (une alarme réglée survit à une coupure)
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "zalarmd.h"
#include "zc-base.h"
#include "zc-util.h"

static const char schema_1[] =
	"CREATE TABLE alarme ("
	" id INTEGER PRIMARY KEY AUTOINCREMENT,"
	" proprio TEXT NOT NULL DEFAULT '" ZA_PROPRIO_DEFAUT "',"
	" cle TEXT NOT NULL,"
	" classe TEXT NOT NULL DEFAULT 'alarme'"
	"  CHECK (classe IN ('alarme', 'rappel', 'silencieux')),"
	" heure INTEGER NOT NULL CHECK (heure BETWEEN 0 AND 23),"
	" minute INTEGER NOT NULL CHECK (minute BETWEEN 0 AND 59),"
	" jours INTEGER NOT NULL DEFAULT 0 CHECK (jours BETWEEN 0 AND 127),"
	" date_locale INTEGER NOT NULL DEFAULT 0,"
	" libelle TEXT NOT NULL DEFAULT '',"
	" texte TEXT NOT NULL DEFAULT '',"
	" active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),"
	" son TEXT NOT NULL DEFAULT '',"
	" vibration INTEGER NOT NULL DEFAULT 1 CHECK (vibration IN (0, 1)),"
	" report_min INTEGER NOT NULL DEFAULT 10 CHECK (report_min BETWEEN 0 AND 60),"
	" report_le INTEGER NOT NULL DEFAULT 0,"
	" origine_le INTEGER NOT NULL DEFAULT 0,"
	" sonne_le INTEGER NOT NULL DEFAULT 0,"
	" arme_le INTEGER NOT NULL,"
	" traite_le INTEGER NOT NULL DEFAULT 0,"
	" modifie_le INTEGER NOT NULL,"
	" UNIQUE (proprio, cle));"
	"CREATE TABLE minuteur ("
	" id INTEGER PRIMARY KEY AUTOINCREMENT,"
	" proprio TEXT NOT NULL DEFAULT '" ZA_PROPRIO_DEFAUT "',"
	" cle TEXT NOT NULL,"
	" libelle TEXT NOT NULL DEFAULT '',"
	" duree_s INTEGER NOT NULL CHECK (duree_s BETWEEN 1 AND 359999),"
	" etat INTEGER NOT NULL DEFAULT 0 CHECK (etat BETWEEN 0 AND 3),"
	" restant_ms INTEGER NOT NULL DEFAULT 0,"
	" fin_boot_ms INTEGER NOT NULL DEFAULT 0,"
	" demarrage TEXT NOT NULL DEFAULT '',"
	" fin_utc INTEGER NOT NULL DEFAULT 0,"
	" sonne_le INTEGER NOT NULL DEFAULT 0,"
	" rang INTEGER NOT NULL DEFAULT 0,"
	" UNIQUE (proprio, cle));";

static sqlite3 *base;
static char chemin[600];
static long long suite_alarme, suite_minuteur;	/* plus grand id jamais donné */

static void dit(const char *quoi)
{
	fprintf(stderr, "zalarmd: base : %s : %s\n", quoi, base ? sqlite3_errmsg(base) : "fermée");
}

/* le pas de migration 0 -> 1 : le schéma de départ (zc-base l'enrobe d'une transaction) */
static int etape_1(sqlite3 *db)
{
	return sqlite3_exec(db, schema_1, NULL, NULL, NULL);
}

static const zc_migration etapes[] = { etape_1 };

static const struct zc_base description = {
	.appli = "zalarmd", .nom = "zalarmd", .application_id = ZA_APPLICATION_ID,
	.durable = true,	/* une alarme réglée survit à une coupure */
	.etapes = etapes, .n_etapes = ZA_SCHEMA,
};

const char *za_base_chemin(void)
{
	if (!chemin[0] && !zc_chemin_donnees(chemin, sizeof(chemin), "zalarmd", "zalarmd.db"))
		chemin[0] = 0;
	return chemin;
}

static int execute(const char *sql)
{
	if (zc_base_faire(base, sql) != SQLITE_OK) {
		dit(sql);
		return -1;
	}
	return 0;
}

static long long un_entier(const char *sql)
{
	int64_t v = 0;

	zc_base_entier(base, sql, &v);
	return (long long)v;
}

/*
 * Ouvre la base par la pièce commune zc-base (emplacement, droits, WAL,
 * synchronous=FULL, application_id, migrations). 0 : ouverte ; -1 :
 * erreur ; -2 : schéma plus récent que ce programme (on n'y écrit jamais :
 * la connexion en lecture seule est refermée tout de suite).
 * Sans effet si elle est déjà ouverte.
 */
int za_base_ouvre(void)
{
	enum zc_base_etat e;

	if (base)
		return 0;
	if (!za_base_chemin()[0])
		return -1;
	e = zc_base_ouvrir_chemin(&description, chemin, &base);
	if (e == ZC_BASE_PLUS_RECENTE) {
		fprintf(stderr, "zalarmd: base : schéma plus récent que ce programme (%d)\n", ZA_SCHEMA);
		za_base_ferme();
		return -2;
	}
	if (e != ZC_BASE_OK) {
		base = NULL;
		fprintf(stderr, "zalarmd: base : %s ne s'ouvre pas\n", chemin);
		return -1;
	}
	return 0;
}

void za_base_ferme(void)
{
	zc_base_fermer(base);	/* point de contrôle du WAL, puis fermeture */
	base = NULL;
}

/*
 * La base illisible est mise de côté, jamais supprimée (décision de x13alx :
 * ne jamais supprimer ses données) : zalarmd.db, et ses -wal et -shm s'ils
 * sont là, renommés en zalarmd.db.abimee-<époque>(-wal, -shm), dans le même
 * dossier. Rend 0 et le chemin donné à la base ; -1 si le renommage échoue.
 */
int za_base_met_de_cote(char *mise, size_t taille)
{
	static const char *const suites[] = { "-wal", "-shm" };
	char de[700], vers[700];
	long long t = (long long)time(NULL);

	za_base_ferme();
	if (!za_base_chemin()[0])
		return -1;
	snprintf(mise, taille, "%s.abimee-%lld", chemin, t);
	if (rename(chemin, mise) < 0) {
		fprintf(stderr, "zalarmd: base : mise de côté refusée (%s) : %s\n", chemin, strerror(errno));
		return -1;
	}
	for (unsigned i = 0; i < sizeof(suites) / sizeof(suites[0]); i++) {
		snprintf(de, sizeof(de), "%s%s", chemin, suites[i]);
		snprintf(vers, sizeof(vers), "%s%s", mise, suites[i]);
		if (rename(de, vers) < 0 && errno != ENOENT)
			fprintf(stderr, "zalarmd: base : %s non déplacé : %s\n", de, strerror(errno));
	}
	return 0;
}

int za_base_debut(void)
{
	return za_base_ouvre() ? -1 : execute("BEGIN IMMEDIATE");
}

int za_base_fin(bool valide)
{
	return base ? execute(valide ? "COMMIT" : "ROLLBACK") : -1;
}

static void texte(sqlite3_stmt *st, int col, char *out, size_t taille)
{
	const unsigned char *s = sqlite3_column_text(st, col);

	snprintf(out, taille, "%s", s ? (const char *)s : "");
}

/* Lit tout. Les lignes d'une classe que ce programme ne sait pas sonner sont laissées en base. */
int za_base_charge(struct za_alarme *a, int max_a, int *n_a,
		   struct za_minuteur *m, int max_m, int *n_m)
{
	sqlite3_stmt *st = NULL;
	int rc;

	*n_a = *n_m = 0;
	if (za_base_ouvre())
		return -1;
	/* une base abîmée se dit tout de suite, au lieu de charger une partie (Z4) */
	if (sqlite3_prepare_v2(base, "PRAGMA quick_check", -1, &st, NULL) != SQLITE_OK
	    || sqlite3_step(st) != SQLITE_ROW || !sqlite3_column_text(st, 0)
	    || strcmp((const char *)sqlite3_column_text(st, 0), "ok")) {
		sqlite3_finalize(st);
		dit("contrôle de la base (quick_check)");
		return -1;
	}
	sqlite3_finalize(st);
	if (sqlite3_prepare_v2(base,
			"SELECT id, proprio, cle, heure, minute, jours, date_locale, libelle, texte, son,"
			" active, vibration, report_min, report_le, origine_le, sonne_le, arme_le,"
			" traite_le, modifie_le FROM alarme WHERE classe = 'alarme' ORDER BY id",
			-1, &st, NULL) != SQLITE_OK) {
		dit("lecture des alarmes");
		return -1;
	}
	while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
		struct za_alarme *x;

		if (*n_a >= max_a)
			continue;	/* au-delà de la limite : laissées en base, pas une faute */
		x = &a[(*n_a)++];

		memset(x, 0, sizeof(*x));
		x->id = sqlite3_column_int64(st, 0);
		texte(st, 1, x->proprio, sizeof(x->proprio));
		texte(st, 2, x->cle, sizeof(x->cle));
		x->heure = sqlite3_column_int(st, 3);
		x->minute = sqlite3_column_int(st, 4);
		x->jours = sqlite3_column_int(st, 5);
		x->date = sqlite3_column_int(st, 6);
		texte(st, 7, x->libelle, sizeof(x->libelle));
		texte(st, 8, x->texte, sizeof(x->texte));
		texte(st, 9, x->son, sizeof(x->son));
		x->active = sqlite3_column_int(st, 10);
		x->vibration = sqlite3_column_int(st, 11);
		x->report_min = sqlite3_column_int(st, 12);
		x->report_le = sqlite3_column_int64(st, 13);
		x->origine_le = sqlite3_column_int64(st, 14);
		x->sonne_le = sqlite3_column_int64(st, 15);
		x->arme_le = sqlite3_column_int64(st, 16);
		x->traite_le = sqlite3_column_int64(st, 17);
		x->modifie_le = sqlite3_column_int64(st, 18);
	}
	sqlite3_finalize(st);
	if (rc != SQLITE_DONE) {
		dit("lecture des alarmes, interrompue");
		return -1;
	}
	if (sqlite3_prepare_v2(base,
			"SELECT id, proprio, cle, libelle, duree_s, etat, restant_ms, fin_boot_ms,"
			" demarrage, fin_utc, sonne_le, rang FROM minuteur ORDER BY rang, id",
			-1, &st, NULL) != SQLITE_OK) {
		dit("lecture des minuteurs");
		return -1;
	}
	while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
		struct za_minuteur *x;

		if (*n_m >= max_m)
			continue;
		x = &m[(*n_m)++];

		memset(x, 0, sizeof(*x));
		x->id = sqlite3_column_int64(st, 0);
		texte(st, 1, x->proprio, sizeof(x->proprio));
		texte(st, 2, x->cle, sizeof(x->cle));
		texte(st, 3, x->libelle, sizeof(x->libelle));
		x->duree_s = sqlite3_column_int(st, 4);
		x->etat = sqlite3_column_int(st, 5);
		x->restant_ms = sqlite3_column_int64(st, 6);
		x->fin_boot_ms = sqlite3_column_int64(st, 7);
		texte(st, 8, x->demarrage, sizeof(x->demarrage));
		x->fin_utc = sqlite3_column_int64(st, 9);
		x->sonne_le = sqlite3_column_int64(st, 10);
		x->rang = sqlite3_column_int(st, 11);
	}
	sqlite3_finalize(st);
	if (rc != SQLITE_DONE) {
		dit("lecture des minuteurs, interrompue");
		return -1;
	}
	/* les identifiants ne sont jamais redonnés : un écran de sonnerie resté
	 * ouvert ne peut pas viser une autre alarme que la sienne */
	suite_alarme = un_entier("SELECT COALESCE(MAX(seq), 0) FROM sqlite_sequence WHERE name = 'alarme'");
	suite_minuteur = un_entier("SELECT COALESCE(MAX(seq), 0) FROM sqlite_sequence WHERE name = 'minuteur'");
	return 0;
}

static int fini(sqlite3_stmt *st, const char *quoi)
{
	int r = sqlite3_step(st);

	sqlite3_finalize(st);
	if (r != SQLITE_DONE) {
		dit(quoi);
		return -1;
	}
	return 0;
}

/* Crée (id nul : l'id est donné ici, et la clé si elle est vide) ou remplace. */
int za_base_ecrit_alarme(struct za_alarme *a)
{
	sqlite3_stmt *st = NULL;
	bool neuve = !a->id;
	int i = 1;

	if (za_base_ouvre())
		return -1;
	if (neuve) {
		a->id = suite_alarme + 1;
		if (!a->cle[0])
			snprintf(a->cle, sizeof(a->cle), "#%lld", a->id);
	}
	if (sqlite3_prepare_v2(base,
			"INSERT INTO alarme (id, proprio, cle, heure, minute, jours, date_locale, libelle,"
			" texte, son, active, vibration, report_min, report_le, origine_le, sonne_le,"
			" arme_le, traite_le, modifie_le)"
			" VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)"
			" ON CONFLICT (id) DO UPDATE SET proprio = excluded.proprio, cle = excluded.cle,"
			" heure = excluded.heure, minute = excluded.minute, jours = excluded.jours,"
			" date_locale = excluded.date_locale, libelle = excluded.libelle,"
			" texte = excluded.texte, son = excluded.son, active = excluded.active,"
			" vibration = excluded.vibration, report_min = excluded.report_min,"
			" report_le = excluded.report_le, origine_le = excluded.origine_le,"
			" sonne_le = excluded.sonne_le, arme_le = excluded.arme_le,"
			" traite_le = excluded.traite_le, modifie_le = excluded.modifie_le",
			-1, &st, NULL) != SQLITE_OK) {
		dit("écriture d'une alarme");
		if (neuve)
			a->id = 0;
		return -1;
	}
	sqlite3_bind_int64(st, i++, a->id);
	sqlite3_bind_text(st, i++, a->proprio, -1, SQLITE_STATIC);
	sqlite3_bind_text(st, i++, a->cle, -1, SQLITE_STATIC);
	sqlite3_bind_int(st, i++, a->heure);
	sqlite3_bind_int(st, i++, a->minute);
	sqlite3_bind_int(st, i++, a->jours);
	sqlite3_bind_int(st, i++, a->date);
	sqlite3_bind_text(st, i++, a->libelle, -1, SQLITE_STATIC);
	sqlite3_bind_text(st, i++, a->texte, -1, SQLITE_STATIC);
	sqlite3_bind_text(st, i++, a->son, -1, SQLITE_STATIC);
	sqlite3_bind_int(st, i++, a->active);
	sqlite3_bind_int(st, i++, a->vibration);
	sqlite3_bind_int(st, i++, a->report_min);
	sqlite3_bind_int64(st, i++, a->report_le);
	sqlite3_bind_int64(st, i++, a->origine_le);
	sqlite3_bind_int64(st, i++, a->sonne_le);
	sqlite3_bind_int64(st, i++, a->arme_le);
	sqlite3_bind_int64(st, i++, a->traite_le);
	sqlite3_bind_int64(st, i++, a->modifie_le);
	if (fini(st, "écriture d'une alarme") < 0) {
		if (neuve)
			a->id = 0;
		return -1;
	}
	if (neuve)
		suite_alarme = a->id;
	return 0;
}

static int supprime(const char *sql, long long id)
{
	sqlite3_stmt *st = NULL;

	if (za_base_ouvre())
		return -1;
	if (sqlite3_prepare_v2(base, sql, -1, &st, NULL) != SQLITE_OK) {
		dit(sql);
		return -1;
	}
	sqlite3_bind_int64(st, 1, id);
	return fini(st, sql);
}

int za_base_supprime_alarme(long long id)
{
	return supprime("DELETE FROM alarme WHERE id = ?", id);
}

int za_base_ecrit_minuteur(struct za_minuteur *m)
{
	sqlite3_stmt *st = NULL;
	bool neuf = !m->id;
	int i = 1;

	if (za_base_ouvre())
		return -1;
	if (neuf) {
		m->id = suite_minuteur + 1;
		if (!m->cle[0])
			snprintf(m->cle, sizeof(m->cle), "#%lld", m->id);
	}
	if (sqlite3_prepare_v2(base,
			"INSERT INTO minuteur (id, proprio, cle, libelle, duree_s, etat, restant_ms,"
			" fin_boot_ms, demarrage, fin_utc, sonne_le, rang) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)"
			" ON CONFLICT (id) DO UPDATE SET proprio = excluded.proprio, cle = excluded.cle,"
			" libelle = excluded.libelle, duree_s = excluded.duree_s, etat = excluded.etat,"
			" restant_ms = excluded.restant_ms, fin_boot_ms = excluded.fin_boot_ms,"
			" demarrage = excluded.demarrage, fin_utc = excluded.fin_utc,"
			" sonne_le = excluded.sonne_le, rang = excluded.rang",
			-1, &st, NULL) != SQLITE_OK) {
		dit("écriture d'un minuteur");
		if (neuf)
			m->id = 0;
		return -1;
	}
	sqlite3_bind_int64(st, i++, m->id);
	sqlite3_bind_text(st, i++, m->proprio, -1, SQLITE_STATIC);
	sqlite3_bind_text(st, i++, m->cle, -1, SQLITE_STATIC);
	sqlite3_bind_text(st, i++, m->libelle, -1, SQLITE_STATIC);
	sqlite3_bind_int(st, i++, m->duree_s);
	sqlite3_bind_int(st, i++, m->etat);
	sqlite3_bind_int64(st, i++, m->restant_ms);
	sqlite3_bind_int64(st, i++, m->fin_boot_ms);
	sqlite3_bind_text(st, i++, m->demarrage, -1, SQLITE_STATIC);
	sqlite3_bind_int64(st, i++, m->fin_utc);
	sqlite3_bind_int64(st, i++, m->sonne_le);
	sqlite3_bind_int(st, i++, m->rang);
	if (fini(st, "écriture d'un minuteur") < 0) {
		if (neuf)
			m->id = 0;
		return -1;
	}
	if (neuf)
		suite_minuteur = m->id;
	return 0;
}

int za_base_supprime_minuteur(long long id)
{
	return supprime("DELETE FROM minuteur WHERE id = ?", id);
}
