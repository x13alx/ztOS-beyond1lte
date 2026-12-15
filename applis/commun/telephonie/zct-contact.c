// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : les fiches (prénom, nom, surnom, numéros, e-mails, adresses, photo,
 * favori), les listes par tranches, la recherche sans accents, l'appel
 * rapide relié à un numéro de fiche, et le changement d'indicatif.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <ctype.h>
#include <stdlib.h>
#include <string.h>

#include "zct-interne.h"
#include "zc-util.h"

/* ---- la fiche en mémoire -------------------------------------------------- */

void zct_contact_init(struct zct_contact *c)
{
	memset(c, 0, sizeof(*c));
}

void zct_contact_liberer(struct zct_contact *c)
{
	free(c->numeros);
	free(c->courriels);
	free(c->adresses);
	c->numeros = NULL;
	c->courriels = NULL;
	c->adresses = NULL;
	c->n_numeros = c->n_courriels = c->n_adresses = 0;
}

static bool type_parmi(const char *type, const char *const *liste)
{
	for (; *liste; liste++)
		if (type && !strcmp(type, *liste))
			return true;
	return false;
}

static const char *const types_numero[] = { "mobile", "domicile", "travail", "autre", NULL };
static const char *const types_courriel[] = { "personnel", "travail", "autre", NULL };
static const char *const types_adresse[] = { "domicile", "travail", "autre", NULL };

struct zct_numero *zct_contact_ajouter_numero(struct zct_contact *c, const char *type, const char *numero)
{
	struct zct_numero *n = realloc(c->numeros, (size_t)(c->n_numeros + 1) * sizeof(*n));
	if (!n)
		return NULL;
	c->numeros = n;
	n += c->n_numeros++;
	memset(n, 0, sizeof(*n));
	zct__copie(n->type, sizeof(n->type), type_parmi(type, types_numero) ? type : "mobile");
	zct__copie(n->numero, sizeof(n->numero), numero);
	return n;
}

struct zct_courriel *zct_contact_ajouter_courriel(struct zct_contact *c, const char *type, const char *adresse)
{
	struct zct_courriel *n = realloc(c->courriels, (size_t)(c->n_courriels + 1) * sizeof(*n));
	if (!n)
		return NULL;
	c->courriels = n;
	n += c->n_courriels++;
	memset(n, 0, sizeof(*n));
	zct__copie(n->type, sizeof(n->type), type_parmi(type, types_courriel) ? type : "personnel");
	zct__copie(n->adresse, sizeof(n->adresse), adresse);
	return n;
}

struct zct_adresse *zct_contact_ajouter_adresse(struct zct_contact *c, const char *type, const char *libre)
{
	struct zct_adresse *n = realloc(c->adresses, (size_t)(c->n_adresses + 1) * sizeof(*n));
	if (!n)
		return NULL;
	c->adresses = n;
	n += c->n_adresses++;
	memset(n, 0, sizeof(*n));
	zct__copie(n->type, sizeof(n->type), type_parmi(type, types_adresse) ? type : "domicile");
	zct__copie(n->libre, sizeof(n->libre), libre);
	return n;
}

void zct_contact_retirer_numero(struct zct_contact *c, int i)
{
	if (i < 0 || i >= c->n_numeros)
		return;
	memmove(c->numeros + i, c->numeros + i + 1, (size_t)(c->n_numeros - i - 1) * sizeof(*c->numeros));
	c->n_numeros--;
}

void zct_contact_retirer_courriel(struct zct_contact *c, int i)
{
	if (i < 0 || i >= c->n_courriels)
		return;
	memmove(c->courriels + i, c->courriels + i + 1, (size_t)(c->n_courriels - i - 1) * sizeof(*c->courriels));
	c->n_courriels--;
}

void zct_contact_retirer_adresse(struct zct_contact *c, int i)
{
	if (i < 0 || i >= c->n_adresses)
		return;
	memmove(c->adresses + i, c->adresses + i + 1, (size_t)(c->n_adresses - i - 1) * sizeof(*c->adresses));
	c->n_adresses--;
}

void zct_affichage(char *out, size_t n, const struct zct_contact *c)
{
	char a[200];
	if (c->prenom[0] && c->nom[0])
		snprintf(a, sizeof(a), "%s %s", c->prenom, c->nom);
	else if (c->prenom[0] || c->nom[0])
		snprintf(a, sizeof(a), "%s", c->prenom[0] ? c->prenom : c->nom);
	else if (c->surnom[0])
		snprintf(a, sizeof(a), "%s", c->surnom);
	else if (c->societe[0])
		snprintf(a, sizeof(a), "%s", c->societe);
	else if (c->n_numeros && c->numeros[0].numero[0])
		snprintf(a, sizeof(a), "%s", c->numeros[0].numero);
	else if (c->n_courriels && c->courriels[0].adresse[0])
		snprintf(a, sizeof(a), "%s", c->courriels[0].adresse);
	else
		a[0] = 0;
	zct__copie(out, n, a);
}

/* ---- lecture --------------------------------------------------------------- */

