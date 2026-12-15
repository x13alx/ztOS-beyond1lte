// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store, tests des travaux, de bout en bout et sans réseau : un dépôt
// Flatpak local fabriqué ici (libostree : un environnement, deux applis,
// résumé avec « xa.cache » comme flatpak build-update-repo), une
// installation temporaire, puis : ajout du dépôt avec filtre, installation,
// déjà installée, mises à jour trouvées et faites, refus du filtre, retrait
// avec les données et ménage des environnements inutiles, annulation,
// travail refusé quand un autre tourne. Rien n'est écrit hors du dossier
// temporaire (HOME, XDG_* y sont mis).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <flatpak.h>
#include <glib/gstdio.h>
#include <ostree.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#include "../zm-catalogue.h"
#include "../zm-travaux.h"

static int ok, ko;
#define VRAI(c) do { if (c) ok++; else { ko++; printf("ÉCHEC %s:%d : %s\n", __FILE__, __LINE__, #c); } } while (0)
#define EGAL_ENTIER(a, b) do { long long x_ = (a), y_ = (b); \
	if (x_ == y_) ok++; else { ko++; printf("ÉCHEC %s:%d : %lld au lieu de %lld\n", __FILE__, __LINE__, x_, y_); } } while (0)

#include "depot-essai.h"

/* ---- attendre un travail ---- */

