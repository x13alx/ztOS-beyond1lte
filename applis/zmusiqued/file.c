// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : la file d'attente du démon de lecture.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14. Étude : etude-06-musique.md § 3.5, 3.8.
 *
 * Deux ordres : celui que l'utilisateur a choisi (le rang, indice du tableau),
 * et l'ordre de lecture (`ordre`), qui n'en diffère qu'en aléatoire. La file
 * est enregistrée dans la table `file` à chaque changement, pour être
 * retrouvée après la sortie du démon ; l'interface la relit là.
 */
#include "demon.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/random.h>

struct file file = { .courant = -1 };

static unsigned hasard(unsigned borne)
{
	unsigned r = 0;
	if (borne < 2)
		return 0;
	if (getrandom(&r, sizeof(r), 0) != sizeof(r))
		r = (unsigned)rand();
	return r % borne;
}

void file_liberer_entrees(struct entree *e, int n)
{
	for (int i = 0; e && i < n; i++) {
		free(e[i].chemin);
		free(e[i].titre);
	}
	free(e);
}

int file_rang(void)
{
	return file.courant >= 0 && file.courant < file.n ? file.ordre[file.courant] : -1;
}

struct entree *file_courante(void)
{
	int r = file_rang();
	return r >= 0 ? &file.e[r] : NULL;
}

/* Refait l'ordre de lecture ; `rang` (ou -1) reste le morceau courant. */
static void refaire_ordre(int rang)
{
	int n = file.n;
	int *o = realloc(file.ordre, (size_t)(n ? n : 1) * sizeof(int));
	if (!o)
		return;
	file.ordre = o;
	for (int i = 0; i < n; i++)
		o[i] = i;
	if (rang < 0 || rang >= n)
		rang = -1;
	if (!file.aleatoire) {
		file.courant = rang;
		return;
	}
	/* Aléatoire : le morceau courant en tête, le reste battu (Fisher-Yates). */
	int premier = 0;
	if (rang >= 0) {
		o[rang] = o[0];
		o[0] = rang;
		premier = 1;
	}
	for (int i = n - 1; i > premier; i--) {
		int j = premier + (int)hasard((unsigned)(i - premier + 1)), t = o[i];
		o[i] = o[j];
		o[j] = t;
	}
	file.courant = rang >= 0 ? 0 : -1;
}

static int ajouter_ligne(struct entree **e, int *n, int64_t id, const char *chemin, const char *titre)
{
	if (*n >= MU_FILE_MAX || !chemin)
		return -1;
	struct entree *r = realloc(*e, (size_t)(*n + 1) * sizeof(**e));
	if (!r)
		return -1;
	*e = r;
	r[*n].morceau_id = id;
	r[*n].chemin = strdup(chemin);
	r[*n].titre = titre && *titre ? strdup(titre) : NULL;
	if (!r[*n].chemin)
		return -1;
	(*n)++;
	return 0;
}

static int requete(sqlite3 *db, const char *sql, int64_t parametre, bool avec_parametre, struct entree **e)
{
	sqlite3_stmt *s;
	int n = 0;
	*e = NULL;
	if (sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK)
		return -1;
	if (avec_parametre)
		sqlite3_bind_int64(s, 1, parametre);
	while (sqlite3_step(s) == SQLITE_ROW)
		if (ajouter_ligne(e, &n, sqlite3_column_int64(s, 0), (const char *)sqlite3_column_text(s, 1), NULL))
			break;
	sqlite3_finalize(s);
	return n;
}

