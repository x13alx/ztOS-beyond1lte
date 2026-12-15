// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : le journal des appels, lu par tranches et joint aux fiches par la
 * clé du numéro. Les appels masqués (numéro vide) y figurent.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <string.h>

#include "zct-interne.h"

/* La fiche d'un appel : celle, non supprimée, la plus anciennement créée qui a ce numéro. */
#define APPEL_SQL \
	"SELECT a.id, a.sens, a.debut, a.duree, a.numero, a.fin, a.vu, coalesce(c.id, 0)," \
	" coalesce(c.affichage, ''), coalesce(c.prenom, ''), coalesce(c.nom, ''), coalesce(c.photo, '')," \
	" coalesce(n.type, '') FROM appel a" \
	" LEFT JOIN numero n ON n.id = (SELECT x.id FROM numero x JOIN contact y ON y.id = x.contact_id" \
	"  WHERE a.cle <> '' AND x.cle = a.cle AND y.supprime_le IS NULL ORDER BY y.cree_le, y.id LIMIT 1)" \
	" LEFT JOIN contact c ON c.id = n.contact_id"

static void appel_lire(struct zct_appel *a, sqlite3_stmt *s)
{
	memset(a, 0, sizeof(*a));
	a->id = sqlite3_column_int64(s, 0);
	zct__colonne(a->sens, sizeof(a->sens), s, 1);
	a->debut = (long)sqlite3_column_int64(s, 2);
	a->duree = (long)sqlite3_column_int64(s, 3);
	zct__colonne(a->numero, sizeof(a->numero), s, 4);
	zct__colonne(a->fin, sizeof(a->fin), s, 5);
	a->vu = sqlite3_column_int(s, 6) != 0;
	a->contact_id = sqlite3_column_int64(s, 7);
	zct__colonne(a->affichage, sizeof(a->affichage), s, 8);
	zct__colonne(a->prenom, sizeof(a->prenom), s, 9);
	zct__colonne(a->nom, sizeof(a->nom), s, 10);
	zct__colonne(a->photo, sizeof(a->photo), s, 11);
	zct__colonne(a->type, sizeof(a->type), s, 12);
}

static int appels_rendre(sqlite3_stmt *s, zct_appel_f f, void *arg)
{
	int n = 0;
	while (sqlite3_step(s) == SQLITE_ROW) {
		struct zct_appel a;
		appel_lire(&a, s);
		n++;
		if (f && !f(&a, arg))
			break;
	}
	sqlite3_finalize(s);
	return n;
}

int zct_appel_lister(zct *t, int decalage, int limite, zct_appel_f f, void *arg)
{
	sqlite3_stmt *s = zct__prep(t, APPEL_SQL " ORDER BY a.debut DESC, a.id DESC LIMIT ? OFFSET ?");
	if (!s)
		return ZCT_ERREUR;
	sqlite3_bind_int(s, 1, limite > 0 ? limite : -1);
	sqlite3_bind_int(s, 2, decalage > 0 ? decalage : 0);
	return appels_rendre(s, f, arg);
}

int zct_appel_du_numero(zct *t, const char *numero, int limite, zct_appel_f f, void *arg)
{
	char cle[ZCT_CLE];
	sqlite3_stmt *s;
	zct_cle(cle, numero, t->indicatif);
	if (!cle[0])
		return 0;
	s = zct__prep(t, APPEL_SQL " WHERE a.cle = ? ORDER BY a.debut DESC, a.id DESC LIMIT ?");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, cle);
	sqlite3_bind_int(s, 2, limite > 0 ? limite : -1);
	return appels_rendre(s, f, arg);
}

int zct_appel_manques_non_vus(zct *t)
{
	int64_t n = 0;
	zct__entier(t, "SELECT count(*) FROM appel WHERE sens = 'manque' AND vu = 0", &n);
	return (int)n;
}

int zct_appel_compter(zct *t)
{
	int64_t n = 0;
	zct__entier(t, "SELECT count(*) FROM appel", &n);
	return (int)n;
}

int zct_appel_tout_vu(zct *t)
{
	int rc;
	if (!zct_appel_manques_non_vus(t))
		return ZCT_OK;	/* rien à écrire : pas de transaction, pas de réveil des autres */
	rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	return zct__fin(t, zct__exec(t, "UPDATE appel SET vu = 1 WHERE vu = 0"));
}

int zct_appel_supprimer(zct *t, int64_t id)
{
	sqlite3_stmt *s;
	int rc = zct__debut(t);
	if (rc != ZCT_OK)
		return rc;
	s = zct__prep(t, "DELETE FROM appel WHERE id = ?");
	if (s)
		sqlite3_bind_int64(s, 1, id);
	return zct__fin(t, zct__faire(t, s));
}

int zct__appel_inserer(zct *t, const char *sens, long debut, long duree, const char *numero,
		const char *fin, bool si_absent)
{
	char cle[ZCT_CLE];
	sqlite3_stmt *s;
	if (!numero)
		numero = "";
	/* les mots de call_result (docs/materiel/contrat-reseau.md) ; un mot inconnu se lit comme rien */
	static const char *const fins[] = { "ended", "busy", "drop", "noanswer", "unassigned", "rejected", NULL };
	bool connu = false;
	for (int i = 0; fin && fins[i]; i++)
		connu = connu || !strcmp(fin, fins[i]);
	if (!connu)
		fin = "";
	zct_cle(cle, numero, t->indicatif);
	if (si_absent) {
		bool la = false;
		s = zct__prep(t, "SELECT 1 FROM appel WHERE sens = ? AND debut = ? AND numero = ? AND duree = ?");
		if (!s)
			return ZCT_ERREUR;
		ZCT__TXT(s, 1, sens);
		sqlite3_bind_int64(s, 2, debut);
		ZCT__TXT(s, 3, numero);
		sqlite3_bind_int64(s, 4, duree);
		la = sqlite3_step(s) == SQLITE_ROW;
		sqlite3_finalize(s);
		if (la)
			return ZCT_ABSENT;	/* déjà rangé */
	}
	s = zct__prep(t, "INSERT INTO appel(sens, debut, duree, numero, cle, fin, vu) VALUES(?, ?, ?, ?, ?, ?, ?)");
	if (!s)
		return ZCT_ERREUR;
	ZCT__TXT(s, 1, sens);
	sqlite3_bind_int64(s, 2, debut);
	sqlite3_bind_int64(s, 3, duree < 0 ? 0 : duree);
	ZCT__TXT(s, 4, numero);
	ZCT__TXT(s, 5, cle);
	ZCT__TXT(s, 6, fin);
	sqlite3_bind_int(s, 7, strcmp(sens, "manque") ? 1 : 0);
	return zct__faire(t, s);
}
