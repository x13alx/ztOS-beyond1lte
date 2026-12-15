// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued : balayage de la bibliothèque.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14. Étude : etude-06-musique.md § 3.4.
 *
 * Pas d'indexeur permanent : le balayage est un processus court (zmusiqued
 * --balayage), lancé par l'interface à son ouverture ou par « actualiser ».
 * Pour chaque fichier audio : un stat, comparé à la base (taille, date). Les
 * étiquettes ne sont lues que pour les fichiers nouveaux ou modifiés ; un second
 * passage sur une bibliothèque inchangée ne fait que des stat. Une transaction
 * par dossier.
 *
 * Dossiers balayés : la clé « dossiers » de la table reglage (une ligne par
 * chemin), écrite par l'interface ; sans elle, le dossier Musique et le dossier
 * Musique des supports amovibles montés.
 */
#include "demon.h"

#include <dirent.h>
#include <glob.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

#define PROFONDEUR_MAX 16
#define COTE_POCHETTE 480

struct balayage {
	sqlite3 *db;
	struct mu_bilan *bilan;
	void (*progres)(const char *);
	int64_t passage;	/* marque de ce passage, écrite dans vu_le */
	int64_t dossier_id;
	sqlite3_stmt *connu, *vu, *artiste_lire, *artiste_nommer, *artiste_creer, *album_lire, *album_creer,
		*album_completer, *album_du_dossier, *album_deplacer, *album_recueillir, *inserer, *modifier;
};

static sqlite3_stmt *preparer(sqlite3 *db, const char *sql)
{
	sqlite3_stmt *s = NULL;
	if (sqlite3_prepare_v2(db, sql, -1, &s, NULL) != SQLITE_OK)
		fprintf(stderr, "musique : balayage : %s\n", sqlite3_errmsg(db));
	return s;
}

static int preparer_tout(struct balayage *b)
{
	sqlite3 *d = b->db;
	b->connu = preparer(d, "SELECT id, taille, modifie_le FROM morceau WHERE chemin = ?");
	b->vu = preparer(d, "UPDATE morceau SET vu_le = ?, dossier_id = ? WHERE id = ?");
	b->artiste_lire = preparer(d, "SELECT id, nom FROM artiste WHERE tri = ?");
	b->artiste_nommer = preparer(d, "UPDATE artiste SET nom = ? WHERE id = ?");
	b->artiste_creer = preparer(d, "INSERT INTO artiste (nom, tri) VALUES (?, ?)");
	b->album_lire = preparer(d, "SELECT id FROM album WHERE tri = ? AND artiste_id = ?");
	b->album_creer = preparer(d, "INSERT INTO album (titre, tri, artiste_id, annee, pochette)"
				     " VALUES (?, ?, ?, ?, ?)");
	b->album_completer = preparer(d, "UPDATE album SET annee = coalesce(annee, ?1),"
					 " pochette = coalesce(pochette, ?2) WHERE id = ?3");
	/* Un album de même titre déjà porté par un morceau du même dossier (pas d'un sous-dossier). */
	b->album_du_dossier = preparer(d,
		"SELECT a.id, a.artiste_id FROM morceau m JOIN album a ON a.id = m.album_id"
		" WHERE a.tri = ?1 AND m.chemin >= ?2 AND m.chemin < ?3"
		" AND instr(substr(m.chemin, length(?2) + 1), '/') = 0 LIMIT 1");
	b->album_deplacer = preparer(d,
		"UPDATE morceau SET album_id = ?1 WHERE album_id = ?2 AND chemin >= ?3 AND chemin < ?4"
		" AND instr(substr(chemin, length(?3) + 1), '/') = 0");
	/* Les morceaux sans artiste du même dossier, rangés dans un album de même titre
	 * sous « Artiste inconnu », passent dans l'album ?1 (qui a un artiste explicite). */
	b->album_recueillir = preparer(d,
		"UPDATE morceau SET album_id = ?1 WHERE album_id IN (SELECT a.id FROM album a JOIN artiste r"
		" ON r.id = a.artiste_id WHERE a.tri = ?2 AND r.nom = ?3 AND a.id != ?1)"
		" AND chemin >= ?4 AND chemin < ?5 AND instr(substr(chemin, length(?4) + 1), '/') = 0");
	b->inserer = preparer(d,
		"INSERT INTO morceau (dossier_id, chemin, taille, modifie_le, vu_le, titre, tri,"
		" artiste_id, album_id, disque, piste, duree_ms, annee, genre, format, debit,"
		" frequence, canaux, ajoute_le)"
		" VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19)");
	b->modifier = preparer(d,
		"UPDATE morceau SET dossier_id = ?1, taille = ?3, modifie_le = ?4, vu_le = ?5,"
		" titre = ?6, tri = ?7, artiste_id = ?8, album_id = ?9, disque = ?10, piste = ?11,"
		" duree_ms = ?12, annee = ?13, genre = ?14, format = ?15, debit = ?16,"
		" frequence = ?17, canaux = ?18 WHERE chemin = ?2");
	return b->connu && b->vu && b->artiste_lire && b->artiste_nommer && b->artiste_creer && b->album_lire
	       && b->album_creer && b->album_completer && b->album_du_dossier && b->album_deplacer
	       && b->album_recueillir && b->inserer && b->modifier ? 0 : -1;
}