int zct_contact_lire(zct *t, int64_t id, struct zct_contact *c)
{
	sqlite3_stmt *s;
	zct_contact_init(c);
	s = zct__prep(t, "SELECT uid, source, etag, prenom, nom, surnom, societe, affichage, note, favori,"
			" photo, photo_source, cree_le, modifie_le FROM contact WHERE id = ? AND supprime_le IS NULL");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) != SQLITE_ROW) {
		sqlite3_finalize(s);
		return ZCT_ABSENT;
	}
	c->id = id;
	zct__colonne(c->uid, sizeof(c->uid), s, 0);
	zct__colonne(c->source, sizeof(c->source), s, 1);
	zct__colonne(c->etag, sizeof(c->etag), s, 2);
	zct__colonne(c->prenom, sizeof(c->prenom), s, 3);
	zct__colonne(c->nom, sizeof(c->nom), s, 4);
	zct__colonne(c->surnom, sizeof(c->surnom), s, 5);
	zct__colonne(c->societe, sizeof(c->societe), s, 6);
	zct__colonne(c->affichage, sizeof(c->affichage), s, 7);
	zct__colonne(c->note, sizeof(c->note), s, 8);
	c->favori = sqlite3_column_int(s, 9) != 0;
	zct__colonne(c->photo, sizeof(c->photo), s, 10);
	zct__colonne(c->photo_source, sizeof(c->photo_source), s, 11);
	c->cree_le = (long)sqlite3_column_int64(s, 12);
	c->modifie_le = (long)sqlite3_column_int64(s, 13);
	sqlite3_finalize(s);

	s = zct__prep(t, "SELECT id, type, numero FROM numero WHERE contact_id = ? ORDER BY rang, id");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_numero *n = zct_contact_ajouter_numero(c, (const char *)sqlite3_column_text(s, 1),
				(const char *)sqlite3_column_text(s, 2));
		if (n)
			n->id = sqlite3_column_int64(s, 0);
	}
	sqlite3_finalize(s);

	s = zct__prep(t, "SELECT id, type, adresse FROM courriel WHERE contact_id = ? ORDER BY rang, id");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_courriel *n = zct_contact_ajouter_courriel(c, (const char *)sqlite3_column_text(s, 1),
				(const char *)sqlite3_column_text(s, 2));
		if (n)
			n->id = sqlite3_column_int64(s, 0);
	}
	sqlite3_finalize(s);

	s = zct__prep(t, "SELECT id, type, rue, code_postal, ville, pays, libre FROM adresse"
			" WHERE contact_id = ? ORDER BY rang, id");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_adresse *n = zct_contact_ajouter_adresse(c, (const char *)sqlite3_column_text(s, 1),
				(const char *)sqlite3_column_text(s, 6));
		if (!n)
			continue;
		n->id = sqlite3_column_int64(s, 0);
		zct__colonne(n->rue, sizeof(n->rue), s, 2);
		zct__colonne(n->code_postal, sizeof(n->code_postal), s, 3);
		zct__colonne(n->ville, sizeof(n->ville), s, 4);
		zct__colonne(n->pays, sizeof(n->pays), s, 5);
	}
	sqlite3_finalize(s);
	return ZCT_OK;
}

/* ---- écriture --------------------------------------------------------------- */

/* Retire d'une table les lignes de la fiche qui ne sont plus dans `gardes`. */
static int purger(zct *t, const char *table, int64_t contact, const int64_t *gardes, int n)
{
	size_t cap = 96 + (size_t)n * 22, o;
	char *sql = malloc(cap);
	if (!sql)
		return ZCT_ERREUR;
	o = (size_t)snprintf(sql, cap, "DELETE FROM %s WHERE contact_id = %lld AND id NOT IN (0", table, (long long)contact);
	for (int i = 0; i < n; i++)
		o += (size_t)snprintf(sql + o, cap - o, ",%lld", (long long)gardes[i]);
	snprintf(sql + o, cap - o, ")");
	int rc = zct__exec(t, sql);
	free(sql);
	return rc;
}

static int numeros_ecrire(zct *t, struct zct_contact *c)
{
	int64_t *gardes = calloc((size_t)c->n_numeros + 1, sizeof(*gardes));
	int n = 0, rc = ZCT_OK, rang = 0;
	if (!gardes)
		return ZCT_ERREUR;
	for (int i = 0; i < c->n_numeros && rc == ZCT_OK; i++) {
		struct zct_numero *x = &c->numeros[i];
		char cle[ZCT_CLE];
		if (!x->numero[0])
			continue;	/* une case laissée vide : le numéro part */
		zct_cle(cle, x->numero, t->indicatif);
		if (x->id) {
			sqlite3_stmt *s = zct__prep(t, "UPDATE numero SET type = ?, numero = ?, cle = ?, rang = ?"
					" WHERE id = ? AND contact_id = ?");
			if (!s) {
				rc = ZCT_ERREUR;
				break;
			}
			ZCT__TXT(s, 1, type_parmi(x->type, types_numero) ? x->type : "mobile");
			ZCT__TXT(s, 2, x->numero);
			ZCT__TXT(s, 3, cle);
			sqlite3_bind_int(s, 4, rang);
			sqlite3_bind_int64(s, 5, x->id);
			sqlite3_bind_int64(s, 6, c->id);
			rc = zct__faire(t, s);
			if (rc == ZCT_OK && sqlite3_changes(t->db) == 0)
				x->id = 0;	/* il n'existe plus : à recréer */
		}
		if (rc == ZCT_OK && !x->id) {
			sqlite3_stmt *s = zct__prep(t, "INSERT INTO numero(contact_id, type, numero, cle, rang)"
					" VALUES(?, ?, ?, ?, ?)");
			if (!s) {
				rc = ZCT_ERREUR;
				break;
			}
			sqlite3_bind_int64(s, 1, c->id);
			ZCT__TXT(s, 2, type_parmi(x->type, types_numero) ? x->type : "mobile");
			ZCT__TXT(s, 3, x->numero);
			ZCT__TXT(s, 4, cle);
			sqlite3_bind_int(s, 5, rang);
			rc = zct__faire(t, s);
			x->id = sqlite3_last_insert_rowid(t->db);
		}
		gardes[n++] = x->id;
		rang++;
	}
	if (rc == ZCT_OK)
		rc = purger(t, "numero", c->id, gardes, n);
	free(gardes);
	return rc;
}

