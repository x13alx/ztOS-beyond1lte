// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store, tests du modèle : le filtre (sémantique de flatpak remote-add
// --filter), le catalogue AppStream (gzip, langues, descriptions des deux
// formes, icônes, convient au téléphone, arch), la recherche, les installées.
// Tout dans un dossier temporaire ; aucun réseau, aucun Flatpak.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <gio/gio.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <stdio.h>
#include <string.h>

#include "../zm-catalogue.h"

#ifndef FILTRE_LIVRE	/* par le Makefile commun : lancé depuis applis/ */
#define FILTRE_LIVRE "magasin/image/flathub.filtre"
#endif

static int ok, ko;
#define VRAI(c) do { if (c) ok++; else { ko++; printf("ÉCHEC %s:%d : %s\n", __FILE__, __LINE__, #c); } } while (0)
#define EGAL_TEXTE(a, b) do { const char *x_ = (a), *y_ = (b); \
	if (x_ && y_ && !strcmp(x_, y_)) ok++; \
	else { ko++; printf("ÉCHEC %s:%d : « %s » au lieu de « %s »\n", __FILE__, __LINE__, x_ ? x_ : "(nul)", y_); } } while (0)
#define EGAL_ENTIER(a, b) do { long long x_ = (a), y_ = (b); \
	if (x_ == y_) ok++; else { ko++; printf("ÉCHEC %s:%d : %lld au lieu de %lld\n", __FILE__, __LINE__, x_, y_); } } while (0)

static gchar *racine;

static gchar *chemin(const char *relatif) {
	return g_build_filename(racine, relatif, NULL);
}

static void ecrit(const char *relatif, const char *texte) {
	gchar *c = chemin(relatif), *d = g_path_get_dirname(c);
	g_mkdir_with_parents(d, 0755);
	g_file_set_contents(c, texte, -1, NULL);
	g_free(d);
	g_free(c);
}

static void ecrit_gz(const char *relatif, const char *texte) {
	gchar *c = chemin(relatif), *d = g_path_get_dirname(c);
	g_mkdir_with_parents(d, 0755);
	GFile *f = g_file_new_for_path(c);
	GOutputStream *brut = G_OUTPUT_STREAM(g_file_replace(f, NULL, FALSE, 0, NULL, NULL));
	GZlibCompressor *z = g_zlib_compressor_new(G_ZLIB_COMPRESSOR_FORMAT_GZIP, -1);
	GOutputStream *gz = g_converter_output_stream_new(brut, G_CONVERTER(z));
	g_output_stream_write_all(gz, texte, strlen(texte), NULL, NULL, NULL);
	g_output_stream_close(gz, NULL, NULL);
	g_object_unref(gz); g_object_unref(z); g_object_unref(brut); g_object_unref(f);
	g_free(d);
	g_free(c);
}

