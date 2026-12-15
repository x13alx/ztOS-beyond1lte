// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : les listes de l'utilisateur et le filtre recomposé (zm-liste.h).
#include "zm-liste.h"
#include "zm-catalogue.h"
#include "zm-travaux.h"

#include <errno.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <string.h>

static char *dans_config(const char *nom) {
	return g_build_filename(g_get_user_config_dir(), "ztos", "magasin", nom, NULL);
}

char *zm_liste_chemin_autorisees(void) { return dans_config("autorisees"); }
char *zm_liste_chemin_depots(void) { return dans_config("depots"); }
char *zm_liste_chemin_filtre(const char *depot) {
	gchar *nom = g_strdup_printf("%s.filtre", depot && *depot ? depot : "flathub");
	gchar *c = g_build_filename(g_get_user_data_dir(), "ztos", "magasin", nom, NULL);
	g_free(nom);
	return c;
}

/* Écrit `texte` en entier dans un fichier voisin, puis le renomme : jamais
 * de liste à moitié écrite. Le dossier est créé (0700). */
static int ecrit_entier(const char *chemin, const char *texte) {
	gchar *dossier = g_path_get_dirname(chemin);
	int r = g_mkdir_with_parents(dossier, 0700) == 0 ? 0 : (errno ? errno : EIO);
	g_free(dossier);
	if (r) return r;
	GError *e = NULL;
	/* g_file_set_contents : fichier temporaire voisin, fsync, renommage */
	if (!g_file_set_contents(chemin, texte, -1, &e)) {
		int err = EIO;
		if (e && e->domain == G_FILE_ERROR && e->code == G_FILE_ERROR_NOSPC) err = ENOSPC;
		if (e && e->domain == G_FILE_ERROR && e->code == G_FILE_ERROR_ACCES) err = EACCES;
		g_clear_error(&e);
		return err;
	}
	return 0;
}

/* Les lignes utiles d'un fichier (sans les vides ni les commentaires). */
static gchar **lignes(const char *chemin) {
	gchar *texte = NULL;
	if (!g_file_get_contents(chemin, &texte, NULL, NULL)) return NULL;
	gchar **l = g_strsplit(texte, "\n", -1);
	g_free(texte);
	int k = 0;
	for (int i = 0; l[i]; i++) {
		gchar *s = g_strstrip(l[i]);
		if (!*s || *s == '#') { g_free(l[i]); continue; }
		if (s != l[i]) memmove(l[i], s, strlen(s) + 1);
		l[k++] = l[i];
	}
	l[k] = NULL;
	return l;
}

/* ---- les applis ---- */

int zm_liste_autorisees(char ***ids) {
	*ids = NULL;
	gchar *chemin = zm_liste_chemin_autorisees();
	gchar **l = lignes(chemin);
	g_free(chemin);
	if (!l) return 0;
	GPtrArray *a = g_ptr_array_new();
	for (int i = 0; l[i]; i++) {
		if (!zm_id_valide(l[i])) continue;	/* une ligne abîmée n'ouvre rien */
		bool deja = false;
		for (guint j = 0; j < a->len && !deja; j++) deja = !strcmp(g_ptr_array_index(a, j), l[i]);
		if (!deja) g_ptr_array_add(a, g_strdup(l[i]));
	}
	g_strfreev(l);
	int n = (int)a->len;
	*ids = (char **)g_ptr_array_free(a, n == 0);
	return n;
}

bool zm_liste_est_autorisee(const char *id) {
	char **ids;
	int n = zm_liste_autorisees(&ids);
	bool oui = false;
	for (int i = 0; i < n && !oui; i++) oui = !strcmp(ids[i], id);
	zm_ids_libere(ids, n);
	return oui;
}

static int ecrit_ids(char **ids, int n) {
	GString *t = g_string_new("# ztOS, Store : les applis que vous avez ajoutées vous-même\n"
		"# (ztstore autoriser IDENTIFIANT). Une par ligne. Pas encore essayées par ztOS.\n");
	for (int i = 0; i < n; i++) g_string_append_printf(t, "%s\n", ids[i]);
	gchar *chemin = zm_liste_chemin_autorisees();
	int r = ecrit_entier(chemin, t->str);
	g_free(chemin);
	g_string_free(t, TRUE);
	return r;
}

