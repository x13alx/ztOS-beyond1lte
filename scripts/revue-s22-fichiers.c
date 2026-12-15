// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Revue croisée du shell 22 par le shell 24 (vague 2) : les opérations, la
 * corbeille et la suppression de l'appli Fichiers, jouées dans un dossier
 * personnel temporaire. Les fichiers du shell 22 (applis/fichiers/zf-*.c) et la
 * corbeille commune (applis/commun/zc-corbeille.c) sont compilés tels quels,
 * sans être touchés.
 * « KO » : un défaut de la revue est encore là ; « DEFAUT » : un défaut connu,
 * transmis à son propriétaire, sans perte de données.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Revu le même jour : les défauts 1 à 4 et 6 sont corrigés par le shell 22,
 * les cas de corbeille passent par la pièce commune (une seule corbeille).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "zf-chemin.h"
#include "zf-ops.h"
#include "zc-corbeille.h"

static int ok, defauts, ko;
static char maison[2048];

static void verifie(bool vrai, const char *quoi)
{
	printf("%s %s\n", vrai ? "OK    " : "KO    ", quoi);
	if (vrai)
		ok++;
	else
		ko++;
}

/* Un défaut connu et transmis, sans perte : vrai = le défaut est là. */
static void defaut(bool present, const char *quoi)
{
	printf("%s %s\n", present ? "DEFAUT" : "OK    ", quoi);
	if (present)
		defauts++;
	else
		ok++;
}

static void ecrit(const char *chemin, const char *texte)
{
	FILE *f = fopen(chemin, "w");
	if (f) {
		fputs(texte, f);
		fclose(f);
	}
}

static bool existe(const char *chemin)
{
	struct stat st;
	return lstat(chemin, &st) == 0;
}

static void chemin(char *s, const char *suite)
{
	snprintf(s, PATH_MAX, "%.2000s/%.2000s", maison, suite);
}

/* Lance une opération et attend sa fin ; rend le bilan. */
static struct zf_bilan attend(struct zf_ops *o, enum zf_op op, const char *src, const char *arrivee, bool annuler)
{
	struct zf_avance a;
	const char *s[1] = { src };
	zf_ops_etat(o, &a);
	unsigned avant = a.finies;
	zf_ops_lance(o, op, s, 1, arrivee);
	for (int i = 0; i < 5000; i++) {
		zf_ops_etat(o, &a);
		if (annuler && a.active && a.pour_cent > 0) {
			zf_ops_annule(o);
			annuler = false;
		}
		if (a.finies > avant)
			break;
		usleep(1000);
	}
	return a.dernier;
}

