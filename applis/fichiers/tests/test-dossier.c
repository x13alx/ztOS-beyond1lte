// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : le texte (pliage, ordre naturel, extension) et le modèle
// de dossier (lecture, états, tri, cachés, fil de lecture, inotify), sur de
// faux arbres. Sans écran, sans le cœur.
#include "essai.h"
#include "../zf-dossier.h"
#include "../zf-texte.h"
#include "zc-util.h"

#include <poll.h>
#include <time.h>
#include <utime.h>

static void texte(void) {
	/* Pliage et ordre naturel : la pièce commune du shell 6 (zc-util), la
	 * seule de ztOS ; Fichiers n'a plus les siens. Ce que Fichiers en
	 * attend : */
	char t[64];
	zc_plier(t, sizeof(t), "Résumé ÉTÉ Çà Œuvre Ñandú");
	VRAI(strstr(t, "resume ete ca") == t);
	VRAI(zc_comparer_noms("photo2.jpg", "photo10.jpg") < 0);
	VRAI(zc_comparer_noms("photo10.jpg", "photo2.jpg") > 0);
	VRAI(zc_comparer_noms("a", "B") < 0);
	VRAI(zc_comparer_noms("Été", "eta") > 0);
	VRAI(zc_comparer_noms("été", "Etf") < 0);
	VRAI(zc_comparer_noms("x007", "x7") != 0);	/* même valeur : un ordre quand même */
	VRAI(zc_comparer_noms("abc", "abc") == 0);
	VRAI(zc_comparer_noms("abc", "abcd") < 0);

	EGAL_TEXTE(zf_extension("a.tar.gz"), "gz");
	EGAL_TEXTE(zf_extension(".bashrc"), "");
	EGAL_TEXTE(zf_extension("sans"), "");
	EGAL_TEXTE(zf_extension("point."), "");
	EGAL_ENTIER(zf_longueur_sans_extension("photo.jpg"), 5);
	EGAL_ENTIER(zf_longueur_sans_extension(".bashrc"), 7);
	EGAL_ENTIER(zf_longueur_sans_extension("sans"), 4);
}

static const char *nom(const struct zf_dossier *d, int rang) {
	const struct zf_entree *e = zf_dossier_ligne(d, rang);
	return e ? zf_dossier_nom(d, e) : "(rien)";
}

static void date(const char *relatif, time_t quand) {
	struct utimbuf u = { quand, quand };
	utime(sous(relatif), &u);
}

