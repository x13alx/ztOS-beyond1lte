// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : corbeille de 30 jours.
 *
 * Une seule corbeille pour le système (décision de x13alx) : la galerie passe
 * par la pièce commune zc-corbeille (norme freedesktop « Trash » 1.0, la même
 * que Fichiers), elle n'écrit rien elle-même dans Trash/. Elle garde en plus
 * la ligne du média et une ligne `corbeille` : une restauration lui rend ses
 * albums et son favori. Une photo jetée ou restaurée depuis Fichiers est
 * reprise par gal_corbeille_accorder et par le balayage (gal-balayage.c).
 *
 * Ordre des gestes : le fichier d'abord, la base ensuite. Si le téléphone
 * s'éteint entre les deux, le fichier est en sûreté dans la corbeille et le
 * prochain balayage retire sa ligne.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gal.h"
#include "zc-corbeille.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* La vidéo liée d'une photo animée : elle suit sa photo. 0 : aucune. */
static int64_t jumelle(struct gal *g, int64_t media)
{
	sqlite3_stmt *st;
	int64_t j = 0;

	if (sqlite3_prepare_v2(g->db, "SELECT paire_id FROM media WHERE id=?", -1, &st, NULL)
			!= SQLITE_OK)
		return 0;
	sqlite3_bind_int64(st, 1, media);
	if (sqlite3_step(st) == SQLITE_ROW)
		j = sqlite3_column_int64(st, 0);
	sqlite3_finalize(st);
	return j;
}

int gal_corbeille_jeter(struct gal *g, int64_t media)
{
	char rel[2048], origine[4096], nom[256];
	sqlite3_stmt *st = NULL;
	int n;

	if (g->lecture_seule)
		return -1;
	n = gal_chemin(g, media, rel, sizeof rel);
	if (n < 0)
		return -1;
	snprintf(origine, sizeof origine, "%s/%s", g->l.maison, rel);
	/* le fichier d'abord, par la corbeille commune */
	enum zc_corbeille_code c = zc_corbeille_jeter(origine, nom);
	if (c != ZC_CORBEILLE_OK) {
		fprintf(stderr, "galerie: corbeille: %s: code %d\n", rel, (int)c);
		return -1;
	}
	if (gal_corbeille_noter(g, media, rel, nom, (int64_t)time(NULL)) < 0) {
		/* la base n'a pas suivi : le fichier retourne d'où il vient */
		zc_corbeille_restaurer(nom);
		return -1;
	}
	(void)st;
	if (jumelle(g, media) > 0)
		gal_corbeille_jeter(g, jumelle(g, media));
	return 0;
}

int gal_corbeille_noter(struct gal *g, int64_t media, const char *rel, const char *nom, int64_t quand)
{
	sqlite3_stmt *st = NULL;
	bool tx = sqlite3_get_autocommit(g->db);	/* (dans le balayage, une transaction est ouverte) */

	if (tx && gal_exec(g, "BEGIN IMMEDIATE") < 0)
		return -1;
	if (sqlite3_prepare_v2(g->db, "INSERT OR REPLACE INTO corbeille (media_id, chemin_origine,"
			" fichier) VALUES (?, ?, ?)", -1, &st, NULL) != SQLITE_OK)
		goto annuler;
	sqlite3_bind_int64(st, 1, media);
	sqlite3_bind_blob(st, 2, rel, (int)strlen(rel), SQLITE_STATIC);
	sqlite3_bind_blob(st, 3, nom, (int)strlen(nom), SQLITE_STATIC);
	if (sqlite3_step(st) != SQLITE_DONE)
		goto annuler;
	sqlite3_finalize(st);
	st = NULL;
	if (sqlite3_prepare_v2(g->db, "UPDATE media SET corbeille_le=? WHERE id=?", -1, &st, NULL)
			!= SQLITE_OK)
		goto annuler;
	sqlite3_bind_int64(st, 1, quand);
	sqlite3_bind_int64(st, 2, media);
	if (sqlite3_step(st) != SQLITE_DONE)
		goto annuler;
	sqlite3_finalize(st);
	return tx ? gal_exec(g, "COMMIT") : 0;
annuler:
	sqlite3_finalize(st);
	if (tx)
		gal_exec(g, "ROLLBACK");
	return -1;
}

static int oublier(struct gal *g, int64_t media);

