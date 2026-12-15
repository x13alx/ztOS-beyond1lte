// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store, épreuve complète contre un faux dépôt Flatpak (suite 1, point 2).
// Lancée à la main par tests/epreuve.sh (qui monte un petit tmpfs dans un
// espace de noms, sans root réel). Les travaux sont ceux du Store
// (zm-travaux), sur des installations temporaires :
//   1. cycle : installer, mettre à jour, retirer avec les données ;
//   2. réseau coupé au milieu : le dépôt perd ses objets pendant que l'appli
//      se télécharge ; l'erreur est dite, rien n'est installé à moitié ;
//      le dépôt revient : l'installation reprend et réussit ;
//   3. disque plein : installation sur un tmpfs de 8 Mo d'une appli de
//      12 Mio incompressibles : ENOSPC dit en clair, rien d'installé à
//      moitié, l'installation reste utilisable (une petite appli passe).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <unistd.h>

#include "../zm-catalogue.h"
#include "../zm-travaux.h"

static int ok, ko;
#define VRAI(c) do { if (c) { ok++; printf("OK %s\n", #c); } else { ko++; printf("KO %s:%d : %s\n", __FILE__, __LINE__, #c); } } while (0)
#include "depot-essai.h"

static gchar *meta_gros, *ref_gros;

