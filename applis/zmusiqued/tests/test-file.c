// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/zmusiqued/tests : la file d'attente (origines, ajout, retrait,
 * déplacement, aléatoire, enregistrement et relecture), sans moteur, sur une
 * base neuve du dossier personnel de test (outils/lancer-test.sh).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include "demon.h"

#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int echecs;

#define VRAI(condition) do { \
	if (!(condition)) { printf("ECHEC l.%d : %s\n", __LINE__, #condition); echecs++; } \
} while (0)

/* L'ordre de lecture est-il une permutation des rangs ? */
static bool permutation(void)
{
	char vu[64] = { 0 };
	for (int i = 0; i < file.n; i++) {
		if (file.ordre[i] < 0 || file.ordre[i] >= file.n || vu[file.ordre[i]])
			return false;
		vu[file.ordre[i]] = 1;
	}
	return true;
}

/* Les identifiants de la file, dans l'ordre choisi : « 1,2,3 ». */
static const char *contenu(void)
{
	static char s[400];
	size_t o = 0;
	s[0] = 0;
	for (int i = 0; i < file.n; i++)
		o += (size_t)snprintf(s + o, sizeof(s) - o, "%s%lld", i ? "," : "", (long long)file.e[i].morceau_id);
	return s;
}

static void jouer(sqlite3 *db, const char *origine, int rang)
{
	struct entree *e;
	int n = file_origine(db, origine, &e);
	file_remplacer(e, n > 0 ? n : 0, rang, origine);
}

int main(void)
{
	char chemin[PATH_MAX], c[PATH_MAX + 8];
	sqlite3 *db = NULL;
	/* une base neuve à chaque passage : le dossier personnel de test reste d'une fois à l'autre */
	if (!zc_chemin_donnees(chemin, sizeof(chemin), MU_APPLI, "musique.db"))
		return 2;
	for (int i = 0; i < 3; i++) {
		snprintf(c, sizeof(c), "%s%s", chemin, i == 0 ? "" : i == 1 ? "-wal" : "-shm");
		remove(c);
	}
	VRAI(zc_base_ouvrir(&mu_base, &db) == ZC_BASE_OK);
	if (!db)
		return 1;
	int64_t version = 0, id = 0;
	VRAI(zc_base_entier(db, "PRAGMA user_version", &version) == SQLITE_OK && version == MU_SCHEMA);
	VRAI(zc_base_entier(db, "PRAGMA application_id", &id) == SQLITE_OK && id == mu_base.application_id);
	/* Deux albums de l'artiste 1 (1996 puis 2001), un de l'artiste 2. */
	VRAI(mu_sql(db,
		"INSERT INTO dossier (id, chemin) VALUES (1, '/m');"
		"INSERT INTO artiste (id, nom, tri) VALUES (1, 'A', 'a'), (2, 'B', 'b');"
		"INSERT INTO album (id, titre, tri, artiste_id, annee) VALUES"
		" (1, 'Un', 'un', 1, 2001), (2, 'Deux', 'deux', 1, 1996), (3, 'Trois', 'trois', 2, 2010);"
		"INSERT INTO morceau (id, dossier_id, chemin, taille, modifie_le, vu_le, titre, tri, artiste_id,"
		" album_id, disque, piste, ajoute_le) VALUES"
		" (1, 1, '/m/1', 1, 1, 1, 'c', 'c', 1, 1, 1, 2, 10),"
		" (2, 1, '/m/2', 1, 1, 1, 'a', 'a', 1, 1, 1, 1, 20),"
		" (3, 1, '/m/3', 1, 1, 1, 'e', 'e', 1, 1, 2, 1, 30),"
		" (4, 1, '/m/4', 1, 1, 1, 'b', 'b', 1, 2, 1, 1, 40),"
		" (5, 1, '/m/5', 1, 1, 1, 'd', 'd', 2, 3, 1, 1, 50),"
		" (6, 1, '/m/6', 1, 1, 1, 'f', 'f', 2, 3, 1, 2, 60);"
		"INSERT INTO liste (id, nom, cree_le, modifie_le) VALUES (1, 'L', 1, 1);"
		"INSERT INTO liste_morceau (liste_id, rang, chemin) VALUES"
		" (1, 0, '/m/6'), (1, 1, '/m/disparu'), (1, 2, '/m/1');"
		"INSERT INTO favori (chemin, ajoute_le) VALUES ('/m/3', 5), ('/m/5', 9);") == SQLITE_OK);

	/* Origines */
	jouer(db, "album:1", 0);
	VRAI(!strcmp(contenu(), "2,1,3"));		/* disque, puis piste */
	jouer(db, "artiste:1", 0);
	VRAI(!strcmp(contenu(), "4,2,1,3"));		/* albums par année : 1996 avant 2001 */
	jouer(db, "tout", 0);
	VRAI(!strcmp(contenu(), "2,4,1,5,3,6"));	/* par clé de tri : a b c d e f */
	jouer(db, "liste:1", 0);
	VRAI(!strcmp(contenu(), "6,1"));		/* le morceau disparu est sauté */
	jouer(db, "favoris", 0);
	VRAI(!strcmp(contenu(), "5,3"));		/* le plus récent d'abord */
	jouer(db, "morceaux:3,1,99,2", 1);
	VRAI(!strcmp(contenu(), "3,1,2") && file_rang() == 1);
	struct entree *e;
	VRAI(file_origine(db, "n'importe quoi", &e) < 0);
	VRAI(file_origine(db, "album:999", &e) == 0);

	/* Suivant, précédent */
	jouer(db, "tout", 0);
	VRAI(file.courant == 0 && file_precedente(false) == 0 && file_precedente(true) == 5);
	file.courant = 5;
	VRAI(file_suivante(false, false) == -1 && file_suivante(false, true) == 0 && file_suivante(true, false) == 0);

	/* Ajouts, sans aléatoire */
	jouer(db, "album:1", 1);			/* 2,[1],3 */
	VRAI(file_origine(db, "album:3", &e) == 2);
	file_ajouter(e, 2, true);			/* 2,[1],5,6,3 */
	VRAI(!strcmp(contenu(), "2,1,5,6,3") && file_rang() == 1 && permutation());
	VRAI(file_origine(db, "album:2", &e) == 1);
	file_ajouter(e, 1, false);			/* à la fin */
	VRAI(!strcmp(contenu(), "2,1,5,6,3,4") && file_rang() == 1);

	/* Retraits */
	VRAI(file_retirer(0) == 0 && !strcmp(contenu(), "1,5,6,3,4") && file_rang() == 0);
	VRAI(file_retirer(3) == 0 && !strcmp(contenu(), "1,5,6,4") && file_rang() == 0);
	VRAI(file_retirer(0) == 1 && !strcmp(contenu(), "5,6,4") && file_rang() == 0);	/* le suivant prend la place */
	VRAI(file_retirer(7) == -1);
	file.courant = 2;
	VRAI(file_retirer(2) == 1 && file_rang() == 0);	/* le dernier retiré : retour au premier */

	/* Déplacements */
	jouer(db, "tout", 2);				/* 2,4,[1],5,3,6 */
	VRAI(file_deplacer(2, 0) == 0 && !strcmp(contenu(), "1,2,4,5,3,6") && file_rang() == 0);
	VRAI(file_deplacer(0, 5) == 0 && !strcmp(contenu(), "2,4,5,3,6,1") && file_rang() == 5);
	VRAI(file_deplacer(1, 3) == 0 && !strcmp(contenu(), "2,5,3,4,6,1") && file_rang() == 5);
	VRAI(file_deplacer(0, 9) == -1);

	/* Aléatoire : le courant en tête de l'ordre de lecture, une permutation, le contenu intact */
	jouer(db, "tout", 3);
	int64_t courant = file_courante()->morceau_id;
	file_aleatoire(true);
	VRAI(permutation() && file.courant == 0 && file_courante()->morceau_id == courant);
	VRAI(!strcmp(contenu(), "2,4,1,5,3,6"));
	VRAI(file_origine(db, "album:1", &e) == 3);
	file_ajouter(e, 3, true);			/* « ensuite » : joués juste après, dans l'ordre */
	VRAI(permutation() && file.n == 9 && file_courante()->morceau_id == courant);
	VRAI(file.e[file.ordre[1]].morceau_id == 2 && file.e[file.ordre[2]].morceau_id == 1
	     && file.e[file.ordre[3]].morceau_id == 3);
	VRAI(file_origine(db, "album:3", &e) == 2);
	file_ajouter(e, 2, false);
	VRAI(permutation() && file.n == 11 && file_courante()->morceau_id == courant);
	VRAI(file_deplacer(0, 10) == 0 && permutation() && file_courante()->morceau_id == courant);
	VRAI(file_retirer(file_rang()) == 1 && permutation() && file.n == 10);

	/* Enregistrement et relecture, ordre aléatoire compris */
	int ordre[64], n = file.n, rang = file_rang();
	char avant[400];
	snprintf(avant, sizeof(avant), "%s", contenu());
	memcpy(ordre, file.ordre, (size_t)n * sizeof(int));
	VRAI(file_ecrire(db) == 0);
	file_vider();
	VRAI(file.n == 0 && file_rang() == -1 && file_courante() == NULL);
	VRAI(file_lire(db, rang, true) == n);
	VRAI(!strcmp(contenu(), avant) && file_rang() == rang && permutation());
	VRAI(!memcmp(ordre, file.ordre, (size_t)n * sizeof(int)));
	file_aleatoire(false);
	VRAI(file_rang() == rang && file.courant == rang);

	/* Un fichier hors bibliothèque garde son chemin et un titre */
	VRAI(file_chemin(db, "/ailleurs/Un morceau.flac", &e) == 1 && e[0].morceau_id == 0
	     && !strcmp(e[0].titre, "Un morceau"));
	file_remplacer(e, 1, 0, "fichier");
	VRAI(file_ecrire(db) == 0 && file_lire(db, 0, false) == 1 && !strcmp(file.e[0].titre, "Un morceau"));
	VRAI(file_chemin(db, "/m/4", &e) == 1 && e[0].morceau_id == 4 && !e[0].titre);
	file_liberer_entrees(e, 1);
	VRAI(file_chemin(db, "relatif.mp3", &e) < 0);

	file_vider();
	zc_base_fermer(db);
	printf("%s test-file (%d KO)\n", echecs ? "ECHEC" : "REUSSI", echecs);
	return echecs != 0;
}