static int courriels_ecrire(zct *t, struct zct_contact *c)
{
	int64_t *gardes = calloc((size_t)c->n_courriels + 1, sizeof(*gardes));
	int n = 0, rc = ZCT_OK, rang = 0;
	if (!gardes)
		return ZCT_ERREUR;
	for (int i = 0; i < c->n_courriels && rc == ZCT_OK; i++) {
		struct zct_courriel *x = &c->courriels[i];
		if (!x->adresse[0])
			continue;
		const char *type = type_parmi(x->type, types_courriel) ? x->type : "personnel";
		if (x->id) {
			sqlite3_stmt *s = zct__prep(t, "UPDATE courriel SET type = ?, adresse = ?, rang = ?"
					" WHERE id = ? AND contact_id = ?");
			if (!s) {
				rc = ZCT_ERREUR;
				break;
			}
			ZCT__TXT(s, 1, type);
			ZCT__TXT(s, 2, x->adresse);
			sqlite3_bind_int(s, 3, rang);
			sqlite3_bind_int64(s, 4, x->id);
			sqlite3_bind_int64(s, 5, c->id);
			rc = zct__faire(t, s);
			if (rc == ZCT_OK && sqlite3_changes(t->db) == 0)
				x->id = 0;
		}
		if (rc == ZCT_OK && !x->id) {
			sqlite3_stmt *s = zct__prep(t, "INSERT INTO courriel(contact_id, type, adresse, rang) VALUES(?, ?, ?, ?)");
			if (!s) {
				rc = ZCT_ERREUR;
				break;
			}
			sqlite3_bind_int64(s, 1, c->id);
			ZCT__TXT(s, 2, type);
			ZCT__TXT(s, 3, x->adresse);
			sqlite3_bind_int(s, 4, rang);
			rc = zct__faire(t, s);
			x->id = sqlite3_last_insert_rowid(t->db);
		}
		gardes[n++] = x->id;
		rang++;
	}
	if (rc == ZCT_OK)
		rc = purger(t, "courriel", c->id, gardes, n);
	free(gardes);
	return rc;
}

static int adresses_ecrire(zct *t, struct zct_contact *c)
{
	int64_t *gardes = calloc((size_t)c->n_adresses + 1, sizeof(*gardes));
	int n = 0, rc = ZCT_OK, rang = 0;
	if (!gardes)
		return ZCT_ERREUR;
	for (int i = 0; i < c->n_adresses && rc == ZCT_OK; i++) {
		struct zct_adresse *x = &c->adresses[i];
		if (!x->libre[0] && !x->rue[0] && !x->ville[0] && !x->code_postal[0] && !x->pays[0])
			continue;
		const char *type = type_parmi(x->type, types_adresse) ? x->type : "domicile";
		sqlite3_stmt *s = NULL;
		if (x->id) {
			s = zct__prep(t, "UPDATE adresse SET type = ?1, rue = ?2, code_postal = ?3, ville = ?4,"
					" pays = ?5, libre = ?6, rang = ?7 WHERE id = ?8 AND contact_id = ?9");
			if (!s) {
				rc = ZCT_ERREUR;
				break;
			}
			sqlite3_bind_int64(s, 8, x->id);
		} else {
			s = zct__prep(t, "INSERT INTO adresse(type, rue, code_postal, ville, pays, libre, rang, contact_id)"
					" VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?9)");
			if (!s) {
				rc = ZCT_ERREUR;
				break;
			}
		}
		ZCT__TXT(s, 1, type);
		ZCT__TXT(s, 2, x->rue);
		ZCT__TXT(s, 3, x->code_postal);
		ZCT__TXT(s, 4, x->ville);
		ZCT__TXT(s, 5, x->pays);
		ZCT__TXT(s, 6, x->libre);
		sqlite3_bind_int(s, 7, rang);
		sqlite3_bind_int64(s, 9, c->id);
		bool neuf = !x->id;
		rc = zct__faire(t, s);
		if (rc == ZCT_OK && neuf)
			x->id = sqlite3_last_insert_rowid(t->db);
		gardes[n++] = x->id;
		rang++;
	}
	if (rc == ZCT_OK)
		rc = purger(t, "adresse", c->id, gardes, n);
	free(gardes);
	return rc;
}

