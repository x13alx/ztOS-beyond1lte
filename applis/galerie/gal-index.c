// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : ce que l'écran lit dans la base. Une liste affichée est un
 * tableau compact (16 octets par média, pas de chemin) ; un album est un
 * filtre sur la même liste ; la mise en page de la grille se calcule sur ce
 * tableau, sans rien relire.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* La vidéo jumelle d'une photo animée ne s'affiche pas seule. */
#define VIVANT	"m.corbeille_le IS NULL AND m.etat <> 2 AND m.id NOT IN" \
		" (SELECT paire_id FROM media WHERE paire_id IS NOT NULL)"

/* Écrit la clause FROM … WHERE du filtre. Rend le nombre de paramètres
 * entiers à lier, dans l'ordre, rangés dans `p`. */
static int clause(const struct gal_filtre *f, char *sql, size_t n, int64_t p[4])
{
	const char *jointure = "", *ou;
	char reste[160] = "";
	int np = 0;

	switch (f->type) {
	case GAL_F_APPAREIL:
	case GAL_F_CAPTURES:
	case GAL_F_APPLIS:
		jointure = " JOIN dossier d ON d.id = m.dossier_id";
		ou = VIVANT " AND d.genre = ?";
		p[np++] = f->type == GAL_F_APPAREIL ? GAL_DOSSIER_APPAREIL
			: f->type == GAL_F_CAPTURES ? GAL_DOSSIER_CAPTURES : GAL_DOSSIER_APPLIS;
		break;
	case GAL_F_VIDEOS:
		ou = VIVANT " AND m.genre = 2";
		break;
	case GAL_F_FAVORIS:
		ou = VIVANT " AND m.favori = 1";
		break;
	case GAL_F_DOSSIER:
		ou = VIVANT " AND m.dossier_id = ?";
		p[np++] = f->ref;
		break;
	case GAL_F_ALBUM:
		jointure = " JOIN album_media a ON a.media_id = m.id";
		ou = VIVANT " AND a.album_id = ?";
		p[np++] = f->ref;
		break;
	case GAL_F_CORBEILLE:
		ou = "m.corbeille_le IS NOT NULL AND m.id NOT IN"
			" (SELECT paire_id FROM media WHERE paire_id IS NOT NULL)";
		break;
	case GAL_F_CASE:
		ou = VIVANT " AND m.mx BETWEEN ? AND ? AND m.my BETWEEN ? AND ?";
		p[np++] = f->x0;
		p[np++] = f->x1;
		p[np++] = f->y0;
		p[np++] = f->y1;
		break;
	default:
		ou = VIVANT;
		break;
	}
	if (f->type == GAL_F_TOUT && (f->sans_captures || f->sans_applis)) {
		jointure = " JOIN dossier d ON d.id = m.dossier_id";
		snprintf(reste, sizeof reste, "%s%s",
			f->sans_captures ? " AND d.genre <> 2" : "",
			f->sans_applis ? " AND d.genre <> 3" : "");
	}
	snprintf(sql, n, " FROM media m%s WHERE %s%s", jointure, ou, reste);
	return np;
}