int zm_liste_autorise(const char *id) {
	if (!zm_id_valide(id)) return EINVAL;
	char **ids;
	int n = zm_liste_autorisees(&ids);
	for (int i = 0; i < n; i++)
		if (!strcmp(ids[i], id)) { zm_ids_libere(ids, n); return EEXIST; }
	ids = g_renew(char *, ids, n + 1);
	ids[n++] = g_strdup(id);
	int r = ecrit_ids(ids, n);
	zm_ids_libere(ids, n);
	return r;
}

int zm_liste_retire(const char *id) {
	if (!zm_id_valide(id)) return EINVAL;
	char **ids;
	int n = zm_liste_autorisees(&ids), k = 0;
	bool vu = false;
	for (int i = 0; i < n; i++) {
		if (!strcmp(ids[i], id)) { g_free(ids[i]); vu = true; continue; }
		ids[k++] = ids[i];
	}
	int r = vu ? ecrit_ids(ids, k) : ENOENT;
	zm_ids_libere(ids, k);
	return r;
}

/* ---- les dépôts ---- */

bool zm_depot_nom_valide(const char *nom) {
	if (!nom || !*nom || strlen(nom) > 63 || !strcmp(nom, "flathub")) return false;
	if (!g_ascii_islower(*nom) && !g_ascii_isdigit(*nom)) return false;
	for (const char *p = nom; *p; p++)
		if (!g_ascii_islower(*p) && !g_ascii_isdigit(*p) && *p != '-' && *p != '_') return false;
	return true;
}

bool zm_depot_adresse_valide(const char *adresse) {
	if (!adresse || strlen(adresse) >= 1024 || !g_str_has_suffix(adresse, ".flatpakrepo")) return false;
	for (const char *p = adresse; *p; p++)
		if ((unsigned char)*p <= ' ' || *p == 0x7f) return false;	/* ni espace ni contrôle */
	if (g_str_has_prefix(adresse, "https://")) return strlen(adresse) > strlen("https://") + strlen(".flatpakrepo");
	return adresse[0] == '/' && !strstr(adresse, "/../");
}

int zm_liste_depots(struct zm_depot_u **d) {
	*d = NULL;
	gchar *chemin = zm_liste_chemin_depots();
	gchar **l = lignes(chemin);
	g_free(chemin);
	if (!l) return 0;
	int n = 0;
	*d = g_new0(struct zm_depot_u, g_strv_length(l) + 1);
	for (int i = 0; l[i]; i++) {
		gchar **m = g_strsplit_set(l[i], " \t", 2);
		if (m[0] && m[1]) {
			gchar *a = g_strstrip(m[1]);
			bool deja = false;
			for (int j = 0; j < n && !deja; j++) deja = !strcmp((*d)[j].nom, m[0]);
			if (!deja && zm_depot_nom_valide(m[0]) && zm_depot_adresse_valide(a)) {
				snprintf((*d)[n].nom, sizeof((*d)[n].nom), "%s", m[0]);
				snprintf((*d)[n].adresse, sizeof((*d)[n].adresse), "%s", a);
				n++;
			}
		}
		g_strfreev(m);
	}
	g_strfreev(l);
	if (!n) { g_free(*d); *d = NULL; }
	return n;
}

static int ecrit_depots(const struct zm_depot_u *d, int n) {
	GString *t = g_string_new("# ztOS, Store : les dépôts Flatpak que vous avez ajoutés vous-même\n"
		"# (ztstore depot ajouter NOM ADRESSE). « NOM ADRESSE » par ligne.\n");
	for (int i = 0; i < n; i++) g_string_append_printf(t, "%s %s\n", d[i].nom, d[i].adresse);
	gchar *chemin = zm_liste_chemin_depots();
	int r = ecrit_entier(chemin, t->str);
	g_free(chemin);
	g_string_free(t, TRUE);
	return r;
}