/* Sans transaction : la reprise l'appelle dans la sienne. */
int zct__contact_ecrire(zct *t, struct zct_contact *c)
{
	char tri[200], recherche[640], tout[640];
	long maintenant = zct_maintenant(t);
	sqlite3_stmt *s;
	int rc;

	if (!c->affichage[0])
		zct_affichage(c->affichage, sizeof(c->affichage), c);
	if (!c->affichage[0]) {
		snprintf(t->erreur, sizeof(t->erreur), "fiche vide");
		return ZCT_REFUS;
	}
	if (!c->uid[0]) {
		char uid[24];
		zct__uid_local(uid);
		zct__copie(c->uid, sizeof(c->uid), uid);
	}
	if (strcmp(c->source, "google"))
		zct__copie(c->source, sizeof(c->source), "local");
	if (strcmp(c->photo_source, "google") && strcmp(c->photo_source, "local"))
		zct__copie(c->photo_source, sizeof(c->photo_source), c->photo[0] ? "local" : "");
	if (!c->photo[0])
		c->photo_source[0] = 0;
	zc_plier(tri, sizeof(tri), c->affichage);
	snprintf(tout, sizeof(tout), "%s %s %s %s %s", c->prenom, c->nom, c->surnom, c->societe, c->affichage);
	zc_plier(recherche, sizeof(recherche), tout);

	if (c->id) {
		s = zct__prep(t, "UPDATE contact SET uid = ?1, source = ?2, etag = ?3, prenom = ?4, nom = ?5,"
				" surnom = ?6, societe = ?7, affichage = ?8, tri = ?9, recherche = ?10, note = ?11,"
				" favori = ?12, photo = ?13, photo_source = ?14, modifie_le = ?15 WHERE id = ?16");
		if (!s)
			return ZCT_ERREUR;
		sqlite3_bind_int64(s, 16, c->id);
	} else {
		s = zct__prep(t, "INSERT INTO contact(uid, source, etag, prenom, nom, surnom, societe, affichage,"
				" tri, recherche, note, favori, photo, photo_source, modifie_le, cree_le)"
				" VALUES(?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?17)");
		if (!s)
			return ZCT_ERREUR;
		if (!c->cree_le)
			c->cree_le = maintenant;
		sqlite3_bind_int64(s, 17, c->cree_le);
	}
	c->modifie_le = maintenant;
	ZCT__TXT(s, 1, c->uid);
	ZCT__TXT(s, 2, c->source);
	ZCT__TXT(s, 3, c->etag);
	ZCT__TXT(s, 4, c->prenom);
	ZCT__TXT(s, 5, c->nom);
	ZCT__TXT(s, 6, c->surnom);
	ZCT__TXT(s, 7, c->societe);
	ZCT__TXT(s, 8, c->affichage);
	ZCT__TXT(s, 9, tri);
	ZCT__TXT(s, 10, recherche);
	ZCT__TXT(s, 11, c->note);
	sqlite3_bind_int(s, 12, c->favori ? 1 : 0);
	ZCT__TXT(s, 13, c->photo);
	ZCT__TXT(s, 14, c->photo_source);
	sqlite3_bind_int64(s, 15, maintenant);
	bool neuf = !c->id;
	rc = zct__faire(t, s);
	if (rc != ZCT_OK)
		return rc;
	if (neuf)
		c->id = sqlite3_last_insert_rowid(t->db);
	else if (sqlite3_changes(t->db) == 0)
		return ZCT_ABSENT;
	rc = numeros_ecrire(t, c);
	if (rc == ZCT_OK)
		rc = courriels_ecrire(t, c);
	if (rc == ZCT_OK)
		rc = adresses_ecrire(t, c);
	return rc;
}

int zct_contact_enregistrer(zct *t, struct zct_contact *c)
{
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	return zct__fin(t, zct__contact_ecrire(t, c));
}

int zct_contact_supprimer(zct *t, int64_t id)
{
	sqlite3_stmt *s;
	char source[8] = "";
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "SELECT source FROM contact WHERE id = ? AND supprime_le IS NULL");
	if (!s)
		return zct__fin(t, ZCT_ERREUR);
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) == SQLITE_ROW)
		zct__colonne(source, sizeof(source), s, 0);
	sqlite3_finalize(s);
	if (!source[0])
		return zct__fin(t, ZCT_ABSENT);
	if (!strcmp(source, "google")) {
		/* gardée, pour que la synchronisation ne la ramène pas ; ses tuiles
		 * d'appel rapide partent, comme pour une fiche effacée */
		s = zct__prep(t, "DELETE FROM appel_rapide WHERE numero_id IN (SELECT id FROM numero WHERE contact_id = ?)");
		if (s)
			sqlite3_bind_int64(s, 1, id);
		rc = zct__faire(t, s);
		if (rc == ZCT_OK) {
			s = zct__prep(t, "UPDATE contact SET supprime_le = ?, favori = 0 WHERE id = ?");
			if (s) {
				sqlite3_bind_int64(s, 1, zct_maintenant(t));
				sqlite3_bind_int64(s, 2, id);
			}
			rc = zct__faire(t, s);
		}
	} else {
		s = zct__prep(t, "DELETE FROM contact WHERE id = ?");
		if (s)
			sqlite3_bind_int64(s, 1, id);
		rc = zct__faire(t, s);
	}
	return zct__fin(t, rc);
}

int zct_contact_favori(zct *t, int64_t id, bool favori)
{
	sqlite3_stmt *s;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "UPDATE contact SET favori = ?, modifie_le = ? WHERE id = ? AND supprime_le IS NULL");
	if (s) {
		sqlite3_bind_int(s, 1, favori ? 1 : 0);
		sqlite3_bind_int64(s, 2, zct_maintenant(t));
		sqlite3_bind_int64(s, 3, id);
	}
	rc = zct__faire(t, s);
	if (rc == ZCT_OK && sqlite3_changes(t->db) == 0)
		rc = ZCT_ABSENT;
	return zct__fin(t, rc);
}

