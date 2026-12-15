// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : les fils de messages et leurs messages, les états d'envoi (attente,
 * envoyé, échec) rapprochés par un jeton, les brouillons, les marques de
 * lecture. Un fil supprimé l'est vraiment : ses messages quittent la base.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdlib.h>
#include <string.h>

#include "zct-interne.h"

int zct__fil(zct *t, const char *adresse, bool creer, int64_t *id)
{
	char cle[ZCT_CLE];
	sqlite3_stmt *s;
	*id = 0;
	if (!adresse)
		adresse = "";
	zct_cle(cle, adresse, t->indicatif);
	if (!cle[0])
		snprintf(cle, sizeof(cle), "x:inconnu");	/* expéditeur masqué : un fil à part */
	s = zct__prep(t, "SELECT id FROM fil WHERE cle = ?");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, cle);
	if (sqlite3_step(s) == SQLITE_ROW)
		*id = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);
	if (*id)
		return ZCT_OK;
	if (!creer)
		return ZCT_ABSENT;
	s = zct__prep(t, "INSERT INTO fil(cle, adresse) VALUES(?, ?)");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, cle);
	ZCT__TXT(s, 2, adresse);
	if (zct__faire(t, s) != ZCT_OK)
		return ZCT_ERREUR;
	*id = sqlite3_last_insert_rowid(t->db);
	return ZCT_OK;
}

int zct__fil_recaler(zct *t, int64_t fil)
{
	sqlite3_stmt *s = zct__prep(t, "UPDATE fil SET dernier = max("
			"coalesce((SELECT max(quand) FROM message WHERE fil_id = ?1), 0),"
			" CASE WHEN brouillon <> '' THEN brouillon_le ELSE 0 END) WHERE id = ?1");
	if (s)
		sqlite3_bind_int64(s, 1, fil);
	return zct__faire(t, s);
}

int zct__message_inserer(zct *t, int64_t fil, const char *sens, const char *etat, long quand,
		const char *texte, const char *jeton)
{
	sqlite3_stmt *s = zct__prep(t, "INSERT INTO message(fil_id, sens, etat, quand, texte, jeton)"
			" VALUES(?, ?, ?, ?, ?, ?)");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, fil);
	ZCT__TXT(s, 2, sens);
	ZCT__TXT(s, 3, etat);
	sqlite3_bind_int64(s, 4, quand);
	ZCT__TXT(s, 5, texte ? texte : "");
	if (jeton && jeton[0])
		ZCT__TXT(s, 6, jeton);
	else
		sqlite3_bind_null(s, 6);
	if (zct__faire(t, s) != ZCT_OK)
		return ZCT_ERREUR;
	s = zct__prep(t, "UPDATE fil SET dernier = max(dernier, ?) WHERE id = ?");
	if (s) {
		sqlite3_bind_int64(s, 1, quand);
		sqlite3_bind_int64(s, 2, fil);
	}
	return zct__faire(t, s);
}

int zct_fil_de(zct *t, const char *adresse, bool creer, int64_t *fil_id)
{
	int rc;
	if (!creer)
		return zct__fil(t, adresse, false, fil_id);
	rc = zct__fil(t, adresse, false, fil_id);
	if (rc != ZCT_ABSENT)
		return rc;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	return zct__fin(t, zct__fil(t, adresse, true, fil_id));
}

#define FIL_SQL \
	"SELECT f.id, f.adresse, f.dernier, f.lu_jusqu," \
	" (SELECT count(*) FROM message m WHERE m.fil_id = f.id AND m.sens = 'recu' AND m.quand > f.lu_jusqu)," \
	" coalesce((SELECT substr(m.texte, 1, 160) FROM message m WHERE m.fil_id = f.id ORDER BY m.quand DESC, m.id DESC LIMIT 1), '')," \
	" coalesce((SELECT m.etat FROM message m WHERE m.fil_id = f.id ORDER BY m.quand DESC, m.id DESC LIMIT 1), '')," \
	" f.brouillon <> '', substr(f.brouillon, 1, 160)," \
	" coalesce(c.id, 0), coalesce(c.affichage, ''), coalesce(c.prenom, ''), coalesce(c.nom, ''), coalesce(c.photo, '')" \
	" FROM fil f" \
	" LEFT JOIN numero n ON n.id = (SELECT x.id FROM numero x JOIN contact y ON y.id = x.contact_id" \
	"  WHERE x.cle = f.cle AND y.supprime_le IS NULL ORDER BY y.cree_le, y.id LIMIT 1)" \
	" LEFT JOIN contact c ON c.id = n.contact_id"

