// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : la base navigateur.db (étude, 3.4). Historique,
 * favoris, session des onglets ordinaires, téléchargements, autorisations
 * par site, réglages. Ouverte par zc_base_ouvrir (WAL, 0600). Les onglets
 * privés n'y écrivent jamais rien.
 * WebKit garde à part ses cookies, son stockage des sites et son cache.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#include "nav.h"
#include "zc-base.h"

static sqlite3 *db;

static int schema_1(sqlite3 *d)
{
	return zc_base_faire(d,
		"CREATE TABLE pages ("
		" id INTEGER PRIMARY KEY, adresse TEXT NOT NULL UNIQUE,"
		" titre TEXT NOT NULL DEFAULT '', visites INTEGER NOT NULL DEFAULT 0,"
		" derniere INTEGER NOT NULL);"
		"CREATE INDEX pages_derniere ON pages(derniere DESC);"
		"CREATE TABLE visites ("
		" id INTEGER PRIMARY KEY,"
		" page INTEGER NOT NULL REFERENCES pages(id) ON DELETE CASCADE,"
		" quand INTEGER NOT NULL);"
		"CREATE INDEX visites_quand ON visites(quand DESC);"
		"CREATE INDEX visites_page ON visites(page);"
		"CREATE TABLE favoris ("
		" id INTEGER PRIMARY KEY, adresse TEXT NOT NULL UNIQUE,"
		" titre TEXT NOT NULL DEFAULT '', rang INTEGER NOT NULL, ajoute INTEGER NOT NULL);"
		"CREATE TABLE onglets ("
		" id INTEGER PRIMARY KEY, rang INTEGER NOT NULL, adresse TEXT NOT NULL,"
		" titre TEXT NOT NULL DEFAULT '', etat BLOB, vignette TEXT,"
		" courant INTEGER NOT NULL DEFAULT 0, vu INTEGER NOT NULL);"
		"CREATE TABLE telechargements ("
		" id INTEGER PRIMARY KEY, adresse TEXT NOT NULL, chemin TEXT NOT NULL,"
		" type_mime TEXT, recu INTEGER NOT NULL DEFAULT 0, total INTEGER NOT NULL DEFAULT 0,"
		" etat INTEGER NOT NULL, debut INTEGER NOT NULL, fin INTEGER);"
		"CREATE TABLE autorisations ("
		" origine TEXT NOT NULL, quoi TEXT NOT NULL, accord INTEGER NOT NULL,"
		" quand INTEGER NOT NULL, PRIMARY KEY (origine, quoi));"
		"CREATE TABLE reglages (cle TEXT PRIMARY KEY, valeur TEXT NOT NULL);");
}

static const zc_migration etapes[] = { schema_1 };
static const struct zc_base base = {
	.appli = NAV_APPLI, .nom = NAV_APPLI, .application_id = 0x7a4e6176,	/* « zNav » */
	.etapes = etapes, .n_etapes = 1,
};

bool nav_stock_ouvrir(const char *chemin)
{
	if (db)
		return true;
	enum zc_base_etat e = chemin ? zc_base_ouvrir_chemin(&base, chemin, &db) : zc_base_ouvrir(&base, &db);
	if (e == ZC_BASE_PLUS_RECENTE) {
		/* écrite par un navigateur plus récent : on la lit, on n'y écrit pas */
		fprintf(stderr, "ztnavigateur : base plus récente, ouverte en lecture seule\n");
	}
	return e != ZC_BASE_ECHEC && db;
}

void nav_stock_fermer(void)
{
	if (db)
		zc_base_fermer(db);
	db = NULL;
}

bool nav_stock_ouvert(void)
{
	return db != NULL;
}

static sqlite3_stmt *preparer(const char *sql)
{
	sqlite3_stmt *s = NULL;
	if (!db || sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK)
		return NULL;
	return s;
}

