// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Store : le modèle. Voir zm-catalogue.h. Le catalogue se lit en flux
// (GMarkup), jamais en entier en mémoire : celui de Flathub fait des dizaines
// de mégaoctets décompressé, et seules les quelques applis du filtre sont
// gardées.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zm-catalogue.h"

#include <errno.h>
#include <stdlib.h>
#include <gio/gio.h>
#include <glib.h>
#include <string.h>
#include <sys/stat.h>

/* ---- filtre ---- */

void zm_filtre_libere(struct zm_filtre *f) {
	for (int i = 0; i < f->n; i++)
		for (int k = 0; k < 3; k++) g_free(f->regles[i].parties[k]);
	g_free(f->regles);
	memset(f, 0, sizeof(*f));
}

/* Une partie de motif : lettres, chiffres, . _ - et * seulement. */
static bool partie_valide(const char *p) {
	if (!*p) return false;
	for (; *p; p++)
		if (!g_ascii_isalnum(*p) && !strchr("._-*", *p)) return false;
	return true;
}

int zm_filtre_lit(struct zm_filtre *f, const char *chemin) {
	memset(f, 0, sizeof(*f));
	gchar *texte = NULL;
	if (!g_file_get_contents(chemin, &texte, NULL, NULL)) return ENOENT;
	gchar **lignes = g_strsplit(texte, "\n", -1);
	g_free(texte);
	GArray *regles = g_array_new(FALSE, TRUE, sizeof(struct zm_regle));
	int err = 0;
	for (int i = 0; lignes[i] && !err; i++) {
		gchar *l = g_strstrip(lignes[i]);
		if (!*l || *l == '#') continue;
		gchar **mots = g_strsplit_set(l, " \t", -1);
		int n = 0;
		const char *m[3] = { NULL, NULL, NULL };
		for (int k = 0; mots[k]; k++)
			if (*mots[k]) {
				if (n < 3) m[n] = mots[k];
				n++;
			}
		struct zm_regle r = { 0 };
		if (n != 2 || (strcmp(m[0], "allow") && strcmp(m[0], "deny"))) err = EINVAL;
		else {
			r.permet = !strcmp(m[0], "allow");
			const char *motif = m[1];
			if (g_str_has_prefix(motif, "app/")) r.genre = 1, motif += 4;
			else if (g_str_has_prefix(motif, "runtime/")) r.genre = 2, motif += 8;
			gchar **parties = g_strsplit(motif, "/", -1);
			int np = (int)g_strv_length(parties);
			if (np < 1 || np > 3) err = EINVAL;
			for (int k = 0; k < np && !err; k++) {
				if (!partie_valide(parties[k])) err = EINVAL;
				else r.parties[k] = g_strdup(parties[k]);
			}
			g_strfreev(parties);
			if (err) for (int k = 0; k < 3; k++) g_free(r.parties[k]);
			else g_array_append_val(regles, r);
		}
		g_strfreev(mots);
	}
	g_strfreev(lignes);
	f->n = (int)regles->len;
	f->regles = (struct zm_regle *)g_array_free(regles, FALSE);
	if (err) zm_filtre_libere(f);
	return err;
}

static bool regle_vaut(const struct zm_regle *r, int genre, char *const parties[3]) {
	if (r->genre && r->genre != genre) return false;
	for (int k = 0; k < 3; k++) {
		if (!r->parties[k]) continue;	/* partie absente : tout */
		if (!parties[k] || !g_pattern_match_simple(r->parties[k], parties[k])) return false;
	}
	return true;
}

bool zm_filtre_permet(const struct zm_filtre *f, const char *ref) {
	int genre = 0;
	if (g_str_has_prefix(ref, "app/")) genre = 1, ref += 4;
	else if (g_str_has_prefix(ref, "runtime/")) genre = 2, ref += 8;
	gchar **p = g_strsplit(ref, "/", 4);
	char *parties[3] = { NULL, NULL, NULL };
	for (int k = 0; k < 3 && p[k]; k++) parties[k] = p[k];
	bool refuse = false, permis = false;
	for (int i = 0; i < f->n; i++) {
		/* « ? » n'est pas spécial pour Flatpak : une partie qui en contient
		 * ne vaut que pour elle-même ; parties_valide l'interdit déjà */
		if (!regle_vaut(&f->regles[i], genre, parties)) continue;
		if (f->regles[i].permet) permis = true;
		else refuse = true;
	}
	g_strfreev(p);
	return !refuse || permis;
}

