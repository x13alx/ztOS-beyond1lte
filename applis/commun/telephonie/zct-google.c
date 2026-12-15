// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : les fiches venues de Google, rangées dans la base par la seule
 * bibliothèque (le script de synchronisation ne touche jamais la base : il
 * passe par l'outil zct-google, qui appelle ces fonctions).
 *
 * La règle de la 0.5 (contacts/CONTACTS-SYNC.md de ztMETRO 0.5.3.3), gardée :
 *  - changée chez Google : la version de Google remplace celle d'ici, même
 *    modifiée ici ;
 *  - supprimée chez Google : retirée ici ;
 *  - modifiée ou supprimée ici : reste ainsi tant qu'elle ne change pas chez
 *    Google (son etag est gardé : une synchronisation complète ne défait rien) ;
 *  - une fiche tapée ici, de même nom et de même mobile : Google la reprend,
 *    pas de doublon ;
 *  - une synchronisation complète vide alors que plus de cinq sont connues :
 *    refusée (c'est le script qui refuse, avant d'écrire) ;
 *  - déconnexion : les fiches restent, comme fiches locales.
 * Ce qui change : plus de limite (2 000 fiches, deux numéros) ; prénom, nom,
 * surnom, tous les numéros et e-mails, adresses ; la photo d'ici n'est jamais
 * remplacée par celle de Google ; à la déconnexion, les photos restent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "zct-interne.h"
#include "zc-util.h"

int zct_google_debut(zct *t)
{
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	rc = zct__exec(t, "CREATE TEMP TABLE IF NOT EXISTS google_vus(uid TEXT PRIMARY KEY) WITHOUT ROWID;"
			"DELETE FROM google_vus");
	if (rc != ZCT_OK)
		return zct__fin(t, rc);
	return ZCT_OK;
}

int zct_google_fin(zct *t, bool valider)
{
	return zct__fin(t, valider ? ZCT_OK : ZCT_ERREUR);
}

/* L'identifiant et l'etag d'une fiche Google, supprimée ici ou non. */
static int64_t trouver(zct *t, const char *uid, char *etag, size_t n, bool *supprimee)
{
	int64_t id = 0;
	sqlite3_stmt *s = zct__prep(t, "SELECT id, etag, supprime_le IS NOT NULL FROM contact WHERE uid = ?");
	if (n)
		etag[0] = 0;
	*supprimee = false;
	if (!s)
		return -1;
	ZCT__TXT(s, 1, uid);
	if (sqlite3_step(s) == SQLITE_ROW) {
		id = sqlite3_column_int64(s, 0);
		zct__colonne(etag, n, s, 1);
		*supprimee = sqlite3_column_int(s, 2) != 0;
	}
	sqlite3_finalize(s);
	return id;
}

/* Une fiche tapée ici, de même nom et de même mobile : la jumelle. */
static int64_t jumelle(zct *t, const struct zct_contact *c)
{
	char nom[200], cle[ZCT_CLE] = "";
	int64_t id = 0;
	struct zct_contact tmp = *c;
	if (!tmp.affichage[0])
		zct_affichage(tmp.affichage, sizeof(tmp.affichage), &tmp);
	zc_plier(nom, sizeof(nom), tmp.affichage);
	for (int i = 0; i < c->n_numeros && !cle[0]; i++)
		if (!strcmp(c->numeros[i].type, "mobile"))
			zct_cle(cle, c->numeros[i].numero, t->indicatif);
	if (!cle[0] && c->n_numeros)
		zct_cle(cle, c->numeros[0].numero, t->indicatif);
	sqlite3_stmt *s = zct__prep(t, "SELECT c.id FROM contact c WHERE c.source = 'local' AND c.supprime_le IS NULL"
			" AND c.tri = ?1 AND ((?2 = '' AND NOT EXISTS (SELECT 1 FROM numero n WHERE n.contact_id = c.id))"
			" OR EXISTS (SELECT 1 FROM numero n WHERE n.contact_id = c.id AND n.cle = ?2))"
			" ORDER BY c.cree_le, c.id LIMIT 1");
	if (!s)
		return -1;
	ZCT__TXT(s, 1, nom);
	ZCT__TXT(s, 2, cle);
	if (sqlite3_step(s) == SQLITE_ROW)
		id = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);
	return id;
}