int gal_lister(struct gal *g, const struct gal_filtre *f, struct gal_liste *l)
{
	char sql[1024], ou[640];
	int64_t p[4];
	int np = clause(f, ou, sizeof ou, p), capacite = 0;
	sqlite3_stmt *st;

	l->v = NULL;
	l->n = 0;
	snprintf(sql, sizeof sql, "SELECT m.id, %s, m.genre, m.duree_ms, m.favori, m.vignettes,"
		" m.mx IS NOT NULL, m.paire_id IS NOT NULL, m.mtime_ns%s ORDER BY %s DESC, m.id DESC",
		f->type == GAL_F_CORBEILLE ? "m.corbeille_le" : "m.date_tri", ou,
		f->type == GAL_F_CORBEILLE ? "m.corbeille_le" : "m.date_tri");
	if (sqlite3_prepare_v2(g->db, sql, -1, &st, NULL) != SQLITE_OK) {
		fprintf(stderr, "galerie: liste: %s\n", sqlite3_errmsg(g->db));
		return -1;
	}
	for (int i = 0; i < np; i++)
		sqlite3_bind_int64(st, i + 1, p[i]);
	while (sqlite3_step(st) == SQLITE_ROW) {
		struct gal_item *e;
		int64_t duree = sqlite3_column_int64(st, 3) / 1000;
		int v = sqlite3_column_int(st, 5);

		if (l->n == capacite) {
			struct gal_item *t;

			capacite = capacite ? capacite * 2 : 256;
			t = realloc(l->v, (size_t)capacite * sizeof *t);
			if (!t) {
				sqlite3_finalize(st);
				gal_liste_liberer(l);
				return -1;
			}
			l->v = t;
		}
		e = &l->v[l->n++];
		e->id = (uint32_t)sqlite3_column_int64(st, 0);
		e->version = (uint32_t)(sqlite3_column_int64(st, 8) / 1000000000);
		e->date = sqlite3_column_int64(st, 1);
		e->genre = (uint8_t)sqlite3_column_int(st, 2);
		e->duree_s = e->genre == GAL_VIDEO ? (uint16_t)(duree > 65535 ? 65535 : duree) : 0;
		e->bits = (uint8_t)((sqlite3_column_int(st, 4) ? GAL_BIT_FAVORI : 0)
			| (v & 1 ? GAL_BIT_V256 : 0) | (v & 2 ? GAL_BIT_V512 : 0)
			| (sqlite3_column_int(st, 6) ? GAL_BIT_LIEU : 0)
			| (sqlite3_column_int(st, 7) ? GAL_BIT_PAIRE : 0));
	}
	sqlite3_finalize(st);
	return 0;
}

void gal_liste_liberer(struct gal_liste *l)
{
	free(l->v);
	l->v = NULL;
	l->n = 0;
}

int gal_compter(struct gal *g, const struct gal_filtre *f, int *n, uint32_t *recent)
{
	char sql[1024], ou[640];
	int64_t p[4];
	int np = clause(f, ou, sizeof ou, p), r = -1;
	sqlite3_stmt *st;

	/* avec un seul MAX(), SQLite prend les colonnes nues dans la ligne du
	 * maximum (comportement documenté, « bare columns in an aggregate query ») */
	snprintf(sql, sizeof sql, "SELECT COUNT(*), MAX(%s), m.id%s",
		f->type == GAL_F_CORBEILLE ? "m.corbeille_le" : "m.date_tri", ou);
	if (sqlite3_prepare_v2(g->db, sql, -1, &st, NULL) != SQLITE_OK)
		return -1;
	for (int i = 0; i < np; i++)
		sqlite3_bind_int64(st, i + 1, p[i]);
	if (sqlite3_step(st) == SQLITE_ROW) {
		*n = sqlite3_column_int(st, 0);
		*recent = *n ? (uint32_t)sqlite3_column_int64(st, 2) : 0;
		r = 0;
	}
	sqlite3_finalize(st);
	return r;
}

/* ---- mise en page ---- */
static int cle_section(int64_t date, int64_t jour_courant)
{
	int64_t jour = date >= 0 ? date / 86400 : (date - 86399) / 86400;

	return jour_courant && jour == jour_courant ? 0 : gal_mois(date);
}