int file_origine(sqlite3 *db, const char *origine, struct entree **e)
{
	long long id = 0;
	*e = NULL;
	if (sscanf(origine, "album:%lld", &id) == 1)
		return requete(db, "SELECT id, chemin FROM morceau WHERE album_id = ?"
				   " ORDER BY disque, piste, tri, id", id, true, e);
	if (sscanf(origine, "artiste:%lld", &id) == 1)
		return requete(db, "SELECT m.id, m.chemin FROM morceau m LEFT JOIN album a ON a.id = m.album_id"
				   " WHERE m.artiste_id = ?1 OR a.artiste_id = ?1"
				   " ORDER BY a.annee, a.tri, m.disque, m.piste, m.tri, m.id", id, true, e);
	if (sscanf(origine, "liste:%lld", &id) == 1)
		return requete(db, "SELECT m.id, m.chemin FROM liste_morceau l JOIN morceau m ON m.chemin = l.chemin"
				   " WHERE l.liste_id = ? ORDER BY l.rang", id, true, e);
	if (!strcmp(origine, "tout"))
		return requete(db, "SELECT id, chemin FROM morceau ORDER BY tri, id", 0, false, e);
	if (!strcmp(origine, "favoris"))
		return requete(db, "SELECT m.id, m.chemin FROM favori f JOIN morceau m ON m.chemin = f.chemin"
				   " ORDER BY f.ajoute_le DESC, m.id", 0, false, e);
	if (!strcmp(origine, "recents"))
		return requete(db, "SELECT id, chemin FROM morceau ORDER BY ajoute_le DESC, album_id, disque, piste"
				   " LIMIT 100", 0, false, e);
	if (!strcmp(origine, "ecoutes"))
		return requete(db, "SELECT id, chemin FROM morceau WHERE ecoutes > 0"
				   " ORDER BY ecoutes DESC, ecoute_le DESC LIMIT 100", 0, false, e);
	if (!strncmp(origine, "morceaux:", 9)) {
		/* liste explicite, dans l'ordre donné : « morceaux:12,7,31 » */
		sqlite3_stmt *s;
		int n = 0;
		if (sqlite3_prepare_v2(db, "SELECT id, chemin FROM morceau WHERE id = ?", -1, &s, NULL) != SQLITE_OK)
			return -1;
		for (const char *p = origine + 9; *p;) {
			char *fin;
			long long v = strtoll(p, &fin, 10);
			if (fin == p)
				break;
			sqlite3_bind_int64(s, 1, v);
			if (sqlite3_step(s) == SQLITE_ROW)
				ajouter_ligne(e, &n, v, (const char *)sqlite3_column_text(s, 1), NULL);
			sqlite3_reset(s);
			p = *fin == ',' ? fin + 1 : fin;
			if (*fin && *fin != ',')
				break;
		}
		sqlite3_finalize(s);
		return n;
	}
	return -1;
}

int file_chemin(sqlite3 *db, const char *chemin, struct entree **e)
{
	sqlite3_stmt *s;
	int64_t id = 0;
	int n = 0;
	*e = NULL;
	if (chemin[0] != '/')
		return -1;
	if (sqlite3_prepare_v2(db, "SELECT id FROM morceau WHERE chemin = ?", -1, &s, NULL) == SQLITE_OK) {
		sqlite3_bind_text(s, 1, chemin, -1, SQLITE_TRANSIENT);
		if (sqlite3_step(s) == SQLITE_ROW)
			id = sqlite3_column_int64(s, 0);
		sqlite3_finalize(s);
	}
	/* Hors bibliothèque : le titre affiché est le nom du fichier, sans extension. */
	char titre[256] = "";
	if (!id) {
		const char *nom = strrchr(chemin, '/') + 1;
		snprintf(titre, sizeof(titre), "%s", nom);
		char *point = strrchr(titre, '.');
		if (point && point != titre)
			*point = 0;
	}
	return ajouter_ligne(e, &n, id, chemin, titre) ? -1 : 1;
}

void file_remplacer(struct entree *e, int n, int rang, const char *origine)
{
	file_liberer_entrees(file.e, file.n);
	file.e = e;
	file.n = n;
	snprintf(file.origine, sizeof(file.origine), "%s", origine ? origine : "");
	if (rang < 0 && n > 0)
		rang = (int)hasard((unsigned)n);
	refaire_ordre(n > 0 ? (rang < n ? rang : 0) : -1);
	file.version++;
}