static void filtre(void) {
	struct zm_filtre f;
	gchar *c = chemin("filtre");
	EGAL_ENTIER(zm_filtre_lit(&f, c), ENOENT);
	ecrit("filtre",
		"# commentaire\n"
		"\n"
		"deny *\n"
		"allow runtime/org.freedesktop.*\n"
		"allow   app/org.gnome.Calculator\n"
		"allow org.signal.Signal/*/stable\n"
		"allow app/com.exemple.Bras/aarch64\n");
	EGAL_ENTIER(zm_filtre_lit(&f, c), 0);
	EGAL_ENTIER(f.n, 5);
	VRAI(zm_filtre_permet(&f, "app/org.gnome.Calculator/aarch64/stable"));
	VRAI(zm_filtre_permet(&f, "app/org.gnome.Calculator"));
	VRAI(!zm_filtre_permet(&f, "app/org.gnome.Calculator.Extra/aarch64/stable"));	/* le nom entier, pas un début */
	VRAI(!zm_filtre_permet(&f, "app/org.gnome.TextEditor/aarch64/stable"));
	VRAI(zm_filtre_permet(&f, "runtime/org.freedesktop.Platform/aarch64/24.08"));
	VRAI(zm_filtre_permet(&f, "runtime/org.freedesktop.Platform.GL.default/aarch64/24.08"));
	VRAI(!zm_filtre_permet(&f, "app/org.freedesktop.Bustle/aarch64/stable"));	/* runtime seulement */
	/* sans « app/ » ni « runtime/ » : les deux genres ; branche imposée */
	VRAI(zm_filtre_permet(&f, "app/org.signal.Signal/aarch64/stable"));
	VRAI(!zm_filtre_permet(&f, "app/org.signal.Signal/aarch64/beta"));
	VRAI(zm_filtre_permet(&f, "runtime/org.signal.Signal/x86_64/stable"));
	/* arch imposée */
	VRAI(zm_filtre_permet(&f, "app/com.exemple.Bras/aarch64/stable"));
	VRAI(!zm_filtre_permet(&f, "app/com.exemple.Bras/x86_64/stable"));
	zm_filtre_libere(&f);

	/* sans « deny » : tout est permis */
	ecrit("filtre", "allow app/x.y.Z\n");
	EGAL_ENTIER(zm_filtre_lit(&f, c), 0);
	VRAI(zm_filtre_permet(&f, "app/n.importe.Quoi/aarch64/stable"));
	zm_filtre_libere(&f);
	/* refus : mot inconnu, motif vide, trop de parties, caractère étrange */
	const char *mauvais[] = { "permit app/x\n", "deny\n", "allow app/a/b/c/d\n", "allow app/x;y\n", "deny * en trop\n" };
	for (size_t i = 0; i < sizeof(mauvais) / sizeof(*mauvais); i++) {
		ecrit("filtre", mauvais[i]);
		EGAL_ENTIER(zm_filtre_lit(&f, c), EINVAL);
		EGAL_ENTIER(f.n, 0);
	}
	g_free(c);

	/* le filtre livré dans l'image, lu tel quel */
	struct zm_filtre vrai;
	EGAL_ENTIER(zm_filtre_lit(&vrai, FILTRE_LIVRE), 0);
	VRAI(zm_filtre_permet(&vrai, "app/org.gnome.Calculator/aarch64/stable"));
	VRAI(zm_filtre_permet(&vrai, "app/com.brave.Browser/aarch64/stable"));
	VRAI(zm_filtre_permet(&vrai, "runtime/org.gnome.Platform/aarch64/48"));
	VRAI(!zm_filtre_permet(&vrai, "app/org.gnome.TextEditor/aarch64/stable"));
	zm_filtre_libere(&vrai);
}

