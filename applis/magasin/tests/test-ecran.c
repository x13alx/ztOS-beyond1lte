// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/magasin/tests : le Store entier, sans écran ni réseau. Un
 * dépôt Flatpak local (depot-essai.h), son catalogue AppStream et une icône,
 * une installation temporaire ; puis les pages rendues en PNG dans
 * ZC_TEST_SORTIE et les gestes passés par les rappels du cœur : installer,
 * chercher, désinstaller avec les données ; et le Store sans Flatpak.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <gio/gio.h>
#include <poll.h>
#include <stdlib.h>
#include "magasin.h"
#include "zm-liste.h"

static int ok, ko;
#define VRAI(c) do { if (c) { ok++; printf("OK %s\n", #c); } else { ko++; printf("KO %s:%d : %s\n", __FILE__, __LINE__, #c); } } while (0)
#define EGAL_ENTIER(a, b) do { long long x_ = (a), y_ = (b); if (x_ == y_) { ok++; printf("OK %s\n", #a); } \
	else { ko++; printf("KO %s:%d : %s = %lld, attendu %lld\n", __FILE__, __LINE__, #a, x_, y_); } } while (0)
#include "depot-essai.h"

static void ecrit_gz(const char *chemin, const char *texte) {
	gchar *d = g_path_get_dirname(chemin);
	g_mkdir_with_parents(d, 0755);
	GFile *f = g_file_new_for_path(chemin);
	GOutputStream *brut = G_OUTPUT_STREAM(g_file_replace(f, NULL, FALSE, 0, NULL, NULL));
	GZlibCompressor *z = g_zlib_compressor_new(G_ZLIB_COMPRESSOR_FORMAT_GZIP, -1);
	GOutputStream *gz = g_converter_output_stream_new(brut, G_CONVERTER(z));
	g_output_stream_write_all(gz, texte, strlen(texte), NULL, NULL, NULL);
	g_output_stream_close(gz, NULL, NULL);
	g_object_unref(gz); g_object_unref(z); g_object_unref(brut); g_object_unref(f);
	g_free(d);
}

/* Une icône d'essai : un carré vert avec un rond blanc. */
static void icone_png(const char *chemin) {
	gchar *d = g_path_get_dirname(chemin);
	g_mkdir_with_parents(d, 0755);
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 64, 64);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 0.2, 0.6, 0.3);
	cairo_paint(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_arc(cr, 32, 32, 18, 0, 6.3);
	cairo_fill(cr);
	cairo_destroy(cr);
	cairo_surface_write_to_png(s, chemin);
	cairo_surface_destroy(s);
	g_free(d);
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
	if (zmc_render_png(&magasin_appli, page, 664, chemin) != 0) return false;
	cairo_surface_t *s = cairo_image_surface_create_from_png(chemin);
	bool bon = cairo_surface_status(s) == CAIRO_STATUS_SUCCESS && cairo_image_surface_get_width(s) == largeur() * 4;
	cairo_surface_destroy(s);
	return bon;
}

static void attend(void) {
	for (int i = 0; i < 3000 && mg.travail; i++) {
		struct pollfd p = { zm_travaux_fd(mg.travaux), POLLIN, 0 };
		if (poll(&p, 1, 10) > 0) magasin_recolte();
	}
	VRAI(!mg.travail);
	if (mg.avance.erreur) printf("  (erreur %d : %s)\n", mg.avance.erreur, mg.avance.message);
}

static int rang_de(const char *id) {
	for (int r = 0; r < mg.n_liste; r++)
		if (!strcmp(mg.cat.applis[mg.liste[r]].id, id)) return r;
	return -1;
}

int main(void) {
	racine = g_dir_make_tmp("zm-ecran-XXXXXX", NULL);
	if (!racine) return 2;
	gchar *maison = sous("maison"), *vide = sous("declencheurs");
	g_mkdir_with_parents(maison, 0755);
	g_mkdir_with_parents(vide, 0755);
	g_setenv("HOME", maison, TRUE);
	g_setenv("XDG_DATA_HOME", maison, TRUE);
	gchar *config_maison = g_build_filename(maison, ".config", NULL);
	g_setenv("XDG_CONFIG_HOME", config_maison, TRUE);
	g_free(config_maison);
	g_setenv("XDG_CACHE_HOME", maison, TRUE);
	g_setenv("FLATPAK_TRIGGERSDIR", vide, TRUE);
	g_setenv("FLATPAK_SYSTEM_DIR", vide, TRUE);
	ecrit("maison/.config/ztmetro/config", "language = fr\n", 0644);
	arch = g_strdup(zm_arch());

	OstreeRepo *repo = fabrique_depot();
	gchar *inst = sous("inst"), *partage = sous("partage");
	gchar *texte = g_strdup_printf("[Flatpak Repo]\nTitle=Essai\nUrl=file://%s/depot\n", racine);
	ecrit("partage/essai.flatpakrepo", texte, 0644);
	g_free(texte);
	ecrit("partage/essai.filtre", "deny *\nallow runtime/org.ztos.*\nallow app/org.ztos.*\n", 0644);
	/* le catalogue que Flatpak aurait rangé pour ce dépôt */
	gchar *cat = zm_chemin_catalogue(inst, "essai", arch), *ico = zm_chemin_icones(inst, "essai", arch);
	texte = g_strdup_printf(
		"<?xml version=\"1.0\"?>\n<components version=\"0.8\" origin=\"essai\">\n"
		"<component type=\"desktop-application\"><id>org.ztos.Essai</id><name>Essai</name>"
		"<name xml:lang=\"fr\">Essai de ztOS</name><summary>A small test app</summary>"
		"<summary xml:lang=\"fr\">Une petite appli d'essai</summary><developer_name>Projet ztOS</developer_name>"
		"<project_license>GPL-2.0-or-later</project_license>"
		"<description xml:lang=\"fr\"><p>Elle sert aux essais du Store, sans réseau.</p><ul><li>s'installe</li><li>se désinstalle</li></ul></description>"
		"<icon type=\"cached\" height=\"64\" width=\"64\">org.ztos.Essai.png</icon>"
		"<bundle type=\"flatpak\">app/org.ztos.Essai/%s/stable</bundle>"
		"<recommends><control>touch</control></recommends>"
		"<releases><release version=\"1\"><size type=\"download\">1024</size><size type=\"installed\">4096</size></release></releases>"
		"</component>\n"
		"<component type=\"desktop-application\"><id>org.ztos.Autre</id><name>Autre</name>"
		"<summary xml:lang=\"fr\">Une autre appli, pour ordinateur</summary>"
		"<bundle type=\"flatpak\">app/org.ztos.Autre/%s/stable</bundle></component>\n"
		/* hors du filtre du système : visible seulement si l'utilisateur l'ajoute */
		"<component type=\"desktop-application\"><id>org.exemple.Neuve</id><name>Neuve</name>"
		"<summary xml:lang=\"fr\">Une appli que ztOS n'a pas encore essayée</summary>"
		"<bundle type=\"flatpak\">app/org.exemple.Neuve/%s/stable</bundle></component>\n"
		"</components>\n", arch, arch, arch);
	ecrit_gz(cat, texte);
	g_free(texte);
	gchar *png = g_build_filename(ico, "64x64", "org.ztos.Essai.png", NULL);
	icone_png(png);

	g_setenv("ZM_INSTALLATION", inst, TRUE);
	g_setenv("ZM_DEPOT", "essai", TRUE);
	g_setenv("ZM_PARTAGE", partage, TRUE);
	g_setenv("ZM_SANS_RESEAU", "1", TRUE);
	magasin_init();
	VRAI(mg.disponible);
	{
		/* (essai seulement) dépôt local sans clé : pas de vérification GPG */
		GFile *f = g_file_new_for_path(inst);
		FlatpakInstallation *i = flatpak_installation_new_for_path(f, TRUE, NULL, NULL);
		FlatpakRemote *r = flatpak_installation_get_remote_by_name(i, "essai", NULL, NULL);
		VRAI(r != NULL);
		if (r) {
			flatpak_remote_set_gpg_verify(r, FALSE);
			flatpak_installation_modify_remote(i, r, NULL, NULL);
			g_object_unref(r);
		}
		g_object_unref(i);
		g_object_unref(f);
	}
	VRAI(mg.cat.n == 2);
	VRAI(mg.n_liste == 2 && !strcmp(mg.cat.applis[mg.liste[0]].id, "org.ztos.Essai"));	/* pour téléphone d'abord */
	VRAI(mg.icones && mg.icones[rang_de("org.ztos.Essai") >= 0 ? mg.liste[rang_de("org.ztos.Essai")] : 0] != NULL);
	VRAI(!strcmp(ZT_("installed"), "installées"));
	VRAI(rendu(P_CATALOGUE, "magasin-catalogue.png"));

	/* détail, puis installer */
	magasin_appli.activate(A_LIGNE, rang_de("org.ztos.Essai"));
	VRAI(mg.choisi >= 0 && !strcmp(mg.cat.applis[mg.choisi].id, "org.ztos.Essai"));
	VRAI(!strcmp(mg.cat.applis[mg.choisi].nom, "Essai de ztOS"));
	VRAI(rendu(P_DETAIL, "magasin-detail.png"));
	zmc.page = P_DETAIL;
	magasin_appli.activate(A_INSTALLER, 0);
	VRAI(mg.travail);
	attend();
	VRAI(mg.avance.erreur == 0);
	VRAI(magasin_installee("org.ztos.Essai"));
	VRAI(rendu(P_DETAIL, "magasin-installee.png"));
	/* « lancer » : l'état « démarrage » (retour de x13alx : 22 s sans rien voir) ;
	 * le lancement lui-même n'est pas fait ici, l'état est posé à la main */
	snprintf(mg.demarre, sizeof(mg.demarre), "%s", "org.ztos.Essai");
	mg.demarre_ms = 1000;
	snprintf(mg.message, sizeof(mg.message), ZT_("%s is starting: the first opening can take a while"), "Essai de ztOS");
	VRAI(!strcmp(mg.message, "Essai de ztOS démarre : la première ouverture peut prendre du temps"));
	VRAI(rendu(P_DETAIL, "magasin-demarrage.png"));
	VRAI(!magasin_veille_demarrage(1000 + MAGASIN_DEMARRAGE_MS - 1));
	VRAI(magasin_veille_demarrage(1000 + MAGASIN_DEMARRAGE_MS));	/* 30 s : effacé */
	VRAI(!mg.demarre[0] && !mg.message[0]);
	snprintf(mg.demarre, sizeof(mg.demarre), "%s", "org.ztos.Essai");
	snprintf(mg.message, sizeof(mg.message), "%s", "x");
	magasin_appli.activate(A_CHERCHER, 0);	/* un toucher dans le Store : effacé aussi */
	VRAI(!mg.demarre[0] && !mg.message[0]);
	zmc.page = P_DETAIL;
	/* une bande de progression, figée pour le rendu */
	mg.travail = true;
	mg.avance = (struct zm_avance){ .quoi = ZM_INSTALLER, .pourcent = 40, .operation = 1, .operations = 2 };
	VRAI(rendu(P_CATALOGUE, "magasin-progression.png"));
	mg.travail = false;

	/* le garde-fou du réseau (retour de x13alx : en 4G, « 0 % » pendant des
	 * minutes) : 20 s sans avancée pendant le chargement du catalogue */
	VRAI(!strcmp(ZT_("loading the catalogue"), "chargement du catalogue"));
	VRAI(!strcmp(ZT_("canceled"), "annulé"));
	mg.travail = true;
	mg.sans_reponse = false;
	mg.avance = (struct zm_avance){ .quoi = ZM_CATALOGUE, .pourcent = 0, .operation = 1, .operations = 1 };
	mg.vu_ms = 1000, mg.vu_pourcent = 0, mg.vu_operation = 0;
	mg.message[0] = 0;
	VRAI(!magasin_veille_reseau(2000));	/* opération 1 : une avancée, le compteur repart */
	VRAI(mg.vu_ms == 2000);
	VRAI(!magasin_veille_reseau(2000 + MAGASIN_SANS_REPONSE_MS - 1));
	VRAI(!mg.message[0]);
	mg.avance.pourcent = 3;			/* lent mais vivant : repart encore */
	VRAI(!magasin_veille_reseau(2000 + MAGASIN_SANS_REPONSE_MS - 1));
	mg.avance.vie = 1;			/* des octets, même pourcentage : vivant */
	VRAI(!magasin_veille_reseau(2000 + 2 * MAGASIN_SANS_REPONSE_MS - 2));
	VRAI(!magasin_veille_reseau(2000 + 3 * MAGASIN_SANS_REPONSE_MS - 3));
	VRAI(magasin_veille_reseau(2000 + 3 * MAGASIN_SANS_REPONSE_MS - 2));	/* 20 s sans rien : coupé */
	VRAI(mg.sans_reponse);
	VRAI(!strcmp(mg.message, "pas de réponse du dépôt : touchez « actualiser » pour réessayer"));
	VRAI(!magasin_veille_reseau(10 * MAGASIN_SANS_REPONSE_MS));	/* une seule fois */
	VRAI(rendu(P_CATALOGUE, "magasin-sans-reponse.png"));
	/* une installation n'est jamais coupée */
	mg.sans_reponse = false;
	mg.avance = (struct zm_avance){ .quoi = ZM_INSTALLER, .pourcent = 10, .operation = 1, .operations = 2 };
	mg.vu_ms = 0, mg.vu_pourcent = 10, mg.vu_operation = 1;
	VRAI(!magasin_veille_reseau(100 * MAGASIN_SANS_REPONSE_MS));
	VRAI(!mg.sans_reponse);
	mg.travail = false;
	mg.message[0] = 0;
	magasin_page(P_INSTALLEES);
	VRAI(mg.n_liste == 1);
	VRAI(rendu(P_INSTALLEES, "magasin-installees.png"));

	/* chercher : « autre » trouve Autre, sans casse */
	zmc.page = P_RECHERCHE;
	magasin_appli.activate(A_SAISIE, 0);
	magasin_appli.text("A");
	magasin_appli.text("u");
	magasin_appli.text("t");
	VRAI(mg.n_liste == 1 && !strcmp(mg.cat.applis[mg.liste[0]].id, "org.ztos.Autre"));
	VRAI(rendu(P_RECHERCHE, "magasin-recherche.png"));
	magasin_appli.text("\b");
	magasin_appli.text("\b");
	magasin_appli.text("\b");
	VRAI(mg.n_liste == 0);

	/* désinstaller avec les données */
	ecrit("maison/.var/app/org.ztos.Essai/data/x", "x", 0644);
	zmc.page = P_DETAIL;
	magasin_appli.activate(A_RETIRER, 0);
	VRAI(mg.menu_retirer);
	VRAI(rendu(P_DETAIL, "magasin-retirer.png"));
	magasin_appli.activate(A_MENU_LIGNE, 1);
	VRAI(mg.travail);
	attend();
	VRAI(!magasin_installee("org.ztos.Essai"));
	VRAI(!existe("maison/.var/app/org.ztos.Essai"));
	VRAI(magasin_appli.back());	/* retour : au catalogue */
	magasin_fin();

	/* le Store ouvert (décision de x13alx du 2026-12-14) : une appli hors de la
	 * liste du système, ajoutée depuis le Terminal, sans nouvelle image */
	magasin_init();
	VRAI(rang_de("org.exemple.Neuve") < 0);	/* la liste du système la refuse */
	VRAI(zm_catalogue_trouve(&mg.cat, "org.exemple.Neuve") == NULL);
	magasin_fin();
	{
		char *a1[] = { "ztstore", "autoriser", "org.exemple.Neuve", NULL };
		EGAL_ENTIER(magasin_commande(3, a1), 0);
		EGAL_ENTIER(magasin_commande(3, a1), 0);			/* deux fois : sans dommage */
		char *a2[] = { "ztstore", "autoriser", "org.ztos.Essai", NULL };
		EGAL_ENTIER(magasin_commande(3, a2), 0);			/* déjà permise : rien d'ajouté */
		char *a3[] = { "ztstore", "autoriser", "pas un id", NULL };
		EGAL_ENTIER(magasin_commande(3, a3), 2);
		char *a4[] = { "ztstore", "autoriser", NULL };
		EGAL_ENTIER(magasin_commande(2, a4), 2);			/* usage */
		char *a5[] = { "ztstore", "--render", "0", "x.png", NULL };
		EGAL_ENTIER(magasin_commande(4, a5), -1);		/* pas une commande : l'appli */
		char *a6[] = { "ztstore", "liste", NULL };
		EGAL_ENTIER(magasin_commande(2, a6), 0);
		/* un dépôt : refusé avant flatpak quand le nom ou l'adresse ne va pas */
		char *a7[] = { "ztstore", "depot", "ajouter", "flathub", "https://a.org/x.flatpakrepo", NULL };
		EGAL_ENTIER(magasin_commande(5, a7), 2);
		char *a8[] = { "ztstore", "depot", "ajouter", "kde", "https://a.org/repo/", NULL };
		EGAL_ENTIER(magasin_commande(5, a8), 2);			/* sans clé : jamais */
		char *a9[] = { "ztstore", "depot", "retirer", "flathub", NULL };
		EGAL_ENTIER(magasin_commande(4, a9), 2);
	}
	/* la liste de l'utilisateur : l'appli ajoutée, et seulement elle */
	char **ajoutees;
	int na = zm_liste_autorisees(&ajoutees);
	VRAI(na == 1 && !strcmp(ajoutees[0], "org.exemple.Neuve"));
	zm_ids_libere(ajoutees, na);
	/* Flatpak a reçu le filtre recomposé (celui du système reste tel quel) */
	{
		GFile *f = g_file_new_for_path(inst);
		FlatpakInstallation *i = flatpak_installation_new_for_path(f, TRUE, NULL, NULL);
		FlatpakRemote *r = i ? flatpak_installation_get_remote_by_name(i, "essai", NULL, NULL) : NULL;
		char *attendu = zm_liste_chemin_filtre("essai");
		VRAI(r && !g_strcmp0(flatpak_remote_get_filter(r), attendu));
		g_free(attendu);
		if (r) g_object_unref(r);
		if (i) g_object_unref(i);
		g_object_unref(f);
	}
	magasin_init();
	VRAI(zm_catalogue_trouve(&mg.cat, "org.exemple.Neuve") != NULL);
	const struct zm_appli *neuve = zm_catalogue_trouve(&mg.cat, "org.exemple.Neuve");
	VRAI(neuve && neuve->ajoutee && !neuve->depot);
	VRAI(!zm_catalogue_trouve(&mg.cat, "org.ztos.Essai")->ajoutee);	/* celles du système : pas marquées */
	VRAI(rendu(P_CATALOGUE, "magasin-ajoutee-liste.png"));
	magasin_appli.activate(A_LIGNE, rang_de("org.exemple.Neuve"));
	VRAI(rendu(P_DETAIL, "magasin-ajoutee.png"));
	magasin_fin();
	{
		char *r1[] = { "ztstore", "retirer", "org.exemple.Neuve", NULL };
		EGAL_ENTIER(magasin_commande(3, r1), 0);
		EGAL_ENTIER(magasin_commande(3, r1), 1);			/* plus dans la liste */
	}
	magasin_init();
	VRAI(zm_catalogue_trouve(&mg.cat, "org.exemple.Neuve") == NULL);	/* refusée de nouveau */
	magasin_fin();

	/* sans Flatpak (rien de livré) : le Store le dit */
	g_setenv("ZM_PARTAGE", "/nulle/part", TRUE);
	magasin_init();
	VRAI(!mg.disponible);
	VRAI(rendu(P_CATALOGUE, "magasin-indisponible.png"));
	magasin_fin();

	g_object_unref(repo);
	gchar *cmd = g_strdup_printf("rm -rf --one-file-system '%s'", racine);
	if (strstr(racine, "zm-ecran-") && system(cmd) != 0) printf("dossier laissé : %s\n", racine);
	g_free(cmd);
	printf("%s test-ecran (%d contrôles, %d KO)\n", ko ? "ECHEC" : "REUSSI", ok + ko, ko);
	return ko != 0;
}
