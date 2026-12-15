// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : balayage différentiel et extraction.
 *
 * Balayage : chaque dossier est lu (readdir, fstatat, aucun fichier ouvert)
 * et comparé, trié, aux lignes de la base pour ce dossier. Nouveaux et
 * disparus sont gardés en mémoire jusqu'à la fin : un disparu et un nouveau
 * de même taille et de même date sont un déplacement, la ligne est gardée
 * avec son favori et ses albums. Une seule transaction.
 *
 * Extraction : les lignes « à lire », les plus récentes d'abord, par lots.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gal.h"
#include "zc-corbeille.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
#include <time.h>
#include <sys/stat.h>
#include <unistd.h>

#define PROFONDEUR_MAX	16

struct fichier {
	char *nom;
	size_t n;
	int64_t taille, mtime_ns;
	int genre;
};

struct nouveau {
	char *dossier;		/* chemin relatif */
	struct fichier f;
};

struct disparu {
	int64_t id, taille, mtime_ns;
	bool repris;
};

struct balayage {
	struct gal *g;
	struct gal_bilan *b;
	const volatile bool *arret;
	int64_t passe;
	struct nouveau *nouveaux;
	size_t n_nouveaux, c_nouveaux;
	struct disparu *disparus;
	size_t n_disparus, c_disparus;
	sqlite3_stmt *lignes, *maj, *vu;
	bool erreur;
};

/* L'ordre de SQLite pour deux BLOB : octet par octet, le plus court d'abord. */
static int comparer_noms(const char *a, size_t na, const char *b, size_t nb)
{
	int c = memcmp(a, b, na < nb ? na : nb);

	return c ? c : (na > nb) - (na < nb);
}

static int trier_fichiers(const void *a, const void *b)
{
	const struct fichier *x = a, *y = b;

	return comparer_noms(x->nom, x->n, y->nom, y->n);
}

static int trier_disparus(const void *a, const void *b)
{
	const struct disparu *x = a, *y = b;

	if (x->taille != y->taille)
		return x->taille < y->taille ? -1 : 1;
	if (x->mtime_ns != y->mtime_ns)
		return x->mtime_ns < y->mtime_ns ? -1 : 1;
	return (x->id > y->id) - (x->id < y->id);
}

static void *agrandir(void *v, size_t *capacite, size_t n, size_t taille)
{
	size_t c;
	void *p;

	if (n < *capacite)
		return v;
	c = *capacite ? *capacite * 2 : 64;
	p = realloc(v, c * taille);
	if (p)
		*capacite = c;
	return p;
}

static void noter_disparu(struct balayage *s, int64_t id, int64_t taille, int64_t mtime_ns)
{
	struct disparu *v = agrandir(s->disparus, &s->c_disparus, s->n_disparus, sizeof *v);

	if (!v) {
		s->erreur = true;
		return;
	}
	s->disparus = v;
	v[s->n_disparus++] = (struct disparu){ id, taille, mtime_ns, false };
}

static void noter_nouveau(struct balayage *s, const char *dossier, struct fichier *f)
{
	struct nouveau *v = agrandir(s->nouveaux, &s->c_nouveaux, s->n_nouveaux, sizeof *v);
	char *d = v ? strdup(dossier) : NULL;

	if (!d) {
		s->erreur = true;
		if (v)
			s->nouveaux = v;
		return;
	}
	s->nouveaux = v;
	v[s->n_nouveaux].dossier = d;
	v[s->n_nouveaux].f = *f;
	s->n_nouveaux++;
	f->nom = NULL;		/* le nom appartient maintenant à la liste */
}

static int64_t date_initiale(const struct fichier *f, int *source)
{
	int64_t d = gal_date_du_nom(f->nom, f->n);

	*source = d ? GAL_DATE_NOM : GAL_DATE_FICHIER;
	return d ? d : gal_local(f->mtime_ns / 1000000000);
}

