// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/musique : la bibliothèque vue par l'interface (lecture de la
 * base), et ce que l'interface y écrit : listes, favoris, réglages.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * La bibliothèque entière (albums, artistes, morceaux, listes) est lue sur le
 * fil de travail, par une connexion à lui en lecture seule : la connexion de
 * l'interface n'est jamais partagée entre deux fils. Les pages poussées (un
 * album, un artiste, une liste, la file, une recherche) sont petites : lues
 * sur place. Mesure au banc : 10 000 morceaux, liste triée en 4 ms, recherche
 * en 2 ms (journal du shell 24).
 */
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "musique.h"

sqlite3 *m_base;
struct m_biblio m_biblio;
struct m_detail m_detail;
uint64_t m_revision = 1;

static char *dup(const unsigned char *s)
{
	return strdup(s ? (const char *)s : "");
}

static sqlite3_stmt *preparer(sqlite3 *db, const char *sql)
{
	sqlite3_stmt *s = NULL;
	if (!db || sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK) {
		if (db)
			fprintf(stderr, "ztmusique : %s\n", sqlite3_errmsg(db));
		return NULL;
	}
	return s;
}

bool m_base_ouvrir(void)
{
	enum zc_base_etat e = zc_base_ouvrir(&mu_base, &m_base);
	return e != ZC_BASE_ECHEC;
}

void m_texte_duree(char *sortie, size_t n, int64_t ms)
{
	zc_duree(sortie, n, ms > 0 ? (ms + 500) / 1000 : 0);
}

/* La lettre d'une clé de tri : A à Z, sinon « # ». */
static void lettre(char *sortie, const char *tri)
{
	char c = tri && tri[0] >= 'a' && tri[0] <= 'z' ? (char)(tri[0] - 32) : '#';
	sortie[0] = c;
	sortie[1] = 0;
}

/* Rangées à lettres : une tête à chaque nouvelle lettre, puis les éléments. */
static struct m_rang *rangs(const char *const *tris, int n, int *nr)
{
	struct m_rang *r = malloc(sizeof(*r) * (size_t)(2 * n + 1));
	char avant[8] = "";
	*nr = 0;
	if (!r)
		return NULL;
	for (int i = 0; i < n; i++) {
		char l[8];
		lettre(l, tris[i]);
		if (strcmp(l, avant)) {
			snprintf(r[*nr].lettre, sizeof(r[*nr].lettre), "%s", l);
			r[(*nr)++].i = -1;
			snprintf(avant, sizeof(avant), "%s", l);
		}
		r[*nr].lettre[0] = 0;
		r[(*nr)++].i = i;
	}
	return r;
}

static char *chemin_pochette(const unsigned char *nom)
{
	const char *d = mu_dossier_pochettes();
	char c[PATH_MAX];
	if (!nom || !nom[0] || !d)
		return strdup("");
	snprintf(c, sizeof(c), "%s/%s", d, (const char *)nom);
	return strdup(c);
}

static void lire_morceau(sqlite3_stmt *s, struct m_morceau *m)
{
	/* colonnes : id, titre, artiste, album, chemin, duree_ms, disque, piste */
	m->id = sqlite3_column_int64(s, 0);
	m->titre = dup(sqlite3_column_text(s, 1));
	m->artiste = dup(sqlite3_column_text(s, 2));
	m->album = dup(sqlite3_column_text(s, 3));
	m->chemin = dup(sqlite3_column_text(s, 4));
	m->duree_ms = sqlite3_column_int64(s, 5);
	m->disque = sqlite3_column_int(s, 6);
	m->piste = sqlite3_column_int(s, 7);
}

#define COLONNES_MORCEAU "m.id, m.titre, ar.nom, coalesce(al.titre, ''), m.chemin, m.duree_ms, m.disque, m.piste"
#define JOINTURES_MORCEAU " FROM morceau m JOIN artiste ar ON ar.id = m.artiste_id LEFT JOIN album al ON al.id = m.album_id"

