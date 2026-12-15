// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : le fil de travail. La purge de la corbeille, le balayage
 * des dossiers et la lecture des en-têtes se font ici, avec une connexion à
 * la base qui n'est qu'à ce fil : la boucle de l'écran n'attend jamais un
 * disque. La surveillance des dossiers (inotify) relance un balayage quand
 * un fichier arrive ou part pendant que l'appli est ouverte.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/inotify.h>
#include "ecran.h"

#define LOT		256	/* médias lus entre deux nouvelles données à l'écran */
#define ATTENTE_MS	700	/* après le dernier changement vu dans un dossier */
#define MAX_SURVEILLES	500

static struct gal gt;
static bool gt_ouvert;
static pthread_mutex_t verrou = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t reveil = PTHREAD_COND_INITIALIZER, repos = PTHREAD_COND_INITIALIZER;
static pthread_t fil;
static bool lance, fin, demande, actif, purge_faite;
static volatile bool arret;
static int tube[2] = { -1, -1 };
static int ino = -1;
static void (*rappel)(bool change, bool fini);

static void dire(char quoi) {
	if (tube[1] >= 0 && write(tube[1], &quoi, 1) != 1) {
		/* tube plein : la boucle a déjà de quoi se réveiller */
	}
}

static void une_passe(void) {
	struct gal_bilan b = {0};
	if (gt.lecture_seule) {
		return;
	}
	if (!purge_faite) {	/* les 30 jours : une fois par ouverture (étude, question 14) */
		purge_faite = true;
		if (gal_corbeille_purger(&gt, (int64_t)time(NULL)) > 0) {
			dire('c');
		}
	} else if (gal_corbeille_accorder(&gt) > 0) {	/* Fichiers a pu restaurer ou supprimer */
		dire('c');
	}
	if (gal_balayer(&gt, &b, &arret) < 0) {
		return;
	}
	if (b.nouveaux || b.modifies || b.deplaces || b.disparus || b.jetes) {
		dire('c');
	}
	while (!arret && gal_extraire(&gt, LOT, &arret) > 0) {
		dire('c');
	}
}

static void *travail(void *rien) {
	(void)rien;
	pthread_mutex_lock(&verrou);
	for (;;) {
		while (!fin && !demande) {
			actif = false;
			pthread_cond_broadcast(&repos);
			pthread_cond_wait(&reveil, &verrou);
		}
		if (fin) {
			break;
		}
		demande = false;
		actif = true;
		pthread_mutex_unlock(&verrou);
		une_passe();
		dire('f');
		pthread_mutex_lock(&verrou);
	}
	actif = false;
	pthread_cond_broadcast(&repos);
	pthread_mutex_unlock(&verrou);
	return NULL;
}

static void nouvelles(int fd, void *rien) {
	char tampon[64];
	bool change = false, fini = false;
	ssize_t n;
	(void)rien;
	while ((n = read(fd, tampon, sizeof(tampon))) > 0) {
		for (ssize_t i = 0; i < n; i++) {
			change |= tampon[i] == 'c';
			fini |= tampon[i] == 'f';
		}
	}
	if (rappel && (change || fini)) {
		rappel(change, fini);
	}
}

int travail_init(const struct gal_lieux *l, void (*r)(bool change, bool fini)) {
	if (lance) {
		return 0;
	}
	if (gal_ouvrir(&gt, l) < 0) {
		return -1;
	}
	gt_ouvert = true;
	rappel = r;
	if (pipe2(tube, O_NONBLOCK | O_CLOEXEC) == 0) {
		zmc_watch_fd(tube[0], nouvelles, NULL);
	}
	fin = arret = false;
	if (pthread_create(&fil, NULL, travail, NULL) != 0) {
		return -1;
	}
	lance = true;
	return 0;
}

void travail_fin(void) {
	if (lance) {
		pthread_mutex_lock(&verrou);
		fin = true;
		arret = true;	/* un balayage en cours s'annule, rien n'est écrit à moitié */
		pthread_cond_signal(&reveil);
		pthread_mutex_unlock(&verrou);
		pthread_join(fil, NULL);
		lance = false;
	}
	if (ino >= 0) {
		zmc_every(0, NULL);
		zmc_watch_fd(ino, NULL, NULL);
		close(ino);
		ino = -1;
	}
	if (tube[0] >= 0) {
		zmc_watch_fd(tube[0], NULL, NULL);
		close(tube[0]);
		close(tube[1]);
		tube[0] = tube[1] = -1;
	}
	if (gt_ouvert) {
		gal_fermer(&gt);
		gt_ouvert = false;
	}
}

void travail_balayer(void) {
	pthread_mutex_lock(&verrou);
	if (lance) {
		demande = true;
		pthread_cond_signal(&reveil);
	}
	pthread_mutex_unlock(&verrou);
}

void travail_attendre(void) {
	pthread_mutex_lock(&verrou);
	while (lance && (demande || actif)) {
		pthread_cond_wait(&repos, &verrou);
	}
	pthread_mutex_unlock(&verrou);
}

/* ---- la surveillance des dossiers ---- */

static void echeance(void) {
	zmc_every(0, NULL);
	travail_balayer();
}

static void evenements(int fd, void *rien) {
	char tampon[4096];
	bool vu = false;
	(void)rien;
	while (read(fd, tampon, sizeof(tampon)) > 0) {
		vu = true;
	}
	if (vu) {
		/* une rafale (une copie de cent photos) ne donne qu'un balayage, après elle */
		zmc_every(ATTENTE_MS, echeance);
	}
}

static void surveiller(const char *maison, const char *relatif, int n) {
	char chemin[4400];
	int r = snprintf(chemin, sizeof(chemin), "%s/%.*s", maison, n, relatif);
	if (r > 0 && (size_t)r < sizeof(chemin)) {
		/* (un dossier déjà surveillé garde le même numéro : rien n'est doublé) */
		inotify_add_watch(ino, chemin, IN_CREATE | IN_DELETE | IN_MOVED_FROM | IN_MOVED_TO |
			IN_CLOSE_WRITE | IN_ONLYDIR);
	}
}

void travail_surveiller(struct gal *g) {
	static const char *const racines[] = { "Pictures", "Videos", "Downloads", "DCIM" };
	sqlite3_stmt *st;
	if (ino < 0) {
		ino = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
		if (ino < 0) {
			return;
		}
		zmc_watch_fd(ino, evenements, NULL);
	}
	for (size_t i = 0; i < sizeof(racines) / sizeof(racines[0]); i++) {
		surveiller(g->l.maison, racines[i], (int)strlen(racines[i]));
	}
	/* la corbeille commune : un fichier restauré ou supprimé depuis Fichiers */
	surveiller(g->l.corbeille, "files", 5);
	if (sqlite3_prepare_v2(g->db, "SELECT chemin FROM dossier LIMIT ?", -1, &st, NULL) != SQLITE_OK) {
		return;
	}
	sqlite3_bind_int(st, 1, MAX_SURVEILLES);
	while (sqlite3_step(st) == SQLITE_ROW) {
		surveiller(g->l.maison, (const char *)sqlite3_column_blob(st, 0), sqlite3_column_bytes(st, 0));
	}
	sqlite3_finalize(st);
}