/* Compare les fichiers triés d'un dossier aux lignes vivantes de la base. */
static void comparer(struct balayage *s, const char *chemin, struct fichier *f, size_t n)
{
	sqlite3_stmt *st = s->lignes;
	size_t i = 0;
	bool ligne;

	sqlite3_bind_blob(st, 1, chemin, (int)strlen(chemin), SQLITE_STATIC);
	ligne = sqlite3_step(st) == SQLITE_ROW;
	while (i < n || ligne) {
		int c;

		if (!ligne)
			c = -1;
		else if (i >= n)
			c = 1;
		else
			c = comparer_noms(f[i].nom, f[i].n, sqlite3_column_blob(st, 1),
				(size_t)sqlite3_column_bytes(st, 1));
		if (c < 0) {
			noter_nouveau(s, chemin, &f[i]);
			i++;
		} else if (c > 0) {
			noter_disparu(s, sqlite3_column_int64(st, 0), sqlite3_column_int64(st, 2),
				sqlite3_column_int64(st, 3));
			ligne = sqlite3_step(st) == SQLITE_ROW;
		} else {
			if (f[i].taille != sqlite3_column_int64(st, 2)
					|| f[i].mtime_ns != sqlite3_column_int64(st, 3)) {
				int source;
				int64_t date = date_initiale(&f[i], &source);

				sqlite3_bind_int64(s->maj, 1, f[i].taille);
				sqlite3_bind_int64(s->maj, 2, f[i].mtime_ns);
				sqlite3_bind_int64(s->maj, 3, date);
				sqlite3_bind_int(s->maj, 4, source);
				sqlite3_bind_int(s->maj, 5, gal_mois(date));
				sqlite3_bind_int64(s->maj, 6, sqlite3_column_int64(st, 0));
				if (sqlite3_step(s->maj) != SQLITE_DONE)
					s->erreur = true;
				sqlite3_reset(s->maj);
				gal_vignettes_oter(s->g, sqlite3_column_int64(st, 0));
				s->b->modifies++;
			} else {
				s->b->inchanges++;
			}
			i++;
			ligne = sqlite3_step(st) == SQLITE_ROW;
		}
	}
	sqlite3_reset(st);
	sqlite3_bind_int64(s->vu, 1, s->passe);
	sqlite3_bind_blob(s->vu, 2, chemin, (int)strlen(chemin), SQLITE_STATIC);
	if (sqlite3_step(s->vu) != SQLITE_DONE)
		s->erreur = true;
	sqlite3_reset(s->vu);
}

