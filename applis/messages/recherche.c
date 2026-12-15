// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/messages : la recherche plein texte dans les messages.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * La base de téléphonie (zct, shell 21) n'a pas d'index plein texte, et
 * Messages n'écrit jamais dans ses tables. L'index est donc à Messages, dans
 * sa base à lui : ~/.local/share/ztos/messages/recherche.db (dossier 0700,
 * fichier 0600, par zc_base). Une table FTS5, mots découpés par unicode61
 * sans les accents (« creme » trouve « crème »), recherche par début de mot.
 *
 * L'index suit la base : à chaque changement, les messages plus récents que
 * ce qu'il a déjà sont ajoutés ; s'il ne compte plus autant de messages que
 * la base (un fil supprimé ailleurs, une reprise), il est refait. Un fil
 * supprimé par Messages est retiré tout de suite (msg_recherche_oublier).
 * Il ne contient que ce que la base contient déjà, au même endroit protégé.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "messages.h"

#define RECHERCHE_ID	0x7A744D52	/* « ztMR » */

static sqlite3 *idx;

static int etape1(sqlite3 *db) {
	int rc = zc_base_faire(db, "CREATE VIRTUAL TABLE mot USING fts5(texte, fil UNINDEXED,"
		" quand UNINDEXED, recu UNINDEXED, tokenize = 'unicode61 remove_diacritics 2')");
	if (rc == SQLITE_OK)
		rc = zc_base_faire(db, "CREATE TABLE suivi (fil INTEGER PRIMARY KEY, dernier INTEGER NOT NULL)");
	return rc;
}
static const zc_migration etapes[] = { etape1 };
static const struct zc_base base = {
	.appli = "messages", .nom = "recherche", .application_id = RECHERCHE_ID,
	.durable = false, .etapes = etapes, .n_etapes = 1,
};

bool msg_recherche_ouvrir(const char *chemin) {
	msg_recherche_fermer();
	enum zc_base_etat e = chemin ? zc_base_ouvrir_chemin(&base, chemin, &idx) : zc_base_ouvrir(&base, &idx);
	if (e == ZC_BASE_OK) return true;
	/* plus récente ou illisible : pas de recherche, l'appli marche sans */
	if (idx) zc_base_fermer(idx);
	idx = NULL;
	return false;
}

void msg_recherche_fermer(void) {
	if (idx) zc_base_fermer(idx);
	idx = NULL;
}

int msg_recherche_compter(void) {
	int64_t n = -1;
	if (!idx || zc_base_entier(idx, "SELECT count(*) FROM mot", &n) != SQLITE_OK) return -1;
	return (int)n;
}

/* ---- suivre la base --------------------------------------------------------- */

struct ajout {
	sqlite3_stmt *ins;
	int64_t deja;		/* le plus grand identifiant déjà indexé pour ce fil */
	int64_t plus_grand;
	int ajoutes;
	bool fini;		/* tranche arrivée à du déjà indexé */
	bool erreur;
};

static bool message_vu(const struct zct_message *m, void *arg) {
	struct ajout *a = arg;
	if (m->id <= a->deja) {
		a->fini = true;
		return true;	/* la tranche va du plus ancien au plus récent : continuer */
	}
	sqlite3_reset(a->ins);
	sqlite3_bind_int64(a->ins, 1, m->id);
	sqlite3_bind_text(a->ins, 2, m->texte ? m->texte : "", -1, SQLITE_STATIC);
	sqlite3_bind_int64(a->ins, 3, m->fil_id);
	sqlite3_bind_int64(a->ins, 4, m->quand);
	sqlite3_bind_int(a->ins, 5, !strcmp(m->sens, "recu"));
	if (sqlite3_step(a->ins) != SQLITE_DONE) a->erreur = true;
	else a->ajoutes++;
	if (m->id > a->plus_grand) a->plus_grand = m->id;
	return true;
}

struct fils { int64_t *id; long *dernier; int n, cap; };

static bool fil_vu(const struct zct_fil *f, void *arg) {
	struct fils *l = arg;
	if (l->n == l->cap) {
		int cap = l->cap ? 2 * l->cap : 64;
		int64_t *i = realloc(l->id, (size_t)cap * sizeof(*i));
		if (!i) return false;
		l->id = i;
		long *d = realloc(l->dernier, (size_t)cap * sizeof(*d));
		if (!d) return false;
		l->dernier = d;
		l->cap = cap;
	}
	l->id[l->n] = f->id;
	l->dernier[l->n++] = f->dernier;
	return true;
}

