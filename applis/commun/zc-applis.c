// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : « ouvrir avec… » (zc-applis.h).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14
 * (shell 22, pour Fichiers ; pièce commune annoncée au shell 6).
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zc-applis.h"
#include "zc-ouvrir.h"
#include "zc-types.h"
#include "zc-util.h"

#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

#define CHEMIN 4096
#define FICHIER (CHEMIN + 64)	/* un chemin de dossier, plus un nom de fichier */
#define DOSSIERS_MAX 16

/* ---- dossiers XDG ---- */

static void dossier_ou(char *sortie, size_t n, const char *var, const char *sous_maison) {
	const char *v = getenv(var), *m = getenv("HOME");
	if (v && v[0] == '/') snprintf(sortie, n, "%s", v);
	else snprintf(sortie, n, "%s/%s", m ? m : "", sous_maison);
}

/* Découpe une liste « a:b:c » (ou `defaut`) en dossiers absolus. */
static int liste_ou(char dossiers[][CHEMIN], int max, const char *var, const char *defaut) {
	const char *v = getenv(var);
	if (!v || !*v) v = defaut;
	int n = 0;
	while (*v && n < max) {
		size_t l = strcspn(v, ":");
		if (l && v[0] == '/' && l < CHEMIN) {
			memcpy(dossiers[n], v, l);
			dossiers[n++][l] = 0;
		}
		v += l;
		if (*v == ':') v++;
	}
	return n;
}

/* ---- langue ---- */

/* La langue des Paramètres (~/.config/ztmetro/config, « language = fr »),
 * sinon celle de LANG. */
static void langue(char *sortie, size_t n) {
	char conf[CHEMIN], ligne[256];
	sortie[0] = 0;
	dossier_ou(conf, sizeof(conf), "XDG_CONFIG_HOME", ".config");
	strncat(conf, "/ztmetro/config", sizeof(conf) - strlen(conf) - 1);
	FILE *f = fopen(conf, "r");
	while (f && fgets(ligne, sizeof(ligne), f)) {
		char *p = ligne + strspn(ligne, " \t");
		if (strncmp(p, "language", 8)) continue;
		p += 8;
		p += strspn(p, " \t");
		if (*p != '=') continue;
		p++;
		p += strspn(p, " \t");
		size_t l = strcspn(p, " \t\r\n");
		snprintf(sortie, n, "%.*s", (int)l, p);
	}
	if (f) fclose(f);
	if (!sortie[0]) {
		const char *l = getenv("LANG");
		if (l && strcmp(l, "C") && strncmp(l, "C.", 2) && strcmp(l, "POSIX")) snprintf(sortie, n, "%.*s", (int)strcspn(l, "_.@"), l);
	}
}

/* ---- les .desktop ---- */

struct entree {
	struct zc_appli a;
	char types[1024];	/* MimeType, « ;a;b; » */
	bool cachee;		/* Hidden=true : comme absente */
};

struct lecture {
	struct entree *e;
	int n, cap;
	char langue[16];
};

static bool deja(const struct lecture *l, const char *id) {
	for (int i = 0; i < l->n; i++)
		if (!strcmp(l->e[i].a.id, id)) return true;
	return false;
}