static void lire_album(sqlite3_stmt *s, struct m_album *a)
{
	/* colonnes : id, titre, artiste, pochette, annee, n, durée */
	a->id = sqlite3_column_int64(s, 0);
	a->titre = dup(sqlite3_column_text(s, 1));
	a->artiste = dup(sqlite3_column_text(s, 2));
	a->pochette = chemin_pochette(sqlite3_column_text(s, 3));
	a->annee = sqlite3_column_int(s, 4);
	a->n = sqlite3_column_int(s, 5);
	a->duree_ms = sqlite3_column_int64(s, 6);
}

#define REQ_ALBUMS "SELECT a.id, a.titre, ar.nom, a.pochette, coalesce(a.annee, 0)," \
	" (SELECT count(*) FROM morceau WHERE album_id = a.id)," \
	" (SELECT coalesce(sum(duree_ms), 0) FROM morceau WHERE album_id = a.id)" \
	" FROM album a JOIN artiste ar ON ar.id = a.artiste_id"

static void charger(sqlite3 *db, struct m_biblio *b)
{
	sqlite3_stmt *s;
	char **tris;
	int cap;

	memset(b, 0, sizeof(*b));
	if ((s = preparer(db, REQ_ALBUMS " ORDER BY a.tri, ar.tri, a.id"))) {
		cap = 0;
		while (sqlite3_step(s) == SQLITE_ROW) {
			if (b->n_albums == cap) {
				cap = cap ? 2 * cap : 64;
				b->albums = realloc(b->albums, sizeof(*b->albums) * (size_t)cap);
			}
			lire_album(s, &b->albums[b->n_albums++]);
		}
		sqlite3_finalize(s);
	}

	if ((s = preparer(db, "SELECT ar.id, ar.nom, ar.tri,"
			" (SELECT count(*) FROM album WHERE artiste_id = ar.id),"
			" (SELECT count(*) FROM morceau WHERE artiste_id = ar.id)"
			" FROM artiste ar ORDER BY ar.tri, ar.id"))) {
		cap = 0;
		tris = NULL;
		while (sqlite3_step(s) == SQLITE_ROW) {
			if (b->n_artistes == cap) {
				cap = cap ? 2 * cap : 64;
				b->artistes = realloc(b->artistes, sizeof(*b->artistes) * (size_t)cap);
				tris = realloc(tris, sizeof(*tris) * (size_t)cap);
			}
			struct m_artiste *a = &b->artistes[b->n_artistes];
			a->id = sqlite3_column_int64(s, 0);
			a->nom = dup(sqlite3_column_text(s, 1));
			tris[b->n_artistes] = dup(sqlite3_column_text(s, 2));
			a->albums = sqlite3_column_int(s, 3);
			a->morceaux = sqlite3_column_int(s, 4);
			b->n_artistes++;
		}
		sqlite3_finalize(s);
		b->rangs_artistes = rangs((const char *const *)tris, b->n_artistes, &b->n_rangs_artistes);
		for (int i = 0; i < b->n_artistes; i++)
			free(tris[i]);
		free(tris);
	}

	/* le même ordre que l'origine « tout » du démon : un rang ici est un rang là-bas */
	if ((s = preparer(db, "SELECT " COLONNES_MORCEAU ", m.tri" JOINTURES_MORCEAU " ORDER BY m.tri, m.id"))) {
		cap = 0;
		tris = NULL;
		while (sqlite3_step(s) == SQLITE_ROW) {
			if (b->n_morceaux == cap) {
				cap = cap ? 2 * cap : 256;
				b->morceaux = realloc(b->morceaux, sizeof(*b->morceaux) * (size_t)cap);
				tris = realloc(tris, sizeof(*tris) * (size_t)cap);
			}
			lire_morceau(s, &b->morceaux[b->n_morceaux]);
			tris[b->n_morceaux] = dup(sqlite3_column_text(s, 8));
			b->duree_ms += b->morceaux[b->n_morceaux].duree_ms;
			b->n_morceaux++;
		}
		sqlite3_finalize(s);
		b->rangs_morceaux = rangs((const char *const *)tris, b->n_morceaux, &b->n_rangs_morceaux);
		for (int i = 0; i < b->n_morceaux; i++)
			free(tris[i]);
		free(tris);
	}

	/* les trois listes calculées, puis celles de l'utilisateur */
	static const struct { const char *nom, *origine, *compte; } calculees[] = {
		{ "favourites", "favoris", "SELECT count(*) FROM favori f JOIN morceau m ON m.chemin = f.chemin" },
		{ "recently added", "recents", "SELECT min(count(*), 100) FROM morceau" },
		{ "most played", "ecoutes", "SELECT min(count(*), 100) FROM morceau WHERE ecoutes > 0" },
	};
	int nl = 3;
	if ((s = preparer(db, "SELECT count(*) FROM liste"))) {
		if (sqlite3_step(s) == SQLITE_ROW)
			nl += sqlite3_column_int(s, 0);
		sqlite3_finalize(s);
	}
	b->listes = calloc((size_t)nl, sizeof(*b->listes));
	for (int i = 0; b->listes && i < 3; i++) {
		int64_t n = 0;
		b->listes[i].nom = strdup(calculees[i].nom);
		snprintf(b->listes[i].origine, sizeof(b->listes[i].origine), "%s", calculees[i].origine);
		zc_base_entier(db, calculees[i].compte, &n);
		b->listes[i].n = (int)n;
		b->n_listes++;
	}
	if (b->listes && (s = preparer(db, "SELECT l.id, l.nom, (SELECT count(*) FROM liste_morceau WHERE liste_id = l.id)"
				       " FROM liste l ORDER BY l.nom COLLATE NOCASE, l.id"))) {
		while (sqlite3_step(s) == SQLITE_ROW && b->n_listes < nl) {
			struct m_liste *l = &b->listes[b->n_listes++];
			l->id = sqlite3_column_int64(s, 0);
			l->nom = dup(sqlite3_column_text(s, 1));
			l->n = sqlite3_column_int(s, 2);
			snprintf(l->origine, sizeof(l->origine), "liste:%lld", (long long)l->id);
		}
		sqlite3_finalize(s);
	}
}

