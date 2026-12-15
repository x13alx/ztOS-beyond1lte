// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers, tests : l'état de l'interface. Onglets à butée et fenêtre de
// quatre, historique, sélection qui tient d'un dossier à l'autre, cercles
// éteints selon la page et les droits, menu « … », geste de la racine.
#include "essai.h"
#include "../zf-chemin.h"
#include "../zf-etat.h"

static bool cercle(const struct zf_vue *e, int place, enum zf_cercle quoi, bool eteint) {
	struct zf_cercle_vu c[ZF_N_CERCLES];
	zf_cercles(e, c);
	return c[place].quoi == quoi && c[place].eteint == eteint;
}

static bool au_menu(const struct zf_vue *e, enum zf_menu m) {
	enum zf_menu s[ZF_MENU_MAX];
	int n = zf_menu(e, s);
	for (int i = 0; i < n; i++)
		if (s[i] == m) return true;
	return false;
}

static void onglets(void) {
	struct zf_vue e;
	zf_etat_init(&e, NULL);
	EGAL_ENTIER(e.page, ZF_EXPLORER);
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison"));
	enum zf_page vus[ZF_ONGLETS_VUS];
	EGAL_ENTIER(zf_onglets_vus(&e, vus), 4);
	VRAI(vus[0] == ZF_FAVORIS && vus[3] == ZF_RECHERCHE);
	/* butées : rien avant favoris, rien après recherche */
	VRAI(zf_va_page(&e, ZF_FAVORIS));
	EGAL_ENTIER(zf_page_voisine(&e, -1), -1);
	EGAL_ENTIER(zf_page_voisine(&e, +1), ZF_RECENTS);
	VRAI(zf_va_page(&e, ZF_RECHERCHE));
	EGAL_ENTIER(zf_page_voisine(&e, +1), -1);
	VRAI(!zf_va_page(&e, ZF_RACINE));	/* pas avant l'invite */
	VRAI(zf_dossier_affiche(&e) == NULL);
	zf_etat_libere(&e);

	zf_etat_init(&e, "/tmp");
	EGAL_TEXTE(zf_dossier_affiche(&e), "/tmp");
	zf_etat_libere(&e);
	zf_etat_init(&e, "relatif");
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison"));
	zf_etat_libere(&e);
}

static void dossiers(void) {
	struct zf_vue e;
	zf_etat_init(&e, NULL);
	fais_dossier("maison/Documents/Impôts");
	zf_ouvre_dossier(&e, sous("maison/Documents"));
	zf_ouvre_dossier(&e, sous("maison/Documents/Impôts"));
	zf_ouvre_dossier(&e, sous("maison/Documents/Impôts"));	/* le même : pas d'histoire en plus */
	EGAL_ENTIER(e.explorer.n_histoire, 2);
	VRAI(zf_monte(&e));
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/Documents"));
	/* retour : le dossier précédent, pas le parent */
	VRAI(zf_retour(&e));
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/Documents/Impôts"));
	VRAI(zf_retour(&e));
	VRAI(zf_retour(&e));
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison"));
	VRAI(!zf_retour(&e));	/* rien à faire : le shell ferme */

	/* depuis les favoris, un dossier s'ouvre dans l'explorateur */
	zf_va_page(&e, ZF_FAVORIS);
	zf_ouvre_dossier(&e, sous("maison/Documents"));
	EGAL_ENTIER(e.page, ZF_EXPLORER);
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/Documents"));
	/* depuis la recherche, retour ramène à l'explorateur */
	zf_va_page(&e, ZF_RECHERCHE);
	VRAI(zf_retour(&e));
	EGAL_ENTIER(e.page, ZF_EXPLORER);
	zf_ouvre_dossier(&e, "relatif");
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/Documents"));

	/* « / » : on ne monte plus */
	zf_ouvre_dossier(&e, "/");
	VRAI(!zf_monte(&e));

	/* histoire bornée */
	for (int i = 0; i < ZF_HISTOIRE + 10; i++) zf_ouvre_dossier(&e, i % 2 ? "/tmp" : "/");
	EGAL_ENTIER(e.explorer.n_histoire, ZF_HISTOIRE);

	/* un renommage : dossier affiché, histoire et cochés suivent */
	zf_ouvre_dossier(&e, sous("maison/Documents/Impôts"));
	zf_coche_ajoute(&e, sous("maison/Documents/Impôts"), 0, true);
	zf_etat_deplace(&e, sous("maison/Documents"), sous("maison/Papiers"));
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/Papiers/Impôts"));
	VRAI(zf_coche(&e, sous("maison/Papiers/Impôts")));
	/* « /a/b » ne suit pas « /a/bc » */
	zf_etat_deplace(&e, sous("maison/Pap"), sous("maison/X"));
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/Papiers/Impôts"));
	zf_etat_libere(&e);
}

