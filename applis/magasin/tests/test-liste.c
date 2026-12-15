// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store, « le Store filtre par défaut, il n'enferme pas » (décision de x13alx
// du 2026-12-14) : les listes de l'utilisateur (applis, dépôts) et le filtre
// recomposé (zm-liste.h). Dossiers de config et de données à part, effacés
// à la fin.
#define _GNU_SOURCE
#include <errno.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../zm-catalogue.h"
#include "../zm-liste.h"
#include "../zm-travaux.h"

#ifndef FILTRE_LIVRE	/* par le Makefile commun : lancé depuis applis/ */
#define FILTRE_LIVRE "magasin/image/flathub.filtre"
#endif

static int ok, ko;
#define VRAI(c) do { if (c) ok++; else { ko++; printf("ÉCHEC %s:%d : %s\n", __FILE__, __LINE__, #c); } } while (0)
#define EGAL_ENTIER(a, b) do { long long x_ = (a), y_ = (b); \
	if (x_ == y_) ok++; else { ko++; printf("ÉCHEC %s:%d : %s = %lld, attendu %lld\n", __FILE__, __LINE__, #a, x_, y_); } } while (0)

static char *racine;

static void ecrit(const char *chemin, const char *texte) {
	gchar *d = g_path_get_dirname(chemin);
	g_mkdir_with_parents(d, 0700);
	g_free(d);
	g_file_set_contents(chemin, texte, -1, NULL);
}

int main(void) {
	racine = g_dir_make_tmp("zm-liste-XXXXXX", NULL);
	gchar *config = g_build_filename(racine, "config", NULL), *donnees = g_build_filename(racine, "donnees", NULL);
	/* avant tout appel à g_get_user_*_dir : glib les garde */
	g_setenv("XDG_CONFIG_HOME", config, TRUE);
	g_setenv("XDG_DATA_HOME", donnees, TRUE);

	/* les chemins : dans les données de l'utilisateur, jamais dans l'image */
	gchar *pa = zm_liste_chemin_autorisees(), *pd = zm_liste_chemin_depots(), *pf = zm_liste_chemin_filtre("flathub");
	VRAI(g_str_has_prefix(pa, config) && g_str_has_suffix(pa, "/ztos/magasin/autorisees"));
	VRAI(g_str_has_prefix(pd, config) && g_str_has_suffix(pd, "/ztos/magasin/depots"));
	VRAI(g_str_has_prefix(pf, donnees) && g_str_has_suffix(pf, "/ztos/magasin/flathub.filtre"));

	/* les applis : vide au départ */
	char **ids;
	EGAL_ENTIER(zm_liste_autorisees(&ids), 0);
	EGAL_ENTIER(zm_liste_autorise("org.localsend.localsend_app"), 0);
	EGAL_ENTIER(zm_liste_autorise("org.localsend.localsend_app"), EEXIST);
	EGAL_ENTIER(zm_liste_autorise("io.github.exemple.Appli"), 0);
	/* refusés : pas un identifiant, ou de quoi sortir du filtre */
	EGAL_ENTIER(zm_liste_autorise("pas-un-id"), EINVAL);
	EGAL_ENTIER(zm_liste_autorise("org.exemple.*"), EINVAL);
	EGAL_ENTIER(zm_liste_autorise("org.exemple.a\nallow *"), EINVAL);
	EGAL_ENTIER(zm_liste_autorise("org.exemple.a/x86_64"), EINVAL);
	EGAL_ENTIER(zm_liste_autorise(""), EINVAL);
	int n = zm_liste_autorisees(&ids);
	EGAL_ENTIER(n, 2);
	if (n == 2) VRAI(!strcmp(ids[0], "org.localsend.localsend_app") && !strcmp(ids[1], "io.github.exemple.Appli"));
	zm_ids_libere(ids, n);
	VRAI(zm_liste_est_autorisee("org.localsend.localsend_app"));
	VRAI(!zm_liste_est_autorisee("org.gnome.Calculator"));
	/* le fichier n'est lisible que par l'utilisateur */
	gchar *dossier = g_path_get_dirname(pa);
	GStatBuf st;
	VRAI(g_stat(dossier, &st) == 0 && (st.st_mode & 0077) == 0);
	g_free(dossier);
	/* une ligne abîmée à la main n'ouvre rien */
	gchar *texte = NULL;
	g_file_get_contents(pa, &texte, NULL, NULL);
	gchar *abime = g_strconcat(texte, "allow *\n  org.exemple.Propre  \n# commentaire\norg.localsend.localsend_app\n", NULL);
	ecrit(pa, abime);
	g_free(texte);
	g_free(abime);
	n = zm_liste_autorisees(&ids);
	EGAL_ENTIER(n, 3);	/* « allow * » écarté, espaces ôtés, doublon une fois */
	zm_ids_libere(ids, n);
	EGAL_ENTIER(zm_liste_retire("org.exemple.Propre"), 0);
	EGAL_ENTIER(zm_liste_retire("org.exemple.Propre"), ENOENT);
	EGAL_ENTIER(zm_liste_retire("pas-un-id"), EINVAL);

	/* les dépôts */
	VRAI(zm_depot_nom_valide("kde-apps"));
	VRAI(zm_depot_nom_valide("depot_2"));
	VRAI(!zm_depot_nom_valide("flathub"));	/* celui du système */
	VRAI(!zm_depot_nom_valide("Grand"));
	VRAI(!zm_depot_nom_valide("-x"));
	VRAI(!zm_depot_nom_valide("a b"));
	VRAI(!zm_depot_nom_valide("../x"));
	VRAI(!zm_depot_nom_valide(""));
	VRAI(zm_depot_adresse_valide("https://exemple.org/repo/exemple.flatpakrepo"));
	VRAI(zm_depot_adresse_valide("/home/x/Téléchargements/exemple.flatpakrepo"));
	VRAI(!zm_depot_adresse_valide("http://exemple.org/exemple.flatpakrepo"));	/* pas en clair */
	VRAI(!zm_depot_adresse_valide("https://exemple.org/repo/"));		/* sans clé : refusé */
	VRAI(!zm_depot_adresse_valide("exemple.flatpakrepo"));			/* relatif */
	VRAI(!zm_depot_adresse_valide("/a/../b.flatpakrepo"));
	VRAI(!zm_depot_adresse_valide("https://a.org/x y.flatpakrepo"));
	VRAI(!zm_depot_adresse_valide("https://.flatpakrepo"));
	EGAL_ENTIER(zm_liste_depot_ajoute("kde-apps", "https://exemple.org/kde.flatpakrepo"), 0);
	EGAL_ENTIER(zm_liste_depot_ajoute("kde-apps", "https://exemple.org/kde.flatpakrepo"), EEXIST);
	EGAL_ENTIER(zm_liste_depot_ajoute("flathub", "https://exemple.org/f.flatpakrepo"), EINVAL);
	EGAL_ENTIER(zm_liste_depot_ajoute("autre", "http://exemple.org/f.flatpakrepo"), EINVAL);
	struct zm_depot_u *d;
	n = zm_liste_depots(&d);
	EGAL_ENTIER(n, 1);
	if (n == 1) VRAI(!strcmp(d[0].nom, "kde-apps") && !strcmp(d[0].adresse, "https://exemple.org/kde.flatpakrepo"));
	g_free(d);
	EGAL_ENTIER(zm_liste_depot_retire("kde-apps"), 0);
	EGAL_ENTIER(zm_liste_depot_retire("kde-apps"), ENOENT);
	EGAL_ENTIER(zm_liste_depots(&d), 0);

	/* le filtre recomposé : celui du système, puis les ajouts */
	EGAL_ENTIER(zm_liste_compose_filtre(FILTRE_LIVRE, pf), 0);
	struct zm_filtre f;
	EGAL_ENTIER(zm_filtre_lit(&f, pf), 0);
	VRAI(zm_filtre_permet(&f, "app/com.brave.Browser/aarch64/stable"));		/* du système */
	VRAI(zm_filtre_permet(&f, "app/io.github.exemple.Appli/aarch64/stable"));	/* ajoutée */
	VRAI(zm_filtre_permet(&f, "runtime/io.github.exemple.Appli.Locale/aarch64/stable"));
	VRAI(!zm_filtre_permet(&f, "app/org.exemple.Autre/aarch64/stable"));		/* le reste : toujours refusé */
	VRAI(!zm_filtre_permet(&f, "app/io.github.exemple.AppliPlus/aarch64/stable"));
	zm_filtre_libere(&f);
	/* le filtre du système n'a pas bougé */
	struct zm_filtre s;
	EGAL_ENTIER(zm_filtre_lit(&s, FILTRE_LIVRE), 0);
	VRAI(!zm_filtre_permet(&s, "app/io.github.exemple.Appli/aarch64/stable"));
	zm_filtre_libere(&s);
	/* retirée : le filtre recomposé ne la permet plus */
	EGAL_ENTIER(zm_liste_retire("io.github.exemple.Appli"), 0);
	EGAL_ENTIER(zm_liste_compose_filtre(FILTRE_LIVRE, pf), 0);
	EGAL_ENTIER(zm_filtre_lit(&f, pf), 0);
	VRAI(!zm_filtre_permet(&f, "app/io.github.exemple.Appli/aarch64/stable"));
	zm_filtre_libere(&f);
	/* un filtre du système abîmé : rien n'est mis en place, l'ancien reste */
	gchar *mauvais = g_build_filename(racine, "mauvais.filtre", NULL);
	ecrit(mauvais, "deny *\nallow n'importe quoi ici\n");
	EGAL_ENTIER(zm_liste_compose_filtre(mauvais, pf), EINVAL);
	EGAL_ENTIER(zm_filtre_lit(&f, pf), 0);
	zm_filtre_libere(&f);
	EGAL_ENTIER(zm_liste_compose_filtre("/nulle/part.filtre", pf), ENOENT);

	/* les applis nommées par un filtre (« ztstore liste ») */
	n = zm_filtre_applis(FILTRE_LIVRE, &ids);
	bool brave = false, joker = false;
	for (int i = 0; i < n; i++) {
		brave |= !strcmp(ids[i], "com.brave.Browser");
		joker |= strchr(ids[i], '*') != NULL;
	}
	VRAI(n >= 3 && brave && !joker);
	zm_ids_libere(ids, n);

	gchar *cmd = g_strdup_printf("rm -rf --one-file-system '%s'", racine);
	if (strstr(racine, "zm-liste-") && system(cmd) != 0) printf("dossier laissé : %s\n", racine);
	g_free(cmd);
	g_free(pa); g_free(pd); g_free(pf); g_free(mauvais); g_free(config); g_free(donnees); g_free(racine);
	printf("test-liste : %d contrôles, %d échec%s\n", ok + ko, ko, ko > 1 ? "s" : "");
	return ko != 0;
}
