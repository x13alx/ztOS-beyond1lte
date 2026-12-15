// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/fichiers : la recherche par nom, sur un fil à elle.
 * Voir zf-recherche.h.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-recherche.h"
#include "zf-chemin.h"
#include "zf-supprime.h"
#include "zc-util.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define LOT_RESULTATS	20	/* un lot part dès qu'il en tient autant */
#define LOT_MS		100	/* ou dès que ce temps est passé */
#define MOTS_MAX	8

struct livraison {
	struct livraison *suivant;
	unsigned gen;
	struct zf_trouve *t;
	int n;
	bool fini, plafond;
};

struct zf_recherche {
	pthread_t fil;
	pthread_mutex_t verrou;
	pthread_cond_t reveil;
	int efd;
	bool arret;
	atomic_uint gen_voulue;
	unsigned gen_faite;
	/* la demande, sous le verrou */
	char *racine, *mots;
	bool avec_caches;
	struct livraison *tete, *queue;
};

static int64_t maintenant_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void trouves_libere(struct zf_trouve *t, int n) {
	for (int i = 0; i < n; i++) free(t[i].chemin);
	free(t);
}

static void jette(struct livraison *l) {
	while (l) {
		struct livraison *suivant = l->suivant;
		trouves_libere(l->t, l->n);
		free(l);
		l = suivant;
	}
}

static void publie(struct zf_recherche *r, unsigned gen, struct zf_trouve **t, int *n, bool fini, bool plafond) {
	struct livraison *l = calloc(1, sizeof(*l));
	if (!l) return;
	l->gen = gen;
	l->t = *t;
	l->n = *n;
	l->fini = fini;
	l->plafond = plafond;
	*t = NULL;
	*n = 0;
	pthread_mutex_lock(&r->verrou);
	if (r->queue) r->queue->suivant = l;
	else r->tete = l;
	r->queue = l;
	pthread_mutex_unlock(&r->verrou);
	uint64_t un = 1;
	if (write(r->efd, &un, sizeof(un)) < 0) { /* compteur plein : déjà lisible */ }
}

/* File des dossiers à parcourir : en largeur, le plus proche d'abord. */
struct file {
	char **chemins;
	size_t tete, n, cap;
};

static bool file_pousse(struct file *f, const char *chemin) {
	if (f->n == f->cap) {
		size_t cap = f->cap ? f->cap * 2 : 64;
		char **plus = realloc(f->chemins, cap * sizeof(*plus));
		if (!plus) return false;
		f->chemins = plus;
		f->cap = cap;
	}
	char *copie = strdup(chemin);
	if (!copie) return false;
	f->chemins[f->n++] = copie;
	return true;
}