static void lecture_et_tri(void) {
	fais_dossier("a");
	fais_dossier("a/Zoo");
	fais_dossier("a/alpha");
	fais_fichier("a/photo10.jpg", "dix dix dix");
	fais_fichier("a/photo2.jpg", "deux");
	fais_fichier("a/Notes.txt", "n");
	fais_fichier("a/.cache", "c");
	fais_fichier("a/archive.ZIP", "zzzzzzzzzzzzzzzzzzzz");
	if (symlink("Zoo", sous("a/lien-dossier")) < 0) perror("symlink");
	if (symlink("nulle-part", sous("a/lien-mort")) < 0) perror("symlink");
	date("a/photo2.jpg", 1000);
	date("a/photo10.jpg", 3000);
	date("a/Notes.txt", 2000);
	date("a/archive.ZIP", 4000);

	struct zf_dossier d;
	zf_dossier_init(&d);
	EGAL_ENTIER(zf_dossier_lis(&d, sous("a")), ZF_PRET);
	/* 9 entrées, dont une cachée */
	EGAL_ENTIER(d.tout.n, 9);
	EGAL_ENTIER(d.n_montrees, 8);
	/* nom, dossiers d'abord (le lien vers un dossier en est un) */
	EGAL_TEXTE(nom(&d, 0), "alpha");
	EGAL_TEXTE(nom(&d, 1), "lien-dossier");
	EGAL_TEXTE(nom(&d, 2), "Zoo");
	EGAL_TEXTE(nom(&d, 3), "archive.ZIP");
	EGAL_TEXTE(nom(&d, 4), "lien-mort");
	EGAL_TEXTE(nom(&d, 5), "Notes.txt");
	EGAL_TEXTE(nom(&d, 6), "photo2.jpg");
	EGAL_TEXTE(nom(&d, 7), "photo10.jpg");
	const struct zf_entree *e = zf_dossier_ligne(&d, 1);
	VRAI(e->genre == ZF_DOSSIER && (e->drapeaux & ZF_D_LIEN));
	e = zf_dossier_ligne(&d, 4);
	VRAI(e->genre == ZF_FICHIER && (e->drapeaux & ZF_D_LIEN_MORT));
	e = zf_dossier_ligne(&d, 6);
	EGAL_ENTIER(e->taille, 4);
	EGAL_ENTIER(e->modifie, 1000);
	EGAL_ENTIER(zf_dossier_rang(&d, "Notes.txt"), 5);
	EGAL_ENTIER(zf_dossier_rang(&d, ".cache"), -1);
	char chemin[1024];
	VRAI(zf_dossier_chemin(&d, e, chemin, sizeof(chemin)));
	EGAL_TEXTE(chemin, sous("a/photo2.jpg"));
	VRAI(!zf_dossier_chemin(&d, e, chemin, 8));

	/* cachés */
	d.montre_caches = true;
	zf_dossier_trie(&d);
	EGAL_ENTIER(d.n_montrees, 9);
	EGAL_TEXTE(nom(&d, 3), ".cache");
	VRAI(zf_dossier_ligne(&d, 3)->drapeaux & ZF_D_CACHE);
	d.montre_caches = false;

	/* date décroissante : les dossiers restent devant */
	d.tri = ZF_TRI_DATE;
	d.decroissant = true;
	zf_dossier_trie(&d);
	VRAI(zf_dossier_ligne(&d, 0)->genre == ZF_DOSSIER);
	VRAI(zf_dossier_ligne(&d, 2)->genre == ZF_DOSSIER);
	/* lien-mort a la date du lien lui-même (maintenant) : en tête des fichiers */
	EGAL_TEXTE(nom(&d, 3), "lien-mort");
	EGAL_TEXTE(nom(&d, 4), "archive.ZIP");
	EGAL_TEXTE(nom(&d, 5), "photo10.jpg");
	EGAL_TEXTE(nom(&d, 6), "Notes.txt");
	EGAL_TEXTE(nom(&d, 7), "photo2.jpg");

	/* taille croissante */
	d.tri = ZF_TRI_TAILLE;
	d.decroissant = false;
	zf_dossier_trie(&d);
	EGAL_TEXTE(nom(&d, 7), "archive.ZIP");
	EGAL_TEXTE(nom(&d, 6), "photo10.jpg");

	/* type : sans extension d'abord, puis jpg, txt, zip (sans casse) */
	d.tri = ZF_TRI_TYPE;
	zf_dossier_trie(&d);
	EGAL_TEXTE(nom(&d, 3), "lien-mort");
	EGAL_TEXTE(nom(&d, 4), "photo2.jpg");
	EGAL_TEXTE(nom(&d, 5), "photo10.jpg");
	EGAL_TEXTE(nom(&d, 6), "Notes.txt");
	EGAL_TEXTE(nom(&d, 7), "archive.ZIP");

	/* sans « dossiers d'abord » */
	d.tri = ZF_TRI_NOM;
	d.dossiers_dabord = false;
	zf_dossier_trie(&d);
	EGAL_TEXTE(nom(&d, 0), "alpha");
	EGAL_TEXTE(nom(&d, 1), "archive.ZIP");
	EGAL_TEXTE(nom(&d, 7), "Zoo");
	d.dossiers_dabord = true;
	zf_dossier_trie(&d);

	/* nombre d'éléments d'un sous-dossier, à la demande */
	fais_fichier("a/Zoo/un", "1");
	fais_fichier("a/Zoo/.deux", "2");
	EGAL_ENTIER(zf_dossier_ligne(&d, 2)->n_elements, -1);
	EGAL_ENTIER(zf_dossier_compte(&d, 2), 1);
	EGAL_ENTIER(zf_dossier_ligne(&d, 2)->n_elements, 1);
	EGAL_ENTIER(zf_dossier_compte(&d, 6), -1);	/* un fichier */
	EGAL_ENTIER(zf_compte_elements(sous("a/Zoo"), true), 2);
	EGAL_ENTIER(zf_compte_elements(sous("a/rien"), true), -1);

	/* date du dossier */
	VRAI(!zf_dossier_a_change(&d));
	date("a", 5000);
	VRAI(zf_dossier_a_change(&d));

	/* états */
	fais_dossier("vide");
	EGAL_ENTIER(zf_dossier_lis(&d, sous("vide")), ZF_VIDE);
	fais_fichier("vide/.seul", "");
	EGAL_ENTIER(zf_dossier_lis(&d, sous("vide")), ZF_VIDE);	/* rien à montrer */
	EGAL_ENTIER(d.tout.n, 1);
	EGAL_ENTIER(zf_dossier_lis(&d, sous("absent")), ZF_ABSENT);
	EGAL_ENTIER(zf_dossier_lis(&d, sous("a/Notes.txt")), ZF_ABSENT);
	if (geteuid() != 0) {
		fais_dossier("ferme");
		chmod(sous("ferme"), 0);
		EGAL_ENTIER(zf_dossier_lis(&d, sous("ferme")), ZF_ILLISIBLE);
		chmod(sous("ferme"), 0700);
	}
	zf_dossier_libere(&d);
}

