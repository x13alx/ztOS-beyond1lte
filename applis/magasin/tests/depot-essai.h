// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store, tests : un dépôt Flatpak local fabriqué par libostree (un
// environnement, deux applis, résumé avec « xa.cache » comme flatpak
// build-update-repo), pour test-travaux.c et test-ecran.c. À inclure après
// la définition de VRAI ; `racine` et `arch` sont à poser par le test.
#ifndef DEPOT_ESSAI_H
#define DEPOT_ESSAI_H

#include <flatpak.h>
#include <glib/gstdio.h>
#include <ostree.h>
#include <stdio.h>
#include <string.h>

static gchar *racine, *arch;

static gchar *sous(const char *rel) { return g_build_filename(racine, rel, NULL); }

static void ecrit(const char *rel, const char *texte, int mode) {
	gchar *c = sous(rel), *d = g_path_get_dirname(c);
	g_mkdir_with_parents(d, 0755);
	g_file_set_contents(c, texte, -1, NULL);
	g_chmod(c, mode);
	g_free(d);
	g_free(c);
}

static bool existe(const char *rel) {
	gchar *c = sous(rel);
	bool e = g_file_test(c, G_FILE_TEST_EXISTS);
	g_free(c);
	return e;
}

/* ---- le dépôt local ---- */

struct entree { const char *ref, *metadata; };
static struct entree entrees[8];	/* refs du dépôt, pour le résumé */
static int n_entrees;

static bool commite(OstreeRepo *repo, const char *ref, const char *arbre, const char *metadata) {
	GError *e = NULL;
	gchar *dossier = sous(arbre);
	GFile *d = g_file_new_for_path(dossier);
	OstreeMutableTree *mtree = ostree_mutable_tree_new();
	OstreeRepoCommitModifier *mod = ostree_repo_commit_modifier_new(
		OSTREE_REPO_COMMIT_MODIFIER_FLAGS_CANONICAL_PERMISSIONS, NULL, NULL, NULL);
	GFile *rac = NULL;
	gchar *somme = NULL;
	bool bon = ostree_repo_prepare_transaction(repo, NULL, NULL, &e) &&
		ostree_repo_write_directory_to_mtree(repo, d, mtree, mod, NULL, &e) &&
		ostree_repo_write_mtree(repo, mtree, &rac, NULL, &e);
	if (bon) {
		GVariantBuilder b;
		g_variant_builder_init(&b, G_VARIANT_TYPE("a{sv}"));
		g_variant_builder_add(&b, "{sv}", "xa.metadata", g_variant_new_string(metadata));
		const char *refs[] = { ref, NULL };
		g_variant_builder_add(&b, "{sv}", "ostree.ref-binding", g_variant_new_strv(refs, -1));
		bon = ostree_repo_write_commit(repo, NULL, "essai", NULL, g_variant_builder_end(&b),
				OSTREE_REPO_FILE(rac), &somme, NULL, &e);
	}
	if (bon) {
		ostree_repo_transaction_set_ref(repo, NULL, ref, somme);
		bon = ostree_repo_commit_transaction(repo, NULL, NULL, &e);
	}
	if (!bon) printf("commit %s : %s\n", ref, e ? e->message : "?");
	g_clear_error(&e);
	g_free(somme);
	if (rac) g_object_unref(rac);
	ostree_repo_commit_modifier_unref(mod);
	g_object_unref(mtree);
	g_object_unref(d);
	g_free(dossier);
	/* garder l'entrée pour le résumé */
	int i = 0;
	while (i < n_entrees && strcmp(entrees[i].ref, ref)) i++;
	if (i == n_entrees) n_entrees++;
	entrees[i] = (struct entree){ ref, metadata };
	return bon;
}

/* Le résumé, avec le cache que Flatpak lit (« xa.cache » : ref → tailles et metadata). */
static bool resume(OstreeRepo *repo) {
	GVariantBuilder cache, extra;
	g_variant_builder_init(&cache, G_VARIANT_TYPE("a{s(tts)}"));
	for (int i = 0; i < n_entrees; i++)
		g_variant_builder_add(&cache, "{s(tts)}", entrees[i].ref, GUINT64_TO_BE((guint64)4096),
				GUINT64_TO_BE((guint64)1024), entrees[i].metadata);
	g_variant_builder_init(&extra, G_VARIANT_TYPE("a{sv}"));
	g_variant_builder_add(&extra, "{sv}", "xa.cache", g_variant_new_variant(g_variant_builder_end(&cache)));
	GError *e = NULL;
	bool bon = ostree_repo_regenerate_summary(repo, g_variant_builder_end(&extra), NULL, &e);
	if (!bon) printf("résumé : %s\n", e ? e->message : "?");
	g_clear_error(&e);
	return bon;
}

static gchar *meta_plateforme, *meta_essai, *meta_autre;
static gchar *ref_plateforme, *ref_essai, *ref_autre;

static OstreeRepo *fabrique_depot(void) {
	gchar *chemin = sous("depot");
	GFile *f = g_file_new_for_path(chemin);
	OstreeRepo *repo = ostree_repo_new(f);
	GError *e = NULL;
	if (!ostree_repo_create(repo, OSTREE_REPO_MODE_ARCHIVE, NULL, &e)) {
		printf("dépôt : %s\n", e->message);
		g_clear_error(&e);
	}
	g_object_unref(f);
	g_free(chemin);

	ref_plateforme = g_strdup_printf("runtime/org.ztos.Plateforme/%s/1", arch);
	ref_essai = g_strdup_printf("app/org.ztos.Essai/%s/stable", arch);
	ref_autre = g_strdup_printf("app/org.ztos.Autre/%s/stable", arch);
	meta_plateforme = g_strdup_printf("[Runtime]\nname=org.ztos.Plateforme\nruntime=org.ztos.Plateforme/%s/1\n", arch);
	meta_essai = g_strdup_printf("[Application]\nname=org.ztos.Essai\nruntime=org.ztos.Plateforme/%s/1\ncommand=essai\n", arch);
	meta_autre = g_strdup_printf("[Application]\nname=org.ztos.Autre\nruntime=org.ztos.Plateforme/%s/1\ncommand=autre\n", arch);

	ecrit("arbres/plateforme/metadata", meta_plateforme, 0644);
	ecrit("arbres/plateforme/files/lib/rien", "plateforme\n", 0644);
	ecrit("arbres/essai/metadata", meta_essai, 0644);
	ecrit("arbres/essai/files/bin/essai", "#!/bin/sh\necho essai 1\n", 0755);
	ecrit("arbres/essai/files/share/applications/org.ztos.Essai.desktop",
		"[Desktop Entry]\nType=Application\nName=Essai\nExec=essai\n", 0644);
	/* ce que flatpak build-finish prépare : les fichiers exportés */
	ecrit("arbres/essai/export/share/applications/org.ztos.Essai.desktop",
		"[Desktop Entry]\nType=Application\nName=Essai\nExec=flatpak run org.ztos.Essai\n", 0644);
	ecrit("arbres/autre/metadata", meta_autre, 0644);
	ecrit("arbres/autre/files/bin/autre", "#!/bin/sh\necho autre\n", 0755);
	VRAI(commite(repo, ref_plateforme, "arbres/plateforme", meta_plateforme));
	VRAI(commite(repo, ref_essai, "arbres/essai", meta_essai));
	VRAI(commite(repo, ref_autre, "arbres/autre", meta_autre));
	VRAI(resume(repo));
	return repo;
}

#endif