static void liberer_morceaux(struct m_morceau *m, int n)
{
	for (int i = 0; m && i < n; i++) {
		free(m[i].titre);
		free(m[i].artiste);
		free(m[i].album);
		free(m[i].chemin);
	}
	free(m);
}

static void liberer_albums(struct m_album *a, int n)
{
	for (int i = 0; a && i < n; i++) {
		free(a[i].titre);
		free(a[i].artiste);
		free(a[i].pochette);
	}
	free(a);
}

static void liberer_artistes(struct m_artiste *a, int n)
{
	for (int i = 0; a && i < n; i++)
		free(a[i].nom);
	free(a);
}

void m_biblio_liberer(struct m_biblio *b)
{
	liberer_albums(b->albums, b->n_albums);
	liberer_artistes(b->artistes, b->n_artistes);
	liberer_morceaux(b->morceaux, b->n_morceaux);
	for (int i = 0; b->listes && i < b->n_listes; i++)
		free(b->listes[i].nom);
	free(b->listes);
	free(b->rangs_artistes);
	free(b->rangs_morceaux);
	memset(b, 0, sizeof(*b));
}

/* ---- le chargement sur le fil de travail ---- */

struct tache { struct m_biblio b; bool fait; };
static int tache_en_cours;

static void faire(void *arg)
{
	struct tache *t = arg;
	char chemin[PATH_MAX];
	sqlite3 *db = NULL;
	if (!zc_chemin_donnees(chemin, sizeof(chemin), MU_APPLI, "musique.db"))
		return;
	if (sqlite3_open_v2(chemin, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, NULL) == SQLITE_OK) {
		sqlite3_busy_timeout(db, 2000);
		charger(db, &t->b);
		t->fait = true;
	}
	sqlite3_close(db);
}