static void fil_lire(struct zct_fil *f, sqlite3_stmt *s)
{
	memset(f, 0, sizeof(*f));
	f->id = sqlite3_column_int64(s, 0);
	zct__colonne(f->adresse, sizeof(f->adresse), s, 1);
	f->dernier = (long)sqlite3_column_int64(s, 2);
	f->lu_jusqu = (long)sqlite3_column_int64(s, 3);
	f->non_lus = sqlite3_column_int(s, 4);
	f->brouillon = sqlite3_column_int(s, 7) != 0;
	/* le brouillon est ce que la liste montre pour son fil */
	zct__colonne(f->apercu, sizeof(f->apercu), s, f->brouillon ? 8 : 5);
	zct__colonne(f->etat, sizeof(f->etat), s, 6);
	f->contact_id = sqlite3_column_int64(s, 9);
	zct__colonne(f->affichage, sizeof(f->affichage), s, 10);
	zct__colonne(f->prenom, sizeof(f->prenom), s, 11);
	zct__colonne(f->nom, sizeof(f->nom), s, 12);
	zct__colonne(f->photo, sizeof(f->photo), s, 13);
}

int zct_fil_lister(zct *t, int decalage, int limite, zct_fil_f f, void *arg)
{
	int n = 0;
	sqlite3_stmt *s = zct__prep(t, FIL_SQL " WHERE f.dernier > 0 ORDER BY f.dernier DESC, f.id DESC LIMIT ? OFFSET ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int(s, 1, limite > 0 ? limite : -1);
	sqlite3_bind_int(s, 2, decalage > 0 ? decalage : 0);
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_fil fil;
		fil_lire(&fil, s);
		n++;
		if (f && !f(&fil, arg))
			break;
	}
	sqlite3_finalize(s);
	return n;
}

int zct_fil_lire(zct *t, int64_t fil_id, struct zct_fil *f)
{
	int rc = ZCT_ABSENT;
	sqlite3_stmt *s = zct__prep(t, FIL_SQL " WHERE f.id = ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, fil_id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		fil_lire(f, s);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

int zct_fil_messages(zct *t, int64_t fil_id, int decalage, int limite, zct_message_f f, void *arg)
{
	int n = 0;
	sqlite3_stmt *s = zct__prep(t, "SELECT id, fil_id, sens, etat, quand, texte, coalesce(jeton, '') FROM ("
			"SELECT * FROM message WHERE fil_id = ? ORDER BY quand DESC, id DESC LIMIT ? OFFSET ?)"
			" ORDER BY quand, id");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, fil_id);
	sqlite3_bind_int(s, 2, limite > 0 ? limite : -1);
	sqlite3_bind_int(s, 3, decalage > 0 ? decalage : 0);
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_message m;
		memset(&m, 0, sizeof(m));
		m.id = sqlite3_column_int64(s, 0);
		m.fil_id = sqlite3_column_int64(s, 1);
		zct__colonne(m.sens, sizeof(m.sens), s, 2);
		zct__colonne(m.etat, sizeof(m.etat), s, 3);
		m.quand = (long)sqlite3_column_int64(s, 4);
		m.texte = (const char *)sqlite3_column_text(s, 5);
		if (!m.texte)
			m.texte = "";
		zct__colonne(m.jeton, sizeof(m.jeton), s, 6);
		n++;
		if (f && !f(&m, arg))
			break;
	}
	sqlite3_finalize(s);
	return n;
}

int zct_fil_marquer_lu(zct *t, int64_t fil_id)
{
	sqlite3_stmt *s;
	int64_t reste = 0;
	int rc;
	/* rien de neuf : pas d'écriture */
	s = zct__prep(t, "SELECT count(*) FROM message m JOIN fil f ON f.id = m.fil_id"
			" WHERE f.id = ? AND m.sens = 'recu' AND m.quand > f.lu_jusqu");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, fil_id);
	if (sqlite3_step(s) == SQLITE_ROW)
		reste = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);
	if (!reste)
		return ZCT_OK;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "UPDATE fil SET lu_jusqu = max(lu_jusqu, coalesce("
			"(SELECT max(quand) FROM message WHERE fil_id = ?1 AND sens = 'recu'), 0)) WHERE id = ?1");
	if (s)
		sqlite3_bind_int64(s, 1, fil_id);
	return zct__fin(t, zct__faire(t, s));
}

int zct_fil_supprimer(zct *t, int64_t fil_id)
{
	sqlite3_stmt *s;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "DELETE FROM fil WHERE id = ?");	/* ses messages partent avec lui */
	if (s)
		sqlite3_bind_int64(s, 1, fil_id);
	return zct__fin(t, zct__faire(t, s));
}