/* ---- catalogue ---- */

enum champ { C_RIEN, C_ID, C_NOM, C_RESUME, C_LICENCE, C_DEV, C_ICONE, C_BUNDLE, C_P, C_LI, C_VALEUR, C_CONTROLE, C_TAILLE_T, C_TAILLE_I };

struct lecture {
	struct zm_catalogue *c;
	const char *dossier_icones, *arch;
	const struct zm_filtre *filtre;
	gchar *langue, *langue_courte;	/* « fr_FR » et « fr » */
	/* le composant en cours */
	bool dans, appli;
	int profondeur_description;	/* > 0 : dans <description> */
	struct zm_appli a;
	int rang_nom, rang_resume, rang_dev;	/* 0 : non traduit, 1 : langue courte, 2 : langue exacte, -1 : autre langue */
	int rang_desc;
	GString *desc;			/* la description dans la langue retenue */
	/* la <description> en cours : ses paragraphes, rangés par langue (une
	 * description entière traduite, ou chaque paragraphe : les deux formes
	 * existent) */
	GString *seau[3];
	bool seau_li[3];		/* le dernier ajout du seau était un point de liste */
	int rang_desc_cours, rang_p;
	int icone_taille;
	/* l'élément texte en cours */
	enum champ champ;
	int rang_champ;
	int icone_cours;	/* taille de l'icône en cours */
	bool icone_cache;
	gchar *cle_valeur;
	GString *texte;
};

/* Le rang d'un xml:lang : 2 langue exacte, 1 langue courte, 0 non traduit, -1 autre. */
static int rang_langue(const struct lecture *l, const char *lang) {
	if (!lang || !*lang) return 0;
	if (l->langue && !strcmp(lang, l->langue)) return 2;
	if (l->langue_courte && !strcmp(lang, l->langue_courte)) return 1;
	return -1;
}

static const char *attribut(const gchar **noms, const gchar **valeurs, const char *quoi) {
	for (int i = 0; noms[i]; i++)
		if (!strcmp(noms[i], quoi)) return valeurs[i];
	return NULL;
}

static void appli_libere(struct zm_appli *a) {
	g_free(a->id); g_free(a->nom); g_free(a->resume); g_free(a->description);
	g_free(a->licence); g_free(a->developpeur); g_free(a->icone); g_free(a->bundle);
	g_free(a->depot);
	memset(a, 0, sizeof(*a));
}