int zct_contact_photo(zct *t, int64_t id, const char *fichier, const char *source)
{
	sqlite3_stmt *s;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	if (!fichier)
		fichier = "";
	s = zct__prep(t, "UPDATE contact SET photo = ?, photo_source = ?, modifie_le = ? WHERE id = ?");
	if (s) {
		ZCT__TXT(s, 1, fichier);
		ZCT__TXT(s, 2, !fichier[0] ? "" : source && !strcmp(source, "google") ? "google" : "local");
		sqlite3_bind_int64(s, 3, zct_maintenant(t));
		sqlite3_bind_int64(s, 4, id);
	}
	rc = zct__faire(t, s);
	if (rc == ZCT_OK && sqlite3_changes(t->db) == 0)
		rc = ZCT_ABSENT;
	return zct__fin(t, rc);
}

int zct_contact_compter(zct *t)
{
	int64_t n = 0;
	zct__entier(t, "SELECT count(*) FROM contact WHERE supprime_le IS NULL", &n);
	return (int)n;
}

/* ---- listes ---------------------------------------------------------------- */

#define LIGNE_COLONNES \
	"c.id, c.affichage, c.tri, c.prenom, c.nom, c.photo, c.favori, n.numero, n.type, n.id"
#define LIGNE_JOINTURE \
	" FROM contact c LEFT JOIN numero n ON n.id = (SELECT x.id FROM numero x" \
	" WHERE x.contact_id = c.id ORDER BY x.rang, x.id LIMIT 1)"

static void ligne_lire(struct zct_ligne *l, sqlite3_stmt *s)
{
	memset(l, 0, sizeof(*l));
	l->id = sqlite3_column_int64(s, 0);
	zct__colonne(l->affichage, sizeof(l->affichage), s, 1);
	zct__colonne(l->tri, sizeof(l->tri), s, 2);
	zct__colonne(l->prenom, sizeof(l->prenom), s, 3);
	zct__colonne(l->nom, sizeof(l->nom), s, 4);
	zct__colonne(l->photo, sizeof(l->photo), s, 5);
	l->favori = sqlite3_column_int(s, 6) != 0;
	zct__colonne(l->numero, sizeof(l->numero), s, 7);
	zct__colonne(l->type, sizeof(l->type), s, 8);
	l->numero_id = sqlite3_column_int64(s, 9);
}

/* « %texte% », les jokers de LIKE neutralisés par « \ ». */
static void motif(char *out, size_t n, const char *texte, bool debut_libre)
{
	size_t o = 0;
	if (debut_libre && o + 1 < n)
		out[o++] = '%';
	for (; *texte && o + 3 < n; texte++) {
		if (*texte == '%' || *texte == '_' || *texte == '\\')
			out[o++] = '\\';
		out[o++] = *texte;
	}
	if (o + 1 < n)
		out[o++] = '%';
	out[o] = 0;
}

int zct_contact_lister(zct *t, const char *filtre, int favoris, int decalage, int limite,
		zct_ligne_f f, void *arg)
{
	char plie[200], m_texte[420] = "", m_cle[64] = "", m_brut[64] = "", cle_entiere[ZCT_CLE] = "";
	bool filtrer = filtre && filtre[0];
	sqlite3_stmt *s;
	int n = 0;

	if (filtrer) {
		char chiffres[40];
		size_t nc = 0;
		bool que_numero = true;
		zc_plier(plie, sizeof(plie), filtre);
		motif(m_texte, sizeof(m_texte), plie, true);
		for (const char *p = filtre; *p; p++) {
			if (isdigit((unsigned char)*p)) {
				if (nc + 1 < sizeof(chiffres))
					chiffres[nc++] = *p;
			} else if (!strchr("+ ().-", *p)) {
				que_numero = false;
			}
		}
		chiffres[nc] = 0;
		if (que_numero && nc >= 2) {
			/* la clé porte l'indicatif à la place du zéro national */
			const char *sans_zero = chiffres;
			while (*sans_zero == '0' && sans_zero[1])
				sans_zero++;
			motif(m_cle, sizeof(m_cle), sans_zero, true);
			motif(m_brut, sizeof(m_brut), chiffres, true);
			/* le numéro entier tapé : sa clé, quelle que soit sa forme */
			zct_cle(cle_entiere, filtre, t->indicatif);
		}
	}
	s = zct__prep(t, "SELECT " LIGNE_COLONNES LIGNE_JOINTURE
			" WHERE c.supprime_le IS NULL AND (?1 = 0 OR c.favori = 1)"
			" AND (?2 = '' OR c.recherche LIKE ?2 ESCAPE '\\'"
			"  OR (?3 <> '' AND EXISTS (SELECT 1 FROM numero y WHERE y.contact_id = c.id"
			"   AND (y.cle LIKE ?3 ESCAPE '\\' OR replace(replace(y.numero, ' ', ''), '.', '') LIKE ?4 ESCAPE '\\' OR y.cle = ?7))))"
			" ORDER BY c.tri, c.id LIMIT ?5 OFFSET ?6");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int(s, 1, favoris ? 1 : 0);
	ZCT__TXT(s, 2, m_texte);
	ZCT__TXT(s, 3, m_cle);
	ZCT__TXT(s, 4, m_brut);
	sqlite3_bind_int(s, 5, limite > 0 ? limite : -1);
	sqlite3_bind_int(s, 6, decalage > 0 ? decalage : 0);
	ZCT__TXT(s, 7, cle_entiere[0] ? cle_entiere : "-");
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_ligne l;
		ligne_lire(&l, s);
		n++;
		if (f && !f(&l, arg))
			break;
	}
	sqlite3_finalize(s);
	return n;
}

