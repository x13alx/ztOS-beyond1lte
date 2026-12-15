// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/fichiers/tests : l'appli entière, sans écran. Un dossier
 * personnel d'essai (celui que outils/lancer-test.sh donne), puis chaque page
 * rendue en PNG dans ZC_TEST_SORTIE, et des actions passées par les rappels
 * du cœur (activate, hold, back, text) comme un doigt le ferait.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include "fichiers.h"

static int ko, n;

static void verifie(bool vrai, const char *quoi) {
	printf("%s %s\n", vrai ? "OK" : "KO", quoi);
	ko += !vrai;
	n++;
}

static void ecrit(const char *rel, const char *texte) {
	char c[4096];
	snprintf(c, sizeof(c), "%s/%s", getenv("HOME"), rel);
	char *fin = strrchr(c, '/');
	*fin = 0;
	zf_cree_dossiers(c, 0755);
	*fin = '/';
	FILE *f = fopen(c, "w");
	if (f) {
		fputs(texte, f);
		fclose(f);
	}
}

/* La largeur demandée au banc (ZMC_RENDER_WIDTH, 360 par défaut) : à 600,
 * les noms prennent « -600 » et la largeur attendue suit (4 px par point). */
static int largeur(void) {
	const char *l = getenv("ZMC_RENDER_WIDTH");
	return l && atoi(l) > 0 ? atoi(l) : 360;
}

static bool rendu(int page, const char *nom) {
	char chemin[1024], base[256];
	const char *sortie = getenv("ZC_TEST_SORTIE");
	snprintf(base, sizeof(base), "%s", nom);
	char *point = strrchr(base, '.');
	if (point && largeur() != 360) *point = 0;
	if (largeur() != 360) snprintf(chemin, sizeof(chemin), "%s/%s-%d.png", sortie ? sortie : ".", base, largeur());
	else snprintf(chemin, sizeof(chemin), "%s/%s", sortie ? sortie : ".", nom);
	remove(chemin);
	zmc.page = page;
	if (zmc_render_png(&fichiers_appli, page, 664, chemin) != 0) return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) == largeur() * 4;
	cairo_surface_destroy(s);
	return bon;
}