static void selection(void) {
	struct zf_vue e;
	zf_etat_init(&e, NULL);
	fais_dossier("maison/A");
	fais_dossier("maison/B");
	fais_fichier("maison/A/un.txt", "123");
	fais_fichier("maison/B/deux.txt", "4567");

	/* jeu normal dans l'explorateur, dossier inscriptible */
	VRAI(cercle(&e, 0, ZF_C_AFFICHAGE, false));
	VRAI(cercle(&e, 1, ZF_C_SELECTION, false));
	VRAI(cercle(&e, 2, ZF_C_NOUVEAU_DOSSIER, false));
	VRAI(cercle(&e, 3, ZF_C_CHERCHER, false));
	VRAI(cercle(&e, 4, ZF_C_PLUS, false));

	/* cinq places partout (Q14) : « nouveau dossier » éteint hors des dossiers */
	zf_va_page(&e, ZF_RECENTS);
	VRAI(cercle(&e, 2, ZF_C_NOUVEAU_DOSSIER, true));
	VRAI(cercle(&e, 1, ZF_C_SELECTION, false));
	zf_va_page(&e, ZF_FAVORIS);
	VRAI(cercle(&e, 2, ZF_C_NOUVEAU_DOSSIER, true));
	zf_va_page(&e, ZF_EXPLORER);

	/* appui long : coché, entrée en sélection ; tient d'un dossier à l'autre */
	zf_ouvre_dossier(&e, sous("maison/A"));
	zf_coche_bascule(&e, sous("maison/A/un.txt"), 3, false);
	VRAI(e.selection);
	zf_ouvre_dossier(&e, sous("maison/B"));
	zf_coche_bascule(&e, sous("maison/B/deux.txt"), 4, false);
	zf_coche_bascule(&e, sous("maison/B"), 999, true);	/* un dossier : taille non comptée */
	EGAL_ENTIER(e.n_coches, 3);
	EGAL_ENTIER(zf_coches_octets(&e), 7);
	VRAI(cercle(&e, 0, ZF_C_RENOMMER, true));	/* plusieurs : renommer éteint */
	VRAI(cercle(&e, 1, ZF_C_DEPLACER, false));
	VRAI(cercle(&e, 2, ZF_C_DUPLIQUER, false));
	VRAI(cercle(&e, 3, ZF_C_SUPPRIMER, false));
	VRAI(au_menu(&e, ZF_M_COPIER_VERS));
	VRAI(!au_menu(&e, ZF_M_OUVRIR_AVEC));	/* plusieurs : pas d'« ouvrir avec » */
	VRAI(au_menu(&e, ZF_M_TOUT_SELECTIONNER));
	zf_coche_bascule(&e, sous("maison/B"), 0, true);
	zf_coche_bascule(&e, sous("maison/B/deux.txt"), 0, false);
	VRAI(cercle(&e, 0, ZF_C_RENOMMER, false));	/* un seul : renommer allumé */
	VRAI(au_menu(&e, ZF_M_OUVRIR_AVEC));
	/* le dernier décoché : sortie de la sélection */
	zf_coche_bascule(&e, sous("maison/A/un.txt"), 0, false);
	VRAI(!e.selection);

	/* le cercle « sélection » : on entre sans rien de coché ; tout éteint sauf « … » */
	zf_selection_entre(&e);
	VRAI(e.selection);
	VRAI(cercle(&e, 1, ZF_C_DEPLACER, true));
	VRAI(cercle(&e, 4, ZF_C_PLUS, false));
	VRAI(zf_retour(&e));	/* retour : sortie de la sélection d'abord */
	VRAI(!e.selection);
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison/B"));

	/* ce qui a disparu quitte la sélection */
	zf_coche_ajoute(&e, sous("maison/A/un.txt"), 3, false);
	zf_coche_ajoute(&e, sous("maison/A/parti.txt"), 3, false);
	zf_coches_verifie(&e);
	EGAL_ENTIER(e.n_coches, 1);

	/* le dossier personnel et les dossiers XDG ne se renomment ni ne se suppriment */
	zf_selection_sort(&e);
	fais_dossier("maison/Documents");
	zf_coche_ajoute(&e, sous("maison/Documents"), 0, true);
	VRAI(cercle(&e, 3, ZF_C_SUPPRIMER, true));
	VRAI(cercle(&e, 0, ZF_C_RENOMMER, true));
	zf_selection_sort(&e);

	/* dossier en lecture seule : écriture éteinte. Root passe outre les
	 * droits (la chroot de l'image, unshare -r) : contrôles sautés alors
	 * (demande du shell 3, revue arm64). */
	fais_dossier("maison/fige");
	fais_fichier("maison/fige/f", "x");
	chmod(sous("maison/fige"), 0555);
	zf_ouvre_dossier(&e, sous("maison/fige"));
	if (geteuid() != 0) {
		VRAI(!zf_inscriptible(sous("maison/fige")));
		VRAI(cercle(&e, 2, ZF_C_NOUVEAU_DOSSIER, true));
		zf_coche_ajoute(&e, sous("maison/fige/f"), 1, false);
		VRAI(cercle(&e, 3, ZF_C_SUPPRIMER, true));
		VRAI(cercle(&e, 1, ZF_C_DEPLACER, true));
	} else {
		printf("test-etat : en root, contrôles des droits d'écriture sautés\n");
		zf_coche_ajoute(&e, sous("maison/fige/f"), 1, false);
	}
	VRAI(au_menu(&e, ZF_M_COPIER_VERS));	/* copier vers ailleurs reste possible */
	zf_selection_sort(&e);
	chmod(sous("maison/fige"), 0755);
	VRAI(!zf_inscriptible("/proc"));
	VRAI(!zf_inscriptible(NULL));

	/* menu normal */
	VRAI(au_menu(&e, ZF_M_TRIER) && au_menu(&e, ZF_M_CACHES));
	VRAI(au_menu(&e, ZF_M_PROPRIETES_DOSSIER) && au_menu(&e, ZF_M_CORBEILLE));
	zf_va_page(&e, ZF_RECENTS);
	VRAI(!au_menu(&e, ZF_M_PROPRIETES_DOSSIER));
	zf_etat_libere(&e);
}