static void lis_desktop(struct lecture *l, const char *chemin, const char *id) {
	if (deja(l, id)) return;	/* le premier dossier l'emporte */
	FILE *f = fopen(chemin, "r");
	if (!f) return;
	struct entree e = { 0 };
	snprintf(e.a.id, sizeof(e.a.id), "%s", id);
	char ligne[2048], type[32] = "";
	bool groupe = false, nom_traduit = false;
	char cle_nom[48];
	snprintf(cle_nom, sizeof(cle_nom), "Name[%s]", l->langue);
	while (fgets(ligne, sizeof(ligne), f)) {
		ligne[strcspn(ligne, "\r\n")] = 0;
		if (ligne[0] == '[') {
			groupe = !strcmp(ligne, "[Desktop Entry]");
			continue;
		}
		char *egal = strchr(ligne, '=');
		if (!groupe || !egal || ligne[0] == '#') continue;
		char *fin = egal;
		while (fin > ligne && fin[-1] == ' ') fin--;
		*fin = 0;
		const char *v = egal + 1 + strspn(egal + 1, " ");
		if (!strcmp(ligne, "Type")) snprintf(type, sizeof(type), "%s", v);
		else if (!strcmp(ligne, "Name") && !nom_traduit) snprintf(e.a.nom, sizeof(e.a.nom), "%s", v);
		else if (l->langue[0] && !strcmp(ligne, cle_nom)) {
			snprintf(e.a.nom, sizeof(e.a.nom), "%s", v);
			nom_traduit = true;
		} else if (!strcmp(ligne, "Exec")) snprintf(e.a.exec, sizeof(e.a.exec), "%s", v);
		else if (!strcmp(ligne, "Icon")) snprintf(e.a.icone, sizeof(e.a.icone), "%s", v);
		else if (!strcmp(ligne, "MimeType")) snprintf(e.types, sizeof(e.types), ";%s;", v);
		else if (!strcmp(ligne, "Hidden")) e.cachee = !strcmp(v, "true");
	}
	fclose(f);
	/* même cachée, elle masque celle du même identifiant plus loin */
	if (strcmp(type, "Application") || !e.a.exec[0] || !e.a.nom[0]) e.cachee = true;
	e.a.notre = !strncmp(id, "zt", 2);
	if (l->n == l->cap) {
		int cap = l->cap ? l->cap * 2 : 64;
		struct entree *plus = realloc(l->e, (size_t)cap * sizeof(*plus));
		if (!plus) return;
		l->e = plus;
		l->cap = cap;
	}
	l->e[l->n++] = e;
}

/* Un dossier « applications » et ses sous-dossiers (« kde4/x.desktop » a
 * pour identifiant « kde4-x.desktop »). */
static void parcours(struct lecture *l, const char *dossier, const char *prefixe, int profondeur) {
	DIR *d = opendir(dossier);
	if (!d) return;
	struct dirent *de;
	while ((de = readdir(d))) {
		if (de->d_name[0] == '.') continue;
		char chemin[CHEMIN], id[256];
		if (snprintf(chemin, sizeof(chemin), "%s/%s", dossier, de->d_name) >= (int)sizeof(chemin)) continue;
		struct stat st;
		if (stat(chemin, &st) < 0) continue;
		if (S_ISDIR(st.st_mode)) {
			if (profondeur < 3 && snprintf(id, sizeof(id), "%s%s-", prefixe, de->d_name) < (int)sizeof(id))
				parcours(l, chemin, id, profondeur + 1);
			continue;
		}
		size_t n = strlen(de->d_name);
		if (n < 9 || strcmp(de->d_name + n - 8, ".desktop")) continue;
		if (snprintf(id, sizeof(id), "%s%s", prefixe, de->d_name) >= (int)sizeof(id)) continue;
		lis_desktop(l, chemin, id);
	}
	closedir(d);
}

/* ---- mimeapps.list ---- */

/* `liste` (« a.desktop;b.desktop; ») contient-elle `id` ? */
static bool dans_liste(const char *liste, const char *id) {
	size_t n = strlen(id);
	for (const char *p = liste; *p;) {
		size_t l = strcspn(p, ";");
		if (l == n && !strncmp(p, id, n)) return true;
		p += l;
		if (*p == ';') p++;
	}
	return false;
}

/* Un type de MimeType vaut-il pour `mime` ? « image/<tout> » vaut pour « image/png ». */
static bool type_vaut(const char *types, const char *mime) {
	for (const char *p = types; *p;) {
		size_t l = strcspn(p, ";");
		if (l && ((l == strlen(mime) && !strncmp(p, mime, l)) ||
				(l >= 2 && p[l - 1] == '*' && p[l - 2] == '/' && !strncmp(p, mime, l - 1))))
			return true;
		p += l;
		if (*p == ';') p++;
	}
	return false;
}

/* La valeur de `mime` dans la section `section` du fichier (vide sinon). */
static void valeur(const char *fichier, const char *section, const char *mime, char *sortie, size_t n) {
	sortie[0] = 0;
	FILE *f = fopen(fichier, "r");
	if (!f) return;
	char ligne[2048];
	bool dedans = false;
	size_t lm = strlen(mime);
	while (fgets(ligne, sizeof(ligne), f)) {
		ligne[strcspn(ligne, "\r\n")] = 0;
		if (ligne[0] == '[') {
			dedans = !strcmp(ligne, section);
			continue;
		}
		if (dedans && !strncmp(ligne, mime, lm) && ligne[lm] == '=') {
			snprintf(sortie, n, "%s;", ligne + lm + 1);
			break;
		}
	}
	fclose(f);
}