/* Lit la ligne `corbeille` du média. Faux s'il n'y est pas. */
static bool ligne(struct gal *g, int64_t media, char *origine, size_t no, char *fichier,
		size_t nf)
{
	sqlite3_stmt *st;
	bool trouve = false;

	if (sqlite3_prepare_v2(g->db, "SELECT chemin_origine, fichier FROM corbeille"
			" WHERE media_id=?", -1, &st, NULL) != SQLITE_OK)
		return false;
	sqlite3_bind_int64(st, 1, media);
	if (sqlite3_step(st) == SQLITE_ROW) {
		size_t a = (size_t)sqlite3_column_bytes(st, 0), b = (size_t)sqlite3_column_bytes(st, 1);

		if (a > 0 && a < no && b > 0 && b < nf) {
			memcpy(origine, sqlite3_column_blob(st, 0), a);
			origine[a] = 0;
			memcpy(fichier, sqlite3_column_blob(st, 1), b);
			fichier[b] = 0;
			trouve = true;
		}
	}
	sqlite3_finalize(st);
	return trouve;
}

/* Le média redevient vivant à `rel` (chemin relatif, dossier/nom). */
static int ranimer(struct gal *g, int64_t media, const char *rel)
{
	const char *barre = strrchr(rel, '/');
	sqlite3_stmt *st = NULL;
	int64_t dossier;

	if (!barre || gal_exec(g, "BEGIN IMMEDIATE") < 0)
		return -1;
	dossier = gal_dossier(g, rel, (size_t)(barre - rel), gal_reglage_entier(g, "passe", 0));
	if (dossier < 0 || sqlite3_prepare_v2(g->db, "UPDATE media SET corbeille_le=NULL,"
			" dossier_id=?, nom=? WHERE id=?", -1, &st, NULL) != SQLITE_OK)
		goto annuler;
	sqlite3_bind_int64(st, 1, dossier);
	sqlite3_bind_blob(st, 2, barre + 1, (int)strlen(barre + 1), SQLITE_STATIC);
	sqlite3_bind_int64(st, 3, media);
	if (sqlite3_step(st) != SQLITE_DONE)
		goto annuler;
	sqlite3_finalize(st);
	st = NULL;
	if (sqlite3_prepare_v2(g->db, "DELETE FROM corbeille WHERE media_id=?", -1, &st, NULL)
			!= SQLITE_OK)
		goto annuler;
	sqlite3_bind_int64(st, 1, media);
	if (sqlite3_step(st) != SQLITE_DONE)
		goto annuler;
	sqlite3_finalize(st);
	return gal_exec(g, "COMMIT");
annuler:
	sqlite3_finalize(st);
	gal_exec(g, "ROLLBACK");
	return -1;
}

int gal_corbeille_restaurer(struct gal *g, int64_t media)
{
	char origine[4096], fichier[512], cible[4096 + 64], rel[4096 + 32];
	char *point, *barre;
	int essai;

	if (g->lecture_seule || !ligne(g, media, origine, sizeof origine, fichier, sizeof fichier))
		return -1;
	barre = strrchr(origine, '/');
	point = strrchr(barre ? barre : origine, '.');
	for (essai = 1; essai < 1000; essai++) {
		/* le nom est repris par un autre fichier : « nom (2).jpg » */
		if (essai == 1)
			snprintf(rel, sizeof rel, "%s", origine);
		else if (point)
			snprintf(rel, sizeof rel, "%.*s (%d)%s", (int)(point - origine), origine,
				essai, point);
		else
			snprintf(rel, sizeof rel, "%s (%d)", origine, essai);
		snprintf(cible, sizeof cible, "%s/%s", g->l.maison, rel);
		/* (les dossiers parents sont recréés par la pièce commune) */
		enum zc_corbeille_code c = zc_corbeille_restaurer_vers(fichier, cible);
		if (c == ZC_CORBEILLE_OK)
			break;
		if (c == ZC_CORBEILLE_ABSENT) {	/* plus dans la corbeille : supprimé ailleurs */
			oublier(g, media);
			return -1;
		}
		if (c != ZC_CORBEILLE_PRIS) {
			fprintf(stderr, "galerie: restauration: %s: code %d\n", rel, (int)c);
			return -1;
		}
	}
	if (essai == 1000)
		return -1;
	if (ranimer(g, media, rel) < 0)
		return -1;
	if (jumelle(g, media) > 0)
		gal_corbeille_restaurer(g, jumelle(g, media));
	return 0;
}

