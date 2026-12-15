// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : les commandes du Terminal (décision de x13alx du 2026-12-14, 21 h 30 :
// « le Store ne doit pas dépendre d'une nouvelle image pour recevoir une
// appli » ; « le Store filtre par défaut, il n'enferme pas »).
//   ztstore autoriser ID              ajoute l'appli à la liste de l'utilisateur
//   ztstore retirer ID                l'en retire (ne la désinstalle pas)
//   ztstore depot ajouter NOM ADRESSE un dépôt Flatpak à lui (.flatpakrepo)
//   ztstore depot retirer NOM         le retire
//   ztstore liste                     ce qui est permis, et par qui
// Tout est par utilisateur (Flatpak --user, ses données) ; la liste du
// système, dans l'image, n'est jamais modifiée. Aucun shell n'est lancé :
// flatpak reçoit ses arguments tels quels. La vérification des signatures
// n'est jamais coupée (un dépôt s'ajoute par son .flatpakrepo, qui porte sa clé).
#include "magasin.h"
#include "zm-liste.h"

#include <errno.h>
#include <glib.h>
#include <stdio.h>
#include <string.h>

static int usage(void) {
	fprintf(stderr, "%s\n", ZT_("usage: ztstore [autoriser ID | retirer ID | depot ajouter NAME ADDRESS | depot retirer NAME | liste]"));
	return 2;
}

static const char *installation(void) {
	const char *v = getenv("ZM_INSTALLATION");
	return v && v[0] == '/' ? v : NULL;
}

/* La liste a changé : le filtre recomposé est remis au dépôt du Store. */
static int applique(void) {
	int r = magasin_applique_filtre(installation(), magasin_depot(), NULL, 0);
	if (r) fprintf(stderr, ZT_("the Store's filter could not be applied (%s)"), g_strerror(r)), fputc('\n', stderr);
	return r ? 1 : 0;
}

/* flatpak lui-même, par utilisateur, sans shell ; ses messages vont au
 * Terminal. Rend son code de sortie (127 : introuvable). */
static int flatpak(const char *const *args) {
	const char *argv[12] = { "flatpak" };
	int n = 1;
	for (int i = 0; args[i] && n < 11; i++) argv[n++] = args[i];
	argv[n] = NULL;
	gchar **env = g_get_environ();
	/* les essais : une installation à part (libflatpak la lit au même endroit) */
	if (installation()) env = g_environ_setenv(env, "FLATPAK_USER_DIR", installation(), TRUE);
	gint statut = 0;
	GError *e = NULL;
	bool parti = g_spawn_sync(NULL, (gchar **)argv, env, G_SPAWN_SEARCH_PATH | G_SPAWN_CHILD_INHERITS_STDIN,
		NULL, NULL, NULL, NULL, &statut, &e);
	g_strfreev(env);
	if (!parti) {
		fprintf(stderr, "flatpak : %s\n", e ? e->message : "?");
		g_clear_error(&e);
		return 127;
	}
	return g_spawn_check_wait_status(statut, NULL) ? 0 : (WIFEXITED(statut) ? WEXITSTATUS(statut) : 1);
}

/* Le filtre du système la permet-il déjà ? Lu comme Flatpak le lit (jokers
 * compris), pour l'arch du téléphone. */
static bool permise_par_le_systeme(const char *id) {
	char chemin[1100], ref[512];
	snprintf(chemin, sizeof(chemin), "%s/%s.filtre", magasin_partage(), magasin_depot());
	snprintf(ref, sizeof(ref), "app/%s/%s/stable", id, zm_arch());
	struct zm_filtre f;
	bool oui = zm_filtre_lit(&f, chemin) == 0 && zm_filtre_permet(&f, ref);
	zm_filtre_libere(&f);
	return oui;
}

static bool installee(const char *id) {
	char *dossier = installation() ? g_strdup(installation()) : zm_dossier_flatpak();
	char **ids;
	int n = zm_installees(dossier, &ids);
	g_free(dossier);
	bool oui = false;
	for (int i = 0; i < n && !oui; i++) oui = !strcmp(ids[i], id);
	zm_ids_libere(ids, n);
	return oui;
}

static int autoriser(const char *id) {
	if (!zm_id_valide(id)) {
		fprintf(stderr, ZT_("%s is not an app ID (example: org.localsend.localsend_app)"), id);
		fputc('\n', stderr);
		return 2;
	}
	if (permise_par_le_systeme(id)) {
		printf(ZT_("%s is already allowed by ztOS: nothing to add"), id);
		putchar('\n');
		return 0;
	}
	int r = zm_liste_autorise(id);
	if (r == EEXIST) {
		printf(ZT_("%s was already in your list"), id);
		putchar('\n');
	} else if (r) {
		fprintf(stderr, "%s : %s\n", id, g_strerror(r));
		return 1;
	}
	if (applique()) return 1;
	printf(ZT_("%s added: tap refresh in the Store. It is marked « added by you, not yet tried by ztOS »."), id);
	putchar('\n');
	return 0;
}