/* Les fichiers mimeapps.list, du plus prioritaire au moins prioritaire. */
static int fichiers_mimeapps(char fichiers[][FICHIER], int max) {
	char config[CHEMIN], donnees[CHEMIN], dirs[DOSSIERS_MAX][CHEMIN], bureau[64] = "";
	const char *b = getenv("XDG_CURRENT_DESKTOP");
	for (size_t i = 0; b && b[i] && b[i] != ':' && i + 1 < sizeof(bureau); i++) {
		bureau[i] = (char)tolower((unsigned char)b[i]);
		bureau[i + 1] = 0;
	}
	int n = 0;
	dossier_ou(config, sizeof(config), "XDG_CONFIG_HOME", ".config");
	if (bureau[0] && n < max) snprintf(fichiers[n++], FICHIER, "%s/%s-mimeapps.list", config, bureau);
	if (n < max) snprintf(fichiers[n++], FICHIER, "%s/mimeapps.list", config);
	int k = liste_ou(dirs, DOSSIERS_MAX, "XDG_CONFIG_DIRS", "/etc/xdg");
	for (int i = 0; i < k && n < max; i++) {
		if (bureau[0] && n < max) snprintf(fichiers[n++], FICHIER, "%.4000s/%s-mimeapps.list", dirs[i], bureau);
		if (n < max) snprintf(fichiers[n++], FICHIER, "%.4000s/mimeapps.list", dirs[i]);
	}
	dossier_ou(donnees, sizeof(donnees), "XDG_DATA_HOME", ".local/share");
	if (n < max) snprintf(fichiers[n++], FICHIER, "%s/applications/mimeapps.list", donnees);
	k = liste_ou(dirs, DOSSIERS_MAX, "XDG_DATA_DIRS", "/usr/local/share:/usr/share");
	for (int i = 0; i < k && n < max; i++) snprintf(fichiers[n++], FICHIER, "%.4000s/applications/mimeapps.list", dirs[i]);
	return n;
}

/* ---- la liste ---- */

const char *zc_mime_de(const char *chemin, char *sortie, size_t n) {
	struct stat st;
	const struct zc_type *t;
	if (chemin && stat(chemin, &st) == 0 && S_ISDIR(st.st_mode)) snprintf(sortie, n, "inode/directory");
	else if (chemin && (t = zc_type_de(chemin)) && t->mime) snprintf(sortie, n, "%s", t->mime);
	else snprintf(sortie, n, "application/octet-stream");
	return sortie;
}

static int compare(const void *x, const void *y) {
	const struct zc_appli *a = x, *b = y;
	if (a->defaut != b->defaut) return a->defaut ? -1 : 1;
	if (a->notre != b->notre) return a->notre ? -1 : 1;
	int c = strcasecmp(a->nom, b->nom);
	return c ? c : strcmp(a->id, b->id);
}