void file_vider(void)
{
	file_remplacer(NULL, 0, -1, "");
}

void file_ajouter(struct entree *e, int n, bool ensuite)
{
	if (n <= 0 || file.n + n > MU_FILE_MAX) {
		file_liberer_entrees(e, n);
		return;
	}
	int courant = file_rang();
	int place = ensuite && courant >= 0 ? courant + 1 : file.n;
	struct entree *r = realloc(file.e, (size_t)(file.n + n) * sizeof(*r));
	int *o = realloc(file.ordre, (size_t)(file.n + n) * sizeof(int));
	if (o)
		file.ordre = o;
	if (r)
		file.e = r;
	if (!r || !o) {
		file_liberer_entrees(e, n);
		return;
	}
	memmove(r + place + n, r + place, (size_t)(file.n - place) * sizeof(*r));
	memcpy(r + place, e, (size_t)n * sizeof(*r));
	free(e);	/* les chaînes appartiennent maintenant à la file */

	if (!file.aleatoire) {
		file.n += n;
		refaire_ordre(courant >= place ? courant + n : courant);
		file.version++;
		return;
	}
	/* Aléatoire : les rangs décalés d'abord, puis les nouveaux glissés dans l'ordre de lecture. */
	for (int i = 0; i < file.n; i++)
		if (o[i] >= place)
			o[i] += n;
	for (int i = 0; i < n; i++) {
		int total = file.n + i;
		/* « ensuite » : juste après le courant, à la suite ; sinon au hasard après lui */
		int pos = ensuite ? file.courant + 1 + i
				  : file.courant + 1 + (int)hasard((unsigned)(total - file.courant));
		if (pos > total)
			pos = total;
		memmove(o + pos + 1, o + pos, (size_t)(total - pos) * sizeof(int));
		o[pos] = place + i;
	}
	file.n += n;
	file.version++;
}

int file_retirer(int rang)
{
	if (rang < 0 || rang >= file.n)
		return -1;
	int pos = 0;
	while (pos < file.n && file.ordre[pos] != rang)
		pos++;
	free(file.e[rang].chemin);
	free(file.e[rang].titre);
	memmove(file.e + rang, file.e + rang + 1, (size_t)(file.n - rang - 1) * sizeof(*file.e));
	memmove(file.ordre + pos, file.ordre + pos + 1, (size_t)(file.n - pos - 1) * sizeof(int));
	file.n--;
	for (int i = 0; i < file.n; i++)
		if (file.ordre[i] > rang)
			file.ordre[i]--;
	file.version++;
	if (pos < file.courant) {
		file.courant--;
		return 0;
	}
	if (pos == file.courant) {
		/* Le morceau courant est retiré : celui qui le suivait prend sa place. */
		if (file.courant >= file.n)
			file.courant = file.n ? 0 : -1;
		return 1;
	}
	return 0;
}

int file_deplacer(int de, int vers)
{
	if (de < 0 || de >= file.n || vers < 0 || vers >= file.n)
		return -1;
	if (de == vers)
		return 0;
	struct entree e = file.e[de];
	if (de < vers)
		memmove(file.e + de, file.e + de + 1, (size_t)(vers - de) * sizeof(e));
	else
		memmove(file.e + vers + 1, file.e + vers, (size_t)(de - vers) * sizeof(e));
	file.e[vers] = e;
	/* Chaque rang de l'ordre de lecture suit son morceau. */
	for (int i = 0; i < file.n; i++) {
		int r = file.ordre[i];
		if (r == de)
			r = vers;
		else if (de < vers && r > de && r <= vers)
			r--;
		else if (de > vers && r >= vers && r < de)
			r++;
		file.ordre[i] = r;
	}
	if (!file.aleatoire)
		refaire_ordre(file_rang());
	file.version++;
	return 0;
}

void file_aleatoire(bool actif)
{
	int rang = file_rang();
	file.aleatoire = actif;
	refaire_ordre(rang);
	file.version++;
}