static void fini(void *arg)
{
	struct tache *t = arg;
	tache_en_cours = 0;
	if (t->fait) {
		zmc_list_lock(true);	/* les rangées se dessinent aussi sur le fil du cœur */
		m_biblio_liberer(&m_biblio);
		m_biblio = t->b;
		m_revision++;
		zmc_list_lock(false);
		if (zmc.page <= P_LISTES)
			zmc_redraw();
	}
	free(t);
}

void m_biblio_charger(void)
{
	if (tache_en_cours)
		return;		/* un chargement va déjà arriver ; le suivant relira tout */
	struct tache *t = calloc(1, sizeof(*t));
	if (t)
		tache_en_cours = zc_travail(faire, fini, t);
}

void m_biblio_charger_maintenant(void)
{
	struct m_biblio b;
	if (!m_base)
		return;
	charger(m_base, &b);
	m_biblio_liberer(&m_biblio);
	m_biblio = b;
	m_revision++;
}

/* ---- les pages poussées ---- */

void m_detail_vider(void)
{
	liberer_morceaux(m_detail.morceaux, m_detail.n);
	liberer_albums(m_detail.albums, m_detail.n_albums);
	liberer_artistes(m_detail.artistes, m_detail.n_artistes);
	memset(&m_detail, 0, sizeof(m_detail));
	m_revision++;
}

static void detail_morceaux(sqlite3_stmt *s)
{
	int cap = 0;
	while (s && sqlite3_step(s) == SQLITE_ROW) {
		if (m_detail.n == cap) {
			cap = cap ? 2 * cap : 32;
			m_detail.morceaux = realloc(m_detail.morceaux, sizeof(*m_detail.morceaux) * (size_t)cap);
		}
		lire_morceau(s, &m_detail.morceaux[m_detail.n]);
		m_detail.duree_ms += m_detail.morceaux[m_detail.n].duree_ms;
		m_detail.n++;
	}
	sqlite3_finalize(s);
}

static void detail_albums(sqlite3_stmt *s)
{
	int cap = 0;
	while (s && sqlite3_step(s) == SQLITE_ROW) {
		if (m_detail.n_albums == cap) {
			cap = cap ? 2 * cap : 16;
			m_detail.albums = realloc(m_detail.albums, sizeof(*m_detail.albums) * (size_t)cap);
		}
		lire_album(s, &m_detail.albums[m_detail.n_albums++]);
	}
	sqlite3_finalize(s);
}

void m_detail_album(int64_t id)
{
	sqlite3_stmt *s;
	m_detail_vider();
	m_detail.id = id;
	snprintf(m_detail.origine, sizeof(m_detail.origine), "album:%lld", (long long)id);
	if ((s = preparer(m_base, REQ_ALBUMS " WHERE a.id = ?"))) {
		sqlite3_bind_int64(s, 1, id);
		if (sqlite3_step(s) == SQLITE_ROW) {
			struct m_album a;
			lire_album(s, &a);
			snprintf(m_detail.titre, sizeof(m_detail.titre), "%s", a.titre);
			if (a.annee)
				snprintf(m_detail.sous_titre, sizeof(m_detail.sous_titre), "%s · %d", a.artiste, a.annee);
			else
				snprintf(m_detail.sous_titre, sizeof(m_detail.sous_titre), "%s", a.artiste);
			snprintf(m_detail.pochette, sizeof(m_detail.pochette), "%s", a.pochette);
			free(a.titre);
			free(a.artiste);
			free(a.pochette);
		}
		sqlite3_finalize(s);
	}
	/* le même ordre que l'origine album:ID du démon */
	if ((s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU
			  " WHERE m.album_id = ? ORDER BY m.disque, m.piste, m.tri, m.id"))) {
		sqlite3_bind_int64(s, 1, id);
		detail_morceaux(s);
	}
}