int zct_contact_du_numero(zct *t, const char *numero, struct zct_ligne *l)
{
	char cle[ZCT_CLE];
	sqlite3_stmt *s;
	int rc = ZCT_ABSENT;
	zct_cle(cle, numero, t->indicatif);
	if (l)
		memset(l, 0, sizeof(*l));
	if (!cle[0])
		return ZCT_ABSENT;
	s = zct__prep(t, "SELECT c.id, c.affichage, c.tri, c.prenom, c.nom, c.photo, c.favori, n.numero, n.type, n.id"
			" FROM numero n JOIN contact c ON c.id = n.contact_id"
			" WHERE n.cle = ? AND c.supprime_le IS NULL ORDER BY c.cree_le, c.id LIMIT 1");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, cle);
	if (sqlite3_step(s) == SQLITE_ROW) {
		if (l)
			ligne_lire(l, s);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

/* « jean dupont » devient « 5326 387668 » : les touches du clavier. */
static void sql_touches(sqlite3_context *ctx, int argc, sqlite3_value **argv)
{
	static const char touches[27] = "22233344455566677778889999";
	const unsigned char *in = argc ? sqlite3_value_text(argv[0]) : NULL;
	char out[200];
	size_t o = 0;
	for (; in && *in && o + 1 < sizeof(out); in++) {
		if (*in >= 'a' && *in <= 'z')
			out[o++] = touches[*in - 'a'];
		else if (isdigit(*in))
			out[o++] = (char)*in;
		else if (*in == ' ' || *in == '-')
			out[o++] = ' ';
	}
	out[o] = 0;
	sqlite3_result_text(ctx, out, -1, SQLITE_TRANSIENT);
}

int zct_contact_suggerer(zct *t, const char *chiffres, int limite, zct_ligne_f f, void *arg)
{
	char propre[40], m_mot[64], m_cle[64], m_brut[64];
	size_t o = 0;
	sqlite3_stmt *s;
	int n = 0;
	for (const char *p = chiffres ? chiffres : ""; *p && o + 1 < sizeof(propre); p++)
		if (isdigit((unsigned char)*p))
			propre[o++] = *p;
	propre[o] = 0;
	if (o < 2)
		return 0;
	sqlite3_create_function(t->db, "zct_touches", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, NULL, sql_touches, NULL, NULL);
	snprintf(m_mot, sizeof(m_mot), "%% %s%%", propre);
	const char *sans_zero = propre;
	while (*sans_zero == '0' && sans_zero[1])
		sans_zero++;
	snprintf(m_cle, sizeof(m_cle), "%%%s%%", sans_zero);
	snprintf(m_brut, sizeof(m_brut), "%%%s%%", propre);
	/* une ligne par numéro qui convient ; pour un nom qui convient, son numéro principal */
	s = zct__prep(t, "SELECT c.id, c.affichage, c.tri, c.prenom, c.nom, c.photo, c.favori, n.numero, n.type, n.id"
			" FROM contact c JOIN numero n ON n.contact_id = c.id"
			" WHERE c.supprime_le IS NULL AND ("
			"  n.cle LIKE ?1 OR replace(replace(n.numero, ' ', ''), '.', '') LIKE ?2"
			"  OR ((' ' || zct_touches(c.tri)) LIKE ?3 AND n.id = (SELECT x.id FROM numero x"
			"   WHERE x.contact_id = c.id ORDER BY x.rang, x.id LIMIT 1)))"
			" ORDER BY c.favori DESC, c.tri, n.rang LIMIT ?4");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, m_cle);
	ZCT__TXT(s, 2, m_brut);
	ZCT__TXT(s, 3, m_mot);
	sqlite3_bind_int(s, 4, limite > 0 ? limite : 20);
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_ligne l;
		ligne_lire(&l, s);
		n++;
		if (f && !f(&l, arg))
			break;
	}
	sqlite3_finalize(s);
	return n;
}

/* ---- appel rapide ----------------------------------------------------------- */

static void rapide_lire(zct *t, struct zct_rapide *r, sqlite3_stmt *s)
{
	memset(r, 0, sizeof(*r));
	r->rang = sqlite3_column_int(s, 0);
	r->numero_id = sqlite3_column_int64(s, 1);
	zct__colonne(r->numero, sizeof(r->numero), s, 2);
	zct__colonne(r->type, sizeof(r->type), s, 3);
	r->contact_id = sqlite3_column_int64(s, 4);
	zct__colonne(r->affichage, sizeof(r->affichage), s, 5);
	zct__colonne(r->prenom, sizeof(r->prenom), s, 6);
	zct__colonne(r->nom, sizeof(r->nom), s, 7);
	zct__colonne(r->photo, sizeof(r->photo), s, 8);
	if (!r->contact_id) {
		/* un numéro posé seul : si une fiche l'a reçu depuis, la tuile la montre */
		struct zct_ligne l;
		if (zct_contact_du_numero(t, r->numero, &l) == ZCT_OK) {
			r->contact_id = l.id;
			zct__copie(r->affichage, sizeof(r->affichage), l.affichage);
			zct__copie(r->prenom, sizeof(r->prenom), l.prenom);
			zct__copie(r->nom, sizeof(r->nom), l.nom);
			zct__copie(r->photo, sizeof(r->photo), l.photo);
			zct__copie(r->type, sizeof(r->type), l.type);
		}
	}
}