static void debut(GMarkupParseContext *ctx, const gchar *nom, const gchar **an, const gchar **av,
		gpointer data, GError **err) {
	struct lecture *l = data;
	if (!strcmp(nom, "component")) {
		const char *type = attribut(an, av, "type");
		l->dans = true;
		l->appli = type && (!strcmp(type, "desktop-application") || !strcmp(type, "desktop"));
		memset(&l->a, 0, sizeof(l->a));
		l->rang_nom = l->rang_resume = l->rang_dev = l->rang_desc = -2;
		l->icone_taille = 0;
		g_string_truncate(l->desc, 0);
		return;
	}
	if (!l->dans || !l->appli) return;
	const char *lang = attribut(an, av, "xml:lang");
	l->champ = C_RIEN;
	g_string_truncate(l->texte, 0);
	if (l->profondeur_description) {
		l->profondeur_description++;
		if (!strcmp(nom, "p")) l->champ = C_P;
		else if (!strcmp(nom, "li")) l->champ = C_LI;
		l->rang_p = lang ? rang_langue(l, lang) : l->rang_desc_cours;
		return;
	}
	if (!strcmp(nom, "id")) l->champ = C_ID;
	else if (!strcmp(nom, "name")) l->champ = C_NOM, l->rang_champ = rang_langue(l, lang);
	else if (!strcmp(nom, "summary")) l->champ = C_RESUME, l->rang_champ = rang_langue(l, lang);
	else if (!strcmp(nom, "project_license")) l->champ = C_LICENCE;
	else if (!strcmp(nom, "developer_name")) l->champ = C_DEV, l->rang_champ = rang_langue(l, lang);
	else if (!strcmp(nom, "bundle")) {
		const char *t = attribut(an, av, "type");
		if (t && !strcmp(t, "flatpak")) l->champ = C_BUNDLE;
	} else if (!strcmp(nom, "icon")) {
		const char *t = attribut(an, av, "type"), *h = attribut(an, av, "height");
		l->icone_cache = t && !strcmp(t, "cached");
		l->icone_cours = h ? (int)g_ascii_strtoll(h, NULL, 10) : 64;
		l->champ = l->icone_cache ? C_ICONE : C_RIEN;
	} else if (!strcmp(nom, "description")) {
		l->profondeur_description = 1;
		l->rang_desc_cours = rang_langue(l, lang);
		for (int k = 0; k < 3; k++) g_string_truncate(l->seau[k], 0), l->seau_li[k] = false;
	} else if (!strcmp(nom, "value")) {
		l->champ = C_VALEUR;
		g_free(l->cle_valeur);
		l->cle_valeur = g_strdup(attribut(an, av, "key"));
	} else if (!strcmp(nom, "control")) l->champ = C_CONTROLE;
	else if (!strcmp(nom, "size")) {
		const char *t = attribut(an, av, "type");
		if (t && !strcmp(t, "download")) l->champ = C_TAILLE_T;
		else if (t && !strcmp(t, "installed")) l->champ = C_TAILLE_I;
	}
	(void)ctx; (void)err;
}

static void texte(GMarkupParseContext *ctx, const gchar *t, gsize n, gpointer data, GError **err) {
	struct lecture *l = data;
	if (l->dans && l->appli && l->champ != C_RIEN) g_string_append_len(l->texte, t, (gssize)n);
	(void)ctx; (void)err;
}

/* Remplace *cible si ce rang est meilleur. */
static void garde(gchar **cible, int *rang, int nouveau, const char *valeur) {
	if (nouveau < 0 || nouveau <= *rang) return;
	g_free(*cible);
	*cible = g_strdup(valeur);
	*rang = nouveau;
}

/* Les espaces et retours à la ligne d'un paragraphe AppStream ramenés à un espace. */
static gchar *ligne_propre(const char *s) {
	GString *g = g_string_new(NULL);
	bool espace = false;
	for (; *s; s++) {
		if (g_ascii_isspace(*s)) { espace = g->len > 0; continue; }
		if (espace) g_string_append_c(g, ' ');
		espace = false;
		g_string_append_c(g, *s);
	}
	return g_string_free(g, FALSE);
}

static void ajoute_appli(struct lecture *l) {
	struct zm_appli *a = &l->a;
	l->c->lues++;
	if (!a->id || !a->nom) return;
	if (!a->bundle) a->bundle = g_strdup_printf("app/%s/%s/stable", a->id, l->arch);
	/* une appli seulement, jamais une extension : certaines (greffons audio
	 * comme « Sonobus VST3 », retour de x13alx du 2026-12-14) se disent
	 * « desktop-application » dans AppStream alors que leur référence est
	 * runtime/… ; le filtre les laisse passer par allow runtime/org.freedesktop.* */
	if (!g_str_has_prefix(a->bundle, "app/")) return;
	if (l->filtre && !zm_filtre_permet(l->filtre, a->bundle)) return;
	/* une autre arch que celle du téléphone : pas pour nous */
	gchar **p = g_strsplit(a->bundle, "/", 4);
	bool bonne_arch = g_strv_length(p) >= 3 && !strcmp(p[2], l->arch);
	g_strfreev(p);
	if (!bonne_arch) return;
	if (l->desc->len) a->description = g_strdup(l->desc->str);
	struct zm_appli *plus = g_renew(struct zm_appli, l->c->applis, l->c->n + 1);
	l->c->applis = plus;
	l->c->applis[l->c->n++] = *a;
	memset(a, 0, sizeof(*a));
}