void m_detail_artiste(int64_t id)
{
	sqlite3_stmt *s;
	m_detail_vider();
	m_detail.id = id;
	snprintf(m_detail.origine, sizeof(m_detail.origine), "artiste:%lld", (long long)id);
	if ((s = preparer(m_base, "SELECT nom FROM artiste WHERE id = ?"))) {
		sqlite3_bind_int64(s, 1, id);
		if (sqlite3_step(s) == SQLITE_ROW)
			snprintf(m_detail.titre, sizeof(m_detail.titre), "%s", (const char *)sqlite3_column_text(s, 0));
		sqlite3_finalize(s);
	}
	/* ses albums, et ceux où il chante (compilations), par année */
	if ((s = preparer(m_base, REQ_ALBUMS " WHERE a.artiste_id = ?1 OR a.id IN"
			  " (SELECT album_id FROM morceau WHERE artiste_id = ?1) ORDER BY coalesce(a.annee, 9999), a.tri"))) {
		sqlite3_bind_int64(s, 1, id);
		detail_albums(s);
	}
	/* le même ordre que l'origine artiste:ID du démon */
	if ((s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU
			  " WHERE m.artiste_id = ?1 OR al.artiste_id = ?1"
			  " ORDER BY al.annee, al.tri, m.disque, m.piste, m.tri, m.id"))) {
		sqlite3_bind_int64(s, 1, id);
		detail_morceaux(s);
	}
}

void m_detail_liste(const struct m_liste *l)
{
	sqlite3_stmt *s = NULL;
	m_detail_vider();
	m_detail.id = l->id;
	snprintf(m_detail.titre, sizeof(m_detail.titre), "%s", l->id ? l->nom : ZT_(l->nom));
	snprintf(m_detail.origine, sizeof(m_detail.origine), "%s", l->origine);
	/* le même ordre que les origines du démon */
	if (!strcmp(l->origine, "favoris"))
		s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU " JOIN favori f ON f.chemin = m.chemin"
			     " ORDER BY f.ajoute_le DESC, m.id");
	else if (!strcmp(l->origine, "recents"))
		s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU
			     " ORDER BY m.ajoute_le DESC, m.album_id, m.disque, m.piste LIMIT 100");
	else if (!strcmp(l->origine, "ecoutes"))
		s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU
			     " WHERE m.ecoutes > 0 ORDER BY m.ecoutes DESC, m.ecoute_le DESC LIMIT 100");
	else if ((s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU
			       " JOIN liste_morceau l ON l.chemin = m.chemin WHERE l.liste_id = ? ORDER BY l.rang")))
		sqlite3_bind_int64(s, 1, l->id);
	detail_morceaux(s);
}

void m_detail_file(void)
{
	sqlite3_stmt *s;
	m_detail_vider();
	snprintf(m_detail.origine, sizeof(m_detail.origine), "file");
	/* une ligne hors bibliothèque garde son titre et son chemin, sans artiste */
	if ((s = preparer(m_base, "SELECT coalesce(m.id, 0), coalesce(m.titre, f.titre, f.chemin),"
			  " coalesce(ar.nom, ''), coalesce(al.titre, ''), f.chemin, coalesce(m.duree_ms, 0),"
			  " coalesce(m.disque, 1), coalesce(m.piste, 0)"
			  " FROM file f LEFT JOIN morceau m ON m.id = f.morceau_id"
			  " LEFT JOIN artiste ar ON ar.id = m.artiste_id LEFT JOIN album al ON al.id = m.album_id"
			  " ORDER BY f.rang")))
		detail_morceaux(s);
	if ((s = preparer(m_base, "SELECT coalesce(origine, '') FROM reprise WHERE id = 1"))) {
		if (sqlite3_step(s) == SQLITE_ROW)
			snprintf(m_detail.sous_titre, sizeof(m_detail.sous_titre), "%s",
				 (const char *)sqlite3_column_text(s, 0));
		sqlite3_finalize(s);
	}
}

/* « %mots% » pour LIKE, avec % et _ de l'utilisateur échappés. */
static void motif(char *sortie, size_t n, const char *mots)
{
	char cle[256];
	size_t o = 0;
	mu_cle_tri(cle, sizeof(cle), mots);
	sortie[o++] = '%';
	for (const char *p = cle; *p && o + 3 < n; p++) {
		if (*p == '%' || *p == '_' || *p == '\\')
			sortie[o++] = '\\';
		sortie[o++] = *p;
	}
	sortie[o++] = '%';
	sortie[o] = 0;
}

