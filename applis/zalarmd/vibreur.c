// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, le vibreur pendant une sonnerie (revue du shell 16, Z7) : quand
 * l'alarme le demande (champ vib), et en secours quand le son manque (Z1).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Le moteur est celui de la MAX77705, exposé par le noyau en périphérique
 * d'entrée à retour de force (« max77693-haptic », chargé par zvib-b1lte) :
 * un effet FF_RUMBLE téléchargé puis joué par écriture d'un événement EV_FF,
 * comme le fait la vibration de la sonnerie de ztMETRO. Aucun registre n'est
 * touché ici : c'est le pilote du noyau qui commande le moteur, avec ses
 * propres bornes. Pas de vibreur chargé (zvib-b1lte en simulation, par
 * défaut) : rien ne vibre, et le journal le dit une fois.
 *
 * Un enfant à part tient le motif (800 ms de vibration, 600 ms de pause) ;
 * il meurt avec le service (PR_SET_PDEATHSIG) ou sur za_vib_arrete.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/input.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "sortie.h"

#define NOM_VIBREUR	"max77693-haptic"
#define VIB_MS		800
#define PAUSE_MS	600

static pid_t vib_pid;
static bool absent_dit;

static void dort_ms(int ms)
{
	struct timespec t = { .tv_sec = ms / 1000, .tv_nsec = (long)(ms % 1000) * 1000000 };

	while (nanosleep(&t, &t) < 0 && errno == EINTR)
		;
}

/* le périphérique d'entrée du vibreur, ouvert en écriture ; -1 s'il n'y en a pas */
static int ouvre_vibreur(void)
{
	char chemin[64], nom[64];

	for (int i = 0; i < 32; i++) {
		int fd;

		snprintf(chemin, sizeof(chemin), "/dev/input/event%d", i);
		fd = open(chemin, O_RDWR | O_CLOEXEC);
		if (fd < 0)
			continue;
		nom[0] = 0;
		if (ioctl(fd, EVIOCGNAME(sizeof(nom)), nom) >= 0 && !strncmp(nom, NOM_VIBREUR, strlen(NOM_VIBREUR)))
			return fd;
		close(fd);
	}
	return -1;
}

/* l'enfant : le motif, jusqu'à ce qu'on le tue */
static void motif(int fd)
{
	struct ff_effect effet = { .type = FF_RUMBLE, .id = -1 };
	struct input_event ev = { .type = EV_FF };

	effet.u.rumble.strong_magnitude = 0xc000;
	effet.replay.length = VIB_MS;
	if (ioctl(fd, EVIOCSFF, &effet) < 0)
		_exit(2);
	ev.code = (unsigned short)effet.id;
	for (;;) {
		ev.value = 1;
		if (write(fd, &ev, sizeof(ev)) != sizeof(ev))
			_exit(3);
		dort_ms(VIB_MS + PAUSE_MS);
	}
}

/* Lance le motif. Faux s'il n'y a pas de vibreur (dit une fois au journal). */
bool za_vib_demarre(void)
{
	const char *banc = NULL;
	int fd = -1;
	pid_t pid;

	if (vib_pid > 0)
		return true;
#ifdef ZA_BANC
	banc = getenv("ZALARMD_BANC_VIBLOG");	/* le banc : une ligne « vibre » au lieu du moteur */
#endif
	if (!banc) {
		fd = ouvre_vibreur();
		if (fd < 0) {
			if (!absent_dit)
				za_dit("vibreur : aucun périphérique « %s » (zvib-b1lte pas chargé ?)", NOM_VIBREUR);
			absent_dit = true;
			return false;
		}
	}
	pid = fork();
	if (pid < 0) {
		if (fd >= 0)
			close(fd);
		za_dit("vibreur : fork : %s", strerror(errno));
		return false;
	}
	if (pid == 0) {
		sigset_t vide;

		prctl(PR_SET_PDEATHSIG, SIGTERM);
		if (getppid() == 1)
			_exit(0);
		/* ni le socket d'écoute, ni les clients, ni les minuteries : seulement le
		 * vibreur, en 3 (sans cela, l'enfant garde le socket après la mort du
		 * service, et le service relancé croit qu'un autre le tient) */
		if (fd >= 0 && fd != 3) {
			if (dup2(fd, 3) < 0)
				_exit(1);
			fd = 3;
		}
		close_range(fd >= 0 ? 4 : 3, ~0U, 0);
		sigemptyset(&vide);
		sigprocmask(SIG_SETMASK, &vide, NULL);
		if (banc) {
			FILE *f = fopen(banc, "a");

			if (f) {
				fputs("vibre\n", f);
				fclose(f);
			}
			for (;;)
				pause();
		}
		motif(fd);
	}
	if (fd >= 0)
		close(fd);
	vib_pid = pid;
	absent_dit = false;
	za_dit("vibreur : en marche");
	return true;
}

void za_vib_arrete(void)
{
	if (vib_pid <= 0)
		return;
	kill(vib_pid, SIGTERM);
	waitpid(vib_pid, NULL, 0);
	vib_pid = 0;
}

bool za_vib_marche(void)
{
	return vib_pid > 0;
}

/* SIGCHLD : l'enfant du vibreur est-il mort de lui-même ? */
void za_vib_enfant(pid_t p)
{
	if (p > 0 && p == vib_pid)
		vib_pid = 0;
}