static void parcours(struct zf_recherche *r, unsigned gen, const char *racine, const char *mots, bool avec_caches) {
	/* les mots, pliés une fois, par le pliage de ztOS (zc_plier, shell 6) */
	char plie[1024], nom_plie[1024], *aiguilles[MOTS_MAX];
	int n_mots = 0;
	zc_plier(plie, sizeof(plie), mots);
	char *suite = NULL;
	for (char *m = strtok_r(plie, " \t", &suite); m && n_mots < MOTS_MAX; m = strtok_r(NULL, " \t", &suite))
		aiguilles[n_mots++] = m;

	struct zf_trouve *lot = NULL;
	int n_lot = 0, cap_lot = 0, total = 0;
	bool plafond = false;
	char corbeille[ZF_CHEMIN_MAX] = "";
	zf_dossier_corbeille(corbeille, sizeof(corbeille));
	struct stat sr;
	struct file f = { 0 };
	char *tampon = malloc(32768), *chemin = malloc(ZF_CHEMIN_MAX);
	int64_t dernier = maintenant_ms();
	if (!n_mots || !tampon || !chemin || stat(racine, &sr) < 0 || !file_pousse(&f, racine)) goto fin;

	while (f.tete < f.n && !plafond) {
		char *dossier = f.chemins[f.tete];
		f.chemins[f.tete++] = NULL;
		/* la racine peut être un lien (dossier personnel déplacé) ; les
		 * dossiers trouvés en chemin n'en sont jamais */
		int fd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC | (f.tete > 1 ? O_NOFOLLOW : 0));
		struct stat sd;
		/* jamais un autre système de fichiers */
		if (fd < 0 || fstat(fd, &sd) < 0 || sd.st_dev != sr.st_dev) {
			if (fd >= 0) close(fd);
			free(dossier);
			continue;
		}
		for (;;) {
			ssize_t lu = getdents64(fd, tampon, 32768);
			if (lu <= 0) break;
			for (ssize_t pos = 0; pos < lu && !plafond;) {
				struct dirent64 *de = (struct dirent64 *)(tampon + pos);
				pos += de->d_reclen;
				const char *nom = de->d_name;
				if (nom[0] == '.' && (!nom[1] || (nom[1] == '.' && !nom[2]))) continue;
				if (nom[0] == '.' && !avec_caches) continue;
				if (atomic_load(&r->gen_voulue) != gen) { close(fd); free(dossier); goto annule; }
				if (!zf_joint(chemin, ZF_CHEMIN_MAX, dossier, nom)) continue;
				bool est_dossier = de->d_type == DT_DIR;
				struct stat st;
				bool vu = false;
				if (de->d_type == DT_UNKNOWN) {
					if (fstatat(fd, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) continue;
					vu = true;
					est_dossier = S_ISDIR(st.st_mode);
				}
				if (est_dossier && strcmp(chemin, corbeille)) file_pousse(&f, chemin);
				/* le nom plié une fois, puis chaque mot cherché dedans */
				zc_plier(nom_plie, sizeof(nom_plie), nom);
				bool tous = true;
				for (int i = 0; i < n_mots && tous; i++) tous = strstr(nom_plie, aiguilles[i]) != NULL;
				if (!tous) continue;
				if (!vu && fstatat(fd, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) continue;
				if (n_lot == cap_lot) {
					cap_lot = cap_lot ? cap_lot * 2 : LOT_RESULTATS;
					struct zf_trouve *plus = realloc(lot, (size_t)cap_lot * sizeof(*lot));
					if (!plus) continue;
					lot = plus;
				}
				struct zf_trouve *t = &lot[n_lot];
				t->chemin = strdup(chemin);
				if (!t->chemin) continue;
				t->dossier = S_ISDIR(st.st_mode);
				t->taille = S_ISREG(st.st_mode) ? (int64_t)st.st_size : 0;
				t->modifie = (int64_t)st.st_mtim.tv_sec;
				n_lot++;
				if (++total >= ZF_RECHERCHE_PLAFOND) plafond = true;
			}
			if (n_lot && (n_lot >= LOT_RESULTATS || maintenant_ms() - dernier >= LOT_MS)) {
				publie(r, gen, &lot, &n_lot, false, false);
				cap_lot = 0;
				dernier = maintenant_ms();
			}
			if (plafond) break;
		}
		close(fd);
		free(dossier);
	}
fin:
	publie(r, gen, &lot, &n_lot, true, plafond);
annule:
	trouves_libere(lot, n_lot);
	for (size_t i = f.tete; i < f.n; i++) free(f.chemins[i]);
	free(f.chemins);
	free(tampon);
	free(chemin);
}

static void *fil_de_recherche(void *arg) {
	struct zf_recherche *r = arg;
	pthread_mutex_lock(&r->verrou);
	for (;;) {
		while (!r->arret && r->gen_faite == atomic_load(&r->gen_voulue))
			pthread_cond_wait(&r->reveil, &r->verrou);
		if (r->arret) break;
		unsigned gen = atomic_load(&r->gen_voulue);
		char *racine = r->racine ? strdup(r->racine) : NULL;
		char *mots = r->mots ? strdup(r->mots) : NULL;
		bool avec_caches = r->avec_caches;
		pthread_mutex_unlock(&r->verrou);
		if (racine && mots) parcours(r, gen, racine, mots, avec_caches);
		free(racine);
		free(mots);
		pthread_mutex_lock(&r->verrou);
		r->gen_faite = gen;
	}
	pthread_mutex_unlock(&r->verrou);
	return NULL;
}

struct zf_recherche *zf_recherche_cree(void) {
	struct zf_recherche *r = calloc(1, sizeof(*r));
	if (!r) return NULL;
	r->efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	if (r->efd < 0) { free(r); return NULL; }
	pthread_mutex_init(&r->verrou, NULL);
	pthread_cond_init(&r->reveil, NULL);
	atomic_init(&r->gen_voulue, 0);
	if (pthread_create(&r->fil, NULL, fil_de_recherche, r) != 0) {
		close(r->efd);
		free(r);
		return NULL;
	}
	return r;
}

void zf_recherche_detruit(struct zf_recherche *r) {
	if (!r) return;
	pthread_mutex_lock(&r->verrou);
	r->arret = true;
	atomic_fetch_add(&r->gen_voulue, 1);
	pthread_cond_signal(&r->reveil);
	pthread_mutex_unlock(&r->verrou);
	pthread_join(r->fil, NULL);
	jette(r->tete);
	close(r->efd);
	free(r->racine);
	free(r->mots);
	pthread_mutex_destroy(&r->verrou);
	pthread_cond_destroy(&r->reveil);
	free(r);
}

int zf_recherche_fd(const struct zf_recherche *r) { return r->efd; }

static void resultats_vide(struct zf_resultats *res) {
	for (int i = 0; i < res->n; i++) free(res->t[i].chemin);
	res->n = 0;
	res->plafond = false;
	res->revision++;
}

void zf_resultats_libere(struct zf_resultats *res) {
	resultats_vide(res);
	free(res->t);
	memset(res, 0, sizeof(*res));
}

/* Nouvelle génération : ce qui tourne s'arrête, ce qui attendait est jeté.
 * `racine` NULL : rien n'est relancé. */
static void change(struct zf_recherche *r, const char *racine, const char *mots, bool avec_caches) {
	pthread_mutex_lock(&r->verrou);
	free(r->racine);
	free(r->mots);
	r->racine = racine ? strdup(racine) : NULL;
	r->mots = mots ? strdup(mots) : NULL;
	r->avec_caches = avec_caches;
	atomic_fetch_add(&r->gen_voulue, 1);
	struct livraison *vieux = r->tete;
	r->tete = r->queue = NULL;
	pthread_cond_signal(&r->reveil);
	pthread_mutex_unlock(&r->verrou);
	jette(vieux);
}

void zf_recherche_lance(struct zf_recherche *r, struct zf_resultats *res, const char *racine,
		const char *mots, bool avec_caches) {
	resultats_vide(res);
	bool vide = true;
	for (const char *p = mots; p && *p && vide; p++) vide = *p == ' ' || *p == '\t';
	if (vide) {
		change(r, NULL, NULL, false);
		res->en_cours = false;
		return;
	}
	change(r, racine, mots, avec_caches);
	res->en_cours = true;
}

void zf_recherche_arrete(struct zf_recherche *r, struct zf_resultats *res) {
	change(r, NULL, NULL, false);
	if (res->en_cours) res->revision++;
	res->en_cours = false;
}

bool zf_recherche_recolte(struct zf_recherche *r, struct zf_resultats *res) {
	uint64_t compte;
	if (read(r->efd, &compte, sizeof(compte)) < 0) { /* rien à vider */ }
	pthread_mutex_lock(&r->verrou);
	struct livraison *liste = r->tete;
	r->tete = r->queue = NULL;
	unsigned gen = atomic_load(&r->gen_voulue);
	pthread_mutex_unlock(&r->verrou);
	bool change_ = false;
	for (struct livraison *l = liste; l; l = l->suivant) {
		if (l->gen != gen) continue;
		if (l->n) {
			if (res->n + l->n > res->cap) {
				int cap = res->cap ? res->cap : 64;
				while (cap < res->n + l->n) cap *= 2;
				struct zf_trouve *plus = realloc(res->t, (size_t)cap * sizeof(*plus));
				if (!plus) continue;
				res->t = plus;
				res->cap = cap;
			}
			memcpy(res->t + res->n, l->t, (size_t)l->n * sizeof(*l->t));
			res->n += l->n;
			l->n = 0;	/* les chemins ont changé de mains */
			change_ = true;
		}
		if (l->fini) {
			res->en_cours = false;
			res->plafond = l->plafond;
			change_ = true;
		}
	}
	jette(liste);
	if (change_) res->revision++;
	return change_;
}