/* Les messages d'un fil plus récents que `deja` (identifiants croissants). */
static int suivre_fil(sqlite3_stmt *ins, int64_t fil, int64_t deja, int64_t *plus_grand, bool *erreur) {
	int total = 0;
	*plus_grand = deja;
	for (int dec = 0;; dec += 200) {
		struct ajout a = { .ins = ins, .deja = deja, .plus_grand = *plus_grand };
		int n = zct_fil_messages(msg.t, fil, dec, 200, message_vu, &a);
		total += a.ajoutes;
		*plus_grand = a.plus_grand;
		if (a.erreur || n < 0) { *erreur = true; break; }
		if (a.fini || n < 200) break;
	}
	return total;
}

int msg_recherche_suivre(void) {
	if (!idx || !msg.t) return -1;
	struct fils l = { 0 };
	if (zct_fil_lister(msg.t, 0, 0, fil_vu, &l) < 0) {
		free(l.id);
		free(l.dernier);
		return -1;
	}
	int ajoutes = 0;
	bool erreur = false, refait = false;
	int64_t dans_base = zct_message_compter(msg.t);
	for (int essai = 0; essai < 2 && !erreur; essai++) {
		if (zc_base_faire(idx, "BEGIN IMMEDIATE") != SQLITE_OK) { erreur = true; break; }
		if (essai == 1) {
			/* l'index ne compte plus comme la base : tout refaire */
			zc_base_faire(idx, "DELETE FROM mot");
			zc_base_faire(idx, "DELETE FROM suivi");
			refait = true;
		}
		/* les fils qui n'existent plus sortent de l'index */
		zc_base_faire(idx, "CREATE TEMP TABLE IF NOT EXISTS vivants (fil INTEGER PRIMARY KEY)");
		zc_base_faire(idx, "DELETE FROM vivants");
		sqlite3_stmt *viv = NULL, *ins = NULL, *lu = NULL, *note = NULL;
		sqlite3_prepare_v2(idx, "INSERT OR IGNORE INTO vivants(fil) VALUES(?)", -1, &viv, NULL);
		sqlite3_prepare_v2(idx, "INSERT OR REPLACE INTO mot(rowid, texte, fil, quand, recu) VALUES(?, ?, ?, ?, ?)", -1, &ins, NULL);
		sqlite3_prepare_v2(idx, "SELECT dernier FROM suivi WHERE fil = ?", -1, &lu, NULL);
		sqlite3_prepare_v2(idx, "INSERT OR REPLACE INTO suivi(fil, dernier) VALUES(?, ?)", -1, &note, NULL);
		if (!viv || !ins || !lu || !note) erreur = true;
		for (int i = 0; i < l.n && !erreur; i++) {
			sqlite3_reset(viv);
			sqlite3_bind_int64(viv, 1, l.id[i]);
			sqlite3_step(viv);
			int64_t deja = 0, plus_grand = 0;
			sqlite3_reset(lu);
			sqlite3_bind_int64(lu, 1, l.id[i]);
			if (sqlite3_step(lu) == SQLITE_ROW) deja = sqlite3_column_int64(lu, 0);
			ajoutes += suivre_fil(ins, l.id[i], deja, &plus_grand, &erreur);
			if (plus_grand != deja) {
				sqlite3_reset(note);
				sqlite3_bind_int64(note, 1, l.id[i]);
				sqlite3_bind_int64(note, 2, plus_grand);
				if (sqlite3_step(note) != SQLITE_DONE) erreur = true;
			}
		}
		sqlite3_finalize(viv);
		sqlite3_finalize(ins);
		sqlite3_finalize(lu);
		sqlite3_finalize(note);
		if (!erreur) {
			zc_base_faire(idx, "DELETE FROM mot WHERE fil NOT IN (SELECT fil FROM vivants)");
			zc_base_faire(idx, "DELETE FROM suivi WHERE fil NOT IN (SELECT fil FROM vivants)");
		}
		if (erreur) {
			zc_base_faire(idx, "ROLLBACK");
			break;
		}
		zc_base_faire(idx, "COMMIT");
		if (msg_recherche_compter() == dans_base || refait) break;
	}
	free(l.id);
	free(l.dernier);
	return erreur ? -1 : ajoutes;
}