int gal_page_calculer(const struct gal_liste *l, int colonnes, int64_t aujourdhui,
		bool sections, struct gal_page *p)
{
	int64_t jour = aujourdhui ? aujourdhui / 86400 : 0;
	int ns = 0, nr = 0, r = 0;

	memset(p, 0, sizeof *p);
	if (colonnes < 1)
		return -1;
	p->colonnes = colonnes;
	if (l->n == 0)
		return 0;
	/* première passe : compter ; seconde : remplir */
	for (int passe = 0; passe < 2; passe++) {
		int debut = 0;

		ns = 0;
		r = 0;
		while (debut < l->n) {
			int fin = debut + 1, cle = 0;

			if (sections) {
				cle = cle_section(l->v[debut].date, jour);
				while (fin < l->n && cle_section(l->v[fin].date, jour) == cle)
					fin++;
			} else {
				fin = l->n;
			}
			if (passe) {
				p->sections[ns] = (struct gal_section){ debut, fin - debut, cle };
				if (sections)
					p->rangees[r++] = (struct gal_rangee){ ns, debut, 0 };
				for (int i = debut; i < fin; i += colonnes)
					p->rangees[r++] = (struct gal_rangee){ ns, i,
						fin - i < colonnes ? fin - i : colonnes };
			} else {
				nr += (sections ? 1 : 0) + (fin - debut + colonnes - 1) / colonnes;
			}
			ns++;
			debut = fin;
		}
		if (!passe) {
			p->sections = calloc((size_t)ns, sizeof *p->sections);
			p->rangees = calloc((size_t)nr, sizeof *p->rangees);
			if (!p->sections || !p->rangees) {
				gal_page_liberer(p);
				return -1;
			}
		}
	}
	p->n_sections = ns;
	p->n_rangees = nr;
	return 0;
}

void gal_page_liberer(struct gal_page *p)
{
	free(p->sections);
	free(p->rangees);
	memset(p, 0, sizeof *p);
}

int gal_page_rangee_de(const struct gal_page *p, int item)
{
	int a = 0, b = p->n_rangees - 1;

	/* les rangées sont dans l'ordre des médias : recherche par moitiés de
	 * la dernière rangée qui commence à `item` ou avant */
	while (a < b) {
		int m = (a + b + 1) / 2;

		if (p->rangees[m].debut <= item)
			a = m;
		else
			b = m - 1;
	}
	if (p->n_rangees == 0 || item < 0 || item >= p->rangees[a].debut + p->rangees[a].n)
		return -1;
	return a;
}

/* ---- albums ---- */
/* Recopie des octets quelconques en UTF-8 valide : ce qui ne l'est pas devient « ? ». */
static void en_utf8(const char *s, size_t n, char *sortie, size_t max)
{
	size_t o = 0;

	for (size_t i = 0; i < n && o + 5 < max;) {
		unsigned char c = (unsigned char)s[i];
		size_t l = c < 0x80 ? 1 : c >= 0xc2 && c < 0xe0 ? 2 : c >= 0xe0 && c < 0xf0 ? 3
			: c >= 0xf0 && c < 0xf5 ? 4 : 0;
		bool bon = l > 0 && i + l <= n && c >= 0x20;

		for (size_t k = 1; bon && k < l; k++)
			bon = ((unsigned char)s[i + k] & 0xc0) == 0x80;
		if (bon) {
			memcpy(sortie + o, s + i, l);
			o += l;
			i += l;
		} else {
			sortie[o++] = '?';
			i++;
		}
	}
	sortie[o] = 0;
}

static struct gal_album *album_ajouter(struct gal_album **v, int *n, int *capacite)
{
	if (*n == *capacite) {
		int c = *capacite ? *capacite * 2 : 16;
		struct gal_album *t = realloc(*v, (size_t)c * sizeof *t);

		if (!t)
			return NULL;
		*v = t;
		*capacite = c;
	}
	memset(&(*v)[*n], 0, sizeof **v);
	return &(*v)[(*n)++];
}

void gal_album_filtre(const struct gal_album *a, struct gal_filtre *f)
{
	static const int type[] = { GAL_F_APPAREIL, GAL_F_CAPTURES, GAL_F_APPLIS, GAL_F_VIDEOS,
		GAL_F_FAVORIS, GAL_F_DOSSIER, GAL_F_ALBUM };

	memset(f, 0, sizeof *f);
	f->type = type[a->type];
	f->ref = a->ref;
}