int main(int argc, char **argv)
{
	char a[PATH_MAX], b[PATH_MAX], c[PATH_MAX];
	if (argc < 2)
		return 2;
	snprintf(maison, sizeof(maison), "%.2000s/maison", argv[1]);
	mkdir(maison, 0700);
	setenv("HOME", maison, 1);
	unsetenv("XDG_CONFIG_HOME");
	unsetenv("XDG_DATA_HOME");
	chemin(a, "Documents");
	mkdir(a, 0755);
	chemin(a, "Documents/important.txt");
	ecrit(a, "à garder\n");
	struct zf_ops *o = zf_ops_cree();

	/* 1. Protection du dossier personnel et des dossiers XDG, à travers un lien (défauts 1 et 4) */
	chemin(a, "Documents");
	verifie(zf_protege(a), "Documents est protégé (chemin direct)");
	chemin(a, "raccourci");
	symlink(maison, a);
	chemin(a, "raccourci/Documents");
	verifie(zf_protege(a), "défaut 1 : Documents ouvert à travers un lien (raccourci/Documents) est protégé");
	char racine_lien[PATH_MAX], par_racine[PATH_MAX];
	chemin(racine_lien, "racine");
	symlink("/", racine_lien);
	snprintf(par_racine, sizeof(par_racine), "%.2000s%.2000s", racine_lien, maison);
	verifie(zf_protege(par_racine), "défaut 1 : le dossier personnel ouvert à travers un lien vers / est protégé");
	chemin(a, "x");
	mkdir(a, 0755);
	chemin(a, "x/../Documents");
	verifie(zf_protege(a), "défaut 4 : un chemin avec « .. » vers Documents est protégé");
	chemin(a, "raccourci/Documents");
	struct zf_bilan bi = attend(o, ZF_OP_SUPPRIME, a, NULL, false);
	chemin(b, "Documents/important.txt");
	verifie(bi.faits == 0 && existe(b), "défaut 1 : supprimer raccourci/Documents est refusé, le vrai Documents reste");
	chemin(a, "raccourci");
	bi = attend(o, ZF_OP_SUPPRIME, a, NULL, false);
	verifie(bi.faits == 1 && !existe(a) && existe(b), "supprimer le lien raccourci retire le lien seul");

	/* 2. Suppression : jamais hors du dossier visé */
	chemin(a, "boite");
	mkdir(a, 0755);
	chemin(b, "dehors.txt");
	ecrit(b, "dehors\n");
	chemin(c, "boite/lien-dehors");
	symlink(b, c);
	chemin(c, "boite/lien-vers-maison");
	symlink(maison, c);
	bi = attend(o, ZF_OP_SUPPRIME, a, NULL, false);
	verifie(bi.faits == 1 && !existe(a) && existe(b), "supprimer un dossier qui contient des liens : les cibles restent");
	bi = attend(o, ZF_OP_SUPPRIME, "/", NULL, false);
	verifie(bi.faits == 0 && bi.erreurs == 1, "supprimer « / » : refusé");
	bi = attend(o, ZF_OP_SUPPRIME, maison, NULL, false);
	verifie(bi.faits == 0 && existe(maison), "supprimer le dossier personnel : refusé");

	/* 3. Noms hostiles dans la corbeille commune : saut de ligne avec une fausse clé, %, tiret, octets non UTF-8 */
	static const char *const noms[] = { "a\nPath=%2Fetc%2Fpasswd\nDeletionDate=x", "100%25 vrai", "-rf", "\xff\xfe\x80", NULL };
	for (int i = 0; noms[i]; i++) {
		char nom_donne[256], q[160];
		chemin(a, noms[i]);
		ecrit(a, "x\n");
		enum zc_corbeille_code e = zc_corbeille_jeter(a, nom_donne);
		enum zc_corbeille_code r = e ? e : zc_corbeille_restaurer(nom_donne);
		snprintf(q, sizeof(q), "corbeille commune, nom hostile n° %d : jeté puis remis à sa place exacte", i + 1);
		verifie(e == ZC_CORBEILLE_OK && r == ZC_CORBEILLE_OK && existe(a), q);
		unlink(a);
	}
	char long_nom[256];
	memset(long_nom, 'n', 255);
	long_nom[255] = 0;
	chemin(a, long_nom);
	ecrit(a, "x\n");
	char nom_donne[256];
	enum zc_corbeille_code e = zc_corbeille_jeter(a, nom_donne);
	if (e == ZC_CORBEILLE_OK) {
		verifie(!existe(a) && zc_corbeille_restaurer(nom_donne) == ZC_CORBEILLE_OK && existe(a),
			"défaut 5 : un nom de 255 octets va à la corbeille et en revient");
	} else {
		defaut(existe(a), "défaut 5 : un nom de 255 octets ne peut pas aller à la corbeille (refus franc, rien de perdu ; demande 7 du shell 22 au shell 3)");
	}
	unlink(a);
	verifie(zc_corbeille_jeter(a, nom_donne) == ZC_CORBEILLE_ABSENT, "corbeille : jeter un fichier absent est refusé");

	/* 4. Copie annulée : rien de tronqué sous le bon nom, la source intacte */
	chemin(a, "gros.bin");
	FILE *f = fopen(a, "w");
	static char bloc[1 << 20];
	for (int i = 0; f && i < 64; i++)
		fwrite(bloc, 1, sizeof(bloc), f);
	if (f)
		fclose(f);
	chemin(b, "arrivee");
	mkdir(b, 0755);
	bi = attend(o, ZF_OP_COPIE, a, b, true);
	chemin(c, "arrivee/gros.bin");
	struct stat st;
	verifie(bi.annulee && !existe(c), "copie annulée : aucun fichier tronqué sous le nom d'arrivée");
	verifie(stat(a, &st) == 0 && st.st_size == 64 << 20, "copie annulée : la source est intacte");

	/* 5. Remplacer un fichier par un lien (défaut 3) : la cible ne disparaît pas sans remplaçant */
	chemin(a, "source-lien");
	symlink("quelque-part", a);
	chemin(b, "arrivee2");
	mkdir(b, 0755);
	chemin(c, "arrivee2/source-lien");
	ecrit(c, "fichier à remplacer\n");
	/* (le conflit demande une réponse : « remplacer » pour la suite) */
	const char *s1[1] = { a };
	struct zf_avance av;
	zf_ops_etat(o, &av);
	unsigned avant = av.finies;
	zf_ops_lance(o, ZF_OP_COPIE, s1, 1, b);
	for (int i = 0; i < 5000; i++) {
		zf_ops_etat(o, &av);
		if (av.conflit)
			zf_ops_repond(o, ZF_C_REMPLACE, true);
		if (av.finies > avant)
			break;
		usleep(1000);
	}
	verifie(lstat(c, &st) == 0 && S_ISLNK(st.st_mode), "défaut 3 : remplacer un fichier par un lien pose le lien à sa place");

	/* 6. Déplacer un dossier dans son sous-dossier, même à travers un lien */
	chemin(a, "d");
	mkdir(a, 0755);
	chemin(b, "d/sous");
	mkdir(b, 0755);
	bi = attend(o, ZF_OP_DEPLACE, a, b, false);
	verifie(bi.faits == 0 && existe(b), "déplacer un dossier dans son sous-dossier : refusé");
	chemin(c, "lien-vers-d");
	symlink(a, c);
	chemin(c, "lien-vers-d/sous");
	bi = attend(o, ZF_OP_DEPLACE, a, c, false);
	verifie(bi.faits == 0 && existe(b), "… à travers un lien : refusé aussi");

	zf_ops_detruit(o);
	printf("== %d OK, %d KO, %d DEFAUT\n", ok, ko, defauts);
	return ko != 0;
}