static void fin(GMarkupParseContext *ctx, const gchar *nom, gpointer data, GError **err) {
	struct lecture *l = data;
	if (!strcmp(nom, "component")) {
		if (l->appli) ajoute_appli(l);
		appli_libere(&l->a);
		l->dans = l->appli = false;
		l->profondeur_description = 0;
		return;
	}
	if (!l->dans || !l->appli) return;
	if (l->profondeur_description) {
		if (--l->profondeur_description == 0) {
			/* la meilleure langue de cette description, si elle vaut mieux
			 * que celle déjà retenue */
			for (int k = 2; k >= 0; k--) {
				if (!l->seau[k]->len) continue;
				if (k > l->rang_desc) {
					g_string_assign(l->desc, l->seau[k]->str);
					l->rang_desc = k;
				}
				break;
			}
			return;
		}
		if (l->rang_p >= 0 && (l->champ == C_P || l->champ == C_LI)) {
			GString *d = l->seau[l->rang_p];
			gchar *propre = ligne_propre(l->texte->str);
			if (*propre) {
				bool li = l->champ == C_LI;
				/* une ligne vide entre paragraphes, et autour d'une liste */
				if (d->len) g_string_append(d, li && l->seau_li[l->rang_p] ? "\n" : "\n\n");
				if (li) g_string_append(d, "• ");
				g_string_append(d, propre);
				l->seau_li[l->rang_p] = li;
			}
			g_free(propre);
		}
		l->champ = C_RIEN;
		return;
	}
	gchar *t = g_strstrip(g_strdup(l->texte->str));
	struct zm_appli *a = &l->a;
	switch (l->champ) {
	case C_ID: g_free(a->id); a->id = g_strdup(t); break;
	case C_NOM: garde(&a->nom, &l->rang_nom, l->rang_champ, t); break;
	case C_RESUME: garde(&a->resume, &l->rang_resume, l->rang_champ, t); break;
	case C_LICENCE: g_free(a->licence); a->licence = g_strdup(t); break;
	case C_DEV: garde(&a->developpeur, &l->rang_dev, l->rang_champ, t); break;
	case C_BUNDLE: g_free(a->bundle); a->bundle = g_strdup(t); break;
	case C_ICONE:
		/* la plus grande des icônes du cache, 128 au plus */
		if (l->dossier_icones && *t && !strchr(t, '/') && l->icone_cours <= 128 && l->icone_cours > l->icone_taille) {
			gchar *taille = g_strdup_printf("%dx%d", l->icone_cours, l->icone_cours);
			gchar *chemin = g_build_filename(l->dossier_icones, taille, t, NULL);
			g_free(taille);
			if (g_file_test(chemin, G_FILE_TEST_IS_REGULAR)) {
				g_free(a->icone);
				a->icone = chemin;
				l->icone_taille = l->icone_cours;
			} else g_free(chemin);
		}
		break;
	case C_VALEUR:
		/* formes d'appareil de Purism (catalogues d'avant AppStream 1.0) */
		if (l->cle_valeur && !strcmp(l->cle_valeur, "Purism::form_factor") &&
				(!strcmp(t, "mobile") || !strcmp(t, "handset"))) a->telephone = true;
		break;
	case C_CONTROLE: if (!strcmp(t, "touch")) a->telephone = true; break;
	case C_TAILLE_T: a->telechargement = g_ascii_strtoll(t, NULL, 10); break;
	case C_TAILLE_I: a->installe = g_ascii_strtoll(t, NULL, 10); break;
	default: break;
	}
	g_free(t);
	l->champ = C_RIEN;
	(void)ctx; (void)err;
}

static int compare_noms(const void *x, const void *y) {
	const struct zm_appli *a = x, *b = y;
	gchar *ka = g_utf8_collate_key(a->nom, -1), *kb = g_utf8_collate_key(b->nom, -1);
	int r = strcmp(ka, kb);
	g_free(ka);
	g_free(kb);
	return r ? r : strcmp(a->id, b->id);
}

