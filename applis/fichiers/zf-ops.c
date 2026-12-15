// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : les opérations. Renommage, nouveau dossier, et la file des
// opérations longues sur un fil de travail unique (copie, duplication,
// déplacement, corbeille, suppression), avec progression, annulation et
// conflits. Voir zf-ops.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-ops.h"
#include "zf-chemin.h"
#include "zc-corbeille.h"
#include "zf-supprime.h"
#include "zf-texte.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define BLOC		(1 << 20)	/* l'annulation est lue entre deux blocs */
#define SIGNAL_MS	250		/* au plus quatre réveils de l'interface par seconde */

/* ---- immédiat ---- */

int zf_nom_valide(const char *nom) {
	if (!nom || !nom[0] || !strcmp(nom, ".") || !strcmp(nom, "..") || strchr(nom, '/')) return EINVAL;
	if (strlen(nom) > NAME_MAX) return ENAMETOOLONG;
	return 0;
}

int zf_renomme(const char *chemin, const char *nouveau_nom) {
	int err = zf_nom_valide(nouveau_nom);
	if (err) return err;
	if (chemin[0] != '/') return EINVAL;
	if (zf_protege(chemin) || zf_pseudo_systeme(chemin)) return EPERM;
	if (!strcmp(zf_nom(chemin), nouveau_nom)) return 0;
	char parent[ZF_CHEMIN_MAX], cible[ZF_CHEMIN_MAX];
	if (!zf_parent(parent, sizeof(parent), chemin) || !zf_joint(cible, sizeof(cible), parent, nouveau_nom))
		return ENAMETOOLONG;
	if (renameat2(AT_FDCWD, chemin, AT_FDCWD, cible, RENAME_NOREPLACE) < 0) return errno;
	return 0;
}

int zf_nouveau_dossier(const char *dans, const char *nom, char *nom_donne, size_t taille) {
	int err = zf_nom_valide(nom);
	if (err) return err;
	if (zf_pseudo_systeme(dans)) return EPERM;
	char essai[NAME_MAX + 1], chemin[ZF_CHEMIN_MAX];
	for (int numero = 1; numero < 10000; numero++) {
		if (!zf_nom_numero(essai, sizeof(essai), nom, numero, true) ||
			!zf_joint(chemin, sizeof(chemin), dans, essai)) return ENAMETOOLONG;
		if (mkdir(chemin, 0755) == 0) {
			if (nom_donne) snprintf(nom_donne, taille, "%s", essai);
			return 0;
		}
		if (errno != EEXIST) return errno;
	}
	return EEXIST;
}

/* ---- la file ---- */

struct tache {
	struct tache *suivant;
	enum zf_op op;
	char **sources;
	int n;
	char *arrivee;
};

struct zf_ops {
	pthread_t fil;
	pthread_mutex_t verrou;
	pthread_cond_t reveil;
	int efd;
	bool arret;
	struct tache *tete, *queue;
	struct zf_avance a;		/* sous le verrou */
	atomic_bool annule;
	enum zf_conflit reponse;	/* sous le verrou */
	bool reponse_suite;
	/* au fil de travail seul */
	enum zf_conflit permanent;
	int64_t octets, octets_total;
	int64_t dernier_signal;
	struct zf_bilan b;
	unsigned numero_tmp;
};

enum resolution { R_LIBRE, R_REMPLACE, R_PASSE, R_FUSION, R_ERREUR };

static int64_t maintenant_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void signale(struct zf_ops *o) {
	uint64_t un = 1;
	if (write(o->efd, &un, sizeof(un)) < 0) { /* compteur plein : déjà lisible */ }
	o->dernier_signal = maintenant_ms();
}

static bool annule(struct zf_ops *o) { return atomic_load(&o->annule); }

/* Recalcule le pourcentage ; ne réveille l'interface que s'il a changé, et
 * pas plus de quatre fois par seconde. */
static void avance_maj(struct zf_ops *o) {
	int pc;
	pthread_mutex_lock(&o->verrou);
	if (o->octets_total > 0) pc = (int)(o->octets * 100 / o->octets_total);
	else pc = o->a.elements > 0 && o->a.element > 0 ? (o->a.element - 1) * 100 / o->a.elements : 0;
	if (pc > 100) pc = 100;
	bool change = pc != o->a.pour_cent;
	o->a.pour_cent = pc;
	pthread_mutex_unlock(&o->verrou);
	if (change && maintenant_ms() - o->dernier_signal >= SIGNAL_MS) signale(o);
}