int zct_google_fiche(zct *t, struct zct_contact *c, bool complete, bool rebase, struct zct_google_compte *k)
{
	char etag[96];
	bool supprimee;
	sqlite3_stmt *s;
	int rc;
	if (strncmp(c->uid, "g:", 2))
		return ZCT_REFUS;
	s = zct__prep(t, "INSERT OR IGNORE INTO google_vus(uid) VALUES(?)");
	if (s)
		ZCT__TXT(s, 1, c->uid);
	if (zct__faire(t, s) != ZCT_OK)
		return ZCT_ERREUR;
	int64_t id = trouver(t, c->uid, etag, sizeof(etag), &supprimee);
	if (id < 0)
		return ZCT_ERREUR;
	if (id && complete && !strcmp(etag, c->etag)) {
		k->inchanges++;	/* pas changée chez Google : ce qui a été fait ici reste */
		return ZCT_OK;
	}
	if (id && rebase) {
		/* les etags changent parce que la question posée a changé, pas les fiches */
		s = zct__prep(t, "UPDATE contact SET etag = ? WHERE id = ?");
		if (s) {
			ZCT__TXT(s, 1, c->etag);
			sqlite3_bind_int64(s, 2, id);
		}
		k->inchanges++;
		return zct__faire(t, s);
	}
	snprintf(c->source, sizeof(c->source), "google");
	if (!id) {
		int64_t j = jumelle(t, c);
		if (j < 0)
			return ZCT_ERREUR;
		if (j) {
			/* la jumelle tapée ici devient la fiche Google : elle garde sa photo et son favori */
			struct zct_contact avant;
			if (zct_contact_lire(t, j, &avant) == ZCT_OK) {
				c->favori = avant.favori;
				if (!c->photo[0])
					snprintf(c->photo, sizeof(c->photo), "%s", avant.photo);
				snprintf(c->photo_source, sizeof(c->photo_source), "%s", avant.photo_source);
				c->cree_le = avant.cree_le;
				zct_contact_liberer(&avant);
			}
			c->id = j;
			rc = zct__contact_ecrire(t, c);
			if (rc == ZCT_OK)
				k->modifies++;
			return rc;
		}
		c->id = 0;
		rc = zct__contact_ecrire(t, c);
		if (rc == ZCT_OK)
			k->ajoutes++;
		return rc;
	}
	/* changée chez Google : sa version remplace celle d'ici ; une fiche
	 * supprimée ici revient. Restent d'ici : favori, photo choisie ici,
	 * date de création, identifiants des numéros inchangés (appel rapide). */
	struct zct_contact avant;
	if (zct_contact_lire(t, id, &avant) == ZCT_OK || supprimee) {
		if (!supprimee) {
			c->favori = avant.favori;
			c->cree_le = avant.cree_le;
			if (!strcmp(avant.photo_source, "local") || !c->photo[0]) {
				snprintf(c->photo, sizeof(c->photo), "%s", avant.photo);
				snprintf(c->photo_source, sizeof(c->photo_source), "%s", avant.photo_source);
			}
			for (int i = 0; i < c->n_numeros; i++)
				for (int j = 0; j < avant.n_numeros; j++)
					if (!strcmp(c->numeros[i].numero, avant.numeros[j].numero))
						c->numeros[i].id = avant.numeros[j].id;
			zct_contact_liberer(&avant);
		}
	}
	c->id = id;
	s = zct__prep(t, "UPDATE contact SET supprime_le = NULL WHERE id = ?");
	if (s)
		sqlite3_bind_int64(s, 1, id);
	rc = zct__faire(t, s);
	if (rc == ZCT_OK)
		rc = zct__contact_ecrire(t, c);
	if (rc == ZCT_OK)
		k->modifies++;
	return rc;
}

/* Retire une fiche Google de la base (son fichier de photo Google avec elle). */
static int retirer_id(zct *t, int64_t id)
{
	char photo[80] = "", source[8] = "";
	sqlite3_stmt *s = zct__prep(t, "SELECT photo, photo_source FROM contact WHERE id = ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		zct__colonne(photo, sizeof(photo), s, 0);
		zct__colonne(source, sizeof(source), s, 1);
	}
	sqlite3_finalize(s);
	s = zct__prep(t, "DELETE FROM contact WHERE id = ?");
	if (s)
		sqlite3_bind_int64(s, 1, id);
	int rc = zct__faire(t, s);
	if (rc == ZCT_OK && photo[0] && !strchr(photo, '/')) {
		char p[600];
		snprintf(p, sizeof(p), "%s/photos/%s", t->dossier, photo);
		unlink(p);
	}
	return rc;
}

int zct_google_retirer(zct *t, const char *uid, struct zct_google_compte *k)
{
	char etag[96];
	bool supprimee;
	int64_t id = trouver(t, uid, etag, sizeof(etag), &supprimee);
	if (id <= 0)
		return id < 0 ? ZCT_ERREUR : ZCT_OK;
	int rc = retirer_id(t, id);
	if (rc == ZCT_OK)
		k->retires++;
	return rc;
}