static void onglet_racine(void) {
	struct zf_vue e;
	zf_etat_init(&e, NULL);
	/* le geste ne vaut que sur « recherche » */
	EGAL_ENTIER(zf_geste_tire(&e, 10), ZF_G_RIEN);
	zf_va_page(&e, ZF_RECHERCHE);
	/* loin du bord : rien ; près : armer une fois ; s'éloigner : couper */
	EGAL_ENTIER(zf_geste_tire(&e, 200), ZF_G_RIEN);
	EGAL_ENTIER(zf_geste_tire(&e, 30), ZF_G_ARMER);
	EGAL_ENTIER(zf_geste_tire(&e, 20), ZF_G_RIEN);
	EGAL_ENTIER(zf_geste_tire(&e, 41), ZF_G_COUPER);
	EGAL_ENTIER(zf_geste_echeance(&e), ZF_G_RIEN);	/* échéance périmée */
	/* lever le doigt coupe */
	EGAL_ENTIER(zf_geste_tire(&e, 0), ZF_G_ARMER);
	EGAL_ENTIER(zf_geste_leve(&e), ZF_G_COUPER);
	EGAL_ENTIER(zf_geste_leve(&e), ZF_G_RIEN);
	/* tenu 5 s : l'invite ; « non » : rien */
	EGAL_ENTIER(zf_geste_tire(&e, 12), ZF_G_ARMER);
	EGAL_ENTIER(zf_geste_echeance(&e), ZF_G_INVITE);
	VRAI(e.invite);
	EGAL_ENTIER(zf_geste_tire(&e, 12), ZF_G_RIEN);	/* pas de second armement sous l'invite */
	zf_invite_repond(&e, false);
	VRAI(!e.racine && !e.invite);
	/* retour ferme l'invite */
	zf_geste_tire(&e, 12);
	zf_geste_echeance(&e);
	VRAI(zf_retour(&e));
	VRAI(!e.invite && !e.racine);
	/* « oui » : onglet racine sur « / », actif ; la sélection ne passe pas */
	zf_coche_ajoute(&e, sous("maison"), 0, true);
	zf_geste_tire(&e, 12);
	zf_geste_echeance(&e);
	zf_invite_repond(&e, true);
	VRAI(e.racine);
	EGAL_ENTIER(e.page, ZF_RACINE);
	EGAL_TEXTE(zf_dossier_affiche(&e), "/");
	EGAL_ENTIER(e.n_coches, 0);
	/* fenêtre de quatre : « favoris » sort à gauche */
	enum zf_page vus[ZF_ONGLETS_VUS];
	EGAL_ENTIER(zf_onglets_vus(&e, vus), 4);
	VRAI(vus[0] == ZF_RECENTS && vus[3] == ZF_RACINE);
	EGAL_ENTIER(zf_page_voisine(&e, +1), -1);
	EGAL_ENTIER(zf_page_voisine(&e, -1), ZF_RECHERCHE);
	zf_va_page(&e, ZF_FAVORIS);
	zf_onglets_vus(&e, vus);
	VRAI(vus[0] == ZF_FAVORIS);
	/* la racine ouverte, le geste ne fait plus rien */
	zf_va_page(&e, ZF_RECHERCHE);
	EGAL_ENTIER(zf_geste_tire(&e, 5), ZF_G_RIEN);
	zf_va_page(&e, ZF_RACINE);

	/* dans l'onglet racine : pas de corbeille, pas de « tout », pas de recherche */
	VRAI(!zf_va_a_la_corbeille(&e, sous("maison")));
	VRAI(!au_menu(&e, ZF_M_CORBEILLE));
	VRAI(cercle(&e, 3, ZF_C_CHERCHER, true));
	zf_selection_entre(&e);
	VRAI(!au_menu(&e, ZF_M_TOUT_SELECTIONNER));
	VRAI(!au_menu(&e, ZF_M_FAVORI));
	zf_selection_sort(&e);
	/* /proc, /sys, /dev : lecture seule, rien à sélectionner */
	zf_ouvre_dossier(&e, "/proc");
	VRAI(cercle(&e, 1, ZF_C_SELECTION, true));
	VRAI(cercle(&e, 2, ZF_C_NOUVEAU_DOSSIER, true));
	zf_coche_ajoute(&e, "/proc/version", 0, false);
	VRAI(cercle(&e, 2, ZF_C_DUPLIQUER, true));
	VRAI(!au_menu(&e, ZF_M_COPIER_VERS) && !au_menu(&e, ZF_M_OUVRIR_AVEC));
	zf_selection_sort(&e);
	/* l'explorateur, lui, garde la corbeille ; sa page est séparée */
	zf_va_page(&e, ZF_EXPLORER);
	EGAL_TEXTE(zf_dossier_affiche(&e), sous("maison"));
	fais_fichier("maison/jetable", "j");
	VRAI(zf_va_a_la_corbeille(&e, sous("maison/jetable")));
	zf_etat_libere(&e);
}

int main(void) {
	racine_cree();
	fais_dossier("maison");
	setenv("HOME", sous("maison"), 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CONFIG_HOME");
	onglets();
	dossiers();
	selection();
	onglet_racine();
	racine_retire();
	return bilan("test-etat");
}