void m_detail_recherche(const char *mots)
{
	sqlite3_stmt *s;
	char m[600];
	m_detail_vider();
	snprintf(m_detail.titre, sizeof(m_detail.titre), "%s", mots ? mots : "");
	if (!mots || !mots[0])
		return;
	motif(m, sizeof(m), mots);
	if ((s = preparer(m_base, "SELECT id, nom, (SELECT count(*) FROM album WHERE artiste_id = artiste.id),"
			  " (SELECT count(*) FROM morceau WHERE artiste_id = artiste.id)"
			  " FROM artiste WHERE tri LIKE ? ESCAPE '\\' ORDER BY tri LIMIT 20"))) {
		int cap = 0;
		sqlite3_bind_text(s, 1, m, -1, SQLITE_TRANSIENT);
		while (sqlite3_step(s) == SQLITE_ROW) {
			if (m_detail.n_artistes == cap) {
				cap = cap ? 2 * cap : 8;
				m_detail.artistes = realloc(m_detail.artistes, sizeof(*m_detail.artistes) * (size_t)cap);
			}
			struct m_artiste *a = &m_detail.artistes[m_detail.n_artistes++];
			a->id = sqlite3_column_int64(s, 0);
			a->nom = dup(sqlite3_column_text(s, 1));
			a->albums = sqlite3_column_int(s, 2);
			a->morceaux = sqlite3_column_int(s, 3);
		}
		sqlite3_finalize(s);
	}
	if ((s = preparer(m_base, REQ_ALBUMS " WHERE a.tri LIKE ? ESCAPE '\\' ORDER BY a.tri LIMIT 20"))) {
		sqlite3_bind_text(s, 1, m, -1, SQLITE_TRANSIENT);
		detail_albums(s);
	}
	if ((s = preparer(m_base, "SELECT " COLONNES_MORCEAU JOINTURES_MORCEAU
			  " WHERE m.tri LIKE ?1 ESCAPE '\\' OR ar.tri LIKE ?1 ESCAPE '\\'"
			  " ORDER BY m.tri, m.id LIMIT 100"))) {
		sqlite3_bind_text(s, 1, m, -1, SQLITE_TRANSIENT);
		detail_morceaux(s);
	}
}

/* ---- ce que l'interface écrit ---- */

bool m_favori(const char *chemin)
{
	sqlite3_stmt *s = preparer(m_base, "SELECT 1 FROM favori WHERE chemin = ?");
	bool oui = false;
	if (s) {
		sqlite3_bind_text(s, 1, chemin, -1, SQLITE_TRANSIENT);
		oui = sqlite3_step(s) == SQLITE_ROW;
		sqlite3_finalize(s);
	}
	return oui;
}

void m_favori_basculer(const char *chemin)
{
	bool oui = m_favori(chemin);
	sqlite3_stmt *s = preparer(m_base, oui ? "DELETE FROM favori WHERE chemin = ?"
					       : "INSERT OR IGNORE INTO favori (chemin, ajoute_le) VALUES (?, ?)");
	if (!s)
		return;
	sqlite3_bind_text(s, 1, chemin, -1, SQLITE_TRANSIENT);
	if (!oui)
		sqlite3_bind_int64(s, 2, mu_maintenant());
	sqlite3_step(s);
	sqlite3_finalize(s);
}