int gal_albums(struct gal *g, struct gal_album **v, int *n)
{
	sqlite3_stmt *st;
	int capacite = 0;
	struct gal_album *a;

	*v = NULL;
	*n = 0;
	/* albums automatiques : des requêtes ; seuls ceux qui ont un média */
	for (int type = GAL_ALB_APPAREIL; type <= GAL_ALB_FAVORIS; type++) {
		struct gal_album essai = { .type = type };
		struct gal_filtre f;
		uint32_t recent;
		int nombre;

		gal_album_filtre(&essai, &f);
		if (gal_compter(g, &f, &nombre, &recent) < 0)
			goto echec;
		if (nombre == 0)
			continue;
		a = album_ajouter(v, n, &capacite);
		if (!a)
			goto echec;
		a->type = type;
		a->n = nombre;
		a->couverture = recent;
	}
	/* un album par autre dossier contenant des médias, le plus récent d'abord */
	if (sqlite3_prepare_v2(g->db, "SELECT d.id, d.chemin, COUNT(*), MAX(m.date_tri), m.id"
			" FROM media m JOIN dossier d ON d.id = m.dossier_id"
			" WHERE " VIVANT " AND d.genre = 0 GROUP BY d.id ORDER BY 4 DESC", -1, &st, NULL)
			!= SQLITE_OK)
		goto echec;
	while (sqlite3_step(st) == SQLITE_ROW) {
		const char *c = sqlite3_column_blob(st, 1);
		size_t l = (size_t)sqlite3_column_bytes(st, 1), debut = l;

		a = album_ajouter(v, n, &capacite);
		if (!a) {
			sqlite3_finalize(st);
			goto echec;
		}
		while (debut > 0 && c[debut - 1] != '/')
			debut--;
		a->type = GAL_ALB_DOSSIER;
		a->ref = sqlite3_column_int64(st, 0);
		en_utf8(c + debut, l - debut, a->nom, sizeof a->nom);
		a->n = sqlite3_column_int(st, 2);
		a->couverture = (uint32_t)sqlite3_column_int64(st, 4);
	}
	sqlite3_finalize(st);
	/* albums de l'utilisateur, même vides */
	if (sqlite3_prepare_v2(g->db, "SELECT id, nom, (SELECT m.id FROM media m"
			" JOIN album_media a ON a.media_id = m.id AND a.album_id = album.id"
			" WHERE m.id = album.couverture AND m.corbeille_le IS NULL)"
			" FROM album ORDER BY rang, nom COLLATE NOCASE", -1, &st, NULL) != SQLITE_OK)
		goto echec;
	while (sqlite3_step(st) == SQLITE_ROW) {
		struct gal_filtre f = { .type = GAL_F_ALBUM, .ref = sqlite3_column_int64(st, 0) };
		const char *nom = (const char *)sqlite3_column_text(st, 1);
		uint32_t recent = 0, choisie = (uint32_t)sqlite3_column_int64(st, 2);
		int nombre = 0;

		a = album_ajouter(v, n, &capacite);
		if (!a || gal_compter(g, &f, &nombre, &recent) < 0) {
			sqlite3_finalize(st);
			goto echec;
		}
		a->type = GAL_ALB_PERSO;
		a->ref = f.ref;
		snprintf(a->nom, sizeof a->nom, "%s", nom ? nom : "");
		a->n = nombre;
		a->couverture = choisie && nombre ? choisie : recent;
	}
	sqlite3_finalize(st);
	/* la version de chaque couverture : sa vignette se refait si elle change */
	if (sqlite3_prepare_v2(g->db, "SELECT mtime_ns FROM media WHERE id=?", -1, &st, NULL) == SQLITE_OK) {
		for (int i = 0; i < *n; i++) {
			if (!(*v)[i].couverture)
				continue;
			sqlite3_bind_int64(st, 1, (*v)[i].couverture);
			if (sqlite3_step(st) == SQLITE_ROW)
				(*v)[i].couv_version = (uint32_t)(sqlite3_column_int64(st, 0) / 1000000000);
			sqlite3_reset(st);
		}
		sqlite3_finalize(st);
	}
	return 0;
echec:
	free(*v);
	*v = NULL;
	*n = 0;
	return -1;
}