void msg_recherche_oublier(int64_t fil) {
	if (!idx) return;
	sqlite3_stmt *s = NULL;
	zc_base_faire(idx, "BEGIN IMMEDIATE");
	if (sqlite3_prepare_v2(idx, "DELETE FROM mot WHERE fil = ?", -1, &s, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(s, 1, fil);
		sqlite3_step(s);
	}
	sqlite3_finalize(s);
	s = NULL;
	if (sqlite3_prepare_v2(idx, "DELETE FROM suivi WHERE fil = ?", -1, &s, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(s, 1, fil);
		sqlite3_step(s);
	}
	sqlite3_finalize(s);
	zc_base_faire(idx, "COMMIT");
}

/* ---- chercher ---------------------------------------------------------------- */

/* Un mot tapé devient "mot"* : les guillemets du mot sont doublés, rien de ce
 * que la personne tape n'est lu comme un opérateur de FTS5. */
void msg_recherche_requete(char *sortie, size_t n, const char *tape) {
	size_t o = 0;
	const char *c = tape ? tape : "";
	if (n) sortie[0] = 0;
	while (*c) {
		while (*c && (unsigned char)*c <= ' ') c++;
		if (!*c) break;
		const char *debut = c;
		while (*c && (unsigned char)*c > ' ') c++;
		size_t l = (size_t)(c - debut);
		/* place : espace, deux guillemets, l'étoile, les guillemets doublés */
		size_t guillemets = 0;
		for (size_t i = 0; i < l; i++) guillemets += debut[i] == '"';
		if (o + l + guillemets + 5 >= n) break;
		if (o) sortie[o++] = ' ';
		sortie[o++] = '"';
		for (size_t i = 0; i < l; i++) {
			if (debut[i] == '"') sortie[o++] = '"';
			sortie[o++] = debut[i];
		}
		sortie[o++] = '"';
		sortie[o++] = '*';
		sortie[o] = 0;
	}
}

int msg_recherche(const char *tape, int decalage, int limite, msg_trouve_f f, void *arg) {
	char requete[600];
	msg_recherche_requete(requete, sizeof(requete), tape);
	if (!idx || !requete[0]) return 0;
	sqlite3_stmt *s = NULL;
	if (sqlite3_prepare_v2(idx, "SELECT rowid, fil, quand, recu,"
			" snippet(mot, 0, char(1), char(2), '…', 14) FROM mot WHERE mot MATCH ?"
			" ORDER BY quand DESC, rowid DESC LIMIT ? OFFSET ?", -1, &s, NULL) != SQLITE_OK) return -1;
	sqlite3_bind_text(s, 1, requete, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int(s, 2, limite > 0 ? limite : -1);
	sqlite3_bind_int(s, 3, decalage > 0 ? decalage : 0);
	int n = 0, rc;
	while ((rc = sqlite3_step(s)) == SQLITE_ROW) {
		struct msg_trouve r;
		memset(&r, 0, sizeof(r));
		r.message = sqlite3_column_int64(s, 0);
		r.fil = sqlite3_column_int64(s, 1);
		r.quand = (long)sqlite3_column_int64(s, 2);
		r.recu = sqlite3_column_int(s, 3) != 0;
		const char *e = (const char *)sqlite3_column_text(s, 4);
		snprintf(r.extrait, sizeof(r.extrait), "%s", e ? e : "");
		/* coupé au milieu d'un caractère : retiré */
		size_t l = strlen(r.extrait);
		if (l == sizeof(r.extrait) - 1) {
			while (l && ((unsigned char)r.extrait[l - 1] & 0xc0) == 0x80) l--;
			if (l && (unsigned char)r.extrait[l - 1] >= 0xc0) l--;
			r.extrait[l] = 0;
		}
		for (char *c = r.extrait; *c; c++) {
			if (*c == '\n' || *c == '\t' || *c == '\r') *c = ' ';
		}
		n++;
		if (f && !f(&r, arg)) break;
	}
	sqlite3_finalize(s);
	return rc == SQLITE_ROW || rc == SQLITE_DONE ? n : -1;
}
