// SPDX-License-Identifier: GPL-2.0-or-later
// Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
//
// Fichiers : instance unique et mesure d'un dossier. Voir zf-instance.h.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "zf-instance.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

/* ---- instance unique ---- */

static bool adresse(struct sockaddr_un *a, const char *nom) {
	const char *run = getenv("XDG_RUNTIME_DIR");
	memset(a, 0, sizeof(*a));
	a->sun_family = AF_UNIX;
	if (!run || run[0] != '/' || strchr(nom, '/')) return false;
	int n = snprintf(a->sun_path, sizeof(a->sun_path), "%s/%s", run, nom);
	return n > 0 && (size_t)n < sizeof(a->sun_path);
}

/* Remet `chemin` à l'instance qui écoute. Vrai si elle l'a reçu. */
static bool remet(const struct sockaddr_un *a, const char *chemin) {
	int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0) return false;
	bool bon = connect(fd, (const struct sockaddr *)a, sizeof(*a)) == 0;
	if (bon) {
		size_t n = chemin ? strlen(chemin) : 0;
		/* le chemin, puis un zéro : un seul message par connexion */
		bon = (n == 0 || send(fd, chemin, n, MSG_NOSIGNAL) == (ssize_t)n) &&
			send(fd, "", 1, MSG_NOSIGNAL) == 1;
	}
	close(fd);
	return bon;
}

int zf_instance_prend(const char *nom, const char *chemin) {
	struct sockaddr_un a;
	if (!adresse(&a, nom)) return ZF_INSTANCE_SEULE;
	for (int essai = 0; essai < 2; essai++) {
		int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
		if (fd < 0) return ZF_INSTANCE_SEULE;
		mode_t avant = umask(0077);	/* la socket n'est qu'à l'utilisateur */
		int b = bind(fd, (struct sockaddr *)&a, sizeof(a));
		umask(avant);
		if (b == 0) {
			if (listen(fd, 4) == 0) return fd;
			close(fd);
			unlink(a.sun_path);
			return ZF_INSTANCE_SEULE;
		}
		int err = errno;
		close(fd);
		if (err != EADDRINUSE) return ZF_INSTANCE_SEULE;
		if (remet(&a, chemin)) return ZF_INSTANCE_REMISE;
		/* personne n'écoute : une instance morte a laissé sa socket */
		struct stat st;
		if (lstat(a.sun_path, &st) < 0 || !S_ISSOCK(st.st_mode) || st.st_uid != getuid()) return ZF_INSTANCE_SEULE;
		unlink(a.sun_path);
	}
	return ZF_INSTANCE_SEULE;
}

bool zf_instance_lit(int fd, char *chemin, size_t taille) {
	if (taille == 0) return false;
	int c = accept4(fd, NULL, NULL, SOCK_CLOEXEC);
	if (c < 0) return false;
	/* attente bornée : un client qui ne dit rien ne bloque pas l'interface */
	struct timeval t = { 0, 200 * 1000 };
	setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &t, sizeof(t));
	size_t n = 0;
	bool fin = false;
	while (!fin) {
		char tampon[512];
		ssize_t lu = recv(c, tampon, sizeof(tampon), 0);
		if (lu <= 0) break;
		for (ssize_t i = 0; i < lu && !fin; i++) {
			if (tampon[i] == 0) fin = true;
			else if (n + 1 < taille) chemin[n++] = tampon[i];
			else { n = 0; fin = true; chemin[0] = 0; close(c); return false; }	/* trop long : refusé */
		}
	}
	close(c);
	chemin[n] = 0;
	/* seul un chemin absolu, ou rien, est accepté */
	if (!fin || (n && chemin[0] != '/')) { chemin[0] = 0; return false; }
	return true;
}

void zf_instance_rend(int fd, const char *nom) {
	if (fd < 0) return;
	struct sockaddr_un a;
	struct sockaddr_un vu;
	socklen_t l = sizeof(vu);
	/* ne retirer que notre socket, pas celle d'une instance arrivée après */
	bool notre = getsockname(fd, (struct sockaddr *)&vu, &l) == 0 && adresse(&a, nom) &&
		!strcmp(vu.sun_path, a.sun_path);
	struct stat st;
	if (notre && lstat(a.sun_path, &st) == 0 && S_ISSOCK(st.st_mode)) unlink(a.sun_path);
	close(fd);
}

/* ---- mesure d'un dossier ---- */

struct zf_mesure {
	pthread_t fil;
	pthread_mutex_t verrou;
	pthread_cond_t reveil;
	int efd;
	bool arret;
	atomic_uint voulue;
	unsigned faite;
	char *chemin;
	struct zf_mesure_resultat dernier;
	unsigned gen_dernier;
	bool neuf;
};