static int un_pas(struct gal *g, const char *sql, int64_t a, int64_t b, const char *texte)
{
	sqlite3_stmt *st;
	int r, i = 1;

	if (g->lecture_seule || sqlite3_prepare_v2(g->db, sql, -1, &st, NULL) != SQLITE_OK)
		return -1;
	if (texte)
		sqlite3_bind_text(st, i++, texte, -1, SQLITE_STATIC);
	if (sqlite3_bind_parameter_count(st) >= i)
		sqlite3_bind_int64(st, i++, a);
	if (sqlite3_bind_parameter_count(st) >= i)
		sqlite3_bind_int64(st, i++, b);
	r = sqlite3_step(st) == SQLITE_DONE ? 0 : -1;
	sqlite3_finalize(st);
	return r;
}

/* Un nom d'album : sans blancs autour, pas vide, pas trop long. */
static bool nom_propre(const char *nom, char *sortie, size_t n)
{
	size_t l;

	while (*nom == ' ' || *nom == '\t' || *nom == '\n')
		nom++;
	l = strlen(nom);
	while (l > 0 && (nom[l - 1] == ' ' || nom[l - 1] == '\t' || nom[l - 1] == '\n'))
		l--;
	if (l == 0 || l >= n)
		return false;
	memcpy(sortie, nom, l);
	sortie[l] = 0;
	return true;
}

int64_t gal_album_creer(struct gal *g, const char *nom)
{
	char propre[96];

	if (!nom_propre(nom, propre, sizeof propre))
		return -1;
	if (un_pas(g, "INSERT INTO album (nom, cree_le) VALUES (?, ?)", (int64_t)time(NULL), 0,
			propre) < 0)
		return -1;
	return sqlite3_last_insert_rowid(g->db);
}

int gal_album_renommer(struct gal *g, int64_t album, const char *nom)
{
	char propre[96];

	if (!nom_propre(nom, propre, sizeof propre))
		return -1;
	return un_pas(g, "UPDATE album SET nom=? WHERE id=?", album, 0, propre);
}

int gal_album_supprimer(struct gal *g, int64_t album)
{
	return un_pas(g, "DELETE FROM album WHERE id=?", album, 0, NULL);
}

int gal_album_ajouter(struct gal *g, int64_t album, int64_t media)
{
	sqlite3_stmt *st;
	int r;

	if (g->lecture_seule || sqlite3_prepare_v2(g->db, "INSERT OR IGNORE INTO album_media"
			" (album_id, media_id, ajoute_le) VALUES (?, ?, ?)", -1, &st, NULL) != SQLITE_OK)
		return -1;
	sqlite3_bind_int64(st, 1, album);
	sqlite3_bind_int64(st, 2, media);
	sqlite3_bind_int64(st, 3, (int64_t)time(NULL));
	r = sqlite3_step(st) == SQLITE_DONE ? 0 : -1;
	sqlite3_finalize(st);
	return r;
}

int gal_album_retirer(struct gal *g, int64_t album, int64_t media)
{
	if (un_pas(g, "UPDATE album SET couverture=NULL WHERE id=? AND couverture=?", album, media,
			NULL) < 0)
		return -1;
	return un_pas(g, "DELETE FROM album_media WHERE album_id=? AND media_id=?", album, media,
		NULL);
}

int gal_album_couverture(struct gal *g, int64_t album, int64_t media)
{
	if (media == 0)
		return un_pas(g, "UPDATE album SET couverture=NULL WHERE id=?", album, 0, NULL);
	return un_pas(g, "UPDATE album SET couverture=?2 WHERE id=?1 AND EXISTS (SELECT 1"
		" FROM album_media WHERE album_id=?1 AND media_id=?2)", album, media, NULL);
}

int gal_favori(struct gal *g, int64_t media, bool favori)
{
	return un_pas(g, favori ? "UPDATE media SET favori=1 WHERE id=?"
		: "UPDATE media SET favori=0 WHERE id=?", media, 0, NULL);
}