/* Attend qu'un descripteur du modèle ait parlé, puis récolte. */
static void attend_dossier(int k) {
	for (int i = 0; i < 300; i++) {
		struct pollfd p = { zf_chargeur_fd(fi.chargeur), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zf_chargeur_recolte(fi.chargeur, &fi.dossier[k]);
		if (fi.dossier[k].etat != ZF_CHARGEMENT) return;
	}
}

static void attend_recherche(void) {
	for (int i = 0; i < 300 && fi.res.en_cours; i++) {
		struct pollfd p = { zf_recherche_fd(fi.recherche), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zf_recherche_recolte(fi.recherche, &fi.res);
	}
}

/* Attend qu'une opération de plus que `avant` soit finie. */
static void attend_ops(unsigned avant) {
	for (int i = 0; i < 500; i++) {
		zf_ops_etat(fi.ops, &fi.avance);
		if (!fi.avance.active && fi.avance.finies > avant) return;
		struct timespec t = { 0, 10 * 1000 * 1000 };
		nanosleep(&t, NULL);
	}
}

int main(void) {
	/* un dossier personnel neuf à chaque passage, dans celui que le lanceur
	 * donne (qui, lui, reste d'un passage à l'autre) */
	char neuf[4096];
	snprintf(neuf, sizeof(neuf), "%s/essai-XXXXXX", getenv("HOME") ? getenv("HOME") : "/tmp");
	if (!mkdtemp(neuf)) return 2;
	setenv("HOME", neuf, 1);
	ecrit(".config/ztmetro/config", "language = fr\n");	/* comme outils/lancer-test.sh */
	/* les applis du poste ne comptent pas : seulement celles de ce dossier */
	char vide[4200];
	snprintf(vide, sizeof(vide), "%s/.aucune", neuf);
	zf_cree_dossiers(vide, 0755);
	setenv("XDG_DATA_DIRS", vide, 1);
	setenv("XDG_CONFIG_DIRS", vide, 1);
	/* le dossier personnel d'essai */
	ecrit("Documents/Impôts 2026/Résumé final.pdf", "pdf");
	ecrit("Documents/notes.txt", "notes");
	ecrit("Documents/budget.ods", "ods");
	ecrit("Images/vacances.jpg", "jpg");
	ecrit("Musique/morceau.flac", "flac");
	ecrit("Téléchargements/ztos.img", "img");
	ecrit("Vidéos/film.mkv", "mkv");
	ecrit("script.sh", "#!/bin/sh\n");
	ecrit("archive.tar.gz", "gz");
	ecrit(".cache/caché", "x");
	char home[4096];
	snprintf(home, sizeof(home), "%s", getenv("HOME"));
	/* un téléphone en français : les dossiers XDG ont leurs noms français */
	ecrit(".config/user-dirs.dirs",
		"XDG_DOCUMENTS_DIR=\"$HOME/Documents\"\nXDG_PICTURES_DIR=\"$HOME/Images\"\n"
		"XDG_MUSIC_DIR=\"$HOME/Musique\"\nXDG_DOWNLOAD_DIR=\"$HOME/Téléchargements\"\n"
		"XDG_VIDEOS_DIR=\"$HOME/Vidéos\"\n");

	fichiers_init(NULL);
	verifie(!strcmp(zc_appli(), "fichiers"), "zc_init fait");
	verifie(!strcmp(ZT_("favourites"), "favoris"), "les phrases de l'appli sont traduites");
	attend_dossier(0);
	verifie(fi.dossier[0].etat == ZF_PRET, "le dossier personnel est lu");
	verifie(fi.dossier[0].n_montrees == 7, "sept éléments montrés (pas le caché)");

	verifie(rendu(P_EXPLORER, "fichiers-explorer.png"), "explorer, liste");
	fichiers_appli.activate(A_CERCLE, ZF_C_AFFICHAGE);
	verifie(fi.v.tuiles, "le cercle « affichage » passe aux tuiles");
	verifie(rendu(P_EXPLORER, "fichiers-tuiles.png"), "explorer, tuiles");
	fichiers_appli.activate(A_CERCLE, ZF_C_AFFICHAGE);

	/* ouvrir Documents par un toucher sur sa ligne */
	int rang = zf_dossier_rang(&fi.dossier[0], "Documents");
	verifie(rang >= 0, "Documents est dans la liste");
	fichiers_appli.activate(A_LIGNE, rang);
	attend_dossier(0);
	char attendu[4200];
	snprintf(attendu, sizeof(attendu), "%s/Documents", home);
	verifie(!strcmp(zf_dossier_affiche(&fi.v), attendu), "un toucher ouvre le dossier");
	verifie(fi.dossier[0].n_montrees == 3, "Documents : trois éléments");
	verifie(rendu(P_EXPLORER, "fichiers-documents.png"), "explorer, Documents");

	/* appui long : sélection ; menu « … » */
	int notes = zf_dossier_rang(&fi.dossier[0], "notes.txt");
	verifie(fichiers_appli.hold(A_LIGNE, notes), "appui long pris");
	verifie(fi.v.selection && fi.v.n_coches == 1, "appui long : un élément coché");
	verifie(rendu(P_EXPLORER, "fichiers-selection.png"), "explorer, sélection");
	fichiers_appli.activate(A_CERCLE, ZF_C_PLUS);
	verifie(fi.menu == M_PLUS, "le cercle « … » ouvre le menu");
	verifie(rendu(P_EXPLORER, "fichiers-menu-selection.png"), "menu « … » en sélection");
	verifie(fichiers_appli.back(), "retour ferme le menu");
	verifie(fi.menu == M_AUCUN && fi.v.selection, "le menu fermé, la sélection reste");

	/* dupliquer, puis attendre l'opération */
	zf_ops_etat(fi.ops, &fi.avance);
	unsigned avant = fi.avance.finies;
	fichiers_appli.activate(A_CERCLE, ZF_C_DUPLIQUER);
	attend_ops(avant);
	char copie[4200];
	snprintf(copie, sizeof(copie), "%s/Documents/notes (2).txt", home);
	struct stat st;
	verifie(stat(copie, &st) == 0, "dupliquer : « notes (2).txt »");
	verifie(!fi.v.selection, "après l'opération, la sélection est vidée");

	/* renommer « notes (2).txt » */
	zf_coche_ajoute(&fi.v, copie, 5, false);
	fichiers_appli.activate(A_CERCLE, ZF_C_RENOMMER);
	verifie(zmc.page == P_RENOMMER || fi.saisie_active, "renommer ouvre la saisie");
	verifie(!strcmp(fi.saisie, "notes (2).txt"), "le nom actuel est proposé");
	verifie(rendu(P_RENOMMER, "fichiers-renommer.png"), "page renommer");
	for (int i = 0; i < 8; i++) fichiers_appli.text("\b");	/* « (2).txt » et l'espace */
	verifie(!strcmp(fi.saisie, "notes"), "effacement caractère par caractère");
	fichiers_appli.text(" copie.txt");
	zmc.page = P_RENOMMER;
	fichiers_appli.text("\n");
	snprintf(copie, sizeof(copie), "%s/Documents/notes copie.txt", home);
	verifie(stat(copie, &st) == 0, "renommé en « notes copie.txt »");

	/* mettre à la corbeille, puis la page corbeille */
	zf_coche_ajoute(&fi.v, copie, 5, false);
	fichiers_appli.activate(A_CERCLE, ZF_C_SUPPRIMER);
	verifie(fi.menu == M_SUPPRIMER, "supprimer demande confirmation");
	verifie(rendu(P_EXPLORER, "fichiers-supprimer.png"), "invite de suppression");
	zf_ops_etat(fi.ops, &fi.avance);
	avant = fi.avance.finies;
	fichiers_appli.activate(A_MENU_LIGNE, 0);
	attend_ops(avant);
	verifie(stat(copie, &st) < 0, "mis à la corbeille");
	zmc.page = P_CORBEILLE;
	fi_recharge();
	verifie(fi.corb.n == 1, "la corbeille (page commune) montre un élément");
	/* ce qu'une autre appli y met (la Galerie, par la même pièce) s'y voit aussi */
	ecrit("Images/jetee.jpg", "jpg");
	char jetee[4200];
	snprintf(jetee, sizeof(jetee), "%s/Images/jetee.jpg", home);
	verifie(zc_corbeille_jeter(jetee, NULL) == ZC_CORBEILLE_OK, "jetée par la pièce commune (comme la Galerie)");
	fi_recharge();
	verifie(fi.corb.n == 2, "Fichiers la voit dans sa corbeille");
	verifie(rendu(P_CORBEILLE, "fichiers-corbeille.png"), "page corbeille");

	/* propriétés du dossier Documents */
	zmc.page = P_EXPLORER;
	fi.menu = M_AUCUN;
	fichiers_appli.activate(A_CERCLE, ZF_C_PLUS);
	enum zf_menu s[ZF_MENU_MAX];
	int k = fi_menu_plus(s), prop = -1;
	for (int i = 0; i < k; i++)
		if (s[i] == ZF_M_PROPRIETES_DOSSIER) prop = i;
	verifie(prop >= 0, "le menu « … » a « propriétés du dossier »");
	verifie(rendu(P_EXPLORER, "fichiers-menu.png"), "menu « … »");
	fichiers_appli.activate(A_MENU_LIGNE, prop);
	for (int i = 0; i < 300 && !fi.mesure_r.fini; i++) {
		struct pollfd p = { zf_mesure_fd(fi.mesure), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zf_mesure_recolte(fi.mesure, &fi.mesure_r);
	}
	verifie(fi.mesure_r.fini && fi.mesure_r.fichiers == 3 && fi.mesure_r.dossiers == 1, "propriétés : trois fichiers et un dossier mesurés (la copie est à la corbeille)");
	verifie(rendu(P_PROPRIETES, "fichiers-proprietes.png"), "page propriétés");

	/* favoris et récents */
	zmc.page = P_FAVORIS;
	fi.v.page = ZF_FAVORIS;
	fi_recharge();
	verifie(fi.n_lignes == 5, "favoris : les cinq dossiers XDG du premier lancement");
	verifie(rendu(P_FAVORIS, "fichiers-favoris.png"), "page favoris");
	char pdf[4200];
	snprintf(pdf, sizeof(pdf), "%s/Documents/Impôts 2026/Résumé final.pdf", home);
	zf_recents_note(pdf, (int64_t)time(NULL) - 3600);
	zmc.page = P_RECENTS;
	fi.v.page = ZF_RECENTS;
	fi_recharge();
	verifie(fi.n_lignes == 1, "récents : un fichier ouvert");
	verifie(rendu(P_RECENTS, "fichiers-recents.png"), "page récents");

	/* recherche : « resume » trouve « Résumé final.pdf » */
	zmc.page = P_RECHERCHE;
	fi.v.page = ZF_RECHERCHE;
	fichiers_appli.activate(A_SAISIE, 0);
	fichiers_appli.text("resume");
	verifie(!strcmp(fi.mots, "resume"), "la recherche a sa propre saisie");
	zf_recherche_lance(fi.recherche, &fi.res, home, fi.mots, false);
	attend_recherche();
	fi_recharge();
	verifie(fi.n_lignes == 1, "recherche : un résultat");
	verifie(rendu(P_RECHERCHE, "fichiers-recherche.png"), "page recherche");

	/* fichiers_attend_lecture (pour --render, demande du shell 2) */
	fi.v.page = ZF_EXPLORER;
	zmc.page = P_EXPLORER;
	fi_recharge();
	fichiers_attend_lecture(3000);
	verifie(fi.dossier[0].etat == ZF_PRET, "attendre la lecture : le dossier est prêt avant le dessin");

	/* glisser sur le pied (0306) : d'onglet en onglet, à butée */
	double pied = zmc.height - 10;
	zmc.page = P_RECENTS;
	fi.v.page = ZF_RECENTS;
	verifie(!fichiers_appli.touch(0, 7, 200, 200, 0), "un doigt sur la page n'est pas pris (défilement gardé)");
	verifie(fichiers_appli.touch(0, 7, 300, pied, 0), "un doigt qui glisse sur le pied est pris");
	fichiers_appli.touch(1, 7, 150, pied, 10);
	fichiers_appli.touch(2, 7, 0, 0, 20);
	verifie(fi.v.page == ZF_EXPLORER, "glisser à gauche : l'onglet suivant (explorer)");
	zmc.page = P_EXPLORER;
	fichiers_appli.touch(0, 8, 100, pied, 0);
	fichiers_appli.touch(1, 8, 300, pied, 10);
	fichiers_appli.touch(2, 8, 0, 0, 20);
	verifie(fi.v.page == ZF_RECENTS, "glisser à droite : l'onglet précédent");
	zmc.page = P_RECENTS;
	fichiers_appli.touch(0, 9, 300, pied, 0);
	fichiers_appli.touch(1, 9, 270, pied, 10);
	fichiers_appli.touch(2, 9, 0, 0, 20);
	verifie(fi.v.page == ZF_RECENTS, "un petit glissement ne change rien");
	fi.v.page = ZF_RECHERCHE;
	zmc.page = P_RECHERCHE;
	fichiers_appli.touch(0, 10, 300, pied, 0);
	fichiers_appli.touch(1, 10, 100, pied, 10);
	fichiers_appli.touch(2, 10, 0, 0, 20);
	verifie(fi.v.page == ZF_RECHERCHE && !fi.v.racine, "butée : rien après « recherche »");

	/* le geste de la racine : tirer au-delà de « recherche » jusqu'au bord gauche, tenir 5 s */
	fichiers_appli.touch(0, 11, 300, pied, 0);
	fichiers_appli.touch(1, 11, 200, pied, 10);
	verifie(!fi.v.geste_arme, "loin du bord : rien d'armé");
	fichiers_appli.touch(1, 11, 30, pied, 20);
	verifie(fi.v.geste_arme, "près du bord : l'échéance de 5 s est armée");
	fichiers_appli.touch(2, 11, 0, 0, 30);
	verifie(!fi.v.geste_arme, "levé avant 5 s : coupé");
	fi_echeance_racine();
	verifie(!fi.v.invite, "échéance coupée : pas d'invite");
	fichiers_appli.touch(0, 12, 300, pied, 0);
	fichiers_appli.touch(1, 12, 20, pied, 10);
	fi_echeance_racine();	/* les 5 s passent, doigt tenu */
	verifie(fi.v.invite, "tenu 5 s : l'invite s'ouvre");
	fichiers_appli.touch(2, 12, 0, 0, 5010);
	verifie(fi.v.invite && !fi.v.racine, "lever après l'invite : elle reste, rien d'ouvert");
	verifie(rendu(P_RECHERCHE, "fichiers-invite-racine.png"), "invite de la racine");
	fichiers_appli.activate(A_INVITE_OUI, 0);
	attend_dossier(1);
	verifie(fi.v.racine && fi.v.page == ZF_RACINE, "oui : l'onglet racine est ouvert");
	verifie(fi.dossier[1].chemin && !strcmp(fi.dossier[1].chemin, "/"), "c'est bien « / » qui est lu");
	verifie(zf_dossier_rang(&fi.dossier[1], "proc") >= 0, "« / » contient proc");
	verifie(fi.dossier[1].etat == ZF_PRET, "la racine est lue");
	verifie(rendu(P_RACINE, "fichiers-racine.png"), "onglet racine");

	/* copier vers… : la page de choix */
	fi.v.page = ZF_EXPLORER;
	fi.choix_op = ZF_OP_COPIE;
	snprintf(fi.choix, sizeof(fi.choix), "%s", home);
	zmc.page = P_CHOIX;
	fi_recharge();
	verifie(fi.n_lignes == 5, "choix : les dossiers seulement");
	verifie(rendu(P_CHOIX, "fichiers-choix.png"), "page de choix du dossier");

	/* tuiles à la largeur du passage (3 colonnes à 360 points, 5 à 600) */
	fi.v.page = ZF_EXPLORER;
	fi.v.tuiles = true;
	zmc.page = P_EXPLORER;
	fi_recharge();
	attend_dossier(0);
	verifie(fi.dossier[0].n_montrees == 3, "Documents relu : trois éléments");
	verifie(rendu(P_EXPLORER, "fichiers-tuiles-documents.png"), "tuiles dans Documents");

	/* ouvrir avec… : une appli déclarée pour text/plain, puis le choix retenu */
	char dsk[8200];
	snprintf(dsk, sizeof(dsk), "[Desktop Entry]\nType=Application\nName=Copieur\nName[fr]=Copieur d'essai\n"
		"Exec=cp %%f %s/ouvert.txt\nMimeType=text/plain;\n", home);
	ecrit(".local/share/applications/ztcopieur.desktop", dsk);
	snprintf(dsk, sizeof(dsk), "%s/Documents/notes.txt", home);
	zf_selection_sort(&fi.v);
	zf_coche_ajoute(&fi.v, dsk, 5, false);
	fi.menu = M_PLUS;
	int avec = -1;
	k = fi_menu_plus(s);
	for (int i = 0; i < k; i++)
		if (s[i] == ZF_M_OUVRIR_AVEC) avec = i;
	verifie(avec >= 0, "un fichier coché : « ouvrir avec… » est au menu");
	fichiers_appli.activate(A_MENU_LIGNE, avec);
	verifie(!strcmp(fi.avec_mime, "text/plain") && fi.n_applis == 1, "ouvrir avec : une appli pour text/plain");
	verifie(fi.n_applis == 1 && !strcmp(fi.applis[0].nom, "Copieur d'essai"), "son nom en français");
	verifie(rendu(P_OUVRIR_AVEC, "fichiers-ouvrir-avec.png"), "page ouvrir avec");
	zmc.page = P_OUVRIR_AVEC;
	fichiers_appli.activate(A_TOUJOURS, 0);
	fichiers_appli.activate(A_APPLI, 0);
	char ouvert[4200];
	snprintf(ouvert, sizeof(ouvert), "%s/ouvert.txt", home);
	for (int i = 0; i < 200 && stat(ouvert, &st) != 0; i++) {
		struct timespec t = { 0, 10 * 1000 * 1000 };
		nanosleep(&t, NULL);
	}
	verifie(stat(ouvert, &st) == 0, "l'appli choisie a reçu le fichier");
	struct zc_appli *l;
	int na = zc_applis_pour("text/plain", &l);
	verifie(na == 1 && l[0].defaut, "« toujours » : le choix est retenu");
	free(l);
	/* un simple toucher sur le fichier prend désormais l'appli retenue */
	unlink(ouvert);
	zf_selection_sort(&fi.v);
	zmc.page = P_EXPLORER;
	fi.v.page = ZF_EXPLORER;
	fichiers_appli.activate(A_LIGNE, zf_dossier_rang(&fi.dossier[0], "notes.txt"));
	for (int i = 0; i < 200 && stat(ouvert, &st) != 0; i++) {
		struct timespec t = { 0, 10 * 1000 * 1000 };
		nanosleep(&t, NULL);
	}
	verifie(stat(ouvert, &st) == 0, "un toucher ouvre avec l'appli retenue « toujours »");

	/* restaurer depuis la page commune : la photo jetée revient */
	zmc.page = P_CORBEILLE;
	fi.menu = M_AUCUN;
	fi_recharge();
	int r_photo = -1;
	for (int i = 0; i < fi.corb.n; i++)
		if (!strcmp(fi.corb.liste[i].origine, jetee)) r_photo = i;
	verifie(r_photo >= 0, "la photo est dans la liste");
	fichiers_appli.activate(A_CORB_LIGNE, r_photo);
	fichiers_appli.activate(A_CORB_REST, 0);
	verifie(stat(jetee, &st) == 0, "restaurer : la photo est revenue à sa place");
	verifie(fi.corb.n == 1, "la corbeille n'a plus que la copie de notes");

	fichiers_fin();
	static _Atomic bool jamais;
	if (strstr(neuf, "/essai-")) zf_supprime_arbre(neuf, &jamais);
	printf("%s test-vue (%d contrôles, %d KO)\n", ko ? "ECHEC" : "REUSSI", n, ko);
	return ko != 0;
}