int64_t m_liste_creer(const char *nom)
{
	int64_t id = 0;
	char propre[128];
	size_t o = 0;
	for (const char *p = nom ? nom : ""; *p && o + 1 < sizeof(propre); p++)
		propre[o++] = (unsigned char)*p < 0x20 ? ' ' : *p;
	while (o && propre[o - 1] == ' ')
		o--;
	propre[o] = 0;
	if (!propre[0])
		return 0;
	sqlite3_stmt *s = preparer(m_base, "INSERT INTO liste (nom, cree_le, modifie_le) VALUES (?, ?, ?)");
	if (!s)
		return 0;
	sqlite3_bind_text(s, 1, propre, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int64(s, 2, mu_maintenant());
	sqlite3_bind_int64(s, 3, mu_maintenant());
	if (sqlite3_step(s) == SQLITE_DONE)
		id = sqlite3_last_insert_rowid(m_base);
	sqlite3_finalize(s);
	return id;
}

void m_liste_ajouter(int64_t liste, const char *origine)
{
	sqlite3_stmt *source = NULL, *ajout;
	long long id;
	if (!strncmp(origine, "chemin:", 7)) {
		if ((source = preparer(m_base, "SELECT ?")))
			sqlite3_bind_text(source, 1, origine + 7, -1, SQLITE_TRANSIENT);
	} else if (sscanf(origine, "album:%lld", &id) == 1) {
		if ((source = preparer(m_base, "SELECT chemin FROM morceau WHERE album_id = ? ORDER BY disque, piste, tri, id")))
			sqlite3_bind_int64(source, 1, id);
	} else if (!strcmp(origine, "file")) {
		source = preparer(m_base, "SELECT chemin FROM file ORDER BY rang");
	}
	ajout = preparer(m_base, "INSERT INTO liste_morceau (liste_id, rang, chemin) VALUES (?1,"
				 " (SELECT coalesce(max(rang), -1) + 1 FROM liste_morceau WHERE liste_id = ?1), ?2)");
	if (source && ajout) {
		mu_sql(m_base, "BEGIN IMMEDIATE");
		while (sqlite3_step(source) == SQLITE_ROW) {
			sqlite3_bind_int64(ajout, 1, liste);
			sqlite3_bind_text(ajout, 2, (const char *)sqlite3_column_text(source, 0), -1, SQLITE_TRANSIENT);
			sqlite3_step(ajout);
			sqlite3_reset(ajout);
		}
		char sql[96];
		snprintf(sql, sizeof(sql), "UPDATE liste SET modifie_le = %lld WHERE id = %lld",
			 (long long)mu_maintenant(), (long long)liste);
		mu_sql(m_base, sql);
		mu_sql(m_base, "COMMIT");
	}
	sqlite3_finalize(source);
	sqlite3_finalize(ajout);
}

void m_liste_retirer(int64_t liste, int rang)
{
	sqlite3_stmt *s = preparer(m_base, "DELETE FROM liste_morceau WHERE liste_id = ? AND rang ="
					   " (SELECT rang FROM liste_morceau WHERE liste_id = ?1 ORDER BY rang LIMIT 1 OFFSET ?2)");
	if (!s)
		return;
	sqlite3_bind_int64(s, 1, liste);
	sqlite3_bind_int(s, 2, rang);
	sqlite3_step(s);
	sqlite3_finalize(s);
}

void m_liste_supprimer(int64_t liste)
{
	sqlite3_stmt *s = preparer(m_base, "DELETE FROM liste WHERE id = ?");
	if (!s)
		return;
	sqlite3_bind_int64(s, 1, liste);
	sqlite3_step(s);
	sqlite3_finalize(s);
}

char *m_reglage(const char *cle)
{
	char *v = NULL;
	sqlite3_stmt *s = preparer(m_base, "SELECT valeur FROM reglage WHERE cle = ?");
	if (!s)
		return NULL;
	sqlite3_bind_text(s, 1, cle, -1, SQLITE_STATIC);
	if (sqlite3_step(s) == SQLITE_ROW)
		v = dup(sqlite3_column_text(s, 0));
	sqlite3_finalize(s);
	return v;
}

void m_reglage_ecrire(const char *cle, const char *valeur)
{
	sqlite3_stmt *s = preparer(m_base, valeur ? "INSERT OR REPLACE INTO reglage (cle, valeur) VALUES (?, ?)"
						  : "DELETE FROM reglage WHERE cle = ?");
	if (!s)
		return;
	sqlite3_bind_text(s, 1, cle, -1, SQLITE_STATIC);
	if (valeur)
		sqlite3_bind_text(s, 2, valeur, -1, SQLITE_TRANSIENT);
	sqlite3_step(s);
	sqlite3_finalize(s);
}