int zct_google_absents(zct *t, struct zct_google_compte *k)
{
	/* une synchronisation complète : ce qu'elle ne cite plus est parti de Google */
	int64_t *ids = NULL;
	int n = 0, cap = 0, rc = ZCT_OK;
	sqlite3_stmt *s = zct__prep(t, "SELECT id FROM contact WHERE source = 'google'"
			" AND uid NOT IN (SELECT uid FROM google_vus)");
	if (!s)
		return ZCT_ERREUR;
	while (sqlite3_step(s) == SQLITE_ROW) {
		if (n == cap) {
			int64_t *p = realloc(ids, (size_t)(cap = cap ? cap * 2 : 32) * sizeof(*ids));
			if (!p) {
				rc = ZCT_ERREUR;
				break;
			}
			ids = p;
		}
		ids[n++] = sqlite3_column_int64(s, 0);
	}
	sqlite3_finalize(s);
	for (int i = 0; i < n && rc == ZCT_OK; i++) {
		rc = retirer_id(t, ids[i]);
		if (rc == ZCT_OK)
			k->retires++;
	}
	free(ids);
	return rc;
}

int zct_google_connus(zct *t)
{
	int64_t n = 0;
	zct__entier(t, "SELECT count(*) FROM contact WHERE source = 'google'", &n);
	return (int)n;
}

int zct_google_etag(zct *t, const char *uid, const char *etag)
{
	sqlite3_stmt *s = zct__prep(t, "UPDATE contact SET etag = ? WHERE uid = ? AND source = 'google' AND etag = ''");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, etag);
	ZCT__TXT(s, 2, uid);
	return zct__faire(t, s);
}

int zct_google_photo(zct *t, const char *uid, const char *nom)
{
	char etag[96], ancienne[80] = "", source[8] = "";
	bool supprimee;
	int64_t id = trouver(t, uid, etag, sizeof(etag), &supprimee);
	if (id <= 0)
		return id < 0 ? ZCT_ERREUR : ZCT_ABSENT;
	sqlite3_stmt *s = zct__prep(t, "SELECT photo, photo_source FROM contact WHERE id = ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		zct__colonne(ancienne, sizeof(ancienne), s, 0);
		zct__colonne(source, sizeof(source), s, 1);
	}
	sqlite3_finalize(s);
	if (!strcmp(source, "local"))
		return ZCT_REFUS;	/* une photo choisie ici n'est jamais remplacée */
	if (ancienne[0] && (!nom || strcmp(ancienne, nom)) && !strchr(ancienne, '/')) {
		char p[600];
		snprintf(p, sizeof(p), "%s/photos/%s", t->dossier, ancienne);
		unlink(p);
	}
	s = zct__prep(t, "UPDATE contact SET photo = ?, photo_source = ? WHERE id = ?");
	if (s) {
		ZCT__TXT(s, 1, nom ? nom : "");
		ZCT__TXT(s, 2, nom && nom[0] ? "google" : "");
		sqlite3_bind_int64(s, 3, id);
	}
	return zct__faire(t, s);
}

int zct_google_deconnexion(zct *t)
{
	/* les fiches restent, comme fiches locales, avec leurs photos ; celles
	 * supprimées ici partent pour de bon (Google ne les ramènera plus) */
	struct { int64_t id; } *l = NULL;
	int n = 0, cap = 0, rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	rc = zct__exec(t, "DELETE FROM contact WHERE source = 'google' AND supprime_le IS NOT NULL");
	sqlite3_stmt *s = rc == ZCT_OK ? zct__prep(t, "SELECT id FROM contact WHERE source = 'google'") : NULL;
	while (s && sqlite3_step(s) == SQLITE_ROW) {
		if (n == cap) {
			void *p = realloc(l, (size_t)(cap = cap ? cap * 2 : 32) * sizeof(*l));
			if (!p)
				break;
			l = p;
		}
		l[n++].id = sqlite3_column_int64(s, 0);
	}
	if (s)
		sqlite3_finalize(s);
	for (int i = 0; i < n && rc == ZCT_OK; i++) {
		char uid[24];
		zct__uid_local(uid);
		s = zct__prep(t, "UPDATE contact SET source = 'local', uid = ?, etag = '',"
				" photo_source = CASE WHEN photo <> '' THEN 'local' ELSE '' END WHERE id = ?");
		if (s) {
			ZCT__TXT(s, 1, uid);
			sqlite3_bind_int64(s, 2, l[i].id);
		}
		rc = zct__faire(t, s);
	}
	free(l);
	return zct__fin(t, rc);
}