#define RAPIDE_SQL \
	"SELECT r.rang, coalesce(r.numero_id, 0), coalesce(n.numero, r.numero), coalesce(n.type, '')," \
	" coalesce(c.id, 0), coalesce(c.affichage, ''), coalesce(c.prenom, ''), coalesce(c.nom, '')," \
	" coalesce(c.photo, '') FROM appel_rapide r LEFT JOIN numero n ON n.id = r.numero_id" \
	" LEFT JOIN contact c ON c.id = n.contact_id"

int zct_rapide_lister(zct *t, zct_rapide_f f, void *arg)
{
	/* lues d'abord, pour que le rappel puisse écrire dans la base */
	struct zct_rapide *r = NULL;
	int n = 0, cap = 0;
	sqlite3_stmt *s = zct__prep(t, RAPIDE_SQL " ORDER BY r.rang");
	if (!s)
		return ZCT_ERREUR;
	while (sqlite3_step(s) == SQLITE_ROW) {
		if (n == cap) {
			struct zct_rapide *p = realloc(r, (size_t)(cap = cap ? cap * 2 : 16) * sizeof(*r));
			if (!p)
				break;
			r = p;
		}
		rapide_lire(t, &r[n++], s);
	}
	sqlite3_finalize(s);
	for (int i = 0; i < n; i++)
		if (f && !f(&r[i], arg))
			break;
	free(r);
	return n;
}