int zct_fil_brouillon(zct *t, int64_t fil_id, const char *texte)
{
	sqlite3_stmt *s;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	if (!texte)
		texte = "";
	s = zct__prep(t, "UPDATE fil SET brouillon = ?, brouillon_le = ? WHERE id = ?");
	if (s) {
		ZCT__TXT(s, 1, texte);
		sqlite3_bind_int64(s, 2, texte[0] ? zct_maintenant(t) : 0);
		sqlite3_bind_int64(s, 3, fil_id);
	}
	rc = zct__faire(t, s);
	if (rc == ZCT_OK && sqlite3_changes(t->db) == 0)
		rc = ZCT_ABSENT;
	if (rc == ZCT_OK)
		rc = zct__fil_recaler(t, fil_id);
	return zct__fin(t, rc);
}

int zct_fil_brouillon_lire(zct *t, int64_t fil_id, char *texte, size_t n)
{
	int rc = ZCT_ABSENT;
	sqlite3_stmt *s = zct__prep(t, "SELECT brouillon FROM fil WHERE id = ?");
	if (n)
		texte[0] = 0;
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, fil_id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		zct__colonne(texte, n, s, 0);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

int zct_message_non_lus(zct *t)
{
	int64_t n = 0;
	zct__entier(t, "SELECT count(*) FROM message m JOIN fil f ON f.id = m.fil_id"
			" WHERE m.sens = 'recu' AND m.quand > f.lu_jusqu", &n);
	return (int)n;
}

int zct_message_compter(zct *t)
{
	int64_t n = 0;
	zct__entier(t, "SELECT count(*) FROM message", &n);
	return (int)n;
}

int zct_message_preparer(zct *t, const char *adresse, const char *texte, char jeton[24], int64_t *id)
{
	int64_t fil = 0;
	int rc;
	char ici[24] = "";
	if (!adresse || !adresse[0] || !texte || !texte[0])
		return ZCT_REFUS;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	if (jeton)
		zct__jeton(jeton);
	rc = zct__fil(t, adresse, true, &fil);
	if (rc == ZCT_OK)
		rc = zct__message_inserer(t, fil, "envoye", "attente", zct_maintenant(t), texte, jeton);
	if (rc == ZCT_OK && id)
		*id = sqlite3_last_insert_rowid(t->db);
	(void)ici;
	if (!jeton)
		return zct__fin(t, rc);
	if (rc == ZCT_OK && id)
		*id = sqlite3_last_insert_rowid(t->db);
	if (rc == ZCT_OK) {
		/* la ligne du message vient d'être écrite : son identifiant se relit par le jeton */
		sqlite3_stmt *s = zct__prep(t, "SELECT id FROM message WHERE jeton = ?");
		if (s) {
			ZCT__TXT(s, 1, jeton);
			if (sqlite3_step(s) == SQLITE_ROW && id)
				*id = sqlite3_column_int64(s, 0);
			sqlite3_finalize(s);
		}
	}
	return zct__fin(t, rc);
}

int zct__verdict_jeton(zct *t, const char *jeton, bool envoye);
int zct__verdict_jeton(zct *t, const char *jeton, bool envoye)
{
	/* « envoyé » est définitif : un second verdict du même jeton (ligne recopiée,
	 * reprise après range) ne le fait pas mentir (revue du shell 15, M2) */
	sqlite3_stmt *s = zct__prep(t, "UPDATE message SET etat = ? WHERE jeton = ? AND sens = 'envoye' AND etat <> 'envoye'");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, envoye ? "envoye" : "echec");
	ZCT__TXT(s, 2, jeton);
	if (zct__faire(t, s) != ZCT_OK)
		return ZCT_ERREUR;
	return sqlite3_changes(t->db) ? ZCT_OK : ZCT_ABSENT;
}

int zct_message_verdict(zct *t, const char *jeton, bool envoye)
{
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	return zct__fin(t, zct__verdict_jeton(t, jeton, envoye));
}

