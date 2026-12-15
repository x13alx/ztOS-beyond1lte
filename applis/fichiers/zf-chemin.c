// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : chemins. Dossiers XDG, jointure, parent, « est sous », création
// de dossiers, écriture atomique. Voir zf-chemin.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-chemin.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

const char *zf_maison(void) {
	static char maison[ZF_CHEMIN_MAX];
	const char *h = getenv("HOME");
	if (!h || h[0] != '/') return "";
	size_t n = strlen(h);
	while (n > 1 && h[n - 1] == '/') n--;
	if (n >= sizeof(maison)) return "";
	memcpy(maison, h, n);
	maison[n] = 0;
	return maison;
}

static bool xdg(char *sortie, size_t taille, const char *variable, const char *defaut) {
	const char *v = getenv(variable);
	if (v && v[0] == '/') {
		int n = snprintf(sortie, taille, "%s", v);
		return n > 0 && (size_t)n < taille;
	}
	const char *maison = zf_maison();
	if (!maison[0]) return false;
	return zf_joint(sortie, taille, maison, defaut);
}

bool zf_dossier_donnees(char *sortie, size_t taille) {
	return xdg(sortie, taille, "XDG_DATA_HOME", ".local/share");
}

bool zf_dossier_reglages(char *sortie, size_t taille) {
	return xdg(sortie, taille, "XDG_CONFIG_HOME", ".config");
}

bool zf_joint(char *sortie, size_t taille, const char *base, const char *nom) {
	size_t lb = strlen(base);
	while (lb > 1 && base[lb - 1] == '/') lb--;
	const char *sep = lb == 1 && base[0] == '/' ? "" : "/";
	int n = snprintf(sortie, taille, "%.*s%s%s", (int)lb, base, sep, nom);
	return n > 0 && (size_t)n < taille;
}

const char *zf_nom(const char *chemin) {
	const char *barre = strrchr(chemin, '/');
	return barre ? barre + 1 : chemin;
}

bool zf_parent(char *sortie, size_t taille, const char *chemin) {
	const char *barre = strrchr(chemin, '/');
	if (!barre || barre == chemin) {
		if (taille < 2) return false;
		sortie[0] = '/';
		sortie[1] = 0;
		return true;
	}
	size_t n = (size_t)(barre - chemin);
	if (n >= taille) return false;
	memcpy(sortie, chemin, n);
	sortie[n] = 0;
	return true;
}

bool zf_est_sous(const char *chemin, const char *racine) {
	size_t n = strlen(racine);
	while (n > 1 && racine[n - 1] == '/') n--;
	if (n == 1 && racine[0] == '/') return chemin[0] == '/';
	if (strncmp(chemin, racine, n)) return false;
	return chemin[n] == 0 || chemin[n] == '/';
}

int zf_cree_dossiers(const char *chemin, mode_t mode) {
	char tampon[ZF_CHEMIN_MAX];
	size_t n = strlen(chemin);
	if (!n || n >= sizeof(tampon)) return ENAMETOOLONG;
	memcpy(tampon, chemin, n + 1);
	for (char *p = tampon + 1;; p++) {
		if (*p && *p != '/') continue;
		char garde = *p;
		*p = 0;
		if (mkdir(tampon, mode) < 0 && errno != EEXIST) return errno;
		if (!garde) break;
		*p = garde;
	}
	struct stat st;
	if (stat(tampon, &st) < 0) return errno;
	return S_ISDIR(st.st_mode) ? 0 : ENOTDIR;
}

int zf_ecrit_atomique(const char *chemin, const char *contenu, size_t longueur, mode_t mode) {
	char temporaire[ZF_CHEMIN_MAX];
	int n = snprintf(temporaire, sizeof(temporaire), "%s.tmp.XXXXXX", chemin);
	if (n <= 0 || (size_t)n >= sizeof(temporaire)) return ENAMETOOLONG;
	int fd = mkostemp(temporaire, O_CLOEXEC);
	if (fd < 0) return errno;
	int err = 0;
	size_t fait = 0;
	while (fait < longueur) {
		ssize_t k = write(fd, contenu + fait, longueur - fait);
		if (k < 0) {
			if (errno == EINTR) continue;
			err = errno;
			break;
		}
		fait += (size_t)k;
	}
	if (!err && fchmod(fd, mode) < 0) err = errno;
	if (!err && fsync(fd) < 0) err = errno;
	if (close(fd) < 0 && !err) err = errno;
	if (!err && rename(temporaire, chemin) < 0) err = errno;
	if (err) unlink(temporaire);
	return err;
}

char *zf_lit_fichier(const char *chemin, size_t *longueur) {
	int fd = open(chemin, O_RDONLY | O_CLOEXEC);
	if (fd < 0) return NULL;
	size_t cap = 4096, n = 0;
	char *t = malloc(cap + 1);
	while (t) {
		ssize_t k = read(fd, t + n, cap - n);
		if (k < 0) {
			if (errno == EINTR) continue;
			free(t);
			t = NULL;
			break;
		}
		if (k == 0) break;
		n += (size_t)k;
		if (n == cap) {
			if (cap >= 1024 * 1024) { free(t); t = NULL; break; }
			cap *= 2;
			char *plus = realloc(t, cap + 1);
			if (!plus) { free(t); t = NULL; break; }
			t = plus;
		}
	}
	close(fd);
	if (!t) return NULL;
	t[n] = 0;
	if (longueur) *longueur = n;
	return t;
}

