// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : la suppression définitive d'un arbre (opérations de Fichiers,
// hors corbeille) et le chemin de la corbeille, pour que la recherche
// l'écarte. La corbeille elle-même est la pièce commune zc-corbeille
// (shell 3) : une seule pour Fichiers et la Galerie (vague 2, lot 4).
// Voir zf-supprime.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-supprime.h"
#include "zf-chemin.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

bool zf_dossier_corbeille(char *sortie, size_t taille) {
	char donnees[ZF_CHEMIN_MAX];
	return zf_dossier_donnees(donnees, sizeof(donnees)) && zf_joint(sortie, taille, donnees, "Trash");
}

/* ---- suppression d'un arbre ---- */

struct menage {
	dev_t dev;
	const atomic_bool *annule;
	int err;	/* le premier errno rencontré */
};

static void note(struct menage *m, int err) {
	if (!m->err) m->err = err;
}

/* Supprime `nom` dans le dossier `parent`. Les liens ne sont jamais suivis ;
 * un dossier qui est un autre système de fichiers n'est pas parcouru. */
static void supprime_dans(int parent, const char *nom, struct menage *m) {
	if (m->annule && atomic_load(m->annule)) { note(m, ECANCELED); return; }
	struct stat st;
	if (fstatat(parent, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) { note(m, errno); return; }
	if (!S_ISDIR(st.st_mode)) {
		if (unlinkat(parent, nom, 0) < 0) note(m, errno);
		return;
	}
	if (st.st_dev != m->dev) { note(m, EXDEV); return; }
	int fd = openat(parent, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	if (fd < 0) { note(m, errno); return; }
	DIR *dir = fdopendir(fd);
	if (!dir) { note(m, errno); close(fd); return; }
	struct dirent *de;
	while ((de = readdir(dir))) {
		if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
		supprime_dans(dirfd(dir), de->d_name, m);
		if (m->err == ECANCELED) break;
	}
	closedir(dir);
	if (m->err == ECANCELED) return;
	if (unlinkat(parent, nom, AT_REMOVEDIR) < 0) note(m, errno);
}

int zf_supprime_arbre(const char *chemin, const _Atomic bool *annule) {
	char parent[ZF_CHEMIN_MAX];
	const char *nom = zf_nom(chemin);
	if (chemin[0] != '/' || !nom[0] || !strcmp(nom, ".") || !strcmp(nom, "..")) return EINVAL;
	if (!zf_parent(parent, sizeof(parent), chemin)) return ENAMETOOLONG;
	struct stat st;
	if (lstat(chemin, &st) < 0) return errno;
	int fd = open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return errno;
	struct menage m = { st.st_dev, annule, 0 };
	supprime_dans(fd, nom, &m);
	close(fd);
	return m.err;
}
