// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : le modèle d'un dossier. Lecture par getdents64, tri, fichiers
// cachés, fil de lecture par lots, surveillance par un seul inotify.
// Voir zf-dossier.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-dossier.h"
#include "zf-texte.h"
#include "zc-util.h"
#include "zc-tri.h"	/* zc_cle_nom, zc_comparer_cles (shell 6), en attendant zc-util.h */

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
#include <sys/inotify.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define LOT_ENTREES	200	/* un lot part dès qu'il en tient autant */
#define LOT_MS		50	/* ou dès que ce temps est passé */
#define TRI_EN_COURS	1000	/* au-delà, trié une fois à la fin de la lecture */
#define RAFALE_MAX	2000	/* au-delà, on relit le dossier plutôt que de le corriger */

/* ---- les lots ---- */

static bool lot_place(struct zf_lot *l, int entrees, size_t octets) {
	if (l->n + entrees > l->cap) {
		int cap = l->cap ? l->cap : 64;
		while (cap < l->n + entrees) cap *= 2;
		struct zf_entree *e = realloc(l->e, (size_t)cap * sizeof(*e));
		if (!e) return false;
		l->e = e;
		l->cap = cap;
	}
	if (l->noms_len + octets > l->noms_cap) {
		size_t cap = l->noms_cap ? l->noms_cap : 2048;
		while (cap < l->noms_len + octets) cap *= 2;
		if (cap > UINT32_MAX) return false;
		char *noms = realloc(l->noms, cap);
		if (!noms) return false;
		l->noms = noms;
		l->noms_cap = cap;
	}
	return true;
}

/* Le nom, puis sa clé de tri (zc_cle_nom, shell 6 : faite une fois, ici,
 * donc sur le fil de lecture pour un dossier entier ; le tri compare les
 * clés sans rien replier : essai de charge de la suite 1, demande 8). */
static bool lot_ajoute(struct zf_lot *l, const char *nom, const struct zf_entree *modele) {
	size_t len = strlen(nom), cle_max = 2 * len + 3;
	if (len > UINT16_MAX || !lot_place(l, 1, len + 1 + cle_max)) return false;
	struct zf_entree *e = &l->e[l->n++];
	*e = *modele;
	e->nom = (uint32_t)l->noms_len;
	e->nom_len = (uint16_t)len;
	memcpy(l->noms + l->noms_len, nom, len + 1);
	l->noms_len += len + 1;
	e->cle = (uint32_t)l->noms_len;
	l->noms_len += zc_cle_nom(l->noms + l->noms_len, cle_max, nom) + 1;
	return true;
}

static void lot_vide(struct zf_lot *l) {
	l->n = 0;
	l->noms_len = 0;
}

static void lot_libere(struct zf_lot *l) {
	free(l->e);
	free(l->noms);
	memset(l, 0, sizeof(*l));
}

static bool lot_verse(struct zf_lot *vers, const struct zf_lot *de) {
	if (!de->n) return true;
	if (!lot_place(vers, de->n, de->noms_len)) return false;
	uint32_t base = (uint32_t)vers->noms_len;
	memcpy(vers->noms + vers->noms_len, de->noms, de->noms_len);
	vers->noms_len += de->noms_len;
	for (int i = 0; i < de->n; i++) {
		vers->e[vers->n] = de->e[i];
		vers->e[vers->n].nom += base;
		vers->e[vers->n].cle += base;
		vers->n++;
	}
	return true;
}

/* ---- une entrée ---- */

/* Remplit `e` pour `nom` dans le dossier `dirfd`. Faux si l'entrée n'existe
 * plus. Le nom lui-même est rangé par lot_ajoute. */