int zct_rapide_lire(zct *t, int rang, struct zct_rapide *r)
{
	int rc = ZCT_ABSENT;
	sqlite3_stmt *s = zct__prep(t, RAPIDE_SQL " WHERE r.rang = ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int(s, 1, rang);
	if (sqlite3_step(s) == SQLITE_ROW) {
		rapide_lire(t, r, s);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

int zct__rapide_poser(zct *t, int rang, int64_t numero_id, const char *numero)
{
	sqlite3_stmt *s;
	int rc;
	if (!numero)
		numero = "";
	if ((numero_id != 0) == (numero[0] != 0) || rang < 0)
		return ZCT_REFUS;
	if (!numero_id && !zct_composable(numero))
		return ZCT_REFUS;
	/* un numéro n'a qu'une tuile : la poser ailleurs la déplace */
	if (numero_id) {
		s = zct__prep(t, "DELETE FROM appel_rapide WHERE numero_id = ?");
		if (s)
			sqlite3_bind_int64(s, 1, numero_id);
	} else {
		s = zct__prep(t, "DELETE FROM appel_rapide WHERE numero = ?");
		if (s)
			ZCT__TXT(s, 1, numero);
	}
	rc = zct__faire(t, s);
	if (rc != ZCT_OK)
		return rc;
	if (!rang) {
		int64_t libre = 2;
		/* le premier rang libre à partir de 2 (1 : la messagerie vocale) */
		zct__entier(t, "SELECT min(x) FROM (SELECT 2 AS x UNION ALL SELECT rang + 1 FROM appel_rapide WHERE rang >= 2)"
				" WHERE x NOT IN (SELECT rang FROM appel_rapide)", &libre);
		rang = (int)libre;
	}
	s = zct__prep(t, "INSERT OR REPLACE INTO appel_rapide(rang, numero_id, numero) VALUES(?, ?, ?)");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int(s, 1, rang);
	if (numero_id)
		sqlite3_bind_int64(s, 2, numero_id);
	else
		sqlite3_bind_null(s, 2);
	ZCT__TXT(s, 3, numero);
	rc = zct__faire(t, s);
	return rc == ZCT_OK ? rang : rc;
}

int zct_rapide_poser(zct *t, int rang, int64_t numero_id, const char *numero)
{
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	rc = zct__rapide_poser(t, rang, numero_id, numero);
	int fin = zct__fin(t, rc > 0 ? ZCT_OK : rc == ZCT_OK ? ZCT_ERREUR : rc);
	return fin == ZCT_OK ? rc : fin;
}

int zct_rapide_retirer(zct *t, int rang)
{
	sqlite3_stmt *s;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "DELETE FROM appel_rapide WHERE rang = ?");
	if (s)
		sqlite3_bind_int(s, 1, rang);
	return zct__fin(t, zct__faire(t, s));
}

int zct_rapide_rang_de(zct *t, int64_t numero_id)
{
	int rang = 0;
	sqlite3_stmt *s = zct__prep(t, "SELECT rang FROM appel_rapide WHERE numero_id = ?");
	if (!s)
		return 0;
	sqlite3_bind_int64(s, 1, numero_id);
	if (sqlite3_step(s) == SQLITE_ROW)
		rang = sqlite3_column_int(s, 0);
	sqlite3_finalize(s);
	return rang;
}

/* ---- changement d'indicatif : toutes les clés sont recalculées -------------- */

struct paire { int64_t id; char texte[64]; };

static int paires_lire(zct *t, const char *sql, struct paire **out)
{
	struct paire *p = NULL;
	int n = 0, cap = 0;
	sqlite3_stmt *s = zct__prep(t, sql);
	*out = NULL;
	if (!s)
		return -1;
	while (sqlite3_step(s) == SQLITE_ROW) {
		if (n == cap) {
			struct paire *q = realloc(p, (size_t)(cap = cap ? cap * 2 : 64) * sizeof(*p));
			if (!q) {
				free(p);
				sqlite3_finalize(s);
				return -1;
			}
			p = q;
		}
		p[n].id = sqlite3_column_int64(s, 0);
		zct__colonne(p[n].texte, sizeof(p[n].texte), s, 1);
		n++;
	}
	sqlite3_finalize(s);
	*out = p;
	return n;
}

static int cles_refaire(zct *t, const char *table, const char *colonne)
{
	char sql[120];
	struct paire *p;
	int rc = ZCT_OK;
	snprintf(sql, sizeof(sql), "SELECT id, %s FROM %s", colonne, table);
	int n = paires_lire(t, sql, &p);
	if (n < 0)
		return ZCT_ERREUR;
	snprintf(sql, sizeof(sql), "UPDATE %s SET cle = ? WHERE id = ?", table);
	for (int i = 0; i < n && rc == ZCT_OK; i++) {
		char cle[ZCT_CLE];
		sqlite3_stmt *s = zct__prep(t, sql);
		zct_cle(cle, p[i].texte, t->indicatif);
		if (s) {
			ZCT__TXT(s, 1, cle);
			sqlite3_bind_int64(s, 2, p[i].id);
		}
		rc = zct__faire(t, s);
	}
	free(p);
	return rc;
}

/* Deux fils peuvent n'en faire plus qu'un (« 06… » et « +33 6… ») : le plus
 * ancien garde les messages des deux. */
static int fils_refaire(zct *t)
{
	struct paire *p;
	int rc, n = paires_lire(t, "SELECT id, adresse FROM fil ORDER BY id", &p);
	if (n < 0)
		return ZCT_ERREUR;
	rc = zct__exec(t, "UPDATE fil SET cle = 'x:' || id");
	for (int i = 0; i < n && rc == ZCT_OK; i++) {
		char cle[ZCT_CLE];
		int64_t garde = 0;
		sqlite3_stmt *s;
		zct_cle(cle, p[i].texte, t->indicatif);
		if (!cle[0])
			snprintf(cle, sizeof(cle), "x:%lld", (long long)p[i].id);
		s = zct__prep(t, "SELECT id FROM fil WHERE cle = ?");
		if (!s) {
			rc = ZCT_ERREUR;
			break;
		}
		ZCT__TXT(s, 1, cle);
		if (sqlite3_step(s) == SQLITE_ROW)
			garde = sqlite3_column_int64(s, 0);
		sqlite3_finalize(s);
		if (!garde) {
			s = zct__prep(t, "UPDATE fil SET cle = ? WHERE id = ?");
			if (s) {
				ZCT__TXT(s, 1, cle);
				sqlite3_bind_int64(s, 2, p[i].id);
			}
			rc = zct__faire(t, s);
			continue;
		}
		s = zct__prep(t, "UPDATE message SET fil_id = ?1 WHERE fil_id = ?2");
		if (s) {
			sqlite3_bind_int64(s, 1, garde);
			sqlite3_bind_int64(s, 2, p[i].id);
		}
		rc = zct__faire(t, s);
		if (rc == ZCT_OK) {
			s = zct__prep(t, "UPDATE fil SET lu_jusqu = max(lu_jusqu, (SELECT lu_jusqu FROM fil WHERE id = ?2)),"
					" brouillon = CASE WHEN brouillon = '' THEN (SELECT brouillon FROM fil WHERE id = ?2) ELSE brouillon END,"
					" brouillon_le = CASE WHEN brouillon = '' THEN (SELECT brouillon_le FROM fil WHERE id = ?2) ELSE brouillon_le END"
					" WHERE id = ?1");
			if (s) {
				sqlite3_bind_int64(s, 1, garde);
				sqlite3_bind_int64(s, 2, p[i].id);
			}
			rc = zct__faire(t, s);
		}
		if (rc == ZCT_OK) {
			s = zct__prep(t, "DELETE FROM fil WHERE id = ?");
			if (s)
				sqlite3_bind_int64(s, 1, p[i].id);
			rc = zct__faire(t, s);
		}
		if (rc == ZCT_OK)
			rc = zct__fil_recaler(t, garde);
	}
	free(p);
	return rc;
}

/* Les clés calculées par une version d'avant de zct_cle (1 : un expéditeur
 * en lettres sans « a: ») : toutes refaites une fois, à l'ouverture. */
#define CLES_VERSION "2"

int zct__cles_a_jour(zct *t)
{
	char v[8] = "";
	int rc;
	if (zct_meta_lire(t, "cles", v, sizeof(v)) == ZCT_OK && !strcmp(v, CLES_VERSION))
		return ZCT_OK;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	rc = cles_refaire(t, "numero", "numero");
	if (rc == ZCT_OK)
		rc = cles_refaire(t, "appel", "numero");
	if (rc == ZCT_OK)
		rc = fils_refaire(t);
	if (rc == ZCT_OK)
		rc = zct_meta_ecrire(t, "cles", CLES_VERSION);
	return zct__fin(t, rc);
}

int zct_indicatif_poser(zct *t, const char *indicatif)
{
	char avant[8];
	int rc;
	if (!indicatif || strlen(indicatif) > 4 || strspn(indicatif, "0123456789") != strlen(indicatif))
		return ZCT_REFUS;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	snprintf(avant, sizeof(avant), "%s", t->indicatif);
	snprintf(t->indicatif, sizeof(t->indicatif), "%s", indicatif);
	rc = zct_meta_ecrire(t, "indicatif", indicatif);
	if (rc == ZCT_OK)
		rc = cles_refaire(t, "numero", "numero");
	if (rc == ZCT_OK)
		rc = cles_refaire(t, "appel", "numero");
	if (rc == ZCT_OK)
		rc = fils_refaire(t);
	rc = zct__fin(t, rc);
	if (rc != ZCT_OK)
		snprintf(t->indicatif, sizeof(t->indicatif), "%s", avant);
	return rc;
}