static void liberer_tout(struct balayage *b)
{
	sqlite3_stmt **s[] = { &b->connu, &b->vu, &b->artiste_lire, &b->artiste_nommer, &b->artiste_creer, &b->album_lire,
			       &b->album_creer, &b->album_completer, &b->album_du_dossier,
			       &b->album_deplacer, &b->album_recueillir, &b->inserer, &b->modifier };
	for (size_t i = 0; i < sizeof(s) / sizeof(s[0]); i++) {
		sqlite3_finalize(*s[i]);
		*s[i] = NULL;
	}
}

static void texte_ou_nul(sqlite3_stmt *s, int i, const char *t)
{
	if (t && *t)
		sqlite3_bind_text(s, i, t, -1, SQLITE_TRANSIENT);
	else
		sqlite3_bind_null(s, i);
}

static void entier_ou_nul(sqlite3_stmt *s, int i, int v)
{
	if (v > 0)
		sqlite3_bind_int(s, i, v);
	else
		sqlite3_bind_null(s, i);
}

/* Clé de tri jamais vide : un nom fait seulement de signes garde ces signes. */
static void cle(char *sortie, size_t n, const char *nom)
{
	if (!mu_cle_tri(sortie, n, nom))
		snprintf(sortie, n, "%s", nom && *nom ? nom : "?");
}

/*
 * Soin d'une écriture : « Édith Piaf » vaut mieux que « EDITH PIAF » ou « edith piaf ».
 * Deux écritures du même artiste partagent une ligne ; la plus soignée lui donne son nom.
 */
static int soin(const char *nom)
{
	bool majuscule = false, minuscule = false, accent = false;
	for (const unsigned char *p = (const unsigned char *)nom; *p; p++) {
		majuscule |= *p >= 'A' && *p <= 'Z';
		minuscule |= *p >= 'a' && *p <= 'z';
		accent |= *p >= 0x80;
	}
	return (majuscule && minuscule ? 2 : 0) + (accent ? 1 : 0);
}

