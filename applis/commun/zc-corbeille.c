// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : la corbeille XDG du dossier personnel (zc-corbeille.h).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14,
 * d'après la corbeille de Fichiers (shell 22, applis/fichiers/zf-corbeille.c),
 * rendue autonome et mise au contrat de zc-corbeille.h.
 *
 * Spécification « Trash » de freedesktop.org 1.0 : $XDG_DATA_HOME/Trash (à
 * défaut ~/.local/share/Trash), files/<nom> et info/<nom>.trashinfo.
 * Le .trashinfo est créé d'abord, en exclusivité : il réserve le nom ; le
 * fichier suit par un rename qui ne remplace jamais rien. Aucune copie.
 * Dossiers créés par zc_creer_dossier (zc-util, shell 6), en 0700.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zc-corbeille.h"
#include "zc-util.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define CHEMIN 4096

/* ---- chemins ---- */

static bool corbeille(char *sortie, size_t n) {
	const char *xdg = getenv("XDG_DATA_HOME"), *home = getenv("HOME");
	int k;
	if (xdg && xdg[0] == '/') {
		k = snprintf(sortie, n, "%s/Trash", xdg);
	} else if (home && home[0] == '/') {
		k = snprintf(sortie, n, "%s/.local/share/Trash", home);
	} else {
		return false;
	}
	return k > 0 && (size_t)k < n;
}

static bool joindre(char *sortie, size_t n, const char *a, const char *b) {
	int k = snprintf(sortie, n, "%s/%s", a, b);
	return k > 0 && (size_t)k < n;
}

/* les deux sous-dossiers de la corbeille ; créés si `creer` */
static int dossiers(char *fichiers, char *infos, bool creer) {
	char c[CHEMIN];
	if (!corbeille(c, sizeof(c))) return ENOENT;
	if (!joindre(fichiers, CHEMIN, c, "files") || !joindre(infos, CHEMIN, c, "info")) return ENAMETOOLONG;
	if (!creer) return 0;
	/* (zc_creer_dossier : mkdir -p en 0700, du shell 6) */
	return zc_creer_dossier(fichiers) && zc_creer_dossier(infos) ? 0 : errno ? errno : EIO;
}

/* `chemin` est `dossier` ou dessous */
static bool sous(const char *chemin, const char *dossier) {
	size_t n = strlen(dossier);
	return !strncmp(chemin, dossier, n) && (chemin[n] == 0 || chemin[n] == '/');
}

static enum zc_corbeille_code code_de(int e) {
	if (!e) return ZC_CORBEILLE_OK;
	if (e == ENOENT) return ZC_CORBEILLE_ABSENT;
	if (e == EXDEV) return ZC_CORBEILLE_AUTRE_VOLUME;
	if (e == EEXIST) return ZC_CORBEILLE_PRIS;
	errno = e;
	return ZC_CORBEILLE_ECHEC;
}

/* un nom de la corbeille : un seul composant */
static bool nom_sur(const char *nom) {
	return nom && nom[0] && !strchr(nom, '/') && strcmp(nom, ".") && strcmp(nom, "..") && strlen(nom) < 256;
}

/* « a.txt », « a (2).txt » ; un dossier ou un nom sans point : « a (2) » */
static bool numeroter(char *sortie, size_t n, const char *nom, int numero, bool dossier) {
	if (numero == 1) return snprintf(sortie, n, "%s", nom) < (int)n;
	const char *point = dossier ? NULL : strrchr(nom, '.');
	if (point == nom) point = NULL;	/* « .bashrc » : pas une extension */
	int k = point ? snprintf(sortie, n, "%.*s (%d)%s", (int)(point - nom), nom, numero, point)
		: snprintf(sortie, n, "%s (%d)", nom, numero);
	return k > 0 && (size_t)k < n;
}

/* Un nom trop long pour Trash/files (avec « .trashinfo », 255 octets au
 * plus) : 200 octets, coupé sur un caractère UTF-8 entier, l'extension gardée
 * (16 octets au plus). Le nom entier reste dans Path= : restaurer le rend.
 * (Demande du shell 22, revue du shell 24.) */
#define NOM_MAX 200
static void raccourcir(char *sortie, size_t n, const char *nom, bool dossier) {
	size_t l = strlen(nom);
	if (l <= NOM_MAX) {
		snprintf(sortie, n, "%s", nom);
		return;
	}
	const char *ext = dossier ? NULL : strrchr(nom, '.');
	if (ext && (ext == nom || strlen(ext) > 16)) ext = NULL;
	size_t garde = NOM_MAX - (ext ? strlen(ext) : 0);
	while (garde > 0 && ((unsigned char)nom[garde] & 0xC0) == 0x80) {
		garde--;	/* pas au milieu d'un caractère */
	}
	snprintf(sortie, n, "%.*s%s", (int)garde, nom, ext ? ext : "");
}