int zm_catalogue_lit(struct zm_catalogue *c, const char *chemin, const char *dossier_icones,
		const char *langue, const char *arch, const struct zm_filtre *filtre) {
	memset(c, 0, sizeof(*c));
	GFile *fichier = g_file_new_for_path(chemin);
	GError *e = NULL;
	GInputStream *flux = G_INPUT_STREAM(g_file_read(fichier, NULL, &e));
	g_object_unref(fichier);
	if (!flux) {
		int err = e && e->domain == G_IO_ERROR && e->code == G_IO_ERROR_NOT_FOUND ? ENOENT : EIO;
		g_clear_error(&e);
		return err;
	}
	if (g_str_has_suffix(chemin, ".gz")) {
		GZlibDecompressor *d = g_zlib_decompressor_new(G_ZLIB_COMPRESSOR_FORMAT_GZIP);
		GInputStream *dec = g_converter_input_stream_new(flux, G_CONVERTER(d));
		g_object_unref(d);
		g_object_unref(flux);
		flux = dec;
	}
	struct lecture l = { .c = c, .dossier_icones = dossier_icones, .arch = arch ? arch : "aarch64", .filtre = filtre };
	if (langue && *langue) {
		l.langue = g_strdup(langue);
		char *point = strpbrk(l.langue, ".@");
		if (point) *point = 0;
		l.langue_courte = g_strndup(l.langue, strcspn(l.langue, "_"));
	}
	l.desc = g_string_new(NULL);
	for (int k = 0; k < 3; k++) l.seau[k] = g_string_new(NULL);
	l.texte = g_string_new(NULL);
	static const GMarkupParser lecteur = { debut, fin, texte, NULL, NULL };
	GMarkupParseContext *ctx = g_markup_parse_context_new(&lecteur, 0, &l, NULL);
	char tampon[65536];
	int err = 0;
	for (;;) {
		gssize n = g_input_stream_read(flux, tampon, sizeof(tampon), NULL, &e);
		if (n < 0) { err = EIO; break; }
		if (n == 0) break;
		if (!g_markup_parse_context_parse(ctx, tampon, n, &e)) { err = EINVAL; break; }
	}
	if (!err && !g_markup_parse_context_end_parse(ctx, &e)) err = EINVAL;
	g_clear_error(&e);
	g_markup_parse_context_free(ctx);
	g_object_unref(flux);
	appli_libere(&l.a);
	g_free(l.langue);
	g_free(l.langue_courte);
	g_free(l.cle_valeur);
	g_string_free(l.desc, TRUE);
	for (int k = 0; k < 3; k++) g_string_free(l.seau[k], TRUE);
	g_string_free(l.texte, TRUE);
	if (err) {
		zm_catalogue_libere(c);
		return err;
	}
	/* une même appli citée deux fois : la première est gardée */
	if (c->n > 1) qsort(c->applis, (size_t)c->n, sizeof(*c->applis), compare_noms);
	int garde_n = 0;
	for (int i = 0; i < c->n; i++) {
		bool deja = false;
		for (int j = 0; j < garde_n && !deja; j++) deja = !strcmp(c->applis[j].id, c->applis[i].id);
		if (deja) appli_libere(&c->applis[i]);
		else c->applis[garde_n++] = c->applis[i];
	}
	c->n = garde_n;
	return 0;
}

void zm_catalogue_libere(struct zm_catalogue *c) {
	for (int i = 0; i < c->n; i++) appli_libere(&c->applis[i]);
	g_free(c->applis);
	memset(c, 0, sizeof(*c));
}

void zm_catalogue_fusionne(struct zm_catalogue *c, struct zm_catalogue *autre, const char *depot) {
	if (autre->n) c->applis = g_renew(struct zm_appli, c->applis, c->n + autre->n);
	for (int i = 0; i < autre->n; i++) {
		struct zm_appli *a = &autre->applis[i];
		if (zm_catalogue_trouve(c, a->id)) { appli_libere(a); continue; }
		g_free(a->depot);
		a->depot = depot ? g_strdup(depot) : NULL;
		c->applis[c->n++] = *a;
	}
	c->lues += autre->lues;
	g_free(autre->applis);
	memset(autre, 0, sizeof(*autre));
	if (c->n > 1) qsort(c->applis, (size_t)c->n, sizeof(*c->applis), compare_noms);
}

const struct zm_appli *zm_catalogue_trouve(const struct zm_catalogue *c, const char *id) {
	for (int i = 0; i < c->n; i++)
		if (!strcmp(c->applis[i].id, id)) return &c->applis[i];
	return NULL;
}