static const char *CATALOGUE =
	"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
	"<components version=\"0.8\" origin=\"flathub\">\n"
	/* traduite par description entière, avec liste, icônes 64 et 128 */
	"  <component type=\"desktop-application\">\n"
	"    <id>org.gnome.Calculator</id>\n"
	"    <name>Calculator</name>\n"
	"    <name xml:lang=\"fr\">Calculatrice</name>\n"
	"    <name xml:lang=\"de\">Taschenrechner</name>\n"
	"    <summary>Perform arithmetic</summary>\n"
	"    <summary xml:lang=\"fr\">Effectuer des calculs</summary>\n"
	"    <developer_name>The GNOME Project</developer_name>\n"
	"    <project_license>GPL-3.0+</project_license>\n"
	"    <description><p>A calculator.</p></description>\n"
	"    <description xml:lang=\"fr\"><p>Une   calculatrice\n      simple.</p><ul><li>Bases</li><li>Unités</li></ul></description>\n"
	"    <icon type=\"cached\" height=\"64\" width=\"64\">org.gnome.Calculator.png</icon>\n"
	"    <icon type=\"cached\" height=\"128\" width=\"128\">org.gnome.Calculator.png</icon>\n"
	"    <icon type=\"remote\" height=\"128\" width=\"128\">https://exemple/c.png</icon>\n"
	"    <bundle type=\"flatpak\">app/org.gnome.Calculator/aarch64/stable</bundle>\n"
	"    <recommends><control>touch</control></recommends>\n"
	"    <releases><release version=\"48\"><size type=\"download\">2000000</size><size type=\"installed\">7000000</size></release></releases>\n"
	"  </component>\n"
	/* traduite paragraphe par paragraphe (forme metainfo), téléphone par Purism */
	"  <component type=\"desktop-application\">\n"
	"    <id>com.brave.Browser</id>\n"
	"    <name>Brave</name>\n"
	"    <summary>Web browser</summary>\n"
	"    <summary xml:lang=\"fr_FR\">Navigateur web</summary>\n"
	"    <summary xml:lang=\"fr\">Navigateur</summary>\n"
	"    <description><p>Fast.</p><p xml:lang=\"fr\">Rapide.</p><p>Private.</p><p xml:lang=\"fr\">Privé.</p><p xml:lang=\"it\">Veloce.</p></description>\n"
	"    <icon type=\"cached\" height=\"64\" width=\"64\">com.brave.Browser.png</icon>\n"
	"    <bundle type=\"flatpak\">app/com.brave.Browser/aarch64/stable</bundle>\n"
	"    <custom><value key=\"Purism::form_factor\">mobile</value></custom>\n"
	"  </component>\n"
	/* hors du filtre */
	"  <component type=\"desktop-application\">\n"
	"    <id>org.gnome.TextEditor</id><name>Text Editor</name><summary>Edit text</summary>\n"
	"    <bundle type=\"flatpak\">app/org.gnome.TextEditor/aarch64/stable</bundle>\n"
	"  </component>\n"
	/* une autre arch seulement */
	"  <component type=\"desktop-application\">\n"
	"    <id>org.exemple.Pc</id><name>Pc</name>\n"
	"    <bundle type=\"flatpak\">app/org.exemple.Pc/x86_64/stable</bundle>\n"
	"  </component>\n"
	/* pas une appli */
	"  <component type=\"runtime\">\n"
	"    <id>org.gnome.Platform</id><name>GNOME</name>\n"
	"    <bundle type=\"flatpak\">runtime/org.gnome.Platform/aarch64/48</bundle>\n"
	"  </component>\n"
	/* sans nom : écartée */
	"  <component type=\"desktop-application\">\n"
	"    <id>org.exemple.SansNom</id>\n"
	"  </component>\n"
	/* une extension qui se dit appli (« Sonobus VST3 », vu par x13alx sur le
	 * téléphone) : référence runtime/…, permise par le filtre, écartée */
	"  <component type=\"desktop-application\">\n"
	"    <id>org.freedesktop.LinuxAudio.Plugins.SonobusVST3</id><name>Sonobus VST3</name><summary>Plugin</summary>\n"
	"    <bundle type=\"flatpak\">runtime/org.freedesktop.LinuxAudio.Plugins.SonobusVST3/aarch64/24.08</bundle>\n"
	"  </component>\n"
	/* « &amp; » et accents dans le nom ; sans bundle : arch du téléphone */
	"  <component type=\"desktop-application\">\n"
	"    <id>org.exemple.Ecole</id><name>École &amp; Cie</name><summary>Cours de résumé</summary>\n"
	"  </component>\n"
	"</components>\n";