static void visiter(struct balayage *s, int parent_fd, const char *nom, const char *chemin,
		int profondeur)
{
	struct fichier *f = NULL;
	char **sous = NULL;
	size_t n = 0, cf = 0, ns = 0, cs = 0;
	bool cache = false;
	struct dirent *e;
	DIR *d;
	int fd;

	if (s->erreur || (s->arret && *s->arret) || profondeur > PROFONDEUR_MAX)
		return;
	fd = openat(parent_fd, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	if (fd < 0) {
		/* Un dossier absent (ou un lien) n'est pas une faute. Un dossier
		 * qu'on ne peut pas lire en est une : sans cela ses médias seraient
		 * pris pour disparus, et leurs albums et favoris perdus. */
		if (errno != ENOENT && errno != ENOTDIR && errno != ELOOP) {
			fprintf(stderr, "galerie: %s: %s\n", chemin, strerror(errno));
			s->erreur = true;
		}
		return;
	}
	d = fdopendir(fd);
	if (!d) {
		close(fd);
		s->erreur = true;
		return;
	}
	s->b->dossiers++;
	while ((e = readdir(d))) {
		struct stat st;
		size_t l = strlen(e->d_name);
		int genre;

		if (strcmp(e->d_name, ".nomedia") == 0) {
			cache = true;
			break;
		}
		if (e->d_name[0] == '.')
			continue;
		if (fstatat(fd, e->d_name, &st, AT_SYMLINK_NOFOLLOW) < 0)
			continue;
		if (S_ISDIR(st.st_mode)) {
			char **v = agrandir(sous, &cs, ns, sizeof *v);

			if (v) {
				sous = v;
				sous[ns] = strdup(e->d_name);
				if (sous[ns])
					ns++;
			}
			continue;
		}
		genre = S_ISREG(st.st_mode) ? gal_genre_extension(e->d_name, l) : 0;
		if (genre && st.st_size > 0) {
			struct fichier *v = agrandir(f, &cf, n, sizeof *v);

			if (!v) {
				s->erreur = true;
				break;
			}
			f = v;
			f[n].nom = strdup(e->d_name);
			if (!f[n].nom) {
				s->erreur = true;
				break;
			}
			f[n].n = l;
			f[n].taille = st.st_size;
			f[n].mtime_ns = (int64_t)st.st_mtim.tv_sec * 1000000000 + st.st_mtim.tv_nsec;
			f[n].genre = genre;
			n++;
		}
	}
	if (cache) {		/* dossier marqué « .nomedia » : ni lui ni ses sous-dossiers */
		for (size_t i = 0; i < n; i++)
			free(f[i].nom);
		n = 0;
		for (size_t i = 0; i < ns; i++)
			free(sous[i]);
		ns = 0;
	}
	if (n > 0)
		qsort(f, n, sizeof *f, trier_fichiers);
	/* un dossier connu de la base est comparé même s'il est maintenant vide */
	if (!s->erreur && !cache)
		comparer(s, chemin, f, n);
	for (size_t i = 0; i < n; i++)
		free(f[i].nom);
	free(f);
	for (size_t i = 0; i < ns; i++) {
		char *c;

		if (asprintf(&c, "%s/%s", chemin, sous[i]) >= 0) {
			visiter(s, fd, sous[i], c, profondeur + 1);
			free(c);
		}
		free(sous[i]);
	}
	free(sous);
	closedir(d);
}

/* Les dossiers que cette passe n'a pas vus (supprimés, ou cachés par un
 * « .nomedia ») : tous leurs médias vivants ont disparu. */
static void dossiers_perdus(struct balayage *s)
{
	sqlite3_stmt *st;

	if (sqlite3_prepare_v2(s->g->db, "SELECT m.id, m.taille, m.mtime_ns FROM media m"
			" JOIN dossier d ON d.id = m.dossier_id"
			" WHERE d.passe <> ? AND m.corbeille_le IS NULL", -1, &st, NULL) != SQLITE_OK) {
		s->erreur = true;
		return;
	}
	sqlite3_bind_int64(st, 1, s->passe);
	while (sqlite3_step(st) == SQLITE_ROW)
		noter_disparu(s, sqlite3_column_int64(st, 0), sqlite3_column_int64(st, 1),
			sqlite3_column_int64(st, 2));
	sqlite3_finalize(st);
}

/* Le disparu de même taille et de même date que `f`, pas encore repris. */
static struct disparu *retrouver(struct balayage *s, const struct fichier *f)
{
	size_t a = 0, b = s->n_disparus;

	while (a < b) {		/* premier disparu qui n'est pas avant (taille, date) */
		size_t m = (a + b) / 2;
		struct disparu *d = &s->disparus[m];

		if (d->taille < f->taille || (d->taille == f->taille && d->mtime_ns < f->mtime_ns))
			a = m + 1;
		else
			b = m;
	}
	for (; a < s->n_disparus; a++) {
		struct disparu *d = &s->disparus[a];

		if (d->taille != f->taille || d->mtime_ns != f->mtime_ns)
			break;
		if (!d->repris)
			return d;
	}
	return NULL;
}

static void conclure(struct balayage *s)
{
	sqlite3 *db = s->g->db;
	sqlite3_stmt *deplacer = NULL, *inserer = NULL, *oter = NULL;

	if (sqlite3_prepare_v2(db, "UPDATE media SET dossier_id=?, nom=? WHERE id=?", -1,
			&deplacer, NULL) != SQLITE_OK
			|| sqlite3_prepare_v2(db, "INSERT INTO media (dossier_id, nom, genre, taille,"
			" mtime_ns, date_tri, date_source, mois) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", -1,
			&inserer, NULL) != SQLITE_OK
			|| sqlite3_prepare_v2(db, "DELETE FROM media WHERE id=?", -1, &oter, NULL)
			!= SQLITE_OK) {
		s->erreur = true;
		goto fin;
	}
	if (s->n_disparus > 1)
		qsort(s->disparus, s->n_disparus, sizeof *s->disparus, trier_disparus);
	for (size_t i = 0; i < s->n_nouveaux && !s->erreur; i++) {
		struct nouveau *n = &s->nouveaux[i];
		int64_t dossier = gal_dossier(s->g, n->dossier, strlen(n->dossier), s->passe);
		struct disparu *d = retrouver(s, &n->f);
		sqlite3_stmt *st;

		if (dossier < 0) {
			s->erreur = true;
			break;
		}
		if (d) {
			d->repris = true;
			st = deplacer;
			sqlite3_bind_int64(st, 1, dossier);
			sqlite3_bind_blob(st, 2, n->f.nom, (int)n->f.n, SQLITE_STATIC);
			sqlite3_bind_int64(st, 3, d->id);
			s->b->deplaces++;
		} else {
			int source;
			int64_t date = date_initiale(&n->f, &source);

			st = inserer;
			sqlite3_bind_int64(st, 1, dossier);
			sqlite3_bind_blob(st, 2, n->f.nom, (int)n->f.n, SQLITE_STATIC);
			sqlite3_bind_int(st, 3, n->f.genre);
			sqlite3_bind_int64(st, 4, n->f.taille);
			sqlite3_bind_int64(st, 5, n->f.mtime_ns);
			sqlite3_bind_int64(st, 6, date);
			sqlite3_bind_int(st, 7, source);
			sqlite3_bind_int(st, 8, gal_mois(date));
			s->b->nouveaux++;
		}
		if (sqlite3_step(st) != SQLITE_DONE)
			s->erreur = true;
		sqlite3_reset(st);
	}
	/* jeté depuis une autre appli (Fichiers) : il est dans la corbeille commune ;
	 * la ligne reste, à la corbeille, avec ses albums et son favori */
	struct zc_jete *jetes = NULL;
	int nj = s->n_disparus ? zc_corbeille_lister(&jetes) : 0;
	for (size_t i = 0; i < s->n_disparus && !s->erreur && nj > 0; i++) {
		char rel[4096], abs[8200];
		if (s->disparus[i].repris || gal_chemin(s->g, s->disparus[i].id, rel, sizeof rel) < 0)
			continue;
		snprintf(abs, sizeof abs, "%s/%s", s->g->l.maison, rel);
		for (int k = 0; k < nj; k++) {
			if (strcmp(jetes[k].origine, abs) != 0)
				continue;
			if (gal_corbeille_noter(s->g, s->disparus[i].id, rel, jetes[k].nom,
					jetes[k].jete_le > 0 ? jetes[k].jete_le : (int64_t)time(NULL)) == 0) {
				s->disparus[i].repris = true;	/* ni oublié, ni ses vignettes */
				s->b->jetes++;
			}
			break;
		}
	}
	free(jetes);
	for (size_t i = 0; i < s->n_disparus && !s->erreur; i++) {
		if (s->disparus[i].repris)
			continue;
		sqlite3_bind_int64(oter, 1, s->disparus[i].id);
		if (sqlite3_step(oter) != SQLITE_DONE)
			s->erreur = true;
		sqlite3_reset(oter);
		s->b->disparus++;
	}
	/* un dossier sans média ne garde pas de ligne (un média à la corbeille
	 * retient encore le sien, pour sa restauration) */
	if (!s->erreur && gal_exec(s->g, "DELETE FROM dossier WHERE id NOT IN"
			" (SELECT DISTINCT dossier_id FROM media)") < 0)
		s->erreur = true;
fin:
	sqlite3_finalize(deplacer);
	sqlite3_finalize(inserer);
	sqlite3_finalize(oter);
}

int gal_balayer(struct gal *g, struct gal_bilan *b, const volatile bool *arret)
{
	static const char *const racines[] = { "Pictures", "Videos", "Downloads", "DCIM" };
	struct balayage s = { .g = g, .b = b, .arret = arret };

	memset(b, 0, sizeof *b);
	if (g->lecture_seule)
		return -1;
	s.passe = (int64_t)gal_reglage_entier(g, "passe", 0) + 1;
	if (gal_exec(g, "BEGIN IMMEDIATE") < 0)
		return -1;
	if (sqlite3_prepare_v2(g->db, "SELECT m.id, m.nom, m.taille, m.mtime_ns FROM media m"
			" JOIN dossier d ON d.id = m.dossier_id"
			" WHERE d.chemin=? AND m.corbeille_le IS NULL ORDER BY m.nom", -1, &s.lignes,
			NULL) != SQLITE_OK
			|| sqlite3_prepare_v2(g->db, "UPDATE media SET taille=?, mtime_ns=?, etat=0,"
			" vignettes=0, date_tri=?, date_source=?, mois=? WHERE id=?", -1, &s.maj, NULL)
			!= SQLITE_OK
			|| sqlite3_prepare_v2(g->db, "UPDATE dossier SET passe=? WHERE chemin=?", -1,
			&s.vu, NULL) != SQLITE_OK)
		s.erreur = true;
	for (size_t i = 0; i < sizeof racines / sizeof racines[0] && !s.erreur; i++)
		visiter(&s, g->maison_fd, racines[i], racines[i], 0);
	if (!s.erreur && !(arret && *arret)) {
		dossiers_perdus(&s);
		conclure(&s);
	}
	sqlite3_finalize(s.lignes);
	sqlite3_finalize(s.maj);
	sqlite3_finalize(s.vu);
	if (!s.erreur && !(arret && *arret) && gal_reglage_poser(g, "passe", (int)s.passe) < 0)
		s.erreur = true;
	/* les vignettes des disparus ne partent qu'une fois la transaction acquise */
	if (s.erreur || (arret && *arret)) {
		gal_exec(g, "ROLLBACK");
	} else if (gal_exec(g, "COMMIT") < 0) {
		s.erreur = true;
	} else {
		for (size_t i = 0; i < s.n_disparus; i++)
			if (!s.disparus[i].repris)
				gal_vignettes_oter(g, s.disparus[i].id);
	}
	for (size_t i = 0; i < s.n_nouveaux; i++) {
		free(s.nouveaux[i].dossier);
		free(s.nouveaux[i].f.nom);
	}
	free(s.nouveaux);
	free(s.disparus);
	return s.erreur || (arret && *arret) ? -1 : 0;
}

/* Une petite vidéo et une photo de même nom dans le même dossier : une photo
 * animée (Live Photo). La photo retient la vidéo, qui ne s'affiche plus seule. */
static void apparier(struct gal *g, int64_t video, int64_t dossier, const char *nom, int n)
{
	sqlite3_stmt *st;
	int point = n;
	char *bas, *haut;

	while (point > 0 && nom[point - 1] != '.')
		point--;
	if (point < 2)
		return;
	bas = malloc((size_t)point);
	haut = malloc((size_t)point);
	if (bas && haut && sqlite3_prepare_v2(g->db, "UPDATE media SET paire_id=?1"
			" WHERE id = (SELECT id FROM media WHERE dossier_id=?2 AND nom>=?3 AND nom<?4"
			" AND genre=1 AND corbeille_le IS NULL AND paire_id IS NULL AND id<>?1 LIMIT 1)",
			-1, &st, NULL) == SQLITE_OK) {
		memcpy(bas, nom, (size_t)point);	/* « IMG_1234. » */
		memcpy(haut, nom, (size_t)point);
		haut[point - 1] = '.' + 1;	/* la borne juste après tous les « IMG_1234.* » */
		sqlite3_bind_int64(st, 1, video);
		sqlite3_bind_int64(st, 2, dossier);
		sqlite3_bind_blob(st, 3, bas, point, SQLITE_STATIC);
		sqlite3_bind_blob(st, 4, haut, point, SQLITE_STATIC);
		sqlite3_step(st);
		sqlite3_finalize(st);
	}
	free(bas);
	free(haut);
}

struct a_lire {
	int64_t id, date, dossier;
	int source, genre, n_nom;
	char *chemin;		/* relatif au dossier personnel */
	char *nom;		/* pointe dans chemin */
};

/* Lit l'en-tête d'un média et ecrit sa ligne. */
static bool extraire_un(struct gal *g, sqlite3_stmt *maj, const struct a_lire *a, bool gps)
{
	int64_t date = a->date;
	int source = a->source;
	struct gal_meta m;
	int fd, lu = -1;

	memset(&m, 0, sizeof m);
	fd = openat(g->maison_fd, a->chemin, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
	if (fd >= 0) {
		lu = gal_format_lire(fd, &m);
		close(fd);
	}
	if (lu == 0 && m.date) {	/* la date du fichier lui-même l'emporte */
		date = m.date;
		source = m.date_source;
	}
	sqlite3_bind_int(maj, 1, lu == 0 ? GAL_LU : GAL_ILLISIBLE);
	sqlite3_bind_int(maj, 2, GAL_VERSION_META);
	sqlite3_bind_int(maj, 3, lu == 0 ? m.genre : a->genre);
	sqlite3_bind_text(maj, 4, lu == 0 ? m.format : "", -1, SQLITE_TRANSIENT);
	if (lu == 0 && m.largeur > 0) {
		sqlite3_bind_int(maj, 5, m.largeur);
		sqlite3_bind_int(maj, 6, m.hauteur);
	} else {
		sqlite3_bind_null(maj, 5);
		sqlite3_bind_null(maj, 6);
	}
	sqlite3_bind_int(maj, 7, lu == 0 ? m.orientation : 1);
	if (lu == 0 && m.duree_ms >= 0)
		sqlite3_bind_int64(maj, 8, m.duree_ms);
	else
		sqlite3_bind_null(maj, 8);
	sqlite3_bind_int64(maj, 9, date);
	sqlite3_bind_int(maj, 10, source);
	sqlite3_bind_int(maj, 11, gal_mois(date));
	if (lu == 0 && m.a_lieu && gps && isfinite(m.lat) && isfinite(m.lon)) {
		int64_t mx, my;

		gal_mercator(m.lat, m.lon, &mx, &my);
		sqlite3_bind_double(maj, 12, m.lat);
		sqlite3_bind_double(maj, 13, m.lon);
		sqlite3_bind_int64(maj, 14, mx);
		sqlite3_bind_int64(maj, 15, my);
	} else {
		sqlite3_bind_null(maj, 12);
		sqlite3_bind_null(maj, 13);
		sqlite3_bind_null(maj, 14);
		sqlite3_bind_null(maj, 15);
	}
	sqlite3_bind_int64(maj, 16, a->id);
	if (sqlite3_step(maj) != SQLITE_DONE)
		return false;
	sqlite3_reset(maj);
	if (lu == 0 && m.genre == GAL_VIDEO && m.duree_ms >= 0 && m.duree_ms <= 3500)
		apparier(g, a->id, a->dossier, a->nom, a->n_nom);
	return true;
}

int gal_extraire(struct gal *g, int max, const volatile bool *arret)
{
	sqlite3_stmt *choix = NULL, *maj = NULL;
	bool gps = gal_reglage_entier(g, "gps", 1) != 0;
	struct a_lire *lot;
	int n = 0, lus = 0;
	bool erreur = false;

	if (g->lecture_seule || max < 1)
		return -1;
	lot = calloc((size_t)max, sizeof *lot);
	if (!lot)
		return -1;
	/* le lot est d'abord recopié : on ne modifie pas la table qu'on parcourt */
	if (sqlite3_prepare_v2(g->db, "SELECT m.id, d.chemin, m.nom, m.date_tri, m.date_source,"
			" m.dossier_id, m.genre FROM media m JOIN dossier d ON d.id = m.dossier_id"
			" WHERE m.etat = 0 AND m.corbeille_le IS NULL"
			" ORDER BY m.date_tri DESC LIMIT ?", -1, &choix, NULL) != SQLITE_OK) {
		free(lot);
		return -1;
	}
	sqlite3_bind_int(choix, 1, max);
	while (n < max && sqlite3_step(choix) == SQLITE_ROW) {
		int nd = sqlite3_column_bytes(choix, 1), nn = sqlite3_column_bytes(choix, 2);
		struct a_lire *a = &lot[n];

		a->chemin = malloc((size_t)nd + (size_t)nn + 2);
		if (!a->chemin) {
			erreur = true;
			break;
		}
		memcpy(a->chemin, sqlite3_column_blob(choix, 1), (size_t)nd);
		a->chemin[nd] = '/';
		a->nom = a->chemin + nd + 1;
		memcpy(a->nom, sqlite3_column_blob(choix, 2), (size_t)nn);
		a->nom[nn] = 0;
		a->n_nom = nn;
		a->id = sqlite3_column_int64(choix, 0);
		a->date = sqlite3_column_int64(choix, 3);
		a->source = sqlite3_column_int(choix, 4);
		a->dossier = sqlite3_column_int64(choix, 5);
		a->genre = sqlite3_column_int(choix, 6);
		n++;
	}
	sqlite3_finalize(choix);
	if (!erreur && n > 0) {
		if (gal_exec(g, "BEGIN IMMEDIATE") < 0
				|| sqlite3_prepare_v2(g->db, "UPDATE media SET etat=?, version_meta=?,"
				" genre=?, format=?, largeur=?, hauteur=?, orientation=?, duree_ms=?,"
				" date_tri=?, date_source=?, mois=?, lat=?, lon=?, mx=?, my=? WHERE id=?",
				-1, &maj, NULL) != SQLITE_OK) {
			erreur = true;
		} else {
			for (int i = 0; i < n && !erreur && !(arret && *arret); i++) {
				if (extraire_un(g, maj, &lot[i], gps))
					lus++;
				else
					erreur = true;
			}
		}
		sqlite3_finalize(maj);
		if (erreur)
			gal_exec(g, "ROLLBACK");
		else if (gal_exec(g, "COMMIT") < 0)
			erreur = true;
	}
	for (int i = 0; i < n; i++)
		free(lot[i].chemin);
	free(lot);
	return erreur ? -1 : lus;
}