/* ---- le chemin d'origine, encodé comme dans une adresse ---- */

static bool encoder(char *sortie, size_t n, const char *chemin) {
	static const char hex[] = "0123456789ABCDEF";
	size_t k = 0;
	for (const unsigned char *p = (const unsigned char *)chemin; *p; p++) {
		bool sur = (*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z') || (*p >= '0' && *p <= '9') ||
			strchr("-_.~/", *p);
		if (k + 4 > n) return false;
		if (sur) {
			sortie[k++] = (char)*p;
		} else {
			sortie[k++] = '%';
			sortie[k++] = hex[*p >> 4];
			sortie[k++] = hex[*p & 15];
		}
	}
	sortie[k] = 0;
	return true;
}

static int hexa(char c) {
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

static void decoder(char *s) {
	char *e = s;
	for (; *s; s++) {
		if (s[0] == '%' && hexa(s[1]) >= 0 && hexa(s[2]) >= 0) {
			*e++ = (char)(hexa(s[1]) << 4 | hexa(s[2]));
			s += 2;
		} else {
			*e++ = *s;
		}
	}
	*e = 0;
}

/* info/<nom>.trashinfo : l'origine (absolue, sinon faux) et la date */
static bool lire_info(const char *infos, const char *nom, char *origine, size_t n, int64_t *quand) {
	char chemin[CHEMIN], ligne[CHEMIN * 3 + 32];
	*quand = 0;
	origine[0] = 0;
	if (snprintf(chemin, sizeof(chemin), "%s/%s.trashinfo", infos, nom) >= (int)sizeof(chemin)) return false;
	FILE *f = fopen(chemin, "re");
	if (!f) return false;
	while (fgets(ligne, sizeof(ligne), f)) {
		ligne[strcspn(ligne, "\r\n")] = 0;
		if (!strncmp(ligne, "Path=", 5) && !origine[0]) {
			decoder(ligne + 5);
			size_t k = strlen(ligne + 5);
			if (k < n) memcpy(origine, ligne + 5, k + 1);
		} else if (!strncmp(ligne, "DeletionDate=", 13)) {
			struct tm tm = { 0 };
			if (strptime(ligne + 13, "%Y-%m-%dT%H:%M:%S", &tm)) {
				tm.tm_isdst = -1;
				*quand = (int64_t)mktime(&tm);
			}
		}
	}
	fclose(f);
	/* un chemin relatif est celui d'une corbeille de montage : pas la nôtre */
	return origine[0] == '/';
}

/* ---- parcours d'un arbre, sans suivre les liens ni changer de volume ---- */

static int64_t taille_dans(int parent, const char *nom, dev_t dev) {
	struct stat st;
	if (fstatat(parent, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) return 0;
	if (!S_ISDIR(st.st_mode)) return S_ISREG(st.st_mode) ? (int64_t)st.st_size : 0;
	if (st.st_dev != dev) return 0;
	int fd = openat(parent, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	DIR *d = fd >= 0 ? fdopendir(fd) : NULL;
	if (!d) {
		if (fd >= 0) close(fd);
		return 0;
	}
	int64_t t = 0;
	for (struct dirent *de; (de = readdir(d));) {
		if (strcmp(de->d_name, ".") && strcmp(de->d_name, "..")) t += taille_dans(dirfd(d), de->d_name, dev);
	}
	closedir(d);
	return t;
}

static int supprimer_dans(int parent, const char *nom, dev_t dev) {
	struct stat st;
	if (fstatat(parent, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) return errno;
	if (!S_ISDIR(st.st_mode)) return unlinkat(parent, nom, 0) < 0 ? errno : 0;
	if (st.st_dev != dev) return EXDEV;
	int fd = openat(parent, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	DIR *d = fd >= 0 ? fdopendir(fd) : NULL;
	if (!d) {
		int e = errno;
		if (fd >= 0) close(fd);
		return e;
	}
	int premiere = 0;
	for (struct dirent *de; (de = readdir(d));) {
		if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
		int e = supprimer_dans(dirfd(d), de->d_name, dev);
		if (e && !premiere) premiere = e;
	}
	closedir(d);
	if (unlinkat(parent, nom, AT_REMOVEDIR) < 0 && !premiere) premiere = errno;
	return premiere;
}

/* ---- l'interface ---- */

/* le chemin absolu de `chemin` (relatif : depuis le dossier courant) */
static bool absolu_de(const char *chemin, char *absolu) {
	if (!chemin || !chemin[0]) return false;
	if (chemin[0] == '/') return snprintf(absolu, CHEMIN, "%s", chemin) < CHEMIN;
	char ici[CHEMIN];
	return getcwd(ici, sizeof(ici)) && joindre(absolu, CHEMIN, ici, chemin);
}

/* 0 si `absolu` (qui existe : `st`) peut aller à la corbeille ; la crée */
static int admis(const char *absolu, const struct stat *st, char *fichiers, char *infos) {
	char c[CHEMIN];
	struct stat sc;
	/* ni la corbeille, ni ce qu'elle contient, ni un dossier qui la contient */
	if (!corbeille(c, sizeof(c)) || sous(absolu, c) || sous(c, absolu)) return EINVAL;
	int e = dossiers(fichiers, infos, true);
	if (e) return e;
	if (stat(fichiers, &sc) < 0) return errno;
	return st->st_dev == sc.st_dev ? 0 : EXDEV;
}

bool zc_corbeille_accepte(const char *chemin) {
	char absolu[CHEMIN], fichiers[CHEMIN], infos[CHEMIN];
	struct stat st;
	return absolu_de(chemin, absolu) && lstat(absolu, &st) == 0 && admis(absolu, &st, fichiers, infos) == 0;
}

enum zc_corbeille_code zc_corbeille_jeter(const char *chemin, char *nom) {
	char fichiers[CHEMIN], infos[CHEMIN], absolu[CHEMIN];
	if (nom) nom[0] = 0;
	if (!chemin || !chemin[0]) return code_de(EINVAL);
	if (!absolu_de(chemin, absolu)) return code_de(ENAMETOOLONG);
	struct stat st;
	if (lstat(absolu, &st) < 0) return code_de(errno);
	int e = admis(absolu, &st, fichiers, infos);
	if (e) return code_de(e);

	char origine[CHEMIN * 3 + 1], date[32];
	if (!encoder(origine, sizeof(origine), absolu)) return code_de(ENAMETOOLONG);
	time_t maintenant = time(NULL);
	struct tm tm;
	localtime_r(&maintenant, &tm);
	strftime(date, sizeof(date), "%Y-%m-%dT%H:%M:%S", &tm);

	const char *entier = strrchr(absolu, '/') + 1;
	if (!entier[0]) return code_de(EINVAL);
	char base[NOM_MAX + 1];
	raccourcir(base, sizeof(base), entier, S_ISDIR(st.st_mode));
	char pris[256], info[CHEMIN], cible[CHEMIN];
	int fd = -1;
	for (int numero = 1; numero < 10000 && fd < 0; numero++) {
		if (!numeroter(pris, sizeof(pris), base, numero, S_ISDIR(st.st_mode))) return code_de(ENAMETOOLONG);
		if (snprintf(info, sizeof(info), "%s/%s.trashinfo", infos, pris) >= (int)sizeof(info) ||
				!joindre(cible, sizeof(cible), fichiers, pris)) {
			return code_de(ENAMETOOLONG);
		}
		struct stat deja;
		if (lstat(cible, &deja) == 0) continue;	/* un fichier sans .trashinfo occupe le nom */
		fd = open(info, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
		if (fd < 0 && errno != EEXIST) return code_de(errno);
	}
	if (fd < 0) return code_de(EEXIST);
	bool ecrit = dprintf(fd, "[Trash Info]\nPath=%s\nDeletionDate=%s\n", origine, date) > 0;
	if (close(fd) < 0) ecrit = false;
	if (!ecrit) {
		unlink(info);
		return code_de(EIO);
	}
	if (renameat2(AT_FDCWD, absolu, AT_FDCWD, cible, RENAME_NOREPLACE) < 0) {
		e = errno;
		unlink(info);
		return code_de(e);
	}
	if (nom) snprintf(nom, 256, "%s", pris);
	return ZC_CORBEILLE_OK;
}

static int du_plus_recent(const void *a, const void *b) {
	const struct zc_jete *x = a, *y = b;
	if (x->jete_le != y->jete_le) return x->jete_le > y->jete_le ? -1 : 1;
	return strcmp(x->nom, y->nom);
}

int zc_corbeille_lister(struct zc_jete **liste) {
	char fichiers[CHEMIN], infos[CHEMIN];
	*liste = NULL;
	if (dossiers(fichiers, infos, false)) return 0;
	DIR *d = opendir(fichiers);
	if (!d) return 0;
	struct stat sd;
	dev_t dev = fstat(dirfd(d), &sd) == 0 ? sd.st_dev : 0;
	struct zc_jete *l = NULL;
	int n = 0, cap = 0;
	for (struct dirent *de; (de = readdir(d));) {
		if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..") || strlen(de->d_name) >= 256) continue;
		if (n == cap) {
			cap = cap ? cap * 2 : 32;
			struct zc_jete *plus = realloc(l, (size_t)cap * sizeof(*l));
			if (!plus) break;
			l = plus;
		}
		struct zc_jete *j = &l[n];
		memset(j, 0, sizeof(*j));
		snprintf(j->nom, sizeof(j->nom), "%s", de->d_name);
		lire_info(infos, j->nom, j->origine, sizeof(j->origine), &j->jete_le);
		struct stat st;
		j->dossier = fstatat(dirfd(d), j->nom, &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISDIR(st.st_mode);
		j->taille = taille_dans(dirfd(d), j->nom, dev);
		n++;
	}
	closedir(d);
	if (!n) {
		free(l);
		return 0;
	}
	qsort(l, (size_t)n, sizeof(*l), du_plus_recent);
	*liste = l;
	return n;
}

/* les deux chemins d'une entrée ; elle doit exister */
static int entree(const char *nom, char *fichier, char *info, char *infos) {
	char fichiers[CHEMIN];
	if (!nom_sur(nom)) return EINVAL;
	int e = dossiers(fichiers, infos, false);
	if (e) return e;
	if (!joindre(fichier, CHEMIN, fichiers, nom) ||
			snprintf(info, CHEMIN, "%s/%s.trashinfo", infos, nom) >= CHEMIN) {
		return ENAMETOOLONG;
	}
	struct stat st;
	return lstat(fichier, &st) < 0 ? errno : 0;
}

static enum zc_corbeille_code remettre(const char *nom, const char *vers) {
	char fichier[CHEMIN], info[CHEMIN], infos[CHEMIN], parent[CHEMIN], origine[CHEMIN];
	int e = entree(nom, fichier, info, infos);
	if (e) return code_de(e);
	if (!vers) {
		int64_t quand;
		if (!lire_info(infos, nom, origine, sizeof(origine), &quand)) return ZC_CORBEILLE_ABSENT;
		vers = origine;
	} else if (vers[0] != '/') {
		return code_de(EINVAL);
	}
	snprintf(parent, sizeof(parent), "%s", vers);
	char *barre = strrchr(parent, '/');
	if (barre == parent) barre[1] = 0;
	else *barre = 0;
	e = zc_creer_dossier(parent) ? 0 : errno ? errno : EIO;
	/* jamais d'écrasement : EEXIST si la place est prise */
	if (!e && renameat2(AT_FDCWD, fichier, AT_FDCWD, vers, RENAME_NOREPLACE) < 0) e = errno;
	if (!e) unlink(info);
	return code_de(e);
}

enum zc_corbeille_code zc_corbeille_restaurer(const char *nom) {
	return remettre(nom, NULL);
}

enum zc_corbeille_code zc_corbeille_restaurer_vers(const char *nom, const char *chemin) {
	if (!chemin) return code_de(EINVAL);
	return remettre(nom, chemin);
}

static int detruire(const char *nom) {
	char fichier[CHEMIN], info[CHEMIN] = "", infos[CHEMIN];
	int e = entree(nom, fichier, info, infos);
	if (e == ENOENT && info[0]) {
		unlink(info);	/* un .trashinfo resté seul */
		return ENOENT;
	}
	if (e) return e;
	char fichiers[CHEMIN];
	dossiers(fichiers, infos, false);
	int fd = open(fichiers, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return errno;
	struct stat sd;
	e = fstat(fd, &sd) < 0 ? errno : supprimer_dans(fd, nom, sd.st_dev);
	close(fd);
	if (!e) unlink(info);
	return e;
}

enum zc_corbeille_code zc_corbeille_supprimer(const char *nom) {
	if (nom) return code_de(detruire(nom));
	struct zc_jete *l;
	int n = zc_corbeille_lister(&l), premiere = 0;
	for (int i = 0; i < n; i++) {
		int e = detruire(l[i].nom);
		if (e && !premiere) premiere = e;
	}
	free(l);
	/* les .trashinfo restés sans fichier */
	char fichiers[CHEMIN], infos[CHEMIN];
	if (!dossiers(fichiers, infos, false)) {
		DIR *d = opendir(infos);
		for (struct dirent *de; d && (de = readdir(d));) {
			size_t k = strlen(de->d_name);
			if (k > 10 && !strcmp(de->d_name + k - 10, ".trashinfo")) unlinkat(dirfd(d), de->d_name, 0);
		}
		if (d) closedir(d);
	}
	return code_de(premiere);
}

int zc_corbeille_purger(int jours) {
	return zc_corbeille_purger_a(jours, (int64_t)time(NULL));
}

int zc_corbeille_purger_a(int jours, int64_t maintenant) {
	struct zc_jete *l;
	int n = zc_corbeille_lister(&l), parties = 0;
	for (int i = 0; i < n; i++) {
		if (l[i].jete_le <= 0) continue;	/* date inconnue : on n'y touche pas */
		if (maintenant - l[i].jete_le <= (int64_t)jours * 86400) continue;
		if (!detruire(l[i].nom)) parties++;
	}
	free(l);
	return parties;
}