static void catalogue(void) {
	struct zm_filtre f;
	ecrit("filtre2", "deny *\nallow app/org.gnome.Calculator\nallow app/com.brave.Browser\nallow app/org.exemple.*\nallow runtime/org.freedesktop.*\n");
	EGAL_ENTIER(zm_filtre_lit(&f, chemin("filtre2")), 0);
	ecrit_gz("fp/appstream/flathub/aarch64/active/appstream.xml.gz", CATALOGUE);
	ecrit("fp/appstream/flathub/aarch64/active/icons/64x64/org.gnome.Calculator.png", "png");
	ecrit("fp/appstream/flathub/aarch64/active/icons/128x128/org.gnome.Calculator.png", "png");
	gchar *fp = chemin("fp");
	gchar *cat = zm_chemin_catalogue(fp, "flathub", "aarch64"), *ico = zm_chemin_icones(fp, "flathub", "aarch64");

	struct zm_catalogue c;
	EGAL_ENTIER(zm_catalogue_lit(&c, cat, ico, "fr_FR.UTF-8", "aarch64", &f), 0);
	EGAL_ENTIER(c.lues, 7);	/* sept composants « desktop-application » */
	EGAL_ENTIER(c.n, 3);	/* Calculatrice, Brave, École ; ni l'éditeur, ni Pc, ni le runtime, ni le sans-nom, ni l'extension */
	VRAI(zm_catalogue_trouve(&c, "org.freedesktop.LinuxAudio.Plugins.SonobusVST3") == NULL);
	/* triées par nom : Brave, Calculatrice, École */
	EGAL_TEXTE(c.applis[0].id, "com.brave.Browser");
	EGAL_TEXTE(c.applis[1].id, "org.gnome.Calculator");
	EGAL_TEXTE(c.applis[2].nom, "École & Cie");
	const struct zm_appli *a = zm_catalogue_trouve(&c, "org.gnome.Calculator");
	VRAI(a != NULL);
	if (a) {
		EGAL_TEXTE(a->nom, "Calculatrice");
		EGAL_TEXTE(a->resume, "Effectuer des calculs");
		EGAL_TEXTE(a->description, "Une calculatrice simple.\n\n• Bases\n• Unités");
		EGAL_TEXTE(a->licence, "GPL-3.0+");
		EGAL_TEXTE(a->developpeur, "The GNOME Project");
		VRAI(a->icone && g_str_has_suffix(a->icone, "/128x128/org.gnome.Calculator.png"));
		VRAI(a->telephone);
		EGAL_ENTIER(a->telechargement, 2000000);
		EGAL_ENTIER(a->installe, 7000000);
		EGAL_TEXTE(a->bundle, "app/org.gnome.Calculator/aarch64/stable");
	}
	a = zm_catalogue_trouve(&c, "com.brave.Browser");
	VRAI(a != NULL);
	if (a) {
		EGAL_TEXTE(a->resume, "Navigateur web");	/* fr_FR exact avant fr */
		EGAL_TEXTE(a->description, "Rapide.\n\nPrivé.");	/* paragraphes en français seulement */
		VRAI(a->icone == NULL);	/* fichier absent du cache */
		VRAI(a->telephone);
	}
	a = zm_catalogue_trouve(&c, "org.exemple.Ecole");
	VRAI(a && !a->telephone && a->description == NULL && a->icone == NULL);
	VRAI(a && !strcmp(a->bundle, "app/org.exemple.Ecole/aarch64/stable"));
	VRAI(zm_catalogue_trouve(&c, "org.gnome.TextEditor") == NULL);

	/* recherche : sans casse ni accents ; nom avant résumé avant identifiant */
	int r[8];
	EGAL_ENTIER(zm_cherche(&c, "CALCUL", r, 8), 1);
	EGAL_TEXTE(c.applis[r[0]].id, "org.gnome.Calculator");
	EGAL_ENTIER(zm_cherche(&c, "ecole", r, 8), 1);
	EGAL_ENTIER(zm_cherche(&c, "resume", r, 8), 1);	/* dans le résumé « Cours de résumé » */
	EGAL_ENTIER(zm_cherche(&c, "nav", r, 8), 1);
	EGAL_ENTIER(zm_cherche(&c, "brave navigateur", r, 8), 1);	/* plusieurs mots : tous */
	EGAL_ENTIER(zm_cherche(&c, "brave calcul", r, 8), 0);
	EGAL_ENTIER(zm_cherche(&c, "  ", r, 8), 0);
	EGAL_ENTIER(zm_cherche(&c, "gnome", r, 8), 1);	/* par l'identifiant */
	EGAL_ENTIER(zm_cherche(&c, "e", r, 8), 3);
	EGAL_ENTIER(zm_cherche(&c, "e", r, 2), 2);	/* plafond */
	/* « c » : début du nom (Calculatrice) avant milieu du nom (École & Cie) avant le reste */
	EGAL_ENTIER(zm_cherche(&c, "c", r, 8), 3);
	EGAL_TEXTE(c.applis[r[0]].id, "org.gnome.Calculator");
	EGAL_TEXTE(c.applis[r[1]].id, "org.exemple.Ecole");
	zm_catalogue_libere(&c);

	/* sans langue : non traduit ; sans filtre : tout ce qui est pour aarch64 */
	EGAL_ENTIER(zm_catalogue_lit(&c, cat, NULL, NULL, "aarch64", NULL), 0);
	EGAL_ENTIER(c.n, 4);
	a = zm_catalogue_trouve(&c, "org.gnome.Calculator");
	VRAI(a && !strcmp(a->nom, "Calculator") && !strcmp(a->description, "A calculator.") && !a->icone);
	a = zm_catalogue_trouve(&c, "com.brave.Browser");
	VRAI(a && !strcmp(a->description, "Fast.\n\nPrivate."));
	zm_catalogue_libere(&c);
	/* autre langue absente : non traduit */
	EGAL_ENTIER(zm_catalogue_lit(&c, cat, NULL, "pt_BR", "aarch64", &f), 0);
	a = zm_catalogue_trouve(&c, "org.gnome.Calculator");
	VRAI(a && !strcmp(a->nom, "Calculator"));
	zm_catalogue_libere(&c);
	/* x86_64 : seulement Pc (filtre « org.exemple.* ») et École (sans bundle) */
	EGAL_ENTIER(zm_catalogue_lit(&c, cat, NULL, "fr", "x86_64", &f), 0);
	EGAL_ENTIER(c.n, 2);
	zm_catalogue_libere(&c);

	/* en clair aussi ; absent ; XML abîmé */
	ecrit("clair.xml", CATALOGUE);
	EGAL_ENTIER(zm_catalogue_lit(&c, chemin("clair.xml"), NULL, "fr", "aarch64", &f), 0);
	EGAL_ENTIER(c.n, 3);
	zm_catalogue_libere(&c);
	EGAL_ENTIER(zm_catalogue_lit(&c, chemin("absent.xml.gz"), NULL, "fr", "aarch64", &f), ENOENT);
	ecrit("abime.xml", "<components><component type=\"desktop-application\"><id>x</id></componen>");
	EGAL_ENTIER(zm_catalogue_lit(&c, chemin("abime.xml"), NULL, "fr", "aarch64", &f), EINVAL);
	EGAL_ENTIER(c.n, 0);
	ecrit("pas-gz.xml.gz", "ceci n'est pas du gzip");
	VRAI(zm_catalogue_lit(&c, chemin("pas-gz.xml.gz"), NULL, "fr", "aarch64", &f) != 0);
	EGAL_ENTIER(c.n, 0);

	zm_filtre_libere(&f);
	g_free(cat);
	g_free(ico);
	g_free(fp);
}