static const char *const xdg_defaut[][2] = {
	{ "DESKTOP", "Desktop" }, { "DOWNLOAD", "Downloads" }, { "TEMPLATES", "Templates" },
	{ "PUBLICSHARE", "Public" }, { "DOCUMENTS", "Documents" }, { "MUSIC", "Music" },
	{ "PICTURES", "Pictures" }, { "VIDEOS", "Videos" },
};

int zf_xdg_nombre(void) { return (int)(sizeof(xdg_defaut) / sizeof(xdg_defaut[0])); }
const char *zf_xdg_cle(int i) { return i >= 0 && i < zf_xdg_nombre() ? xdg_defaut[i][0] : NULL; }

bool zf_dossier_xdg(const char *cle, char *sortie, size_t taille) {
	const char *maison = zf_maison();
	char reglages[ZF_CHEMIN_MAX], fichier[ZF_CHEMIN_MAX], motif[64];
	if (!maison[0]) return false;
	int lm = snprintf(motif, sizeof(motif), "XDG_%s_DIR=", cle);
	if (lm <= 0 || (size_t)lm >= sizeof(motif)) return false;
	char *texte = NULL;
	if (zf_dossier_reglages(reglages, sizeof(reglages)) && zf_joint(fichier, sizeof(fichier), reglages, "user-dirs.dirs"))
		texte = zf_lit_fichier(fichier, NULL);
	bool trouve = false;
	char *suite = NULL;
	for (char *ligne = texte ? strtok_r(texte, "\n", &suite) : NULL; ligne && !trouve; ligne = strtok_r(NULL, "\n", &suite)) {
		while (*ligne == ' ' || *ligne == '\t') ligne++;
		if (strncmp(ligne, motif, (size_t)lm)) continue;
		char *v = ligne + lm;
		/* la forme écrite par xdg-user-dirs : "$HOME/Nom" ou "/chemin/absolu" */
		if (*v == '"') v++;
		char *fin = strchr(v, '"');
		if (fin) *fin = 0;
		int n = -1;
		if (!strncmp(v, "$HOME/", 6)) n = snprintf(sortie, taille, "%s/%s", maison, v + 6);
		else if (v[0] == '/') n = snprintf(sortie, taille, "%s", v);
		if (n > 0 && (size_t)n < taille) {
			size_t l = (size_t)n;
			while (l > 1 && sortie[l - 1] == '/') sortie[--l] = 0;
			/* « désactivé » s'écrit "$HOME/" : pas un dossier à nous */
			trouve = strcmp(sortie, maison) != 0;
		}
	}
	free(texte);
	if (trouve) return true;
	for (int i = 0; i < zf_xdg_nombre(); i++)
		if (!strcmp(cle, xdg_defaut[i][0])) return zf_joint(sortie, taille, maison, xdg_defaut[i][1]);
	return false;
}

/* `chemin` est-il la racine, le dossier personnel, ce qui le contient, ou un
 * dossier XDG ? Comparaison de textes : `reels` demande aussi les chemins
 * réels du dossier personnel et des dossiers XDG. */
static bool protege_texte(const char *chemin, bool reels) {
	const char *maison = zf_maison();
	char r[PATH_MAX], d[ZF_CHEMIN_MAX];
	if (!chemin[0] || (chemin[0] == '/' && !chemin[1])) return true;
	if (maison[0] && zf_est_sous(maison, chemin)) return true;
	if (reels && maison[0] && realpath(maison, r) && zf_est_sous(r, chemin)) return true;
	for (int i = 0; i < zf_xdg_nombre(); i++) {
		if (!zf_dossier_xdg(xdg_defaut[i][0], d, sizeof(d))) continue;
		if (!strcmp(d, chemin)) return true;
		if (reels && realpath(d, r) && !strcmp(r, chemin)) return true;
	}
	return false;
}

bool zf_protege(const char *chemin) {
	if (protege_texte(chemin, false)) return true;
	/* Revue du shell 24 (défauts 1 et 4) : un lien ou un « .. » ne doit pas
	 * ouvrir une porte. Le chemin réel : le dossier parent résolu, plus le
	 * dernier nom tel quel (un lien vers le dossier personnel reste
	 * supprimable comme lien, jamais ce qu'il désigne). */
	char parent[ZF_CHEMIN_MAX], reel_parent[PATH_MAX], reel[ZF_CHEMIN_MAX];
	const char *nom = zf_nom(chemin);
	if (!strcmp(nom, "..") || !strcmp(nom, ".")) {
		/* « …/x/.. » : c'est le dossier lui-même qu'on désigne */
		return realpath(chemin, reel_parent) ? protege_texte(reel_parent, true) : true;
	}
	if (!zf_parent(parent, sizeof(parent), chemin) || !realpath(parent, reel_parent)) return false;
	if (!zf_joint(reel, sizeof(reel), reel_parent, nom)) return true;	/* trop long : prudence */
	return protege_texte(reel, true);
}

static bool pseudo_texte(const char *chemin) {
	return zf_est_sous(chemin, "/dev") || zf_est_sous(chemin, "/proc") || zf_est_sous(chemin, "/sys");
}

bool zf_pseudo_systeme(const char *chemin) {
	if (pseudo_texte(chemin)) return true;
	/* un lien posé ailleurs ne doit pas servir de porte : liens résolus, sur
	 * le chemin lui-même, ou sur son dossier s'il n'existe pas encore */
	char reel[PATH_MAX], parent[ZF_CHEMIN_MAX];
	if (realpath(chemin, reel)) return pseudo_texte(reel);
	if (zf_parent(parent, sizeof(parent), chemin) && realpath(parent, reel)) return pseudo_texte(reel);
	return false;
}