/* exécute une requête à paramètres textes (NULL : NULL) et entiers, sans résultat */
static bool faire(const char *sql, const char *t1, const char *t2, int64_t e1)
{
	sqlite3_stmt *s = preparer(sql);
	if (!s)
		return false;
	/* ?1 et ?2 : les textes, ?3 : l'entier (par leur numéro) */
	if (strstr(sql, "?1"))
		sqlite3_bind_text(s, 1, t1, -1, SQLITE_TRANSIENT);
	if (strstr(sql, "?2"))
		sqlite3_bind_text(s, 2, t2, -1, SQLITE_TRANSIENT);
	if (strstr(sql, "?3"))
		sqlite3_bind_int64(s, 3, e1);
	int r = sqlite3_step(s);
	sqlite3_finalize(s);
	return r == SQLITE_DONE || r == SQLITE_ROW;
}

static bool memorisable(const char *adresse)
{
	return adresse && adresse[0] && strncasecmp(adresse, "about:", 6) && strlen(adresse) < NAV_ADRESSE_MAX;
}

void nav_stock_visite(const char *adresse, const char *titre, int64_t quand)
{
	char t[NAV_TITRE_MAX];
	if (!memorisable(adresse))
		return;
	nav_nettoyer(t, sizeof(t), titre ? titre : "");
	zc_base_faire(db, "BEGIN");
	faire("INSERT INTO pages(adresse, titre, visites, derniere) VALUES(?1, ?2, 1, ?3) "
	      "ON CONFLICT(adresse) DO UPDATE SET visites = visites + 1, derniere = ?3, "
	      "titre = CASE WHEN ?2 <> '' THEN ?2 ELSE titre END",
	      adresse, t, quand);
	faire("INSERT INTO visites(page, quand) SELECT id, ?3 FROM pages WHERE adresse = ?1", adresse, NULL, quand);
	zc_base_faire(db, "COMMIT");
}

void nav_stock_titre(const char *adresse, const char *titre)
{
	char t[NAV_TITRE_MAX];
	if (!memorisable(adresse) || !titre)
		return;
	nav_nettoyer(t, sizeof(t), titre);
	if (t[0])
		faire("UPDATE pages SET titre = ?2 WHERE adresse = ?1 AND titre = ''", adresse, t, 0);
}

bool nav_stock_est_favori(const char *adresse)
{
	sqlite3_stmt *s = preparer("SELECT 1 FROM favoris WHERE adresse = ?1");
	if (!s)
		return false;
	sqlite3_bind_text(s, 1, adresse, -1, SQLITE_TRANSIENT);
	bool oui = sqlite3_step(s) == SQLITE_ROW;
	sqlite3_finalize(s);
	return oui;
}

bool nav_stock_favori_basculer(const char *adresse, const char *titre, int64_t quand)
{
	char t[NAV_TITRE_MAX];
	if (!memorisable(adresse))
		return false;
	if (nav_stock_est_favori(adresse)) {
		faire("DELETE FROM favoris WHERE adresse = ?1", adresse, NULL, 0);
		return false;
	}
	nav_nettoyer(t, sizeof(t), titre ? titre : "");
	faire("INSERT INTO favoris(adresse, titre, rang, ajoute) "
	      "VALUES(?1, ?2, (SELECT COALESCE(MAX(rang), 0) + 1 FROM favoris), ?3)",
	      adresse, t, quand);
	return nav_stock_est_favori(adresse);
}

static void copier_ligne(sqlite3_stmt *s, struct nav_ligne *l)
{
	const char *a = (const char *)sqlite3_column_text(s, 0), *t = (const char *)sqlite3_column_text(s, 1);
	snprintf(l->adresse, sizeof(l->adresse), "%s", a ? a : "");
	snprintf(l->titre, sizeof(l->titre), "%s", t ? t : "");
	l->quand = sqlite3_column_int64(s, 2);
	l->favori = sqlite3_column_int(s, 3) != 0;
}