int zc_applis_pour(const char *mime, struct zc_appli **liste) {
	*liste = NULL;
	if (!mime || !*mime || strchr(mime, '=') || strchr(mime, '\n')) return 0;
	struct lecture l = { 0 };
	langue(l.langue, sizeof(l.langue));
	/* les dossiers d'applis : le personnel d'abord */
	char donnees[CHEMIN], dirs[DOSSIERS_MAX][CHEMIN], app[FICHIER];
	dossier_ou(donnees, sizeof(donnees), "XDG_DATA_HOME", ".local/share");
	snprintf(app, sizeof(app), "%s/applications", donnees);
	parcours(&l, app, "", 0);
	int k = liste_ou(dirs, DOSSIERS_MAX, "XDG_DATA_DIRS", "/usr/local/share:/usr/share");
	for (int i = 0; i < k; i++) {
		if (snprintf(app, sizeof(app), "%s/applications", dirs[i]) < (int)sizeof(app)) parcours(&l, app, "", 0);
	}

	/* associations, de la plus prioritaire à la moins : un retrait vaut pour
	 * son fichier et ceux d'après, et pour les MimeType des .desktop */
	char fichiers[2 * DOSSIERS_MAX + 4][FICHIER];
	int nf = fichiers_mimeapps(fichiers, 2 * DOSSIERS_MAX + 4);
	char retirees[4096] = ";", ajout[2048], defaut[2048], par_defaut[256] = "";
	bool *gardee = calloc((size_t)(l.n ? l.n : 1), sizeof(bool));
	for (int f = 0; f < nf && gardee; f++) {
		valeur(fichiers[f], "[Removed Associations]", mime, ajout, sizeof(ajout));
		if (strlen(retirees) + strlen(ajout) < sizeof(retirees)) strcat(retirees, ajout);
		valeur(fichiers[f], "[Added Associations]", mime, ajout, sizeof(ajout));
		for (int i = 0; i < l.n; i++)
			if (!l.e[i].cachee && dans_liste(ajout, l.e[i].a.id) && !dans_liste(retirees, l.e[i].a.id)) gardee[i] = true;
		/* le premier défaut qui désigne une appli présente l'emporte */
		if (!par_defaut[0]) {
			valeur(fichiers[f], "[Default Applications]", mime, defaut, sizeof(defaut));
			for (const char *p = defaut; *p && !par_defaut[0];) {
				size_t n = strcspn(p, ";");
				for (int i = 0; i < l.n; i++)
					if (!l.e[i].cachee && strlen(l.e[i].a.id) == n && !strncmp(p, l.e[i].a.id, n))
						snprintf(par_defaut, sizeof(par_defaut), "%s", l.e[i].a.id);
				p += n;
				if (*p == ';') p++;
			}
		}
	}
	for (int i = 0; i < l.n && gardee; i++)
		if (!l.e[i].cachee && type_vaut(l.e[i].types, mime) && !dans_liste(retirees, l.e[i].a.id)) gardee[i] = true;

	int n = 0;
	struct zc_appli *sortie = malloc(sizeof(*sortie) * (size_t)(l.n ? l.n : 1));
	for (int i = 0; sortie && gardee && i < l.n; i++) {
		bool est_defaut = par_defaut[0] && !strcmp(l.e[i].a.id, par_defaut);
		if (!gardee[i] && !est_defaut) continue;
		sortie[n] = l.e[i].a;
		sortie[n++].defaut = est_defaut;
	}
	free(gardee);
	free(l.e);
	if (n > 1) qsort(sortie, (size_t)n, sizeof(*sortie), compare);
	if (!n) {
		free(sortie);
		sortie = NULL;
	}
	*liste = sortie;
	return n;
}

/* ---- retenir le choix ---- */

bool zc_appli_retenir(const char *mime, const char *id) {
	if (!mime || !id || !*mime || !*id || strpbrk(mime, "=\n[]") || strpbrk(id, "=\n;[]/")) return false;
	char config[CHEMIN], fichier[FICHIER];
	dossier_ou(config, sizeof(config), "XDG_CONFIG_HOME", ".config");
	if (!zc_creer_dossier(config)) return false;
	snprintf(fichier, sizeof(fichier), "%s/mimeapps.list", config);
	size_t taille = 0;
	char *avant = zc_lire_fichier(fichier, 1 << 20, &taille);
	size_t cap = taille + strlen(mime) + strlen(id) + 64;
	char *apres = malloc(cap);
	if (!apres) { free(avant); return false; }
	size_t n = 0;
	bool dans = false, ecrit = false, section_vue = false;
	size_t lm = strlen(mime);
	/* recopie ligne à ligne : la ligne du type est remplacée, ou ajoutée à
	 * la fin de la section ; la section est créée s'il n'y en a pas */
	for (char *p = avant; p && *p;) {
		size_t l = strcspn(p, "\n");
		bool tete = p[0] == '[';
		if (tete && dans && !ecrit) {
			n += (size_t)snprintf(apres + n, cap - n, "%s=%s;\n", mime, id);
			ecrit = true;
		}
		if (tete) {
			dans = l == 22 && !strncmp(p, "[Default Applications]", 22);
			section_vue |= dans;
		}
		if (dans && !tete && !strncmp(p, mime, lm) && p[lm] == '=') {
			if (!ecrit) n += (size_t)snprintf(apres + n, cap - n, "%s=%s;\n", mime, id);
			ecrit = true;
		} else {
			memcpy(apres + n, p, l);
			n += l;
			apres[n++] = '\n';
		}
		p += l;
		if (*p == '\n') p++;
	}
	if (!ecrit) {
		if (!section_vue) n += (size_t)snprintf(apres + n, cap - n, "%s[Default Applications]\n", n ? "\n" : "");
		n += (size_t)snprintf(apres + n, cap - n, "%s=%s;\n", mime, id);
	}
	bool bon = zc_ecrire_atomique(fichier, apres, n, 0644);
	free(avant);
	free(apres);
	return bon;
}