/* Attend que le chargeur ait fini (ou 5 s). Rend le nombre de récoltes. */
static int attend_fin(struct zf_chargeur *c, struct zf_dossier *d) {
	int recoltes = 0;
	for (int tours = 0; tours < 500 && d->etat == ZF_CHARGEMENT; tours++) {
		struct pollfd p = { zf_chargeur_fd(c), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0 && zf_chargeur_recolte(c, d)) recoltes++;
	}
	return recoltes;
}

static void fil_de_lecture(void) {
	fais_dossier("gros");
	char rel[64];
	for (int i = 0; i < 3000; i++) {
		snprintf(rel, sizeof(rel), "gros/f%04d.txt", i);
		fais_fichier(rel, "x");
	}
	fais_dossier("petit");
	fais_fichier("petit/seul.txt", "x");

	struct zf_chargeur *c = zf_chargeur_cree();
	VRAI(c != NULL);
	if (!c) return;
	struct zf_dossier d;
	zf_dossier_init(&d);

	zf_chargeur_demande(c, &d, sous("gros"));
	EGAL_ENTIER(d.etat, ZF_CHARGEMENT);
	EGAL_ENTIER(d.n_montrees, 0);
	VRAI(attend_fin(c, &d) >= 1);
	EGAL_ENTIER(zf_dossier_etat(&d), ZF_PRET);
	EGAL_ENTIER(d.n_montrees, 3000);
	EGAL_TEXTE(nom(&d, 0), "f0000.txt");
	EGAL_TEXTE(nom(&d, 2999), "f2999.txt");
	VRAI(!zf_dossier_a_change(&d));

	/* une demande annule la précédente : seuls les lots de la dernière comptent */
	zf_chargeur_demande(c, &d, sous("gros"));
	zf_chargeur_demande(c, &d, sous("petit"));
	attend_fin(c, &d);
	EGAL_ENTIER(zf_dossier_etat(&d), ZF_PRET);
	EGAL_ENTIER(d.n_montrees, 1);
	EGAL_TEXTE(nom(&d, 0), "seul.txt");
	EGAL_TEXTE(d.chemin, sous("petit"));

	/* erreurs par le fil */
	zf_chargeur_demande(c, &d, sous("absent"));
	attend_fin(c, &d);
	EGAL_ENTIER(zf_dossier_etat(&d), ZF_ABSENT);
	fais_dossier("vide2");
	zf_chargeur_demande(c, &d, sous("vide2"));
	attend_fin(c, &d);
	EGAL_ENTIER(zf_dossier_etat(&d), ZF_VIDE);

	/* au repos, le descripteur ne dit rien */
	struct pollfd p = { zf_chargeur_fd(c), POLLIN, 0 };
	EGAL_ENTIER(poll(&p, 1, 50), 0);

	/* destruction pendant une lecture */
	zf_chargeur_demande(c, &d, sous("gros"));
	zf_chargeur_detruit(c);
	zf_dossier_libere(&d);
}

/* Attend un événement inotify (1 s au plus) et le traite. */
static enum zf_veille_effet veille_tour(struct zf_veille *v, struct zf_dossier *d) {
	struct pollfd p = { v->fd, POLLIN, 0 };
	if (poll(&p, 1, 1000) <= 0) return ZF_V_RIEN;
	/* laisse la rafale arriver en entier */
	struct timespec t = { 0, 20 * 1000 * 1000 };
	nanosleep(&t, NULL);
	return zf_veille_traite(v, d);
}