static struct zm_avance attend(struct zm_travaux *t) {
	struct zm_avance a = { 0 };
	for (int i = 0; i < 3000 && !a.fini; i++) {	/* 30 s au plus */
		struct pollfd p = { zm_travaux_fd(t), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zm_travaux_recolte(t, &a);
	}
	VRAI(a.fini);
	if (a.erreur && a.erreur != ECANCELED) printf("  (travail %d sur %s : erreur %d, %s)\n", a.quoi, a.id, a.erreur, a.message);
	return a;
}

static bool installee(const char *inst, const char *id) {
	char **ids;
	int n = zm_installees(inst, &ids);
	bool vu = false;
	for (int i = 0; i < n; i++) vu |= !strcmp(ids[i], id);
	zm_ids_libere(ids, n);
	return vu;
}

static void identifiants(void) {
	VRAI(zm_id_valide("org.gnome.Calculator"));
	VRAI(zm_id_valide("com.brave.Browser"));
	VRAI(zm_id_valide("org.ztos.Essai_2"));
	VRAI(!zm_id_valide("org.gnome"));		/* deux parties */
	VRAI(!zm_id_valide("org..Calculator"));
	VRAI(!zm_id_valide("org.gnome.Calculator."));
	VRAI(!zm_id_valide("org.gnome.-x"));
	VRAI(!zm_id_valide("org.2gnome.X"));
	VRAI(!zm_id_valide("org.gnome.Calc'; rm -rf ~"));
	VRAI(!zm_id_valide("../../etc"));
	VRAI(!zm_id_valide(""));
	VRAI(!zm_id_valide(NULL));
}

static void donnees(void) {
	ecrit("maison/.var/app/org.a.B/data/x", "x", 0644);
	ecrit("maison/.var/app/org.a.B/config/y", "y", 0644);
	ecrit("ailleurs/garde", "g", 0644);
	gchar *cible = sous("ailleurs");
	gchar *lien = sous("maison/.var/app/org.a.B/vers-ailleurs");
	VRAI(symlink(cible, lien) == 0);
	g_free(lien);
	EGAL_ENTIER(zm_retire_donnees("org.a.B"), 0);
	VRAI(!existe("maison/.var/app/org.a.B"));
	VRAI(existe("ailleurs/garde"));		/* le lien n'a pas été suivi */
	EGAL_ENTIER(zm_retire_donnees("org.a.B"), ENOENT);
	EGAL_ENTIER(zm_retire_donnees("../x"), EINVAL);
	/* un lien à la place du dossier : lui seul part */
	lien = sous("maison/.var/app/org.a.C");
	VRAI(symlink(cible, lien) == 0);
	EGAL_ENTIER(zm_retire_donnees("org.a.C"), 0);
	VRAI(existe("ailleurs/garde"));
	g_free(lien);
	g_free(cible);
}

int main(void) {
	racine = g_dir_make_tmp("zm-travaux-XXXXXX", NULL);
	if (!racine) return 2;
	/* tout dans le dossier temporaire, avant le premier appel à glib qui lit HOME */
	gchar *maison = sous("maison"), *vide = sous("declencheurs");
	g_mkdir_with_parents(maison, 0755);
	g_mkdir_with_parents(vide, 0755);
	g_setenv("HOME", maison, TRUE);
	g_setenv("XDG_DATA_HOME", maison, TRUE);
	g_setenv("XDG_CACHE_HOME", maison, TRUE);
	g_setenv("XDG_CONFIG_HOME", maison, TRUE);
	g_setenv("FLATPAK_TRIGGERSDIR", vide, TRUE);	/* aucun déclencheur du poste */
	g_setenv("FLATPAK_SYSTEM_DIR", vide, TRUE);
	arch = g_strdup(flatpak_get_default_arch());

	identifiants();
	donnees();

	OstreeRepo *repo = fabrique_depot();
	gchar *inst = sous("inst"), *url = g_strdup_printf("file://%s/depot", racine);
	gchar *repofile = g_strdup_printf("[Flatpak Repo]\nTitle=Essai\nUrl=%s\n", url);
	ecrit("essai.flatpakrepo", repofile, 0644);
	ecrit("filtre-tout", "deny *\nallow runtime/org.ztos.*\nallow app/org.ztos.Essai\nallow app/org.ztos.Autre\n", 0644);
	ecrit("filtre-essai", "deny *\nallow runtime/org.ztos.*\nallow app/org.ztos.Essai\n", 0644);
	gchar *fr = sous("essai.flatpakrepo"), *ft = sous("filtre-tout"), *fe = sous("filtre-essai");

	/* le dépôt : ajouté, puis son filtre remis ; un fichier absent */
	EGAL_ENTIER(zm_depot_ajoute(inst, "essai", fr, fe), 0);
	EGAL_ENTIER(zm_depot_ajoute(inst, "essai", fr, fe), 0);	/* déjà là : rien de cassé */
	gchar *absent = sous("absent.flatpakrepo");
	EGAL_ENTIER(zm_depot_ajoute(inst, "autre", absent, NULL), ENOENT);
	g_free(absent);
	{
		/* (essai seulement) un dépôt local sans clé : pas de vérification GPG */
		GFile *f = g_file_new_for_path(inst);
		FlatpakInstallation *i = flatpak_installation_new_for_path(f, TRUE, NULL, NULL);
		FlatpakRemote *r = flatpak_installation_get_remote_by_name(i, "essai", NULL, NULL);
		VRAI(r != NULL);
		if (r) {
			gchar *filtre = flatpak_remote_get_filter(r);
			VRAI(filtre && !strcmp(filtre, fe));
			g_free(filtre);
			flatpak_remote_set_gpg_verify(r, FALSE);
			VRAI(flatpak_installation_modify_remote(i, r, NULL, NULL));
			g_object_unref(r);
		}
		g_object_unref(i);
		g_object_unref(f);
	}

	struct zm_travaux *t = zm_travaux_cree(inst);
	VRAI(t != NULL);
	if (!t) return 2;
	VRAI(!zm_travaux_lance(t, ZM_INSTALLER, "pas-un-id", "essai", false));
	VRAI(!zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", "", false));

	/* installer : l'environnement puis l'appli ; une annulation d'avant ne compte pas */
	zm_travaux_annule(t);
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", "essai", false));
	VRAI(zm_travaux_occupe(t));
	VRAI(!zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Autre", "essai", false));	/* un à la fois */
	struct zm_avance a = attend(t);
	EGAL_ENTIER(a.erreur, 0);
	EGAL_ENTIER(a.operations, 2);
	EGAL_ENTIER(a.operation, 2);
	VRAI(!zm_travaux_occupe(t));
	VRAI(installee(inst, "org.ztos.Essai"));
	VRAI(existe("inst/exports/share/applications/org.ztos.Essai.desktop"));
	gchar *plat = g_strdup_printf("inst/runtime/org.ztos.Plateforme/%s/1/active", arch);
	VRAI(existe(plat));

	/* déjà installée */
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", "essai", false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, EEXIST);

	/* hors du filtre : refusée, rien d'installé */
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Autre", "essai", false));
	a = attend(t);
	VRAI(a.erreur != 0);
	VRAI(!installee(inst, "org.ztos.Autre"));
	/* le filtre élargi : elle s'installe */
	EGAL_ENTIER(zm_depot_ajoute(inst, "essai", fr, ft), 0);
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Autre", "essai", false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);
	EGAL_ENTIER(a.operations, 1);	/* l'environnement est déjà là */
	VRAI(installee(inst, "org.ztos.Autre"));

	/* mises à jour : aucune, puis une nouvelle version d'Essai */
	VRAI(zm_travaux_lance(t, ZM_CHERCHER_MAJ, NULL, NULL, false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);
	EGAL_ENTIER(a.n_maj, 0);
	ecrit("arbres/essai/files/bin/essai", "#!/bin/sh\necho essai 2\n", 0755);
	VRAI(commite(repo, ref_essai, "arbres/essai", meta_essai));
	VRAI(resume(repo));
	VRAI(zm_travaux_lance(t, ZM_CHERCHER_MAJ, NULL, NULL, false));
	a = attend(t);
	EGAL_ENTIER(a.n_maj, 1);
	VRAI(a.n_maj == 1 && !strcmp(a.maj[0], "org.ztos.Essai"));
	VRAI(zm_travaux_lance(t, ZM_METTRE_A_JOUR, "org.ztos.Essai", "essai", false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);
	gchar *bin = g_strdup_printf("%s/app/org.ztos.Essai/current/active/files/bin/essai", inst), *contenu = NULL;
	VRAI(g_file_get_contents(bin, &contenu, NULL, NULL) && strstr(contenu, "essai 2"));
	g_free(contenu);
	g_free(bin);
	VRAI(zm_travaux_lance(t, ZM_METTRE_A_JOUR, NULL, NULL, false));	/* toutes : rien à faire */
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);

	/* retirer avec les données ; l'environnement reste : Autre s'en sert */
	ecrit("maison/.var/app/org.ztos.Essai/data/partie", "x", 0644);
	VRAI(zm_travaux_lance(t, ZM_RETIRER, "org.ztos.Essai", NULL, true));
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);
	VRAI(!installee(inst, "org.ztos.Essai"));
	VRAI(!existe("maison/.var/app/org.ztos.Essai"));
	VRAI(!existe("inst/exports/share/applications/org.ztos.Essai.desktop"));
	VRAI(existe(plat));
	/* retirer sans les données ; l'environnement devenu inutile part aussi */
	ecrit("maison/.var/app/org.ztos.Autre/data/garde", "x", 0644);
	VRAI(zm_travaux_lance(t, ZM_RETIRER, "org.ztos.Autre", NULL, false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);
	VRAI(!installee(inst, "org.ztos.Autre"));
	VRAI(existe("maison/.var/app/org.ztos.Autre/data/garde"));
	VRAI(!existe(plat));
	/* retirer ce qui n'est pas installé */
	VRAI(zm_travaux_lance(t, ZM_RETIRER, "org.ztos.Autre", NULL, false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, ENOENT);

	/* annulé tout de suite : fini, annulé ou fait, jamais à moitié */
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", "essai", false));
	zm_travaux_annule(t);
	a = attend(t);
	VRAI(a.erreur == ECANCELED || a.erreur == 0);
	if (a.erreur == 0) VRAI(installee(inst, "org.ztos.Essai"));	/* trop rapide pour être annulé : fait en entier */
	/* après une annulation, le travail suivant n'est pas annulé */
	VRAI(zm_travaux_lance(t, ZM_CHERCHER_MAJ, NULL, NULL, false));
	a = attend(t);
	EGAL_ENTIER(a.erreur, 0);

	/* un dépôt inconnu */
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", "inconnu", false));
	a = attend(t);
	VRAI(a.erreur != 0);

	/* le catalogue de tous les dépôts (nom vide : Flathub et ceux de
	 * l'utilisateur) : une opération par dépôt en service, ici un seul */
	VRAI(zm_travaux_lance(t, ZM_CATALOGUE, NULL, "", false));
	a = attend(t);
	EGAL_ENTIER(a.operations, 1);
	VRAI(!strcmp(a.ref, "essai"));
	VRAI(a.vie >= 1);
	VRAI(!zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", NULL, false));	/* installer : un dépôt nommé */

	/* détruit pendant un travail */
	VRAI(zm_travaux_lance(t, ZM_RETIRER, "org.ztos.Essai", NULL, false));
	zm_travaux_detruit(t);

	g_object_unref(repo);
	g_free(plat); g_free(inst); g_free(url); g_free(repofile); g_free(fr); g_free(ft); g_free(fe);
	printf("test-travaux : %d contrôles, %d échec%s\n", ok + ko, ko, ko > 1 ? "s" : "");
	return ko != 0;
}