int zct__verdict_ancien(zct *t, const char *numero, long quand, bool envoye)
{
	char cle[ZCT_CLE];
	sqlite3_stmt *s;
	zct_cle(cle, numero, t->indicatif);
	if (!cle[0])
		return ZCT_ABSENT;
	s = zct__prep(t, "UPDATE message SET etat = ?1 WHERE id = (SELECT m.id FROM message m"
			" JOIN fil f ON f.id = m.fil_id WHERE f.cle = ?2 AND m.etat = 'attente' AND m.jeton IS NULL"
			" AND m.quand <= ?3 + 2 ORDER BY m.quand, m.id LIMIT 1)");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, envoye ? "envoye" : "echec");
	ZCT__TXT(s, 2, cle);
	sqlite3_bind_int64(s, 3, quand);
	if (zct__faire(t, s) != ZCT_OK)
		return ZCT_ERREUR;
	return sqlite3_changes(t->db) ? ZCT_OK : ZCT_ABSENT;
}

int zct_message_perimer(zct *t, long delai)
{
	sqlite3_stmt *s;
	int64_t n = 0;
	int rc;
	long limite = zct_maintenant(t) - delai;
	s = zct__prep(t, "SELECT count(*) FROM message WHERE etat = 'attente' AND quand < ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, limite);
	if (sqlite3_step(s) == SQLITE_ROW)
		n = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);
	if (!n)
		return 0;
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "UPDATE message SET etat = 'echec' WHERE etat = 'attente' AND quand < ?");
	if (s)
		sqlite3_bind_int64(s, 1, limite);
	rc = zct__fin(t, zct__faire(t, s));
	return rc == ZCT_OK ? (int)n : rc;
}

int zct_message_renvoyer(zct *t, int64_t id, char jeton[24])
{
	sqlite3_stmt *s;
	char etat[12] = "", sens[10] = "";
	int64_t fil = 0;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "SELECT etat, sens, fil_id FROM message WHERE id = ?");
	if (!s)
		return zct__fin(t, ZCT_ERREUR);
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		zct__colonne(etat, sizeof(etat), s, 0);
		zct__colonne(sens, sizeof(sens), s, 1);
		fil = sqlite3_column_int64(s, 2);
	}
	sqlite3_finalize(s);
	if (strcmp(sens, "envoye"))
		return zct__fin(t, ZCT_ABSENT);
	if (strcmp(etat, "echec"))
		return zct__fin(t, ZCT_REFUS);	/* en attente ou envoyé : rien à renvoyer */
	if (jeton)
		zct__jeton(jeton);
	s = zct__prep(t, "UPDATE message SET etat = 'attente', quand = ?, jeton = ?, essais = essais + 1 WHERE id = ?");
	if (s) {
		sqlite3_bind_int64(s, 1, zct_maintenant(t));
		if (jeton)
			ZCT__TXT(s, 2, jeton);
		else
			sqlite3_bind_null(s, 2);
		sqlite3_bind_int64(s, 3, id);
	}
	rc = zct__faire(t, s);
	if (rc == ZCT_OK)
		rc = zct__fil_recaler(t, fil);
	return zct__fin(t, rc);
}

int zct_message_lire(zct *t, int64_t id, struct zct_message *m, char *texte, size_t n)
{
	int rc = ZCT_ABSENT;
	sqlite3_stmt *s = zct__prep(t, "SELECT id, fil_id, sens, etat, quand, texte, coalesce(jeton, '') FROM message WHERE id = ?");
	memset(m, 0, sizeof(*m));
	if (n)
		texte[0] = 0;
	m->texte = n ? texte : "";
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		m->id = sqlite3_column_int64(s, 0);
		m->fil_id = sqlite3_column_int64(s, 1);
		zct__colonne(m->sens, sizeof(m->sens), s, 2);
		zct__colonne(m->etat, sizeof(m->etat), s, 3);
		m->quand = (long)sqlite3_column_int64(s, 4);
		zct__colonne(texte, n, s, 5);
		zct__colonne(m->jeton, sizeof(m->jeton), s, 6);
		rc = ZCT_OK;
	}
	sqlite3_finalize(s);
	return rc;
}

int zct_message_place(zct *t, int64_t id, int64_t *fil_id)
{
	int rc = ZCT_ABSENT;
	/* même ordre que zct_fil_messages : quand décroissant, puis id décroissant */
	sqlite3_stmt *s = zct__prep(t, "SELECT m.fil_id, (SELECT count(*) FROM message x WHERE x.fil_id = m.fil_id"
			" AND (x.quand > m.quand OR (x.quand = m.quand AND x.id > m.id))) FROM message m WHERE m.id = ?");
	if (fil_id)
		*fil_id = 0;
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int64(s, 1, id);
	if (sqlite3_step(s) == SQLITE_ROW) {
		if (fil_id)
			*fil_id = sqlite3_column_int64(s, 0);
		rc = sqlite3_column_int(s, 1);
	}
	sqlite3_finalize(s);
	return rc;
}