static int64_t ms(void) {
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void publie(struct zf_mesure *m, unsigned gen, const struct zf_mesure_resultat *r) {
	pthread_mutex_lock(&m->verrou);
	if (gen == atomic_load(&m->voulue)) {
		m->dernier = *r;
		m->gen_dernier = gen;
		m->neuf = true;
	}
	pthread_mutex_unlock(&m->verrou);
	uint64_t un = 1;
	if (write(m->efd, &un, sizeof(un)) < 0) { /* déjà lisible */ }
}

struct pile { int *fd; size_t n, cap; };

static void compte(struct zf_mesure_resultat *r, const struct stat *st) {
	if (S_ISDIR(st->st_mode)) r->dossiers++;
	else if (S_ISLNK(st->st_mode)) r->liens++;
	else if (S_ISREG(st->st_mode)) r->fichiers++, r->octets += st->st_size;
	else r->autres++;
	r->disque += (int64_t)st->st_blocks * 512;
}

static void mesure(struct zf_mesure *m, unsigned gen, const char *chemin) {
	struct zf_mesure_resultat r = { 0 };
	struct stat st;
	int64_t dernier = ms();
	if (lstat(chemin, &st) < 0) { r.fini = true; publie(m, gen, &r); return; }
	if (!S_ISDIR(st.st_mode)) {
		compte(&r, &st);
		r.fini = true;
		publie(m, gen, &r);
		return;
	}
	dev_t dev = st.st_dev;
	/* le dossier lui-même n'est pas compté parmi ses dossiers */
	r.disque += (int64_t)st.st_blocks * 512;
	struct pile p = { 0 };
	int racine = open(chemin, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	if (racine < 0) { r.illisibles++; r.fini = true; publie(m, gen, &r); return; }
	p.fd = malloc(16 * sizeof(int));
	p.cap = p.fd ? 16 : 0;
	if (p.fd) p.fd[p.n++] = racine; else close(racine);
	char *tampon = malloc(32768);
	while (p.n && tampon) {
		int fd = p.fd[--p.n];
		for (;;) {
			ssize_t lu = getdents64(fd, tampon, 32768);
			if (lu <= 0) break;
			for (ssize_t pos = 0; pos < lu; ) {
				struct dirent64 *de = (struct dirent64 *)(tampon + pos);
				pos += de->d_reclen;
				const char *nom = de->d_name;
				if (nom[0] == '.' && (!nom[1] || (nom[1] == '.' && !nom[2]))) continue;
				if (fstatat(fd, nom, &st, AT_SYMLINK_NOFOLLOW) < 0) continue;
				compte(&r, &st);
				if (S_ISDIR(st.st_mode) && st.st_dev == dev) {
					int sous = openat(fd, nom, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
					if (sous < 0) { r.illisibles++; continue; }
					if (p.n == p.cap) {
						size_t cap = p.cap * 2;
						int *plus = realloc(p.fd, cap * sizeof(int));
						if (!plus) { close(sous); continue; }
						p.fd = plus;
						p.cap = cap;
					}
					p.fd[p.n++] = sous;
				}
			}
			if (atomic_load(&m->voulue) != gen) {
				close(fd);
				while (p.n) close(p.fd[--p.n]);
				free(p.fd);
				free(tampon);
				return;	/* une autre mesure est demandée : rien n'est publié */
			}
			if (ms() - dernier >= 250) {	/* au plus quatre fois par seconde */
				publie(m, gen, &r);
				dernier = ms();
			}
		}
		close(fd);
	}
	while (p.n) close(p.fd[--p.n]);
	free(p.fd);
	free(tampon);
	r.fini = true;
	publie(m, gen, &r);
}

static void *fil_de_mesure(void *arg) {
	struct zf_mesure *m = arg;
	pthread_mutex_lock(&m->verrou);
	for (;;) {
		while (!m->arret && m->faite == atomic_load(&m->voulue)) pthread_cond_wait(&m->reveil, &m->verrou);
		if (m->arret) break;
		unsigned gen = atomic_load(&m->voulue);
		char *chemin = m->chemin ? strdup(m->chemin) : NULL;
		pthread_mutex_unlock(&m->verrou);
		if (chemin) mesure(m, gen, chemin);
		free(chemin);
		pthread_mutex_lock(&m->verrou);
		m->faite = gen;
	}
	pthread_mutex_unlock(&m->verrou);
	return NULL;
}

struct zf_mesure *zf_mesure_cree(void) {
	struct zf_mesure *m = calloc(1, sizeof(*m));
	if (!m) return NULL;
	m->efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	if (m->efd < 0) { free(m); return NULL; }
	pthread_mutex_init(&m->verrou, NULL);
	pthread_cond_init(&m->reveil, NULL);
	atomic_init(&m->voulue, 0);
	if (pthread_create(&m->fil, NULL, fil_de_mesure, m) != 0) {
		close(m->efd);
		free(m);
		return NULL;
	}
	return m;
}

void zf_mesure_detruit(struct zf_mesure *m) {
	if (!m) return;
	pthread_mutex_lock(&m->verrou);
	m->arret = true;
	atomic_fetch_add(&m->voulue, 1);
	pthread_cond_signal(&m->reveil);
	pthread_mutex_unlock(&m->verrou);
	pthread_join(m->fil, NULL);
	close(m->efd);
	free(m->chemin);
	pthread_mutex_destroy(&m->verrou);
	pthread_cond_destroy(&m->reveil);
	free(m);
}

int zf_mesure_fd(const struct zf_mesure *m) { return m->efd; }

static void demande(struct zf_mesure *m, const char *chemin) {
	pthread_mutex_lock(&m->verrou);
	free(m->chemin);
	m->chemin = chemin ? strdup(chemin) : NULL;
	atomic_fetch_add(&m->voulue, 1);
	m->neuf = false;
	pthread_cond_signal(&m->reveil);
	pthread_mutex_unlock(&m->verrou);
}

void zf_mesure_lance(struct zf_mesure *m, const char *chemin) { demande(m, chemin); }
void zf_mesure_arrete(struct zf_mesure *m) { demande(m, NULL); }

bool zf_mesure_recolte(struct zf_mesure *m, struct zf_mesure_resultat *r) {
	uint64_t n;
	if (read(m->efd, &n, sizeof(n)) < 0) { /* rien à vider */ }
	pthread_mutex_lock(&m->verrou);
	bool neuf = m->neuf && m->gen_dernier == atomic_load(&m->voulue) && m->chemin;
	if (neuf) *r = m->dernier;
	m->neuf = false;
	pthread_mutex_unlock(&m->verrou);
	return neuf;
}