static int retirer(const char *id) {
	if (!zm_id_valide(id)) {
		fprintf(stderr, ZT_("%s is not an app ID (example: org.localsend.localsend_app)"), id);
		fputc('\n', stderr);
		return 2;
	}
	int r = zm_liste_retire(id);
	if (r == ENOENT) {
		fprintf(stderr, ZT_("%s is not in your list"), id);
		fputc('\n', stderr);
		return 1;
	}
	if (r) {
		fprintf(stderr, "%s : %s\n", id, g_strerror(r));
		return 1;
	}
	if (applique()) return 1;
	printf(ZT_("%s removed from your list"), id);
	putchar('\n');
	if (installee(id)) {
		printf(ZT_("%s stays installed: uninstall it in the Store if you want"), id);
		putchar('\n');
	}
	return 0;
}

static int depot_ajouter(const char *nom, const char *adresse) {
	if (!zm_depot_nom_valide(nom)) {
		fprintf(stderr, ZT_("%s is not a repository name: a-z, 0-9, - and _ (not flathub)"), nom);
		fputc('\n', stderr);
		return 2;
	}
	if (!zm_depot_adresse_valide(adresse)) {
		fprintf(stderr, ZT_("%s is not a .flatpakrepo file: https://…/NAME.flatpakrepo or a full path (it carries the repository's key)"), adresse);
		fputc('\n', stderr);
		return 2;
	}
	/* --from : ADRESSE est un .flatpakrepo (avec sa clé) ; jamais
	 * --no-gpg-verify */
	const char *args[] = { "remote-add", "--user", "--if-not-exists", "--from", nom, adresse, NULL };
	if (flatpak(args) != 0) {
		fprintf(stderr, "%s\n", ZT_("flatpak could not add the repository (see above)"));
		return 1;
	}
	int r = zm_liste_depot_ajoute(nom, adresse);
	if (r && r != EEXIST) {
		fprintf(stderr, "%s : %s\n", nom, g_strerror(r));
		return 1;
	}
	printf(ZT_("repository %s added: tap refresh in the Store"), nom);
	putchar('\n');
	return 0;
}

static int depot_retirer(const char *nom) {
	if (nom && !strcmp(nom, "flathub")) {
		fprintf(stderr, "%s\n", ZT_("the system's repository (flathub) cannot be removed"));
		return 2;
	}
	if (!zm_depot_nom_valide(nom)) {
		fprintf(stderr, ZT_("%s is not a repository name: a-z, 0-9, - and _ (not flathub)"), nom);
		fputc('\n', stderr);
		return 2;
	}
	/* sans --force : Flatpak refuse tant que des applis en viennent */
	const char *args[] = { "remote-delete", "--user", nom, NULL };
	if (flatpak(args) != 0) {
		fprintf(stderr, "%s\n", ZT_("flatpak could not remove the repository: apps installed from it must be uninstalled first"));
		return 1;
	}
	zm_liste_depot_retire(nom);	/* ENOENT : ajouté autrement que par nous, rien à rayer */
	printf(ZT_("repository %s removed"), nom);
	putchar('\n');
	return 0;
}

static int liste(void) {
	char chemin[1100];
	snprintf(chemin, sizeof(chemin), "%s/%s.filtre", magasin_partage(), magasin_depot());
	char **ids;
	int n = zm_filtre_applis(chemin, &ids);
	printf("%s\n", ZT_("allowed by ztOS (the system's list, read-only):"));
	for (int i = 0; i < n; i++) printf("  %s\n", ids[i]);
	if (!n) printf("  %s\n", ZT_("(none)"));
	zm_ids_libere(ids, n);
	n = zm_liste_autorisees(&ids);
	printf("%s\n", ZT_("added by you (not yet tried by ztOS):"));
	for (int i = 0; i < n; i++) printf("  %s\n", ids[i]);
	if (!n) printf("  %s\n", ZT_("(none)"));
	zm_ids_libere(ids, n);
	struct zm_depot_u *d;
	n = zm_liste_depots(&d);
	printf("%s\n", ZT_("your repositories:"));
	for (int i = 0; i < n; i++) printf("  %s  %s\n", d[i].nom, d[i].adresse);
	if (!n) printf("  %s\n", ZT_("(none)"));
	g_free(d);
	char *f = zm_liste_chemin_filtre(magasin_depot());
	printf(ZT_("filter given to Flatpak: %s"), f);
	putchar('\n');
	g_free(f);
	return 0;
}

int magasin_commande(int argc, char **argv) {
	if (argc < 2) return -1;
	const char *c = argv[1];
	bool connue = !strcmp(c, "autoriser") || !strcmp(c, "retirer") || !strcmp(c, "depot") || !strcmp(c, "liste") ||
		!strcmp(c, "aide") || !strcmp(c, "--help");
	if (!connue) return -1;
	magasin_langues();
	if (!strcmp(c, "autoriser")) return argc == 3 ? autoriser(argv[2]) : usage();
	if (!strcmp(c, "retirer")) return argc == 3 ? retirer(argv[2]) : usage();
	if (!strcmp(c, "liste")) return argc == 2 ? liste() : usage();
	if (!strcmp(c, "depot") && argc == 5 && !strcmp(argv[2], "ajouter")) return depot_ajouter(argv[3], argv[4]);
	if (!strcmp(c, "depot") && argc == 4 && !strcmp(argv[2], "retirer")) return depot_retirer(argv[3]);
	return usage();
}
