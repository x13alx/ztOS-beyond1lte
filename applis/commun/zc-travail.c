// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le fil de travail (voir zc-travail.h).
 * Un seul fil permanent et une file, dans l'ordre des demandes. Le fil dort
 * sur une condition quand la file est vide ; quand une tâche finit, il la
 * range dans la liste des finies et écrit dans un eventfd, que la boucle du
 * cœur surveille (zmc_watch_fd) : `fini` tourne alors sur le fil de la boucle.
 * Modèle lu en entier : store/jobs.c de ztMETRO 0.5.3.3 (un fil détaché par
 * tâche, un tube qui porte le pointeur de la tâche). Ici un seul fil, pour
 * que deux décodages ne se marchent pas dessus et que la mémoire reste
 * bornée ; un eventfd, qui ne se remplit jamais ; et l'annulation.
 * Sans fil (init pas appelé, ou fil impossible) : `faire` puis `fini` tout
 * de suite, sur place, comme le modèle quand pthread_create échoue.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/eventfd.h>
#include "zrnmetrocore.h"
#include "zc-travail.h"

struct tache {
	struct tache *suivante;
	int numero;
	void (*faire)(void *);
	void (*fini)(void *);
	void *arg;
};

/* deux files à queue, sous le même verrou */
struct file { struct tache *tete, **queue; };

static pthread_mutex_t verrou = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t reveil_fil = PTHREAD_COND_INITIALIZER;
static struct file attente = { NULL, &attente.tete };
static struct file finies = { NULL, &finies.tete };
static int en_cours;            /* le numéro de la tâche sur le fil, 0 sinon */
static int restantes;           /* ni finies (fini appelé) ni annulées */
static int dernier_numero;
static int evfd = -1;
static bool fil_pret;

static void ajouter(struct file *f, struct tache *t)
{
	t->suivante = NULL;
	*f->queue = t;
	f->queue = &t->suivante;
}

static struct tache *prendre(struct file *f)
{
	struct tache *t = f->tete;
	if (t) {
		f->tete = t->suivante;
		if (!f->tete)
			f->queue = &f->tete;
	}
	return t;
}

static void *fil(void *inutile)
{
	(void)inutile;
	for (;;) {
		pthread_mutex_lock(&verrou);
		while (!attente.tete)
			pthread_cond_wait(&reveil_fil, &verrou);
		struct tache *t = prendre(&attente);
		en_cours = t->numero;
		pthread_mutex_unlock(&verrou);

		t->faire(t->arg);

		pthread_mutex_lock(&verrou);
		en_cours = 0;
		ajouter(&finies, t);
		pthread_mutex_unlock(&verrou);
		uint64_t un = 1;
		while (write(evfd, &un, sizeof(un)) < 0 && errno == EINTR) {
		}
	}
	return NULL;
}

/* Sur le fil de la boucle : les `fini` des tâches finies, dans l'ordre */
static void vider(void)
{
	for (;;) {
		pthread_mutex_lock(&verrou);
		struct tache *t = prendre(&finies);
		pthread_mutex_unlock(&verrou);
		if (!t)
			return;
		if (t->fini)
			t->fini(t->arg);
		pthread_mutex_lock(&verrou);
		restantes--;
		pthread_mutex_unlock(&verrou);
		free(t);
	}
}

static void pret(int fd, void *inutile)
{
	(void)inutile;
	uint64_t n;
	while (read(fd, &n, sizeof(n)) < 0 && errno == EINTR) {
	}
	vider();
}

void zc_travail_init(void)
{
	if (fil_pret)
		return;
	evfd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	if (evfd < 0)
		return;
	/* le fil ne reçoit aucun signal : ils restent au fil de la boucle */
	sigset_t tous, avant;
	sigfillset(&tous);
	pthread_sigmask(SIG_SETMASK, &tous, &avant);
	pthread_attr_t attr;
	pthread_attr_init(&attr);
	pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
	pthread_t t;
	fil_pret = pthread_create(&t, &attr, fil, NULL) == 0;
	pthread_attr_destroy(&attr);
	pthread_sigmask(SIG_SETMASK, &avant, NULL);
	if (!fil_pret) {
		close(evfd);
		evfd = -1;
		fprintf(stderr, "zc_travail : pas de fil, le travail se fera sur place\n");
		return;
	}
	zmc_watch_fd(evfd, pret, NULL);
}

int zc_travail(void (*faire)(void *arg), void (*fini)(void *arg), void *arg)
{
	struct tache *t = calloc(1, sizeof(*t));
	if (!t || !faire) {
		/* plus de mémoire, ou rien à faire : sur place, sans fil */
		free(t);
		if (faire)
			faire(arg);
		if (fini)
			fini(arg);
		return 0;
	}
	t->faire = faire;
	t->fini = fini;
	t->arg = arg;
	pthread_mutex_lock(&verrou);
	dernier_numero = dernier_numero == INT32_MAX ? 1 : dernier_numero + 1;
	t->numero = dernier_numero;
	restantes++;
	if (fil_pret) {
		ajouter(&attente, t);
		pthread_cond_signal(&reveil_fil);
		pthread_mutex_unlock(&verrou);
		return t->numero;
	}
	pthread_mutex_unlock(&verrou);
	int numero = t->numero;
	faire(arg);                     /* sans fil : sur place */
	pthread_mutex_lock(&verrou);
	ajouter(&finies, t);
	pthread_mutex_unlock(&verrou);
	vider();
	return numero;
}

bool zc_travail_annuler(int tache, void (*abandon)(void *arg))
{
	if (tache <= 0)
		return false;
	pthread_mutex_lock(&verrou);
	for (struct tache **p = &attente.tete; *p; p = &(*p)->suivante) {
		struct tache *t = *p;
		if (t->numero != tache)
			continue;
		*p = t->suivante;
		if (attente.queue == &t->suivante)
			attente.queue = p;
		restantes--;
		pthread_mutex_unlock(&verrou);
		if (abandon)
			abandon(t->arg);
		free(t);
		return true;
	}
	pthread_mutex_unlock(&verrou);
	return false;                   /* en cours, finie ou inconnue */
}

int zc_travail_en_attente(void)
{
	pthread_mutex_lock(&verrou);
	int n = restantes;
	pthread_mutex_unlock(&verrou);
	return n;
}

/* (zc-travail.h, version 1.1) vrai si le fil tourne (sinon
 * zc_travail fait tout sur place, sur le fil qui l'appelle). */
bool zc_travail_actif(void)
{
	pthread_mutex_lock(&verrou);
	bool r = fil_pret;
	pthread_mutex_unlock(&verrou);
	return r;
}

/* (zc-travail.h, version 1.1) attendre au plus `ms` que des
 * tâches finissent, puis appeler leurs `fini` ici. Pour les essais, et pour
 * un programme qui n'a pas la boucle du cœur. Rend le nombre de tâches
 * restantes. */
int zc_travail_attendre(int ms)
{
	if (evfd >= 0) {
		struct pollfd p = { .fd = evfd, .events = POLLIN };
		if (poll(&p, 1, ms) > 0)
			pret(evfd, NULL);
	}
	return zc_travail_en_attente();
}