static int64_t artiste(struct balayage *b, const char *nom)
{
	char tri[300];
	int64_t id = 0;
	bool mieux = false;
	cle(tri, sizeof(tri), nom);
	sqlite3_bind_text(b->artiste_lire, 1, tri, -1, SQLITE_TRANSIENT);
	if (sqlite3_step(b->artiste_lire) == SQLITE_ROW) {
		const char *connu = (const char *)sqlite3_column_text(b->artiste_lire, 1);
		id = sqlite3_column_int64(b->artiste_lire, 0);
		mieux = connu && soin(nom) > soin(connu);
	}
	sqlite3_reset(b->artiste_lire);
	if (id && mieux) {
		sqlite3_bind_text(b->artiste_nommer, 1, nom, -1, SQLITE_TRANSIENT);
		sqlite3_bind_int64(b->artiste_nommer, 2, id);
		sqlite3_step(b->artiste_nommer);
		sqlite3_reset(b->artiste_nommer);
	}
	if (id)
		return id;
	sqlite3_bind_text(b->artiste_creer, 1, nom, -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(b->artiste_creer, 2, tri, -1, SQLITE_TRANSIENT);
	if (sqlite3_step(b->artiste_creer) == SQLITE_DONE)
		id = sqlite3_last_insert_rowid(b->db);
	sqlite3_reset(b->artiste_creer);
	return id;
}

static int64_t album(struct balayage *b, const char *titre, const char *tri, int64_t artiste_id,
		     int annee, const char *pochette)
{
	int64_t id = 0;
	sqlite3_bind_text(b->album_lire, 1, tri, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int64(b->album_lire, 2, artiste_id);
	if (sqlite3_step(b->album_lire) == SQLITE_ROW)
		id = sqlite3_column_int64(b->album_lire, 0);
	sqlite3_reset(b->album_lire);
	if (id) {
		entier_ou_nul(b->album_completer, 1, annee);
		texte_ou_nul(b->album_completer, 2, pochette);
		sqlite3_bind_int64(b->album_completer, 3, id);
		sqlite3_step(b->album_completer);
		sqlite3_reset(b->album_completer);
		return id;
	}
	sqlite3_bind_text(b->album_creer, 1, titre, -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(b->album_creer, 2, tri, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int64(b->album_creer, 3, artiste_id);
	entier_ou_nul(b->album_creer, 4, annee);
	texte_ou_nul(b->album_creer, 5, pochette);
	if (sqlite3_step(b->album_creer) == SQLITE_DONE)
		id = sqlite3_last_insert_rowid(b->db);
	sqlite3_reset(b->album_creer);
	return id;
}

/*
 * L'album d'un morceau. Avec une étiquette « artiste de l'album », c'est simple.
 * Sans elle, l'album est celui de l'artiste du morceau, sauf si le même dossier
 * porte déjà un album de même titre sous un autre artiste : c'est alors une
 * compilation, rangée sous « Artistes divers », et les morceaux déjà vus y passent.
 * Un morceau sans artiste du tout ne fait pas une compilation : il rejoint l'album
 * de même titre du dossier ; et un album à l'artiste explicite reprend les
 * morceaux sans artiste du dossier lus avant lui (le résultat ne dépend pas de
 * l'ordre des fichiers). Trouvé par les médias d'essai, « Pièces détachées ».
 */
static int64_t album_du_morceau(struct balayage *b, const char *dossier, const struct mu_etiquettes *e,
				const char *titre_album, int64_t artiste_id, const char *pochette)
{
	char tri[300], bas[1100], haut[1100];
	cle(tri, sizeof(tri), titre_album);
	snprintf(bas, sizeof(bas), "%s/", dossier);
	snprintf(haut, sizeof(haut), "%s0", dossier);	/* '0' suit '/' : borne haute du préfixe */
	if (e->artiste_album[0]) {
		int64_t id = album(b, titre_album, tri, artiste(b, e->artiste_album), e->annee, pochette);
		sqlite3_bind_int64(b->album_recueillir, 1, id);
		sqlite3_bind_text(b->album_recueillir, 2, tri, -1, SQLITE_TRANSIENT);
		sqlite3_bind_text(b->album_recueillir, 3, MU_ARTISTE_INCONNU, -1, SQLITE_STATIC);
		sqlite3_bind_text(b->album_recueillir, 4, bas, -1, SQLITE_TRANSIENT);
		sqlite3_bind_text(b->album_recueillir, 5, haut, -1, SQLITE_TRANSIENT);
		sqlite3_step(b->album_recueillir);
		sqlite3_reset(b->album_recueillir);
		return id;
	}

	int64_t autre = 0, autre_artiste = 0;
	sqlite3_bind_text(b->album_du_dossier, 1, tri, -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(b->album_du_dossier, 2, bas, -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(b->album_du_dossier, 3, haut, -1, SQLITE_TRANSIENT);
	if (sqlite3_step(b->album_du_dossier) == SQLITE_ROW) {
		autre = sqlite3_column_int64(b->album_du_dossier, 0);
		autre_artiste = sqlite3_column_int64(b->album_du_dossier, 1);
	}
	sqlite3_reset(b->album_du_dossier);
	if (!autre || autre_artiste == artiste_id)
		return album(b, titre_album, tri, artiste_id, e->annee, pochette);
	if (!e->artiste[0])
		return autre;	/* sans artiste : il rejoint l'album du dossier, jamais une compilation */

	int64_t divers = artiste(b, MU_ARTISTES_DIVERS);
	int64_t compilation = album(b, titre_album, tri, divers, e->annee, pochette);
	if (autre != compilation) {
		sqlite3_bind_int64(b->album_deplacer, 1, compilation);
		sqlite3_bind_int64(b->album_deplacer, 2, autre);
		sqlite3_bind_text(b->album_deplacer, 3, bas, -1, SQLITE_TRANSIENT);
		sqlite3_bind_text(b->album_deplacer, 4, haut, -1, SQLITE_TRANSIENT);
		sqlite3_step(b->album_deplacer);
		sqlite3_reset(b->album_deplacer);
	}
	return compilation;
}

/* cover.jpg, folder.png, front.jpeg… du dossier, sans tenir compte de la casse. */
static bool est_image_de_dossier(const char *nom)
{
	static const char *const bases[] = { "cover", "folder", "front", "album", NULL };
	const char *e = mu_extension(nom);
	if (strcmp(e, "jpg") && strcmp(e, "jpeg") && strcmp(e, "png"))
		return false;
	size_t l = strlen(nom) - strlen(e) - 1;
	for (int i = 0; bases[i]; i++)
		if (strlen(bases[i]) == l && !strncasecmp(nom, bases[i], l))
			return true;
	return false;
}

static void lire_morceau(struct balayage *b, const char *dossier, const char *chemin,
			 const struct stat *st, bool existe, const char *image_dossier,
			 char *pochette_dossier, size_t taille_pochette)
{
	struct mu_etiquettes e;
	if (mu_etiquettes_lire(chemin, &e, true) < 0) {
		b->bilan->erreurs++;
		return;
	}
	char titre[256], titre_album[256], tri[300], pochette[40] = "";
	const char *nom = strrchr(chemin, '/') + 1;
	if (e.titre[0]) {
		snprintf(titre, sizeof(titre), "%s", e.titre);
	} else {	/* sans étiquette : le nom du fichier, sans son extension */
		snprintf(titre, sizeof(titre), "%s", nom);
		char *point = strrchr(titre, '.');
		if (point && point != titre)
			*point = 0;
	}
	if (e.album[0]) {
		snprintf(titre_album, sizeof(titre_album), "%s", e.album);
	} else {	/* sans étiquette : le nom du dossier */
		const char *d = strrchr(dossier, '/');
		snprintf(titre_album, sizeof(titre_album), "%s", d && d[1] ? d + 1 : dossier);
	}
	cle(tri, sizeof(tri), titre);

	/* Pochette : l'image incluse, sinon celle du dossier (réduite une fois par dossier). */
	if (e.image)
		mu_pochette_ecrire(e.image, e.taille_image, COTE_POCHETTE, pochette, sizeof(pochette));
	if (!pochette[0] && image_dossier) {
		if (!pochette_dossier[0]
		    && mu_pochette_depuis_fichier(image_dossier, COTE_POCHETTE, pochette_dossier, taille_pochette) < 0)
			snprintf(pochette_dossier, taille_pochette, "-");	/* illisible : ne pas réessayer */
		if (pochette_dossier[0] != '-')
			snprintf(pochette, sizeof(pochette), "%s", pochette_dossier);
	}

	int64_t artiste_id = artiste(b, e.artiste[0] ? e.artiste : MU_ARTISTE_INCONNU);
	int64_t album_id = album_du_morceau(b, dossier, &e, titre_album, artiste_id, pochette);
	sqlite3_stmt *s = existe ? b->modifier : b->inserer;
	sqlite3_bind_int64(s, 1, b->dossier_id);
	sqlite3_bind_text(s, 2, chemin, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int64(s, 3, st->st_size);
	sqlite3_bind_int64(s, 4, st->st_mtime);
	sqlite3_bind_int64(s, 5, b->passage);
	sqlite3_bind_text(s, 6, titre, -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(s, 7, tri, -1, SQLITE_TRANSIENT);
	sqlite3_bind_int64(s, 8, artiste_id);
	if (album_id)
		sqlite3_bind_int64(s, 9, album_id);
	else
		sqlite3_bind_null(s, 9);
	sqlite3_bind_int(s, 10, e.disque > 0 ? e.disque : 1);
	sqlite3_bind_int(s, 11, e.piste);
	sqlite3_bind_int64(s, 12, e.duree_ms);
	entier_ou_nul(s, 13, e.annee);
	texte_ou_nul(s, 14, e.genre);
	texte_ou_nul(s, 15, e.format);
	entier_ou_nul(s, 16, e.debit);
	entier_ou_nul(s, 17, e.frequence);
	entier_ou_nul(s, 18, e.canaux);
	if (!existe)
		sqlite3_bind_int64(s, 19, mu_maintenant());
	if (sqlite3_step(s) == SQLITE_DONE)
		b->bilan->lus++;
	else
		b->bilan->erreurs++;
	sqlite3_reset(s);
	mu_etiquettes_liberer(&e);
}

static int comparer_noms(const void *a, const void *b)
{
	return strcmp(*(const char *const *)a, *(const char *const *)b);
}

static void parcourir(struct balayage *b, const char *dossier, int profondeur)
{
	DIR *d = opendir(dossier);
	if (!d)
		return;
	char **noms = NULL, **sous = NULL, image[1100] = "", pochette_dossier[40] = "";
	size_t n = 0, ns = 0;
	struct dirent *de;
	while ((de = readdir(d))) {
		if (de->d_name[0] == '.')
			continue;	/* fichiers et dossiers cachés, « . » et « .. » */
		char chemin[1100];
		struct stat st;
		if (snprintf(chemin, sizeof(chemin), "%s/%s", dossier, de->d_name) >= (int)sizeof(chemin))
			continue;
		/* lstat pour les dossiers : un lien vers un dossier n'est pas suivi (pas de boucle) */
		if (lstat(chemin, &st))
			continue;
		if (S_ISDIR(st.st_mode)) {
			char **r = realloc(sous, (ns + 1) * sizeof(*sous));
			if (r) {
				sous = r;
				sous[ns++] = strdup(chemin);
			}
		} else if (mu_est_audio(de->d_name)) {
			char **r = realloc(noms, (n + 1) * sizeof(*noms));
			if (r) {
				noms = r;
				noms[n++] = strdup(chemin);
			}
		} else if (!image[0] && est_image_de_dossier(de->d_name)) {
			snprintf(image, sizeof(image), "%s", chemin);
		}
	}
	closedir(d);
	b->bilan->dossiers++;

	if (n) {
		/* Ordre des noms : le résultat ne dépend pas de l'ordre du système de fichiers. */
		qsort(noms, n, sizeof(*noms), comparer_noms);
		mu_sql(b->db, "BEGIN IMMEDIATE");
		for (size_t i = 0; i < n; i++) {
			struct stat st;
			if (!noms[i] || stat(noms[i], &st) || !S_ISREG(st.st_mode))
				continue;
			b->bilan->vus++;
			int64_t id = 0, taille = -1, modifie = -1;
			sqlite3_bind_text(b->connu, 1, noms[i], -1, SQLITE_TRANSIENT);
			if (sqlite3_step(b->connu) == SQLITE_ROW) {
				id = sqlite3_column_int64(b->connu, 0);
				taille = sqlite3_column_int64(b->connu, 1);
				modifie = sqlite3_column_int64(b->connu, 2);
			}
			sqlite3_reset(b->connu);
			if (id && taille == st.st_size && modifie == st.st_mtime) {
				sqlite3_bind_int64(b->vu, 1, b->passage);
				sqlite3_bind_int64(b->vu, 2, b->dossier_id);
				sqlite3_bind_int64(b->vu, 3, id);
				sqlite3_step(b->vu);
				sqlite3_reset(b->vu);
				b->bilan->inchanges++;
			} else {
				lire_morceau(b, dossier, noms[i], &st, id != 0, image[0] ? image : NULL,
					     pochette_dossier, sizeof(pochette_dossier));
			}
		}
		mu_sql(b->db, "COMMIT");
		if (b->progres) {
			char ligne[1300];
			snprintf(ligne, sizeof(ligne), "dossier vus=%d lus=%d %s", b->bilan->vus,
				 b->bilan->lus, dossier);
			b->progres(ligne);
		}
	}
	for (size_t i = 0; i < n; i++)
		free(noms[i]);
	free(noms);
	if (ns)
		qsort(sous, ns, sizeof(*sous), comparer_noms);
	for (size_t i = 0; i < ns; i++) {
		if (sous[i] && profondeur < PROFONDEUR_MAX)
			parcourir(b, sous[i], profondeur + 1);
		free(sous[i]);
	}
	free(sous);
}

const char *mu_dossier_musique(void)
{
	/* d : la ligne lue (1 024 octets) et le dossier personnel y tiennent ensemble */
	static char d[PATH_MAX + 1024];
	const char *maison = getenv("HOME"), *config = getenv("XDG_CONFIG_HOME");
	char fichier[PATH_MAX], ligne[1024];
	struct stat st;
	if (!maison)
		maison = "";
	if (config && config[0] == '/')
		snprintf(fichier, sizeof(fichier), "%s/user-dirs.dirs", config);
	else
		snprintf(fichier, sizeof(fichier), "%s/.config/user-dirs.dirs", maison);
	FILE *f = fopen(fichier, "r");
	d[0] = 0;
	while (f && fgets(ligne, sizeof(ligne), f)) {
		/* XDG_MUSIC_DIR="$HOME/Musique" */
		if (strncmp(ligne, "XDG_MUSIC_DIR=\"", 15))
			continue;
		char *v = ligne + 15, *fin = strchr(v, '"');
		if (!fin)
			continue;
		*fin = 0;
		if (!strncmp(v, "$HOME/", 6))
			snprintf(d, sizeof(d), "%s/%s", maison, v + 6);
		else if (v[0] == '/')
			snprintf(d, sizeof(d), "%s", v);
	}
	if (f)
		fclose(f);
	if (d[0] && !stat(d, &st) && S_ISDIR(st.st_mode))
		return d;
	snprintf(d, sizeof(d), "%s/Musique", maison);
	if (!stat(d, &st) && S_ISDIR(st.st_mode))
		return d;
	snprintf(d, sizeof(d), "%s/Music", maison);
	if (!stat(d, &st) && S_ISDIR(st.st_mode))
		return d;
	snprintf(d, sizeof(d), "%s/Musique", maison);	/* aucun n'existe : le nom français */
	return d;
}

static void ajouter_dossier(sqlite3 *db, const char *chemin)
{
	sqlite3_stmt *s = preparer(db, "INSERT OR IGNORE INTO dossier (chemin) VALUES (?)");
	if (!s)
		return;
	sqlite3_bind_text(s, 1, chemin, -1, SQLITE_TRANSIENT);
	sqlite3_step(s);
	sqlite3_finalize(s);
}

/*
 * Met la table `dossier` d'accord avec ce que veut l'utilisateur. Liste
 * explicite : elle fait loi, un dossier retiré emporte ses morceaux. Sinon :
 * le dossier Musique et les supports amovibles présents ; un support absent
 * garde sa ligne et ses morceaux (la carte SD reviendra).
 */
static void poser_dossiers(sqlite3 *db)
{
	char *liste = NULL;
	sqlite3_stmt *s = preparer(db, "SELECT valeur FROM reglage WHERE cle = 'dossiers'");
	if (s && sqlite3_step(s) == SQLITE_ROW && sqlite3_column_text(s, 0))
		liste = strdup((const char *)sqlite3_column_text(s, 0));
	sqlite3_finalize(s);

	if (liste && *liste) {
		mu_sql(db, "CREATE TEMP TABLE IF NOT EXISTS voulu (chemin TEXT PRIMARY KEY)");
		mu_sql(db, "DELETE FROM voulu");
		sqlite3_stmt *v = preparer(db, "INSERT OR IGNORE INTO voulu (chemin) VALUES (?)");
		char *garde = NULL;
		for (char *l = strtok_r(liste, "\n", &garde); l && v; l = strtok_r(NULL, "\n", &garde)) {
			size_t n = strlen(l);
			while (n > 1 && l[n - 1] == '/')
				l[--n] = 0;
			if (l[0] != '/')
				continue;
			sqlite3_bind_text(v, 1, l, -1, SQLITE_TRANSIENT);
			sqlite3_step(v);
			sqlite3_reset(v);
		}
		sqlite3_finalize(v);
		mu_sql(db, "DELETE FROM dossier WHERE chemin NOT IN (SELECT chemin FROM voulu)");
		mu_sql(db, "INSERT OR IGNORE INTO dossier (chemin) SELECT chemin FROM voulu");
	} else {
		ajouter_dossier(db, mu_dossier_musique());
		/* ~/Musique ET ~/Music quand les deux existent : le téléphone a ~/Music
		 * (relevé R7) ; des fichiers posés dans ~/Musique (médias d'essai) ne
		 * doivent pas le faire oublier. INSERT OR IGNORE : pas de doublon. */
		const char *maison = getenv("HOME");
		static const char *const perso[] = { "Musique", "Music", NULL };
		for (int i = 0; maison && maison[0] == '/' && perso[i]; i++) {
			char d[PATH_MAX];
			struct stat st;
			if (snprintf(d, sizeof(d), "%s/%s", maison, perso[i]) < (int)sizeof(d) && !stat(d, &st) &&
			    S_ISDIR(st.st_mode))
				ajouter_dossier(db, d);
		}
		/* Supports amovibles : point de montage d'udisks. Chemin à confirmer sur le téléphone (R7). */
		const char *moi = getenv("USER");
		static const char *const noms[] = { "Musique", "Music", NULL };
		for (int i = 0; moi && noms[i]; i++) {
			char motif[512];
			glob_t g;
			snprintf(motif, sizeof(motif), "/run/media/%s/*/%s", moi, noms[i]);
			if (!glob(motif, GLOB_ONLYDIR, NULL, &g)) {
				for (size_t j = 0; j < g.gl_pathc; j++)
					ajouter_dossier(db, g.gl_pathv[j]);
				globfree(&g);
			}
		}
	}
	free(liste);
}

/* Retire du cache les pochettes qu'aucun album ne cite plus. */
static void nettoyer_pochettes(sqlite3 *db)
{
	const char *dossier = mu_dossier_pochettes();
	if (!dossier)
		return;
	DIR *d = opendir(dossier);
	sqlite3_stmt *s = preparer(db, "SELECT 1 FROM album WHERE pochette = ? LIMIT 1");
	struct dirent *de;
	while (d && s && (de = readdir(d))) {
		if (de->d_name[0] == '.')
			continue;
		sqlite3_bind_text(s, 1, de->d_name, -1, SQLITE_TRANSIENT);
		bool citee = sqlite3_step(s) == SQLITE_ROW;
		sqlite3_reset(s);
		if (!citee) {
			char chemin[1100];
			snprintf(chemin, sizeof(chemin), "%s/%s", dossier, de->d_name);
			unlink(chemin);
		}
	}
	sqlite3_finalize(s);
	if (d)
		closedir(d);
}

int mu_balayer(sqlite3 *db, struct mu_bilan *bilan, void (*progres)(const char *))
{
	struct balayage b = { .db = db, .bilan = bilan, .progres = progres };
	memset(bilan, 0, sizeof(*bilan));
	poser_dossiers(db);
	if (preparer_tout(&b) < 0) {
		liberer_tout(&b);
		return -1;
	}

	/* Marque du passage : strictement plus grande que toutes les précédentes. */
	b.passage = mu_maintenant();
	sqlite3_stmt *s = preparer(db, "SELECT coalesce(max(vu_le), 0) + 1 FROM morceau");
	if (s && sqlite3_step(s) == SQLITE_ROW && sqlite3_column_int64(s, 0) > b.passage)
		b.passage = sqlite3_column_int64(s, 0);
	sqlite3_finalize(s);

	sqlite3_stmt *dossiers = preparer(db, "SELECT id, chemin FROM dossier ORDER BY id");
	sqlite3_stmt *retirer = preparer(db, "DELETE FROM morceau WHERE dossier_id = ? AND vu_le < ?");
	sqlite3_stmt *marquer = preparer(db, "UPDATE dossier SET balaye_le = ? WHERE id = ?");
	/* La liste est lue d'abord : on n'écrit pas pendant qu'on la parcourt. */
	struct { int64_t id; char *chemin; } *liste = NULL;
	size_t n = 0;
	while (dossiers && sqlite3_step(dossiers) == SQLITE_ROW) {
		void *r = realloc(liste, (n + 1) * sizeof(*liste));
		if (!r)
			break;
		liste = r;
		liste[n].id = sqlite3_column_int64(dossiers, 0);
		liste[n].chemin = strdup((const char *)sqlite3_column_text(dossiers, 1));
		n++;
	}
	sqlite3_finalize(dossiers);

	for (size_t i = 0; i < n; i++) {
		struct stat st;
		if (!liste[i].chemin || stat(liste[i].chemin, &st) || !S_ISDIR(st.st_mode)) {
			if (progres && liste[i].chemin) {
				char ligne[1300];
				snprintf(ligne, sizeof(ligne), "absent %s", liste[i].chemin);
				progres(ligne);
			}
			free(liste[i].chemin);
			continue;	/* support absent : ses morceaux restent en base */
		}
		b.dossier_id = liste[i].id;
		parcourir(&b, liste[i].chemin, 0);
		if (retirer && marquer) {
			sqlite3_bind_int64(retirer, 1, liste[i].id);
			sqlite3_bind_int64(retirer, 2, b.passage);
			if (sqlite3_step(retirer) == SQLITE_DONE)
				bilan->retires += sqlite3_changes(db);
			sqlite3_reset(retirer);
			sqlite3_bind_int64(marquer, 1, mu_maintenant());
			sqlite3_bind_int64(marquer, 2, liste[i].id);
			sqlite3_step(marquer);
			sqlite3_reset(marquer);
		}
		free(liste[i].chemin);
	}
	free(liste);
	sqlite3_finalize(retirer);
	sqlite3_finalize(marquer);
	liberer_tout(&b);

	/* Albums et artistes que plus aucun morceau ne porte. */
	mu_sql(db, "BEGIN IMMEDIATE");
	mu_sql(db, "DELETE FROM album WHERE id NOT IN (SELECT album_id FROM morceau WHERE album_id IS NOT NULL)");
	mu_sql(db, "DELETE FROM artiste WHERE id NOT IN (SELECT artiste_id FROM morceau)"
		   " AND id NOT IN (SELECT artiste_id FROM album)");
	char sql[160];
	snprintf(sql, sizeof(sql), "INSERT OR REPLACE INTO meta (cle, valeur) VALUES ('balaye_le', '%lld')",
		 (long long)mu_maintenant());
	mu_sql(db, sql);
	mu_sql(db, "COMMIT");
	nettoyer_pochettes(db);
	return 0;
}