static void erreur(struct zf_ops *o, const char *chemin, int err) {
	if (!o->b.erreurs) {
		o->b.premier_errno = err;
		snprintf(o->b.premier_chemin, sizeof(o->b.premier_chemin), "%s", chemin);
	}
	o->b.erreurs++;
}

static void reel(const char *chemin, char sortie[PATH_MAX]) {
	if (!realpath(chemin, sortie)) snprintf(sortie, PATH_MAX, "%s", chemin);
}

/* Vrai si `dans` est `dossier` ou quelque chose dessous, liens résolus. */
static bool dedans(const char *dans, const char *dossier) {
	char a[PATH_MAX], b[PATH_MAX];
	reel(dans, a);
	reel(dossier, b);
	return zf_est_sous(a, b);
}

/* Additionne les octets des fichiers ordinaires sous `nom`. */
static void compte(struct zf_ops *o, int parent, const char *nom) {
	struct stat st;
	if (annule(o) || fstatat(parent, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) return;
	if (S_ISREG(st.st_mode)) { o->octets_total += st.st_size; return; }
	if (!S_ISDIR(st.st_mode)) return;
	int fd = openat(parent, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	if (fd < 0) return;
	DIR *dir = fdopendir(fd);
	if (!dir) { close(fd); return; }
	struct dirent *de;
	while ((de = readdir(dir))) {
		if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
		compte(o, dirfd(dir), de->d_name);
	}
	closedir(dir);
}

/* Un nom libre dans `dossier` : « nom (2).ext », « nom (3).ext »… */
static bool libre(char *sortie, size_t taille, const char *dossier, const char *nom, bool est_dossier) {
	char essai[NAME_MAX + 1];
	struct stat st;
	for (int numero = 2; numero < 10000; numero++) {
		if (!zf_nom_numero(essai, sizeof(essai), nom, numero, est_dossier) ||
			!zf_joint(sortie, taille, dossier, essai)) return false;
		if (lstat(sortie, &st) < 0 && errno == ENOENT) return true;
	}
	return false;
}

/* Attend la réponse de l'interface à un conflit sur `nom`. */
static enum zf_conflit demande(struct zf_ops *o, const char *nom) {
	pthread_mutex_lock(&o->verrou);
	o->a.conflit = true;
	snprintf(o->a.conflit_nom, sizeof(o->a.conflit_nom), "%s", nom);
	o->reponse = ZF_C_DEMANDE;
	o->reponse_suite = false;
	signale(o);
	while (o->reponse == ZF_C_DEMANDE && !annule(o)) pthread_cond_wait(&o->reveil, &o->verrou);
	enum zf_conflit choix = annule(o) ? ZF_C_PASSE : o->reponse;
	if (o->reponse_suite && !annule(o)) o->permanent = choix;
	o->a.conflit = false;
	pthread_mutex_unlock(&o->verrou);
	return choix;
}

/* Où écrire `nom` dans `dossier`, la source étant `src` : `sortie` reçoit le
 * chemin. Dossier sur dossier : fusion. Fichier sur fichier : la réponse de
 * l'utilisateur. Genres différents, ou la source elle-même : les deux sont
 * gardés. */
static enum resolution resout(struct zf_ops *o, char *sortie, size_t taille, const char *dossier,
		const char *nom, const struct stat *src) {
	if (!zf_joint(sortie, taille, dossier, nom)) return R_ERREUR;
	struct stat dst;
	if (lstat(sortie, &dst) < 0) return errno == ENOENT ? R_LIBRE : R_ERREUR;
	bool sd = S_ISDIR(src->st_mode), dd = S_ISDIR(dst.st_mode);
	bool meme = src->st_dev == dst.st_dev && src->st_ino == dst.st_ino;
	if (sd && dd && !meme) return R_FUSION;
	if (meme || sd != dd) return libre(sortie, taille, dossier, nom, sd) ? R_LIBRE : R_ERREUR;
	enum zf_conflit choix = o->permanent != ZF_C_DEMANDE ? o->permanent : demande(o, nom);
	if (choix == ZF_C_REMPLACE) return R_REMPLACE;
	if (choix == ZF_C_GARDE_LES_DEUX) return libre(sortie, taille, dossier, nom, sd) ? R_LIBRE : R_ERREUR;
	return R_PASSE;
}

static int ecrit_tout(int fd, const char *tampon, size_t n) {
	while (n) {
		ssize_t k = write(fd, tampon, n);
		if (k < 0) {
			if (errno == EINTR) continue;
			return errno;
		}
		tampon += k;
		n -= (size_t)k;
	}
	return 0;
}

/* fsync d'un dossier : ses entrées sont sur le disque. Un système de
 * fichiers qui ne le sait pas faire (EINVAL) ne compte pas comme une
 * erreur. Revue du shell 24, défaut 2 : avant de retirer la source d'un
 * déplacement, ce qui a été écrit à l'arrivée doit y être pour de bon. */
static int synchronise(const char *dossier) {
	int fd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return errno;
	int err = fsync(fd) < 0 && errno != EINVAL ? errno : 0;
	close(fd);
	return err;
}

/* Revue du shell 24, remarque 6 : un arrêt brutal pendant une copie laisse
 * un « .zf-PID-N.part » caché (jamais sous le vrai nom). Ceux de plus d'un
 * jour sont retirés du dossier d'arrivée avant d'y écrire. */
static void ramasse_parts(const char *dossier) {
	int fd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return;
	DIR *d = fdopendir(fd);
	if (!d) { close(fd); return; }
	time_t limite = time(NULL) - 24 * 3600;
	struct dirent *de;
	while ((de = readdir(d))) {
		size_t n = strlen(de->d_name);
		if (n < 10 || strncmp(de->d_name, ".zf-", 4) || strcmp(de->d_name + n - 5, ".part")) continue;
		struct stat st;
		if (fstatat(dirfd(d), de->d_name, &st, AT_SYMLINK_NOFOLLOW) == 0 && S_ISREG(st.st_mode) &&
				st.st_mtime < limite)
			unlinkat(dirfd(d), de->d_name, 0);
	}
	closedir(d);
}

/* Copie un fichier ordinaire vers `cible` : écrit sous un nom temporaire du
 * dossier d'arrivée, puis rename. Une copie interrompue ne laisse jamais un
 * fichier tronqué sous le bon nom. Rend 0, ECANCELED, ou un errno. */
static int copie_fichier(struct zf_ops *o, const char *src, const struct stat *st, char *cible,
		size_t taille, bool remplace) {
	char dossier[ZF_CHEMIN_MAX], tmp_nom[64], tmp[ZF_CHEMIN_MAX];
	if (!zf_parent(dossier, sizeof(dossier), cible)) return ENAMETOOLONG;
	snprintf(tmp_nom, sizeof(tmp_nom), ".zf-%ld-%u.part", (long)getpid(), o->numero_tmp++);
	if (!zf_joint(tmp, sizeof(tmp), dossier, tmp_nom)) return ENAMETOOLONG;
	int in = open(src, O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
	if (in < 0) return errno;
	int out = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
	if (out < 0) { int e = errno; close(in); return e; }
	int err = 0;
	bool repli = false;
	char *tampon = NULL;
	int64_t fait = 0;
	for (;;) {
		if (annule(o)) { err = ECANCELED; break; }
		ssize_t k;
		if (!repli) {
			k = copy_file_range(in, NULL, out, NULL, BLOC, 0);
			if (k < 0 && fait == 0 && (errno == EXDEV || errno == EINVAL || errno == ENOSYS ||
					errno == EOPNOTSUPP || errno == EBADF)) {
				repli = true;
				continue;
			}
		} else {
			if (!tampon && !(tampon = malloc(65536))) { err = ENOMEM; break; }
			k = read(in, tampon, 65536);
			if (k > 0 && (err = ecrit_tout(out, tampon, (size_t)k))) break;
		}
		if (k < 0) {
			if (errno == EINTR) continue;
			err = errno;
			break;
		}
		if (k == 0) break;
		fait += k;
		o->octets += k;
		avance_maj(o);
	}
	free(tampon);
	close(in);
	if (!err) {
		struct timespec dates[2] = { st->st_atim, st->st_mtim };
		if (fchmod(out, st->st_mode & 07777) < 0) err = errno;
		futimens(out, dates);
		if (!err && fsync(out) < 0) err = errno;
	}
	if (close(out) < 0 && !err) err = errno;
	if (!err) {
		if (remplace) {
			if (rename(tmp, cible) < 0) err = errno;
		} else if (renameat2(AT_FDCWD, tmp, AT_FDCWD, cible, RENAME_NOREPLACE) < 0) {
			err = errno;
			/* le nom a été pris entre-temps : les deux sont gardés */
			if (err == EEXIST && libre(cible, taille, dossier, zf_nom(cible), false))
				err = renameat2(AT_FDCWD, tmp, AT_FDCWD, cible, RENAME_NOREPLACE) < 0 ? errno : 0;
		}
	}
	if (err) unlink(tmp);
	else err = synchronise(dossier);	/* l'entrée du fichier est bien sur le disque */
	return err;
}

/* Copie `src` (déjà examiné : `st`) vers `cible`, selon `r`. Les liens sont
 * copiés comme liens, jamais suivis. Vrai si tout a été copié : rien de
 * passé, aucune erreur, pas d'annulation. */
static bool copie_vers(struct zf_ops *o, const char *src, const struct stat *st, char *cible,
		size_t taille, enum resolution r) {
	if (annule(o)) return false;
	if (S_ISLNK(st->st_mode)) {
		char vers[PATH_MAX];
		ssize_t n = readlink(src, vers, sizeof(vers) - 1);
		if (n < 0) { erreur(o, src, errno); return false; }
		vers[n] = 0;
		if (r != R_REMPLACE) {
			if (symlink(vers, cible) < 0) { erreur(o, src, errno); return false; }
			return true;
		}
		/* remplacer : le lien sous un nom temporaire, puis rename sur la cible ;
		 * si le lien ne peut pas être posé (vfat, exfat), la cible reste
		 * (revue du shell 24, défaut 3) */
		char dossier[ZF_CHEMIN_MAX], tmp_nom[64], tmp[ZF_CHEMIN_MAX];
		snprintf(tmp_nom, sizeof(tmp_nom), ".zf-%ld-%u.part", (long)getpid(), o->numero_tmp++);
		if (!zf_parent(dossier, sizeof(dossier), cible) || !zf_joint(tmp, sizeof(tmp), dossier, tmp_nom)) {
			erreur(o, src, ENAMETOOLONG);
			return false;
		}
		if (symlink(vers, tmp) < 0) { erreur(o, src, errno); return false; }
		if (rename(tmp, cible) < 0) { int e = errno; unlink(tmp); erreur(o, src, e); return false; }
		return true;
	}
	if (S_ISREG(st->st_mode)) {
		int err = copie_fichier(o, src, st, cible, taille, r == R_REMPLACE);
		if (err && err != ECANCELED) erreur(o, src, err);
		return !err;
	}
	if (!S_ISDIR(st->st_mode)) {	/* tube, prise, périphérique : jamais copiés */
		erreur(o, src, EOPNOTSUPP);
		return false;
	}
	if (r != R_FUSION && mkdir(cible, 0700) < 0) { erreur(o, src, errno); return false; }
	DIR *dir = opendir(src);
	if (!dir) { erreur(o, src, errno); return false; }
	bool complet = true;
	char *enfant = malloc(ZF_CHEMIN_MAX), *arrive = malloc(ZF_CHEMIN_MAX);
	struct dirent *de;
	while (enfant && arrive && (de = readdir(dir))) {
		if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
		if (annule(o)) { complet = false; break; }
		struct stat se;
		if (!zf_joint(enfant, ZF_CHEMIN_MAX, src, de->d_name)) { erreur(o, src, ENAMETOOLONG); complet = false; continue; }
		if (lstat(enfant, &se) < 0) { erreur(o, enfant, errno); complet = false; continue; }
		enum resolution re = resout(o, arrive, ZF_CHEMIN_MAX, cible, de->d_name, &se);
		if (re == R_ERREUR) { erreur(o, enfant, ENAMETOOLONG); complet = false; continue; }
		if (re == R_PASSE) { o->b.passes++; complet = false; continue; }
		if (!copie_vers(o, enfant, &se, arrive, ZF_CHEMIN_MAX, re)) complet = false;
	}
	if (!enfant || !arrive) { erreur(o, src, ENOMEM); complet = false; }
	free(enfant);
	free(arrive);
	closedir(dir);
	if (r != R_FUSION) {
		struct timespec dates[2] = { st->st_atim, st->st_mtim };
		chmod(cible, st->st_mode & 07777);
		utimensat(AT_FDCWD, cible, dates, 0);
	}
	/* les entrées du dossier créé, et le dossier dans son parent */
	char parent_cible[ZF_CHEMIN_MAX];
	int es = synchronise(cible);
	if (!es && zf_parent(parent_cible, sizeof(parent_cible), cible)) es = synchronise(parent_cible);
	if (es) { erreur(o, cible, es); complet = false; }
	return complet;
}

static bool meme_dossier(const char *a, const char *b) {
	struct stat x, y;
	return stat(a, &x) == 0 && stat(b, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino;
}

/* Déplace `src` dans `dossier`. Vrai si la source est partie en entier. */
static bool deplace(struct zf_ops *o, const char *src, const char *dossier) {
	struct stat st;
	char parent[ZF_CHEMIN_MAX], cible[ZF_CHEMIN_MAX];
	if (annule(o)) return false;
	if (lstat(src, &st) < 0) { erreur(o, src, errno); return false; }
	if (!zf_parent(parent, sizeof(parent), src)) { erreur(o, src, ENAMETOOLONG); return false; }
	if (meme_dossier(parent, dossier)) return true;	/* déjà là */
	if (S_ISDIR(st.st_mode) && dedans(dossier, src)) { erreur(o, src, EINVAL); return false; }
	enum resolution r = resout(o, cible, sizeof(cible), dossier, zf_nom(src), &st);
	if (r == R_ERREUR) { erreur(o, src, ENAMETOOLONG); return false; }
	if (r == R_PASSE) { o->b.passes++; return false; }
	if (r == R_FUSION) {
		/* dossier sur dossier : chaque enfant est déplacé, puis la source,
		 * vidée, est retirée */
		DIR *dir = opendir(src);
		if (!dir) { erreur(o, src, errno); return false; }
		bool complet = true;
		char *enfant = malloc(ZF_CHEMIN_MAX);
		struct dirent *de;
		while (enfant && (de = readdir(dir))) {
			if (!strcmp(de->d_name, ".") || !strcmp(de->d_name, "..")) continue;
			if (!zf_joint(enfant, ZF_CHEMIN_MAX, src, de->d_name)) { erreur(o, src, ENAMETOOLONG); complet = false; continue; }
			if (!deplace(o, enfant, cible)) complet = false;
		}
		free(enfant);
		closedir(dir);
		if (complet && rmdir(src) < 0) { erreur(o, src, errno); complet = false; }
		return complet;
	}
	int err = 0;
	if (r == R_REMPLACE) err = rename(src, cible) < 0 ? errno : 0;
	else {
		err = renameat2(AT_FDCWD, src, AT_FDCWD, cible, RENAME_NOREPLACE) < 0 ? errno : 0;
		if (err == EEXIST && libre(cible, sizeof(cible), dossier, zf_nom(src), S_ISDIR(st.st_mode)))
			err = renameat2(AT_FDCWD, src, AT_FDCWD, cible, RENAME_NOREPLACE) < 0 ? errno : 0;
	}
	if (!err) return true;
	if (err != EXDEV) { erreur(o, src, err); return false; }
	/* autre système de fichiers : copie (dossiers d'arrivée synchronisés),
	 * contrôle, puis retrait de la source ; tout échec garde la source */
	if (!copie_vers(o, src, &st, cible, sizeof(cible), r)) return false;
	if ((err = synchronise(dossier))) { erreur(o, dossier, err); return false; }
	if (S_ISREG(st.st_mode)) {
		struct stat copie;
		if (stat(cible, &copie) < 0 || copie.st_size != st.st_size) { erreur(o, src, EIO); return false; }
	}
	err = zf_supprime_arbre(src, NULL);
	if (err) { erreur(o, src, err); return false; }
	return true;
}

static bool un_element(struct zf_ops *o, const struct tache *t, const char *src) {
	struct stat st;
	char cible[ZF_CHEMIN_MAX], parent[ZF_CHEMIN_MAX];
	if (src[0] != '/' || zf_pseudo_systeme(src) || (t->arrivee && zf_pseudo_systeme(t->arrivee))) {
		erreur(o, src, EPERM);
		return false;
	}
	if (t->op != ZF_OP_COPIE && t->op != ZF_OP_DUPLIQUE && zf_protege(src)) {
		erreur(o, src, EPERM);
		return false;
	}
	int err;
	switch (t->op) {
	case ZF_OP_COPIE: {
		if (lstat(src, &st) < 0) { erreur(o, src, errno); return false; }
		if (S_ISDIR(st.st_mode) && dedans(t->arrivee, src)) { erreur(o, src, EINVAL); return false; }
		enum resolution r = resout(o, cible, sizeof(cible), t->arrivee, zf_nom(src), &st);
		if (r == R_ERREUR) { erreur(o, src, ENAMETOOLONG); return false; }
		if (r == R_PASSE) { o->b.passes++; return false; }
		return copie_vers(o, src, &st, cible, sizeof(cible), r);
	}
	case ZF_OP_DUPLIQUE:
		if (lstat(src, &st) < 0) { erreur(o, src, errno); return false; }
		if (!zf_parent(parent, sizeof(parent), src) ||
			!libre(cible, sizeof(cible), parent, zf_nom(src), S_ISDIR(st.st_mode))) {
			erreur(o, src, ENAMETOOLONG);
			return false;
		}
		return copie_vers(o, src, &st, cible, sizeof(cible), R_LIBRE);
	case ZF_OP_DEPLACE:
		return deplace(o, src, t->arrivee);
	case ZF_OP_CORBEILLE:
		switch (zc_corbeille_jeter(src, NULL)) {	/* la corbeille commune */
		case ZC_CORBEILLE_OK: err = 0; break;
		case ZC_CORBEILLE_ABSENT: err = ENOENT; break;
		case ZC_CORBEILLE_AUTRE_VOLUME: err = EXDEV; break;
		default: err = errno ? errno : EIO; break;
		}
		if (err) erreur(o, src, err);
		return !err;
	case ZF_OP_SUPPRIME:
		err = zf_supprime_arbre(src, &o->annule);
		if (err && err != ECANCELED) erreur(o, src, err);
		return !err;
	}
	return false;
}

static void fais(struct zf_ops *o, const struct tache *t) {
	memset(&o->b, 0, sizeof(o->b));
	if (t->arrivee) ramasse_parts(t->arrivee);
	o->b.op = t->op;
	o->b.elements = t->n;
	o->permanent = ZF_C_DEMANDE;
	o->octets = o->octets_total = 0;
	pthread_mutex_lock(&o->verrou);
	o->a.active = true;
	o->a.op = t->op;
	o->a.element = 0;
	o->a.elements = t->n;
	o->a.pour_cent = 0;
	o->a.conflit = false;
	pthread_mutex_unlock(&o->verrou);
	signale(o);

	/* parcours préalable : les octets à copier. Un déplacement dans le même
	 * système de fichiers ne copie rien. */
	if (t->op == ZF_OP_COPIE || t->op == ZF_OP_DUPLIQUE || t->op == ZF_OP_DEPLACE) {
		struct stat sa = { 0 }, ss;
		bool arrivee_vue = t->arrivee && stat(t->arrivee, &sa) == 0;
		for (int i = 0; i < t->n && !annule(o); i++) {
			if (t->op == ZF_OP_DEPLACE && arrivee_vue && lstat(t->sources[i], &ss) == 0 && ss.st_dev == sa.st_dev)
				continue;
			char parent[ZF_CHEMIN_MAX];
			if (!zf_parent(parent, sizeof(parent), t->sources[i])) continue;
			int fd = open(parent, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
			if (fd < 0) continue;
			compte(o, fd, zf_nom(t->sources[i]));
			close(fd);
		}
	}

	for (int i = 0; i < t->n && !annule(o); i++) {
		pthread_mutex_lock(&o->verrou);
		o->a.element = i + 1;
		pthread_mutex_unlock(&o->verrou);
		avance_maj(o);
		if (un_element(o, t, t->sources[i])) o->b.faits++;
	}

	o->b.annulee = annule(o);
	pthread_mutex_lock(&o->verrou);
	o->a.active = false;
	o->a.conflit = false;
	o->a.pour_cent = o->b.annulee ? o->a.pour_cent : 100;
	o->a.finies++;
	o->a.dernier = o->b;
	pthread_mutex_unlock(&o->verrou);
	signale(o);
}

static void tache_libere(struct tache *t) {
	for (int i = 0; i < t->n; i++) free(t->sources[i]);
	free(t->sources);
	free(t->arrivee);
	free(t);
}

static void *fil_de_travail(void *arg) {
	struct zf_ops *o = arg;
	pthread_mutex_lock(&o->verrou);
	for (;;) {
		while (!o->arret && !o->tete) pthread_cond_wait(&o->reveil, &o->verrou);
		if (o->arret) break;
		struct tache *t = o->tete;
		o->tete = t->suivant;
		if (!o->tete) o->queue = NULL;
		atomic_store(&o->annule, false);
		pthread_mutex_unlock(&o->verrou);
		fais(o, t);
		tache_libere(t);
		pthread_mutex_lock(&o->verrou);
	}
	pthread_mutex_unlock(&o->verrou);
	return NULL;
}

struct zf_ops *zf_ops_cree(void) {
	struct zf_ops *o = calloc(1, sizeof(*o));
	if (!o) return NULL;
	o->efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	if (o->efd < 0) { free(o); return NULL; }
	pthread_mutex_init(&o->verrou, NULL);
	pthread_cond_init(&o->reveil, NULL);
	atomic_init(&o->annule, false);
	if (pthread_create(&o->fil, NULL, fil_de_travail, o) != 0) {
		close(o->efd);
		free(o);
		return NULL;
	}
	return o;
}

void zf_ops_detruit(struct zf_ops *o) {
	if (!o) return;
	pthread_mutex_lock(&o->verrou);
	o->arret = true;
	atomic_store(&o->annule, true);
	pthread_cond_broadcast(&o->reveil);
	pthread_mutex_unlock(&o->verrou);
	pthread_join(o->fil, NULL);
	while (o->tete) {
		struct tache *t = o->tete;
		o->tete = t->suivant;
		tache_libere(t);
	}
	close(o->efd);
	pthread_mutex_destroy(&o->verrou);
	pthread_cond_destroy(&o->reveil);
	free(o);
}

int zf_ops_fd(const struct zf_ops *o) { return o->efd; }

int zf_ops_lance(struct zf_ops *o, enum zf_op op, const char *const *sources, int n, const char *arrivee) {
	bool veut_arrivee = op == ZF_OP_COPIE || op == ZF_OP_DEPLACE;
	if (n <= 0 || veut_arrivee != (arrivee != NULL)) return EINVAL;
	if (arrivee && arrivee[0] != '/') return EINVAL;
	struct tache *t = calloc(1, sizeof(*t));
	if (!t) return ENOMEM;
	t->op = op;
	t->sources = calloc((size_t)n, sizeof(*t->sources));
	if (arrivee) t->arrivee = strdup(arrivee);
	bool ok = t->sources && (!arrivee || t->arrivee);
	for (int i = 0; ok && i < n; i++) {
		t->sources[i] = strdup(sources[i]);
		if (!t->sources[i]) ok = false;
		else t->n++;
	}
	if (!ok) { tache_libere(t); return ENOMEM; }
	pthread_mutex_lock(&o->verrou);
	if (o->queue) o->queue->suivant = t;
	else o->tete = t;
	o->queue = t;
	pthread_cond_broadcast(&o->reveil);
	pthread_mutex_unlock(&o->verrou);
	return 0;
}

void zf_ops_annule(struct zf_ops *o) {
	pthread_mutex_lock(&o->verrou);
	if (o->a.active) atomic_store(&o->annule, true);
	pthread_cond_broadcast(&o->reveil);
	pthread_mutex_unlock(&o->verrou);
}

void zf_ops_repond(struct zf_ops *o, enum zf_conflit choix, bool pour_la_suite) {
	pthread_mutex_lock(&o->verrou);
	if (o->a.conflit && choix != ZF_C_DEMANDE) {
		o->reponse = choix;
		o->reponse_suite = pour_la_suite;
		pthread_cond_broadcast(&o->reveil);
	}
	pthread_mutex_unlock(&o->verrou);
}

void zf_ops_etat(struct zf_ops *o, struct zf_avance *a) {
	uint64_t compte_lu;
	if (read(o->efd, &compte_lu, sizeof(compte_lu)) < 0) { /* rien à vider */ }
	pthread_mutex_lock(&o->verrou);
	*a = o->a;
	a->en_attente = 0;
	for (struct tache *t = o->tete; t; t = t->suivant) a->en_attente++;
	pthread_mutex_unlock(&o->verrou);
}