/* ---- lancer ---- */

/* Ajoute un caractère au mot en cours. */
static bool met(char **q, char *fin, char c) {
	if (*q >= fin) return false;
	*(*q)++ = c;
	return true;
}

int zc_exec_argv(const char *exec, const char *chemin, const char *icone, const char *nom,
		char **argv, int max, char *tampon, size_t taille) {
	if (!exec || max < 2 || taille < 2) return -1;
	char *q = tampon, *fin = tampon + taille - 1;
	int n = 0;
	bool fichier_mis = false;
	const char *p = exec;
	while (*p) {
		while (*p == ' ' || *p == '\t') p++;
		if (!*p) break;
		if (n >= max - 2) return -1;
		char *mot = q;
		bool entre = false, rien = true;	/* entre guillemets ; le mot ne contient qu'un code */
		bool seul_code = false;
		while (*p && (entre || (*p != ' ' && *p != '\t'))) {
			if (*p == '"') {
				entre = !entre;
				p++;
				rien = false;
				continue;
			}
			if (entre && *p == '\\' && p[1] && strchr("\"`$\\", p[1])) {
				if (!met(&q, fin, p[1])) return -1;
				p += 2;
				rien = false;
				continue;
			}
			if (*p == '%' && p[1]) {
				char c = p[1];
				p += 2;
				if (c == '%') {
					if (!met(&q, fin, '%')) return -1;
					rien = false;
					continue;
				}
				if (entre) return -1;	/* la norme interdit un code entre guillemets */
				if (strchr("fFuU", c)) {
					if (!chemin) continue;
					for (const char *s = chemin; *s; s++)
						if (!met(&q, fin, *s)) return -1;
					fichier_mis = true;
					rien = false;
				} else if (c == 'i') {
					seul_code = icone && *icone;
					if (seul_code) {	/* « --icon » puis l'icône : deux arguments */
						const char *a = "--icon";
						for (const char *s = a; *s; s++)
							if (!met(&q, fin, *s)) return -1;
						if (!met(&q, fin, 0)) return -1;
						argv[n++] = mot;
						if (n >= max - 2) return -1;
						mot = q;
						for (const char *s = icone; *s; s++)
							if (!met(&q, fin, *s)) return -1;
						rien = false;
					}
				} else if (c == 'c') {
					for (const char *s = nom ? nom : ""; *s; s++)
						if (!met(&q, fin, *s)) return -1;
					rien = !nom || !*nom;
				} else if (strchr("kdDnNvm", c)) {
					/* %k : pas de chemin de .desktop ici ; les autres sont dépréciés : retirés */
				} else return -1;
				continue;
			}
			if (!met(&q, fin, *p)) return -1;
			p++;
			rien = false;
		}
		if (entre) return -1;
		if (rien) {	/* un code qui ne donne rien : pas d'argument vide */
			q = mot;
			continue;
		}
		if (!met(&q, fin, 0)) return -1;
		argv[n++] = mot;
	}
	if (!fichier_mis && chemin) {	/* pas de code : le fichier à la fin */
		if (n >= max - 1) return -1;
		char *mot = q;
		for (const char *s = chemin; *s; s++)
			if (!met(&q, fin, *s)) return -1;
		if (!met(&q, fin, 0)) return -1;
		argv[n++] = mot;
	}
	argv[n] = NULL;
	return n;
}

bool zc_ouvrir_avec(const char *chemin, const struct zc_appli *a) {
	if (!chemin || chemin[0] != '/' || !a) return false;
	char *argv[64], tampon[8192];
	int n = zc_exec_argv(a->exec, chemin, a->icone, a->nom, argv, 64, tampon, sizeof(tampon));
	if (n < 1) return false;
	bool fait = zc_lancer((const char *const *)argv);
	if (fait) zc_recent_noter(chemin);
	return fait;
}