/* Retire la ligne du média et ses vignettes ; albums et corbeille suivent en cascade. */
static int oublier(struct gal *g, int64_t media)
{
	sqlite3_stmt *st;
	int r;

	if (sqlite3_prepare_v2(g->db, "DELETE FROM media WHERE id=? AND corbeille_le IS NOT NULL",
			-1, &st, NULL) != SQLITE_OK)
		return -1;
	sqlite3_bind_int64(st, 1, media);
	r = sqlite3_step(st) == SQLITE_DONE ? 0 : -1;
	sqlite3_finalize(st);
	if (r == 0)
		gal_vignettes_oter(g, media);
	return r;
}

int gal_corbeille_supprimer(struct gal *g, int64_t media)
{
	char origine[4096], fichier[512];
	int64_t j;

	if (g->lecture_seule || !ligne(g, media, origine, sizeof origine, fichier, sizeof fichier))
		return -1;
	j = jumelle(g, media);
	enum zc_corbeille_code c = zc_corbeille_supprimer(fichier);
	if (c != ZC_CORBEILLE_OK && c != ZC_CORBEILLE_ABSENT)
		return -1;
	if (oublier(g, media) < 0)
		return -1;
	if (j > 0)
		gal_corbeille_supprimer(g, j);
	return 0;
}

/* Les médias de la corbeille mis avant `limite` (secondes UTC). */
static int64_t *anciens(struct gal *g, int64_t limite, int *n)
{
	sqlite3_stmt *st;
	int64_t *v = NULL;
	int capacite = 0;

	*n = 0;
	if (sqlite3_prepare_v2(g->db, "SELECT id FROM media WHERE corbeille_le IS NOT NULL"
			" AND corbeille_le < ?", -1, &st, NULL) != SQLITE_OK)
		return NULL;
	sqlite3_bind_int64(st, 1, limite);
	while (sqlite3_step(st) == SQLITE_ROW) {
		if (*n == capacite) {
			int64_t *t = realloc(v, (size_t)(capacite = capacite ? capacite * 2 : 64)
				* sizeof *t);

			if (!t)
				break;
			v = t;
		}
		v[(*n)++] = sqlite3_column_int64(st, 0);
	}
	sqlite3_finalize(st);
	return v;
}

int gal_corbeille_vider(struct gal *g)
{
	int n, faits = 0;
	int64_t *v;

	if (g->lecture_seule)
		return -1;
	v = anciens(g, INT64_MAX, &n);
	for (int i = 0; i < n; i++)
		if (gal_corbeille_supprimer(g, v[i]) == 0)
			faits++;
	free(v);
	return faits;
}

int gal_corbeille_accorder(struct gal *g)
{
	char origine[4096], fichier[512], chemin[4096 + 512];
	int n, changes = 0;
	int64_t *v;
	struct zc_jete *l = NULL;
	int nl;

	if (g->lecture_seule)
		return -1;
	/* ce qui est encore dans la corbeille commune, par son nom */
	nl = zc_corbeille_lister(&l);
	v = anciens(g, INT64_MAX, &n);
	for (int i = 0; i < n; i++) {
		bool la = false;

		if (!ligne(g, v[i], origine, sizeof origine, fichier, sizeof fichier)) {
			oublier(g, v[i]);
			changes++;
			continue;
		}
		for (int k = 0; k < nl && !la; k++)
			la = !strcmp(l[k].nom, fichier);
		if (la)
			continue;
		/* restauré depuis Fichiers : il revit ici aussi, avec ses albums ;
		 * supprimé pour de bon : il part */
		snprintf(chemin, sizeof chemin, "%s/%s", g->l.maison, origine);
		if (access(chemin, F_OK) != 0 || ranimer(g, v[i], origine) < 0)
			oublier(g, v[i]);
		changes++;
	}
	free(v);
	free(l);
	return changes;
}

int gal_corbeille_purger(struct gal *g, int64_t maintenant_utc)
{
	int n, faits = 0;
	int64_t *v;

	if (g->lecture_seule)
		return -1;
	gal_corbeille_accorder(g);
	/* ce que la galerie a dans la corbeille depuis plus de 30 jours part pour de bon */
	v = anciens(g, maintenant_utc - (int64_t)GAL_JOURS_CORBEILLE * 86400, &n);
	for (int i = 0; i < n; i++)
		if (gal_corbeille_supprimer(g, v[i]) == 0)
			faits++;
	free(v);
	return faits;
}