int zm_liste_depot_ajoute(const char *nom, const char *adresse) {
	if (!zm_depot_nom_valide(nom) || !zm_depot_adresse_valide(adresse)) return EINVAL;
	struct zm_depot_u *d;
	int n = zm_liste_depots(&d);
	for (int i = 0; i < n; i++)
		if (!strcmp(d[i].nom, nom)) { g_free(d); return EEXIST; }
	d = g_renew(struct zm_depot_u, d, n + 1);
	snprintf(d[n].nom, sizeof(d[n].nom), "%s", nom);
	snprintf(d[n].adresse, sizeof(d[n].adresse), "%s", adresse);
	int r = ecrit_depots(d, n + 1);
	g_free(d);
	return r;
}

int zm_liste_depot_retire(const char *nom) {
	if (!zm_depot_nom_valide(nom)) return EINVAL;
	struct zm_depot_u *d;
	int n = zm_liste_depots(&d), k = 0;
	bool vu = false;
	for (int i = 0; i < n; i++) {
		if (!strcmp(d[i].nom, nom)) { vu = true; continue; }
		d[k++] = d[i];
	}
	int r = vu ? ecrit_depots(d, k) : ENOENT;
	g_free(d);
	return r;
}

/* ---- le filtre recomposé ---- */

int zm_liste_compose_filtre(const char *systeme, const char *sortie) {
	struct zm_filtre f;
	int r = zm_filtre_lit(&f, systeme);
	zm_filtre_libere(&f);
	if (r) return r;
	gchar *texte = NULL;
	if (!g_file_get_contents(systeme, &texte, NULL, NULL)) return ENOENT;
	GString *t = g_string_new("# ztOS, Store : filtre du dépôt Flathub RECOMPOSÉ par le Store, ne pas\n"
		"# modifier à la main (ztstore autoriser / retirer). D'abord le filtre du\n# système (");
	g_string_append_printf(t, "%s), puis les applis ajoutées par l'utilisateur.\n", systeme);
	g_string_append(t, texte);
	if (t->len && t->str[t->len - 1] != '\n') g_string_append_c(t, '\n');
	g_free(texte);
	char **ids;
	int n = zm_liste_autorisees(&ids);
	if (n) g_string_append(t, "# ajoutées par l'utilisateur (pas encore essayées par ztOS)\n");
	for (int i = 0; i < n; i++) g_string_append_printf(t, "allow app/%s\nallow runtime/%s.*\n", ids[i], ids[i]);
	zm_ids_libere(ids, n);
	/* relu avant d'être mis en place : écrit à côté, lu, puis renommé */
	gchar *essai = g_strconcat(sortie, ".essai", NULL);
	r = ecrit_entier(essai, t->str);
	g_string_free(t, TRUE);
	if (!r) {
		r = zm_filtre_lit(&f, essai);
		zm_filtre_libere(&f);
		if (!r && g_rename(essai, sortie) != 0) r = errno ? errno : EIO;
	}
	if (r) g_unlink(essai);
	g_free(essai);
	return r;
}

int zm_filtre_applis(const char *chemin, char ***ids) {
	*ids = NULL;
	gchar **l = lignes(chemin);
	if (!l) return 0;
	GPtrArray *a = g_ptr_array_new();
	for (int i = 0; l[i]; i++) {
		gchar **m = g_strsplit_set(l[i], " \t", -1);
		if (m[0] && !strcmp(m[0], "allow") && m[1] && g_str_has_prefix(m[1], "app/") && !strchr(m[1], '*')) {
			gchar **p = g_strsplit(m[1] + 4, "/", 2);
			if (p[0] && zm_id_valide(p[0])) g_ptr_array_add(a, g_strdup(p[0]));
			g_strfreev(p);
		}
		g_strfreev(m);
	}
	g_strfreev(l);
	int n = (int)a->len;
	*ids = (char **)g_ptr_array_free(a, n == 0);
	return n;
}