bool file_aller_rang(int rang)
{
	if (rang < 0 || rang >= file.n)
		return false;
	for (int i = 0; i < file.n; i++)
		if (file.ordre[i] == rang) {
			file.courant = i;
			return true;
		}
	return false;
}

int file_suivante(bool utilisateur, bool boucle)
{
	if (!file.n)
		return -1;
	if (file.courant + 1 < file.n)
		return file.courant + 1;
	return boucle || utilisateur ? 0 : -1;
}

int file_precedente(bool boucle)
{
	if (!file.n)
		return -1;
	if (file.courant > 0)
		return file.courant - 1;
	return boucle ? file.n - 1 : 0;
}

int file_ecrire(sqlite3 *db)
{
	sqlite3_stmt *s;
	int *place = malloc((size_t)(file.n ? file.n : 1) * sizeof(int));
	if (!place)
		return -1;
	for (int i = 0; i < file.n; i++)
		place[file.ordre[i]] = i;
	if (mu_sql(db, "BEGIN IMMEDIATE") != SQLITE_OK) {
		free(place);
		return -1;
	}
	mu_sql(db, "DELETE FROM file");
	if (sqlite3_prepare_v2(db, "INSERT INTO file (rang, rang_alea, morceau_id, chemin, titre)"
				   " VALUES (?, ?, ?, ?, ?)", -1, &s, NULL) == SQLITE_OK) {
		for (int i = 0; i < file.n; i++) {
			sqlite3_bind_int(s, 1, i);
			sqlite3_bind_int(s, 2, place[i]);
			if (file.e[i].morceau_id)
				sqlite3_bind_int64(s, 3, file.e[i].morceau_id);
			else
				sqlite3_bind_null(s, 3);
			sqlite3_bind_text(s, 4, file.e[i].chemin, -1, SQLITE_STATIC);
			if (file.e[i].titre)
				sqlite3_bind_text(s, 5, file.e[i].titre, -1, SQLITE_STATIC);
			else
				sqlite3_bind_null(s, 5);
			sqlite3_step(s);
			sqlite3_reset(s);
		}
		sqlite3_finalize(s);
	}
	free(place);
	return mu_sql(db, "COMMIT") == SQLITE_OK ? 0 : -1;
}

int file_lire(sqlite3 *db, int rang_courant, bool aleatoire)
{
	sqlite3_stmt *s;
	struct entree *e = NULL;
	int n = 0, *place = NULL;
	if (sqlite3_prepare_v2(db, "SELECT rang_alea, morceau_id, chemin, titre FROM file ORDER BY rang",
			       -1, &s, NULL) != SQLITE_OK)
		return -1;
	while (sqlite3_step(s) == SQLITE_ROW) {
		int *p = realloc(place, (size_t)(n + 1) * sizeof(int));
		if (!p)
			break;
		place = p;
		place[n] = sqlite3_column_int(s, 0);
		if (ajouter_ligne(&e, &n, sqlite3_column_int64(s, 1), (const char *)sqlite3_column_text(s, 2),
				  (const char *)sqlite3_column_text(s, 3)))
			break;
	}
	sqlite3_finalize(s);

	file_liberer_entrees(file.e, file.n);
	file.e = e;
	file.n = n;
	file.aleatoire = false;
	refaire_ordre(rang_courant);
	file.aleatoire = aleatoire;
	if (aleatoire && n) {
		/* L'ordre enregistré est repris s'il est bien une permutation ; sinon on garde l'ordre choisi. */
		char *vu = calloc((size_t)n, 1);
		bool bon = vu != NULL;
		for (int i = 0; bon && i < n; i++) {
			if (place[i] < 0 || place[i] >= n || vu[place[i]])
				bon = false;
			else
				vu[place[i]] = 1;
		}
		if (bon) {
			for (int i = 0; i < n; i++)
				file.ordre[place[i]] = i;
			file.courant = rang_courant >= 0 && rang_courant < n ? place[rang_courant] : -1;
		}
		free(vu);
	}
	free(place);
	return n;
}