static bool remplit(int dirfd, const char *nom, struct zf_entree *e) {
	struct stat st;
	if (fstatat(dirfd, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) return false;
	memset(e, 0, sizeof(*e));
	e->n_elements = -1;
	if (nom[0] == '.') e->drapeaux |= ZF_D_CACHE;
	if (S_ISLNK(st.st_mode)) {
		struct stat cible;
		e->drapeaux |= ZF_D_LIEN;
		/* suivi seulement pour savoir où il mène */
		if (fstatat(dirfd, nom, &cible, 0) == 0) st = cible;
		else e->drapeaux |= ZF_D_LIEN_MORT;
	}
	if (S_ISDIR(st.st_mode)) e->genre = ZF_DOSSIER;
	else if (S_ISREG(st.st_mode) || S_ISLNK(st.st_mode)) e->genre = ZF_FICHIER;
	else e->genre = ZF_AUTRE;
	e->taille = e->genre == ZF_FICHIER ? (int64_t)st.st_size : 0;
	e->modifie = (int64_t)st.st_mtim.tv_sec;
	return true;
}

static bool point_ou_deux(const char *nom) {
	return nom[0] == '.' && (!nom[1] || (nom[1] == '.' && !nom[2]));
}

/* ---- la lecture ---- */

struct lecture {
	/* annulation : la lecture s'arrête quand *gen_voulue n'est plus gen */
	const atomic_uint *gen_voulue;
	unsigned gen;
	/* livraison par lots ; NULL : tout reste dans le lot */
	void (*livre)(struct zf_lot *lot, void *arg);
	void *arg;
};

static int64_t maintenant_ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* Rend 0, ou l'errno de l'échec, ou -1 si la lecture a été annulée. */
static int lit(const char *chemin, struct zf_lot *lot, const struct lecture *l,
		int64_t *date_s, int64_t *date_ns) {
	int fd = open(chemin, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return errno;
	struct stat st;
	if (fstat(fd, &st) == 0) {
		*date_s = (int64_t)st.st_mtim.tv_sec;
		*date_ns = (int64_t)st.st_mtim.tv_nsec;
	}
	char *tampon = malloc(32768);
	if (!tampon) { close(fd); return ENOMEM; }
	int err = 0;
	int64_t dernier = maintenant_ms();
	for (;;) {
		ssize_t lu = getdents64(fd, tampon, 32768);
		if (lu < 0) { err = errno; break; }
		if (lu == 0) break;
		for (ssize_t pos = 0; pos < lu;) {
			struct dirent64 *de = (struct dirent64 *)(tampon + pos);
			pos += de->d_reclen;
			if (point_ou_deux(de->d_name)) continue;
			if (l && l->gen_voulue && atomic_load(l->gen_voulue) != l->gen) { err = -1; goto fin; }
			struct zf_entree e;
			if (!remplit(fd, de->d_name, &e)) continue;
			if (!lot_ajoute(lot, de->d_name, &e)) { err = ENOMEM; goto fin; }
			if (l && l->livre && (lot->n >= LOT_ENTREES ||
					((lot->n & 15) == 0 && maintenant_ms() - dernier >= LOT_MS))) {
				l->livre(lot, l->arg);
				dernier = maintenant_ms();
			}
		}
	}
fin:
	free(tampon);
	close(fd);
	return err;
}

static enum zf_etat etat_pour(int err) {
	if (!err) return ZF_PRET;
	if (err == ENOENT || err == ENOTDIR) return ZF_ABSENT;
	if (err == EACCES || err == EPERM) return ZF_ILLISIBLE;
	return ZF_ERREUR;
}

/* ---- le dossier ---- */

void zf_dossier_init(struct zf_dossier *d) {
	memset(d, 0, sizeof(*d));
	d->etat = ZF_CHARGEMENT;
	d->tri = ZF_TRI_NOM;
	d->dossiers_dabord = true;
}

void zf_dossier_libere(struct zf_dossier *d) {
	free(d->chemin);
	free(d->ordre);
	lot_libere(&d->tout);
	memset(d, 0, sizeof(*d));
}

static void dossier_repart(struct zf_dossier *d, const char *chemin) {
	if (d->chemin != chemin) {
		char *copie = strdup(chemin);
		free(d->chemin);
		d->chemin = copie;
	}
	lot_vide(&d->tout);
	d->n_montrees = 0;
	d->etat = ZF_CHARGEMENT;
	d->erreur = 0;
	d->date_s = d->date_ns = 0;
	d->revision++;
}

const char *zf_dossier_nom(const struct zf_dossier *d, const struct zf_entree *e) {
	return d->tout.noms + e->nom;
}

static int compare(const void *pa, const void *pb, void *arg) {
	const struct zf_dossier *d = arg;
	const struct zf_entree *a = &d->tout.e[*(const uint32_t *)pa];
	const struct zf_entree *b = &d->tout.e[*(const uint32_t *)pb];
	bool da = a->genre == ZF_DOSSIER, db = b->genre == ZF_DOSSIER;
	if (d->dossiers_dabord && da != db) return da ? -1 : 1;
	const char *na = zf_dossier_nom(d, a), *nb = zf_dossier_nom(d, b);
	/* les clés de tri faites à la lecture : même ordre que zc_comparer_noms */
	const char *ka = d->tout.noms + a->cle, *kb = d->tout.noms + b->cle;
	int c = 0;
	switch (d->tri) {
	case ZF_TRI_DATE:
		c = a->modifie < b->modifie ? -1 : a->modifie > b->modifie;
		break;
	case ZF_TRI_TAILLE:
		/* un dossier n'a pas de taille : entre eux, le nom décide */
		c = a->taille < b->taille ? -1 : a->taille > b->taille;
		break;
	case ZF_TRI_TYPE:
		if (!da && !db) c = zc_comparer_noms(zf_extension(na), zf_extension(nb));
		break;
	case ZF_TRI_NOM:
		/* l'ordre des noms de ztOS (shell 6), sur les clés : sans repliage */
		c = zc_comparer_cles(ka, kb);
		break;
	}
	if (d->decroissant) c = -c;
	/* à égalité, toujours le nom dans le sens croissant : ordre stable */
	return c ? c : zc_comparer_cles(ka, kb);
}

void zf_dossier_trie(struct zf_dossier *d) {
	if (d->tout.n > d->ordre_cap) {
		uint32_t *ordre = realloc(d->ordre, (size_t)d->tout.cap * sizeof(*ordre));
		if (!ordre) return;
		d->ordre = ordre;
		d->ordre_cap = d->tout.cap;
	}
	int n = 0;
	for (int i = 0; i < d->tout.n; i++)
		if (d->montre_caches || !(d->tout.e[i].drapeaux & ZF_D_CACHE)) d->ordre[n++] = (uint32_t)i;
	d->n_montrees = n;
	if (n > 1) qsort_r(d->ordre, (size_t)n, sizeof(*d->ordre), compare, d);
	d->revision++;
}

enum zf_etat zf_dossier_lis(struct zf_dossier *d, const char *chemin) {
	dossier_repart(d, chemin);
	int err = lit(d->chemin, &d->tout, NULL, &d->date_s, &d->date_ns);
	d->etat = etat_pour(err);
	d->erreur = err;
	if (err) lot_vide(&d->tout);
	zf_dossier_trie(d);
	return zf_dossier_etat(d);
}

enum zf_etat zf_dossier_etat(const struct zf_dossier *d) {
	if (d->etat == ZF_PRET && d->n_montrees == 0) return ZF_VIDE;
	return d->etat;
}

const struct zf_entree *zf_dossier_ligne(const struct zf_dossier *d, int rang) {
	if (rang < 0 || rang >= d->n_montrees) return NULL;
	return &d->tout.e[d->ordre[rang]];
}

int zf_dossier_rang(const struct zf_dossier *d, const char *nom) {
	size_t len = strlen(nom);
	for (int i = 0; i < d->n_montrees; i++) {
		const struct zf_entree *e = &d->tout.e[d->ordre[i]];
		if (e->nom_len == len && !memcmp(zf_dossier_nom(d, e), nom, len)) return i;
	}
	return -1;
}

bool zf_dossier_chemin(const struct zf_dossier *d, const struct zf_entree *e, char *sortie, size_t taille) {
	if (!d->chemin) return false;
	const char *sep = d->chemin[0] == '/' && !d->chemin[1] ? "" : "/";
	int n = snprintf(sortie, taille, "%s%s%s", d->chemin, sep, zf_dossier_nom(d, e));
	return n > 0 && (size_t)n < taille;
}

int zf_compte_elements(const char *chemin, bool avec_caches) {
	int fd = open(chemin, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) return -1;
	char tampon[8192];
	int n = 0;
	for (;;) {
		ssize_t lu = getdents64(fd, tampon, sizeof(tampon));
		if (lu < 0) { n = -1; break; }
		if (lu == 0) break;
		for (ssize_t pos = 0; pos < lu;) {
			struct dirent64 *de = (struct dirent64 *)(tampon + pos);
			pos += de->d_reclen;
			if (point_ou_deux(de->d_name)) continue;
			if (!avec_caches && de->d_name[0] == '.') continue;
			n++;
		}
	}
	close(fd);
	return n;
}

int zf_dossier_compte(struct zf_dossier *d, int rang) {
	if (rang < 0 || rang >= d->n_montrees) return -1;
	struct zf_entree *e = &d->tout.e[d->ordre[rang]];
	if (e->genre != ZF_DOSSIER) return -1;
	if (e->n_elements == -1) {
		char chemin[PATH_MAX];
		int n = zf_dossier_chemin(d, e, chemin, sizeof(chemin)) ?
			zf_compte_elements(chemin, d->montre_caches) : -1;
		e->n_elements = n < 0 ? -2 : n;	/* -2 : illisible, ne pas réessayer à chaque dessin */
	}
	return e->n_elements < 0 ? -1 : e->n_elements;
}

bool zf_dossier_a_change(const struct zf_dossier *d) {
	struct stat st;
	if (!d->chemin || stat(d->chemin, &st) < 0) return true;
	return (int64_t)st.st_mtim.tv_sec != d->date_s || (int64_t)st.st_mtim.tv_nsec != d->date_ns;
}

static void note_date(struct zf_dossier *d) {
	struct stat st;
	if (d->chemin && stat(d->chemin, &st) == 0) {
		d->date_s = (int64_t)st.st_mtim.tv_sec;
		d->date_ns = (int64_t)st.st_mtim.tv_nsec;
	}
}

/* ---- le fil de lecture ---- */

struct livraison {
	struct livraison *suivant;
	unsigned gen;
	struct zf_lot lot;
	bool fini;
	int err;
	int64_t date_s, date_ns;
};

struct zf_chargeur {
	pthread_t fil;
	pthread_mutex_t verrou;
	pthread_cond_t reveil;
	int efd;
	bool arret;
	atomic_uint gen_voulue;
	unsigned gen_faite;
	char *chemin;
	struct livraison *tete, *queue;
};

static void publie(struct zf_chargeur *c, unsigned gen, struct zf_lot *lot, bool fini,
		int err, int64_t date_s, int64_t date_ns) {
	struct livraison *l = calloc(1, sizeof(*l));
	if (!l) return;
	l->gen = gen;
	l->lot = *lot;	/* le lot change de mains */
	memset(lot, 0, sizeof(*lot));
	l->fini = fini;
	l->err = err;
	l->date_s = date_s;
	l->date_ns = date_ns;
	pthread_mutex_lock(&c->verrou);
	if (c->queue) c->queue->suivant = l;
	else c->tete = l;
	c->queue = l;
	pthread_mutex_unlock(&c->verrou);
	uint64_t un = 1;
	if (write(c->efd, &un, sizeof(un)) < 0) { /* compteur plein : déjà lisible */ }
}

struct livreur { struct zf_chargeur *c; unsigned gen; };

static void livre_lot(struct zf_lot *lot, void *arg) {
	struct livreur *v = arg;
	publie(v->c, v->gen, lot, false, 0, 0, 0);
}

static void *fil_de_lecture(void *arg) {
	struct zf_chargeur *c = arg;
	pthread_mutex_lock(&c->verrou);
	for (;;) {
		while (!c->arret && c->gen_faite == atomic_load(&c->gen_voulue))
			pthread_cond_wait(&c->reveil, &c->verrou);
		if (c->arret) break;
		unsigned gen = atomic_load(&c->gen_voulue);
		char *chemin = c->chemin ? strdup(c->chemin) : NULL;
		pthread_mutex_unlock(&c->verrou);

		if (chemin) {
			struct zf_lot lot = { 0 };
			struct livreur v = { c, gen };
			struct lecture l = { &c->gen_voulue, gen, livre_lot, &v };
			int64_t date_s = 0, date_ns = 0;
			int err = lit(chemin, &lot, &l, &date_s, &date_ns);
			if (err != -1) publie(c, gen, &lot, true, err, date_s, date_ns);
			lot_libere(&lot);
			free(chemin);
		}

		pthread_mutex_lock(&c->verrou);
		c->gen_faite = gen;
	}
	pthread_mutex_unlock(&c->verrou);
	return NULL;
}

static void jette(struct livraison *l) {
	while (l) {
		struct livraison *suivant = l->suivant;
		lot_libere(&l->lot);
		free(l);
		l = suivant;
	}
}

struct zf_chargeur *zf_chargeur_cree(void) {
	struct zf_chargeur *c = calloc(1, sizeof(*c));
	if (!c) return NULL;
	c->efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	if (c->efd < 0) { free(c); return NULL; }
	pthread_mutex_init(&c->verrou, NULL);
	pthread_cond_init(&c->reveil, NULL);
	atomic_init(&c->gen_voulue, 0);
	if (pthread_create(&c->fil, NULL, fil_de_lecture, c) != 0) {
		close(c->efd);
		free(c);
		return NULL;
	}
	return c;
}

void zf_chargeur_detruit(struct zf_chargeur *c) {
	if (!c) return;
	pthread_mutex_lock(&c->verrou);
	c->arret = true;
	atomic_fetch_add(&c->gen_voulue, 1);	/* annule la lecture en cours */
	pthread_cond_signal(&c->reveil);
	pthread_mutex_unlock(&c->verrou);
	pthread_join(c->fil, NULL);
	jette(c->tete);
	close(c->efd);
	free(c->chemin);
	pthread_mutex_destroy(&c->verrou);
	pthread_cond_destroy(&c->reveil);
	free(c);
}

int zf_chargeur_fd(const struct zf_chargeur *c) { return c->efd; }

void zf_chargeur_demande(struct zf_chargeur *c, struct zf_dossier *d, const char *chemin) {
	dossier_repart(d, chemin);
	pthread_mutex_lock(&c->verrou);
	free(c->chemin);
	c->chemin = strdup(chemin);
	atomic_fetch_add(&c->gen_voulue, 1);
	struct livraison *vieux = c->tete;
	c->tete = c->queue = NULL;
	pthread_cond_signal(&c->reveil);
	pthread_mutex_unlock(&c->verrou);
	jette(vieux);
}

bool zf_chargeur_recolte(struct zf_chargeur *c, struct zf_dossier *d) {
	uint64_t compte;
	if (read(c->efd, &compte, sizeof(compte)) < 0) { /* rien à vider */ }
	pthread_mutex_lock(&c->verrou);
	struct livraison *liste = c->tete;
	c->tete = c->queue = NULL;
	unsigned gen = atomic_load(&c->gen_voulue);
	pthread_mutex_unlock(&c->verrou);
	bool change = false, fini = false;
	for (struct livraison *l = liste; l; l = l->suivant) {
		if (l->gen != gen) continue;	/* lot d'une lecture annulée */
		if (l->lot.n && lot_verse(&d->tout, &l->lot)) change = true;
		if (l->fini) {
			fini = true;
			d->etat = etat_pour(l->err);
			d->erreur = l->err;
			d->date_s = l->date_s;
			d->date_ns = l->date_ns;
			if (l->err) lot_vide(&d->tout);
			change = true;
		}
	}
	jette(liste);
	/* Essai de charge (suite 1) : trier à chaque lot un dossier qui grandit
	 * coûtait une centaine de tris pour 20 000 entrées, dans le fil
	 * d'interface. Les premiers écrans se trient à chaque lot ; au-delà de
	 * TRI_EN_COURS entrées, on attend la fin de la lecture pour trier une
	 * fois (ce qui est déjà montré reste montré). */
	if (!change || (!fini && d->n_montrees >= TRI_EN_COURS)) return false;
	zf_dossier_trie(d);
	return true;
}

/* ---- la surveillance ---- */

bool zf_veille_init(struct zf_veille *v) {
	v->wd = -1;
	v->fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	return v->fd >= 0;
}

void zf_veille_retire(struct zf_veille *v) {
	if (v->wd >= 0) inotify_rm_watch(v->fd, v->wd);
	v->wd = -1;
}

void zf_veille_ferme(struct zf_veille *v) {
	zf_veille_retire(v);
	if (v->fd >= 0) close(v->fd);
	v->fd = -1;
}

bool zf_veille_pose(struct zf_veille *v, const char *chemin) {
	zf_veille_retire(v);
	if (v->fd < 0) return false;
	v->wd = inotify_add_watch(v->fd, chemin, IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO |
		IN_CLOSE_WRITE | IN_ATTRIB | IN_DELETE_SELF | IN_MOVE_SELF | IN_ONLYDIR);
	return v->wd >= 0;
}

static int cherche(const struct zf_dossier *d, const char *nom) {
	size_t len = strlen(nom);
	for (int i = 0; i < d->tout.n; i++)
		if (d->tout.e[i].nom_len == len && !memcmp(d->tout.noms + d->tout.e[i].nom, nom, len)) return i;
	return -1;
}

static bool retire_entree(struct zf_dossier *d, const char *nom) {
	int i = cherche(d, nom);
	if (i < 0) return false;
	/* la dernière prend la place ; le nom retiré reste dans le bloc de
	 * chaînes jusqu'à la prochaine lecture complète */
	d->tout.e[i] = d->tout.e[d->tout.n - 1];
	d->tout.n--;
	return true;
}

static bool revoit_entree(struct zf_dossier *d, int dirfd, const char *nom) {
	struct zf_entree e;
	if (!remplit(dirfd, nom, &e)) return retire_entree(d, nom);
	int i = cherche(d, nom);
	if (i < 0) return lot_ajoute(&d->tout, nom, &e);
	struct zf_entree *vieille = &d->tout.e[i];
	if (vieille->genre == e.genre && vieille->drapeaux == e.drapeaux &&
		vieille->taille == e.taille && vieille->modifie == e.modifie) return false;
	e.nom = vieille->nom;
	e.nom_len = vieille->nom_len;
	*vieille = e;
	return true;
}

enum zf_veille_effet zf_veille_traite(struct zf_veille *v, struct zf_dossier *d) {
	_Alignas(struct inotify_event) char tampon[16384];
	bool change = false, relire = false, disparu = false;
	int vus = 0;
	/* Le dossier n'est ouvert que le temps de corriger : un descripteur gardé
	 * ouvert retiendrait l'inode, et IN_DELETE_SELF n'arriverait jamais. */
	int dirfd = -1;
	for (;;) {
		ssize_t lu = read(v->fd, tampon, sizeof(tampon));
		if (lu <= 0) break;
		for (ssize_t pos = 0; pos < lu;) {
			const struct inotify_event *ev = (const struct inotify_event *)(tampon + pos);
			pos += (ssize_t)sizeof(*ev) + ev->len;
			if (ev->mask & IN_Q_OVERFLOW) { relire = true; continue; }
			if (ev->wd != v->wd || (ev->mask & IN_IGNORED)) continue;	/* reste d'une veille retirée */
			if (ev->mask & (IN_DELETE_SELF | IN_MOVE_SELF)) { disparu = true; continue; }
			if (!ev->len || relire) continue;
			/* pendant une lecture, corriger ferait des doublons avec les
			 * lots à venir : on relira une fois la lecture finie */
			if (d->etat == ZF_CHARGEMENT || ++vus > RAFALE_MAX) { relire = true; continue; }
			if (ev->mask & (IN_DELETE | IN_MOVED_FROM)) { change |= retire_entree(d, ev->name); continue; }
			if (dirfd < 0) dirfd = open(d->chemin, O_PATH | O_DIRECTORY | O_CLOEXEC);
			if (dirfd < 0) { disparu = true; continue; }
			change |= revoit_entree(d, dirfd, ev->name);
		}
	}
	if (dirfd >= 0) close(dirfd);
	if (disparu) {
		lot_vide(&d->tout);
		d->etat = ZF_ABSENT;
		zf_dossier_trie(d);
		return ZF_V_DISPARU;
	}
	if (relire) return ZF_V_RELIRE;
	if (!change) return ZF_V_RIEN;
	note_date(d);
	zf_dossier_trie(d);
	return ZF_V_CHANGE;
}