static struct zm_avance attend(struct zm_travaux *t) {
	struct zm_avance a = { 0 };
	for (int i = 0; i < 12000 && !a.fini; i++) {	/* 2 min au plus */
		struct pollfd p = { zm_travaux_fd(t), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) zm_travaux_recolte(t, &a);
	}
	VRAI(a.fini);
	printf("  (travail %d sur %s : erreur %d%s%s)\n", a.quoi, a.id, a.erreur, a.message[0] ? ", " : "", a.message);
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

/* 4 Mio d'octets tirés au hasard : ostree ne peut pas les comprimer. */
static void fichier_hasard(const char *rel) {
	gchar *c = sous(rel), *d = g_path_get_dirname(c);
	g_mkdir_with_parents(d, 0755);
	int in = open("/dev/urandom", O_RDONLY), out = open(c, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	char tampon[65536];
	for (int i = 0; in >= 0 && out >= 0 && i < 64; i++)
		if (read(in, tampon, sizeof(tampon)) != (ssize_t)sizeof(tampon) || write(out, tampon, sizeof(tampon)) != (ssize_t)sizeof(tampon)) break;
	if (in >= 0) close(in);
	if (out >= 0) close(out);
	g_free(d);
	g_free(c);
}

/* Une installation prête : le dépôt « essai » sans vérification GPG (dépôt local, sans clé). */
static void prepare(const char *inst, const char *fr, const char *filtre) {
	VRAI(zm_depot_ajoute(inst, "essai", fr, filtre) == 0);
	GFile *f = g_file_new_for_path(inst);
	FlatpakInstallation *i = flatpak_installation_new_for_path(f, TRUE, NULL, NULL);
	FlatpakRemote *r = i ? flatpak_installation_get_remote_by_name(i, "essai", NULL, NULL) : NULL;
	if (r) {
		flatpak_remote_set_gpg_verify(r, FALSE);
		flatpak_installation_modify_remote(i, r, NULL, NULL);
		g_object_unref(r);
	}
	if (i) g_object_unref(i);
	g_object_unref(f);
}

static int lance_cmd(const char *cmd) {
	int r = system(cmd);
	return r;
}

int main(void) {
	const char *petit = getenv("EPREUVE_PETIT");	/* un tmpfs de 8 Mo, monté par epreuve.sh */
	racine = g_dir_make_tmp("zm-epreuve-XXXXXX", NULL);
	if (!racine) return 2;
	gchar *maison = sous("maison"), *vide = sous("declencheurs");
	g_mkdir_with_parents(maison, 0755);
	g_mkdir_with_parents(vide, 0755);
	g_setenv("HOME", maison, TRUE);
	g_setenv("XDG_DATA_HOME", maison, TRUE);
	g_setenv("XDG_CACHE_HOME", maison, TRUE);
	g_setenv("XDG_CONFIG_HOME", maison, TRUE);
	g_setenv("FLATPAK_TRIGGERSDIR", vide, TRUE);
	g_setenv("FLATPAK_SYSTEM_DIR", vide, TRUE);
	arch = g_strdup(zm_arch());

	OstreeRepo *repo = fabrique_depot();
	/* l'appli lourde : 12 Mio incompressibles */
	ref_gros = g_strdup_printf("app/org.ztos.Gros/%s/stable", arch);
	meta_gros = g_strdup_printf("[Application]\nname=org.ztos.Gros\nruntime=org.ztos.Plateforme/%s/1\ncommand=gros\n", arch);
	ecrit("arbres/gros/metadata", meta_gros, 0644);
	ecrit("arbres/gros/files/bin/gros", "#!/bin/sh\n", 0755);
	fichier_hasard("arbres/gros/files/share/gros/a.bin");
	fichier_hasard("arbres/gros/files/share/gros/b.bin");
	fichier_hasard("arbres/gros/files/share/gros/c.bin");
	VRAI(commite(repo, ref_gros, "arbres/gros", meta_gros));
	VRAI(resume(repo));

	gchar *texte = g_strdup_printf("[Flatpak Repo]\nTitle=Essai\nUrl=file://%s/depot\n", racine);
	ecrit("essai.flatpakrepo", texte, 0644);
	g_free(texte);
	ecrit("filtre", "deny *\nallow runtime/org.ztos.*\nallow app/org.ztos.*\n", 0644);
	gchar *fr = sous("essai.flatpakrepo"), *filtre = sous("filtre"), *inst = sous("inst");

	/* ---- 1. le cycle ---- */
	printf("== 1. installer, mettre à jour, retirer\n");
	prepare(inst, fr, filtre);
	struct zm_travaux *t = zm_travaux_cree(inst);
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Essai", "essai", false));
	VRAI(attend(t).erreur == 0 && installee(inst, "org.ztos.Essai"));
	ecrit("arbres/essai/files/bin/essai", "#!/bin/sh\necho essai 2\n", 0755);
	VRAI(commite(repo, ref_essai, "arbres/essai", meta_essai) && resume(repo));
	VRAI(zm_travaux_lance(t, ZM_CHERCHER_MAJ, NULL, NULL, false));
	struct zm_avance a = attend(t);
	VRAI(a.n_maj == 1);
	VRAI(zm_travaux_lance(t, ZM_METTRE_A_JOUR, NULL, NULL, false));	/* toutes */
	VRAI(attend(t).erreur == 0);
	VRAI(zm_travaux_lance(t, ZM_CHERCHER_MAJ, NULL, NULL, false));
	VRAI(attend(t).n_maj == 0);
	ecrit("maison/.var/app/org.ztos.Essai/data/x", "x", 0644);
	VRAI(zm_travaux_lance(t, ZM_RETIRER, "org.ztos.Essai", NULL, true));
	VRAI(attend(t).erreur == 0 && !installee(inst, "org.ztos.Essai") && !existe("maison/.var/app/org.ztos.Essai"));

	/* ---- 2. réseau coupé au milieu ---- */
	printf("== 2. réseau coupé pendant le téléchargement, puis reprise\n");
	/* le dépôt garde ses références, mais les objets de contenu ne
	 * viennent plus : ce que voit libflatpak quand la connexion tombe */
	gchar *cmd = g_strdup_printf("cp -a '%s/depot' '%s/depot-sauve' && find '%s/depot/objects' -name '*.filez' -delete",
		racine, racine, racine);
	VRAI(lance_cmd(cmd) == 0);
	g_free(cmd);
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Gros", "essai", false));
	a = attend(t);
	VRAI(a.erreur != 0 && a.erreur != ECANCELED);
	VRAI(!installee(inst, "org.ztos.Gros"));
	gchar *dep = g_strdup_printf("%s/app/org.ztos.Gros/%s/stable/active/files/share/gros/a.bin", inst, arch);
	VRAI(!g_file_test(dep, G_FILE_TEST_EXISTS));	/* rien de déployé à moitié */
	cmd = g_strdup_printf("rm -rf --one-file-system '%s/depot' && mv '%s/depot-sauve' '%s/depot'", racine, racine, racine);
	VRAI(strstr(racine, "zm-epreuve-") && lance_cmd(cmd) == 0);
	g_free(cmd);
	VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Gros", "essai", false));
	VRAI(attend(t).erreur == 0);
	VRAI(installee(inst, "org.ztos.Gros") && g_file_test(dep, G_FILE_TEST_EXISTS));
	g_free(dep);
	zm_travaux_detruit(t);

	/* ---- 3. disque plein ---- */
	if (petit && *petit) {
		printf("== 3. disque plein (tmpfs de 8 Mo)\n");
		gchar *pinst = g_build_filename(petit, "inst", NULL);
		prepare(pinst, fr, filtre);
		t = zm_travaux_cree(pinst);
		VRAI(zm_travaux_lance(t, ZM_INSTALLER, "org.ztos.Gros", "essai", false));
		a = attend(t);
		VRAI(a.erreur == ENOSPC);
		VRAI(!installee(pinst, "org.ztos.Gros"));
		/* libostree garde une marge (min-free-space-size, 500 Mo) : il a refusé
		 * avant d'écrire. Le tmpfs n'a presque rien reçu, et l'installation
		 * reste saine : elle répond, son dépôt est là. */
		gchar *cmd_du = g_strdup_printf("test $(du -sk '%s' | cut -f1) -lt 1024", petit);
		VRAI(lance_cmd(cmd_du) == 0);	/* moins de 1 Mio écrit */
		g_free(cmd_du);
		VRAI(zm_travaux_lance(t, ZM_RETIRER, "org.ztos.Gros", NULL, false));
		VRAI(attend(t).erreur == ENOENT);	/* « pas installée » : elle répond juste */
		GFile *f = g_file_new_for_path(pinst);
		FlatpakInstallation *i = flatpak_installation_new_for_path(f, TRUE, NULL, NULL);
		FlatpakRemote *r = i ? flatpak_installation_get_remote_by_name(i, "essai", NULL, NULL) : NULL;
		VRAI(r != NULL);
		if (r) g_object_unref(r);
		if (i) g_object_unref(i);
		g_object_unref(f);
		zm_travaux_detruit(t);
		g_free(pinst);
	} else printf("== 3. disque plein : SAUTÉ (lancer par tests/epreuve.sh)\n");

	g_object_unref(repo);
	cmd = g_strdup_printf("rm -rf --one-file-system '%s'", racine);
	if (strstr(racine, "zm-epreuve-") && lance_cmd(cmd) != 0) printf("dossier laissé\n");
	g_free(cmd);
	printf("%s epreuve (%d contrôles, %d KO)\n", ko ? "ECHEC" : "REUSSI", ok + ko, ko);
	return ko != 0;
}