static void installees(void) {
	char **ids;
	gchar *fp = chemin("fp2");
	EGAL_ENTIER(zm_installees(fp, &ids), 0);
	VRAI(ids == NULL);
	ecrit("fp2/app/org.gnome.Calculator/aarch64/stable/active/metadata", "[Application]\n");
	ecrit("fp2/app/com.brave.Browser/aarch64/stable/active/metadata", "[Application]\n");
	ecrit("fp2/app/org.a.Moitie/aarch64/stable/active/metadata", "");	/* sans « current » : pas installée */
	gchar *cible = chemin("fp2/app/org.gnome.Calculator/current");
	VRAI(symlink("aarch64/stable", cible) == 0);
	g_free(cible);
	cible = chemin("fp2/app/com.brave.Browser/current");
	VRAI(symlink("aarch64/stable", cible) == 0);
	g_free(cible);
	EGAL_ENTIER(zm_installees(fp, &ids), 2);
	if (ids) {
		EGAL_TEXTE(ids[0], "com.brave.Browser");
		EGAL_TEXTE(ids[1], "org.gnome.Calculator");
	}
	zm_ids_libere(ids, 2);
	g_free(fp);

	g_setenv("XDG_DATA_HOME", racine, TRUE);
	gchar *d = zm_dossier_flatpak(), *attendu = chemin("flatpak");
	EGAL_TEXTE(d, attendu);
	g_free(d);
	g_free(attendu);
}

int main(void) {
	racine = g_dir_make_tmp("zm-test-XXXXXX", NULL);
	if (!racine) return 2;
	filtre();
	catalogue();
	installees();
	/* le dossier temporaire est laissé à TMPDIR, vidé par le lanceur */
	g_free(racine);
	printf("test-catalogue : %d contrôles, %d échec%s\n", ok + ko, ko, ko > 1 ? "s" : "");
	return ko != 0;
}