static int lignes(sqlite3_stmt *s, struct nav_ligne *l, int max)
{
	int n = 0;
	if (!s)
		return 0;
	while (n < max && sqlite3_step(s) == SQLITE_ROW)
		copier_ligne(s, &l[n++]);
	sqlite3_finalize(s);
	return n;
}

int nav_stock_suggestions(const char *saisie, struct nav_ligne *l, int max)
{
	char motif[NAV_ADRESSE_MAX + 2];
	size_t k = 0;
	/* « % » et « _ » tapés sont cherchés tels quels (ESCAPE '\') */
	motif[k++] = '%';
	for (const char *p = saisie; *p && k + 3 < sizeof(motif); p++) {
		if (*p == '%' || *p == '_' || *p == '\\')
			motif[k++] = '\\';
		motif[k++] = *p;
	}
	motif[k++] = '%';
	motif[k] = 0;
	sqlite3_stmt *s = preparer(
		"SELECT adresse, titre, quand, favori FROM ("
		" SELECT adresse, titre, ajoute AS quand, 1 AS favori, 1000000 AS poids FROM favoris"
		"  WHERE adresse LIKE ?1 ESCAPE '\\' OR titre LIKE ?1 ESCAPE '\\'"
		" UNION ALL"
		" SELECT adresse, titre, derniere, 0, visites FROM pages"
		"  WHERE (adresse LIKE ?1 ESCAPE '\\' OR titre LIKE ?1 ESCAPE '\\')"
		"  AND adresse NOT IN (SELECT adresse FROM favoris))"
		" ORDER BY poids DESC, quand DESC LIMIT ?2");
	if (!s)
		return 0;
	sqlite3_bind_text(s, 1, motif, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int(s, 2, max);
	return lignes(s, l, max);
}

int nav_stock_historique(struct nav_ligne *l, int max)
{
	sqlite3_stmt *s = preparer(
		"SELECT p.adresse, p.titre, p.derniere, f.id IS NOT NULL FROM pages p"
		" LEFT JOIN favoris f ON f.adresse = p.adresse ORDER BY p.derniere DESC LIMIT ?1");
	if (!s)
		return 0;
	sqlite3_bind_int(s, 1, max);
	return lignes(s, l, max);
}

int nav_stock_favoris(struct nav_ligne *l, int max)
{
	sqlite3_stmt *s = preparer("SELECT adresse, titre, ajoute, 1 FROM favoris ORDER BY rang LIMIT ?1");
	if (!s)
		return 0;
	sqlite3_bind_int(s, 1, max);
	return lignes(s, l, max);
}

bool nav_stock_retirer_page(const char *adresse)
{
	return faire("DELETE FROM pages WHERE adresse = ?1", adresse, NULL, 0);
}

void nav_stock_purger(int64_t avant)
{
	zc_base_faire(db, "BEGIN");
	faire("DELETE FROM visites WHERE quand < ?3", NULL, NULL, avant);
	faire("DELETE FROM pages WHERE derniere < ?3", NULL, NULL, avant);
	zc_base_faire(db, "COMMIT");
}

void nav_stock_effacer_historique(void)
{
	zc_base_faire(db, "DELETE FROM visites; DELETE FROM pages;");
}

/* ---- téléchargements ---- */

int64_t nav_stock_telech_debut(const char *adresse, const char *chemin, int64_t quand)
{
	sqlite3_stmt *s = preparer("INSERT INTO telechargements(adresse, chemin, etat, debut) VALUES(?1, ?2, 0, ?3)");
	if (!s)
		return 0;
	sqlite3_bind_text(s, 1, adresse ? adresse : "", -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(s, 2, chemin ? chemin : "", -1, SQLITE_TRANSIENT);
	sqlite3_bind_int64(s, 3, quand);
	int r = sqlite3_step(s);
	sqlite3_finalize(s);
	return r == SQLITE_DONE ? sqlite3_last_insert_rowid(db) : 0;
}

void nav_stock_telech_maj(int64_t id, uint64_t recu, uint64_t total, int etat, int64_t fin)
{
	sqlite3_stmt *s = preparer("UPDATE telechargements SET recu = ?1, total = ?2, etat = ?3, fin = ?4 WHERE id = ?5");
	if (!s || id <= 0) {
		sqlite3_finalize(s);
		return;
	}
	sqlite3_bind_int64(s, 1, (sqlite3_int64)recu);
	sqlite3_bind_int64(s, 2, (sqlite3_int64)total);
	sqlite3_bind_int(s, 3, etat);
	if (fin)
		sqlite3_bind_int64(s, 4, fin);
	else
		sqlite3_bind_null(s, 4);
	sqlite3_bind_int64(s, 5, id);
	sqlite3_step(s);
	sqlite3_finalize(s);
}

int nav_stock_telechargements(struct nav_telech *t, int max)
{
	sqlite3_stmt *s = preparer("SELECT id, adresse, chemin, recu, total, etat, debut, COALESCE(fin, 0)"
				   " FROM telechargements ORDER BY debut DESC, id DESC LIMIT ?1");
	int n = 0;
	if (!s)
		return 0;
	sqlite3_bind_int(s, 1, max);
	while (n < max && sqlite3_step(s) == SQLITE_ROW) {
		struct nav_telech *e = &t[n++];
		e->id = sqlite3_column_int64(s, 0);
		snprintf(e->adresse, sizeof(e->adresse), "%s", (const char *)sqlite3_column_text(s, 1));
		snprintf(e->chemin, sizeof(e->chemin), "%s", (const char *)sqlite3_column_text(s, 2));
		e->recu = (uint64_t)sqlite3_column_int64(s, 3);
		e->total = (uint64_t)sqlite3_column_int64(s, 4);
		e->etat = sqlite3_column_int(s, 5);
		e->debut = sqlite3_column_int64(s, 6);
		e->fin = sqlite3_column_int64(s, 7);
	}
	sqlite3_finalize(s);
	return n;
}

void nav_stock_telech_interrompus(void)
{
	zc_base_faire(db, "UPDATE telechargements SET etat = 2 WHERE etat = 0");
}

/* ---- réglages : clé, valeur texte ---- */

static bool lire(const char *cle, char *v, size_t n)
{
	sqlite3_stmt *s = preparer("SELECT valeur FROM reglages WHERE cle = ?1");
	if (!s)
		return false;
	sqlite3_bind_text(s, 1, cle, -1, SQLITE_STATIC);
	bool oui = sqlite3_step(s) == SQLITE_ROW;
	if (oui)
		snprintf(v, n, "%s", (const char *)sqlite3_column_text(s, 0));
	sqlite3_finalize(s);
	return oui;
}

static void lire_bool(const char *cle, bool *b)
{
	char v[8];
	if (lire(cle, v, sizeof(v)))
		*b = v[0] == '1';
}

static void lire_entier(const char *cle, int *e, int min, int max)
{
	char v[16];
	if (lire(cle, v, sizeof(v))) {
		int x = atoi(v);
		if (x >= min && x <= max)
			*e = x;	/* hors bornes (base abîmée) : la valeur par défaut reste */
	}
}

void nav_stock_reglages_lire(struct nav_reglages *r)
{
	char v[64];
	nav_reglages_defaut(r);
	if (lire("moteur", v, sizeof(v)) && nav_moteur_par_nom(v) >= 0)
		r->moteur = nav_moteur_par_nom(v);
	lire_bool("suggestions_moteur", &r->suggestions_moteur);
	lire_entier("demarrage", &r->demarrage, NAV_DEMARRAGE_SESSION, NAV_DEMARRAGE_VIERGE);
	lire_entier("barre", &r->barre, NAV_BARRE_BAS, NAV_BARRE_AUTO);
	lire_bool("pisteurs", &r->pisteurs);
	lire_bool("publicites", &r->publicites);
	lire_bool("javascript", &r->javascript);
	lire_bool("mobile", &r->mobile);
	lire_entier("texte", &r->texte, NAV_TEXTE_MIN, NAV_TEXTE_MAX);
	lire_entier("historique_jours", &r->historique_jours, 0, 3650);
}

static void ecrire(const char *cle, const char *valeur)
{
	faire("INSERT INTO reglages(cle, valeur) VALUES(?1, ?2) "
	      "ON CONFLICT(cle) DO UPDATE SET valeur = ?2", cle, valeur, 0);
}

static void ecrire_entier(const char *cle, int e)
{
	char v[16];
	snprintf(v, sizeof(v), "%d", e);
	ecrire(cle, v);
}

void nav_stock_reglages_ecrire(const struct nav_reglages *r)
{
	if (!db)
		return;
	zc_base_faire(db, "BEGIN");
	ecrire("moteur", nav_moteurs[r->moteur >= 0 && r->moteur < nav_n_moteurs ? r->moteur : 0].nom);
	ecrire_entier("suggestions_moteur", r->suggestions_moteur);
	ecrire_entier("demarrage", r->demarrage);
	ecrire_entier("barre", r->barre);
	ecrire_entier("pisteurs", r->pisteurs);
	ecrire_entier("publicites", r->publicites);
	ecrire_entier("javascript", r->javascript);
	ecrire_entier("mobile", r->mobile);
	ecrire_entier("texte", r->texte);
	ecrire_entier("historique_jours", r->historique_jours);
	zc_base_faire(db, "COMMIT");
}

/* ---- la session ---- */

void nav_stock_session_ecrire(const struct nav_onglets *o)
{
	if (!db)
		return;
	zc_base_faire(db, "BEGIN");
	zc_base_faire(db, "DELETE FROM onglets");
	sqlite3_stmt *s = preparer("INSERT INTO onglets(rang, adresse, titre, etat, courant, vu) VALUES(?1, ?2, ?3, ?4, ?5, ?6)");
	for (int i = 0, rang = 0; s && i < o->n; i++) {
		const struct nav_onglet *t = &o->t[i];
		if (t->prive)
			continue;	/* rien d'un onglet privé, jamais */
		sqlite3_reset(s);
		sqlite3_bind_int(s, 1, rang++);
		sqlite3_bind_text(s, 2, t->adresse, -1, SQLITE_STATIC);
		sqlite3_bind_text(s, 3, t->titre, -1, SQLITE_STATIC);
		if (t->etat && t->n_etat)
			sqlite3_bind_blob(s, 4, t->etat, (int)t->n_etat, SQLITE_STATIC);
		else
			sqlite3_bind_null(s, 4);
		sqlite3_bind_int(s, 5, i == o->courant);
		sqlite3_bind_int64(s, 6, (sqlite3_int64)t->vu);
		sqlite3_step(s);
	}
	sqlite3_finalize(s);
	zc_base_faire(db, "COMMIT");
}

void nav_stock_session_lire(struct nav_onglets *o)
{
	sqlite3_stmt *s = preparer("SELECT adresse, titre, etat, courant FROM onglets ORDER BY rang");
	int courant = -1;
	while (s && sqlite3_step(s) == SQLITE_ROW) {
		int r = nav_onglet_ouvrir(o, false, (const char *)sqlite3_column_text(s, 0));
		if (r < 0)
			break;
		struct nav_onglet *t = &o->t[r];
		nav_nettoyer(t->titre, sizeof(t->titre), (const char *)sqlite3_column_text(s, 1));
		int n = sqlite3_column_bytes(s, 2);
		if (n > 0 && n < 4 * 1024 * 1024 && (t->etat = malloc((size_t)n))) {
			memcpy(t->etat, sqlite3_column_blob(s, 2), (size_t)n);
			t->n_etat = (size_t)n;
		}
		if (sqlite3_column_int(s, 3))
			courant = r;
	}
	sqlite3_finalize(s);
	if (courant >= 0)
		nav_onglet_montrer(o, courant);
}