static void surveillance(void) {
	fais_dossier("v");
	fais_fichier("v/a.txt", "a");
	fais_fichier("v/b.txt", "b");
	struct zf_dossier d;
	zf_dossier_init(&d);
	zf_dossier_lis(&d, sous("v"));
	struct zf_veille v;
	VRAI(zf_veille_init(&v));
	VRAI(zf_veille_pose(&v, sous("v")));

	/* rien ne bouge : rien à lire */
	struct pollfd p = { v.fd, POLLIN, 0 };
	EGAL_ENTIER(poll(&p, 1, 50), 0);

	fais_fichier("v/c.txt", "ccc");
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_CHANGE);
	EGAL_ENTIER(d.n_montrees, 3);
	EGAL_TEXTE(nom(&d, 2), "c.txt");
	EGAL_ENTIER(zf_dossier_ligne(&d, 2)->taille, 3);
	VRAI(!zf_dossier_a_change(&d));

	unlink(sous("v/a.txt"));
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_CHANGE);
	EGAL_ENTIER(d.n_montrees, 2);
	EGAL_TEXTE(nom(&d, 0), "b.txt");

	rename(sous("v/b.txt"), sous("v/z.txt"));
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_CHANGE);
	EGAL_ENTIER(d.n_montrees, 2);
	EGAL_TEXTE(nom(&d, 0), "c.txt");
	EGAL_TEXTE(nom(&d, 1), "z.txt");

	fais_fichier("v/c.txt", "plus long");
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_CHANGE);
	EGAL_ENTIER(zf_dossier_ligne(&d, 0)->taille, 9);

	/* un fichier caché change le modèle, pas la liste */
	fais_fichier("v/.secret", "s");
	veille_tour(&v, &d);
	EGAL_ENTIER(d.n_montrees, 2);
	EGAL_ENTIER(d.tout.n, 3);

	/* rafale : un seul traitement, pas de doublon */
	char rel[64];
	for (int i = 0; i < 300; i++) {
		snprintf(rel, sizeof(rel), "v/r%03d", i);
		fais_fichier(rel, "r");
	}
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_CHANGE);
	EGAL_ENTIER(d.n_montrees, 302);
	EGAL_TEXTE(nom(&d, 1), "r000");
	EGAL_ENTIER(poll(&p, 1, 50), 0);

	/* trop d'événements : relire */
	for (int i = 0; i < 1200; i++) {
		snprintf(rel, sizeof(rel), "v/t%04d", i);
		fais_fichier(rel, "t");	/* création et fermeture : deux événements */
	}
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_RELIRE);
	zf_dossier_lis(&d, sous("v"));
	EGAL_ENTIER(d.n_montrees, 1502);

	/* pendant une lecture : rien n'est corrigé */
	d.etat = ZF_CHARGEMENT;
	fais_fichier("v/pendant", "p");
	EGAL_ENTIER(veille_tour(&v, &d), ZF_V_RELIRE);
	EGAL_ENTIER(d.tout.n, 1503);
	zf_dossier_lis(&d, sous("v"));

	/* veille retirée : plus rien n'arrive ; reposée ailleurs : les restes sont ignorés */
	zf_veille_retire(&v);
	fais_fichier("v/apres", "x");
	EGAL_ENTIER(poll(&p, 1, 50) > 0 ? zf_veille_traite(&v, &d) : ZF_V_RIEN, ZF_V_RIEN);
	EGAL_ENTIER(d.tout.n, 1504);

	/* le dossier lui-même disparaît */
	fais_dossier("w");
	fais_fichier("w/x", "x");
	zf_dossier_lis(&d, sous("w"));
	VRAI(zf_veille_pose(&v, sous("w")));
	unlink(sous("w/x"));
	rmdir(sous("w"));
	enum zf_veille_effet effet = veille_tour(&v, &d);
	EGAL_ENTIER(effet, ZF_V_DISPARU);
	EGAL_ENTIER(zf_dossier_etat(&d), ZF_ABSENT);
	EGAL_ENTIER(d.n_montrees, 0);

	VRAI(!zf_veille_pose(&v, sous("absent")));
	zf_veille_ferme(&v);
	zf_dossier_libere(&d);
}

int main(void) {
	racine_cree();
	texte();
	lecture_et_tri();
	fil_de_lecture();
	surveillance();
	racine_retire();
	return bilan("test-dossier");
}