/* minuscules, sans accents */
static gchar *plie(const char *s) {
	if (!s) return g_strdup("");
	gchar *ascii = g_str_to_ascii(s, "C");
	gchar *bas = g_ascii_strdown(ascii, -1);
	g_free(ascii);
	return bas;
}

struct trouve { int indice, score; };

static int compare_trouves(const void *x, const void *y) {
	const struct trouve *a = x, *b = y;
	if (a->score != b->score) return b->score - a->score;
	return a->indice - b->indice;	/* à score égal : l'ordre du catalogue (par nom) */
}

int zm_cherche(const struct zm_catalogue *c, const char *texte, int *resultats, int max) {
	gchar *t = plie(texte);
	gchar **mots = g_strsplit_set(t, " \t", -1);
	g_free(t);
	GPtrArray *aiguilles = g_ptr_array_new();
	for (int k = 0; mots[k]; k++)
		if (*mots[k]) g_ptr_array_add(aiguilles, mots[k]);
	struct trouve *trouves = g_new(struct trouve, c->n > 0 ? c->n : 1);
	int n = 0;
	for (int i = 0; i < c->n && aiguilles->len; i++) {
		gchar *nom = plie(c->applis[i].nom), *res = plie(c->applis[i].resume), *id = plie(c->applis[i].id);
		int score = 0;
		bool tous = true;
		for (guint k = 0; k < aiguilles->len && tous; k++) {
			const char *m = g_ptr_array_index(aiguilles, k);
			if (g_str_has_prefix(nom, m)) score += 30;
			else if (strstr(nom, m)) score += 20;
			else if (strstr(res, m)) score += 10;
			else if (strstr(id, m)) score += 5;
			else tous = false;
		}
		g_free(nom); g_free(res); g_free(id);
		if (tous) trouves[n++] = (struct trouve){ i, score };
	}
	if (n > 1) qsort(trouves, (size_t)n, sizeof(*trouves), compare_trouves);
	if (n > max) n = max;
	for (int i = 0; i < n; i++) resultats[i] = trouves[i].indice;
	g_free(trouves);
	g_ptr_array_free(aiguilles, TRUE);	/* les chaînes restent à mots */
	g_strfreev(mots);
	return n;
}

/* ---- installées ---- */

static int compare_ids(const void *x, const void *y) {
	return strcmp(*(char *const *)x, *(char *const *)y);
}

int zm_installees(const char *dossier_flatpak, char ***ids) {
	*ids = NULL;
	gchar *app = g_build_filename(dossier_flatpak, "app", NULL);
	GDir *d = g_dir_open(app, 0, NULL);
	if (!d) { g_free(app); return 0; }
	GPtrArray *liste = g_ptr_array_new();
	const char *nom;
	while ((nom = g_dir_read_name(d))) {
		if (nom[0] == '.') continue;
		gchar *courant = g_build_filename(app, nom, "current", NULL);
		struct stat st;
		if (stat(courant, &st) == 0 && S_ISDIR(st.st_mode)) g_ptr_array_add(liste, g_strdup(nom));
		g_free(courant);
	}
	g_dir_close(d);
	g_free(app);
	int n = (int)liste->len;
	if (n > 1) qsort(liste->pdata, (size_t)n, sizeof(char *), compare_ids);
	*ids = (char **)g_ptr_array_free(liste, n == 0);
	return n;
}

void zm_ids_libere(char **ids, int n) {
	for (int i = 0; i < n; i++) g_free(ids[i]);
	g_free(ids);
}

char *zm_dossier_flatpak(void) {
	return g_build_filename(g_get_user_data_dir(), "flatpak", NULL);
}

char *zm_chemin_catalogue(const char *dossier_flatpak, const char *depot, const char *arch) {
	return g_build_filename(dossier_flatpak, "appstream", depot, arch, "active", "appstream.xml.gz", NULL);
}

char *zm_chemin_icones(const char *dossier_flatpak, const char *depot, const char *arch) {
	return g_build_filename(dossier_flatpak, "appstream", depot, arch, "active", "icons", NULL);
}
