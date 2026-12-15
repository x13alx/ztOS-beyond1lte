// SPDX-License-Identifier: GPL-2.0
/*
 * zcodec-ecran : l'écran, pour l'alimentation du codec du Galaxy S10
 * (beyond1lte) sous ztOS. Écrit pour ztOS beyond1lte par x13alx, avec Claude
 * (Anthropic), 2026-12-12, branche 06-son (décision de x13alx du 2026-12-12 :
 * LDO18M allumé écran allumé, et pendant une capture ; étude :
 * docs/etudes/etude-son-jack.md, section 4). Sur le modèle de zveille
 * (06-veille, kernel/beyond1lte/veille/zveille.c, shell 22), qui suit le même
 * fichier ; rien n'en est copié.
 *
 * Il suit l'écran tel que zenergie-b1lte le publie (/run/zenergie-b1lte,
 * « screen=on|off », posé par mv : un IN_MOVED_TO sur /run le signale) et
 * écrit « on » ou « off » dans le paramètre codec_screen du pilote du son,
 * SEULEMENT quand l'écran change (zenergie republie à chaque animation).
 * Le pilote décide seul de LDO18M (un seul propriétaire) ; ce démon ne parle
 * jamais au matériel. Aucune boucle de sondage : poll() sur inotify et les
 * signaux.
 *
 * Au départ, l'écran est lu une fois dans /run/zenergie-b1lte, sinon dans le
 * fichier « enabled » du connecteur DSI de /sys/class/drm ; inconnu : allumé
 * (le codec allumé de trop vaut mieux qu'un jack jamais vu).
 *
 *   zcodec-ecran-b1lte [--simulation] [--racine DIR] [--param CHEMIN]
 *     --simulation   journalise ce qu'il écrirait, n'écrit rien
 *     --racine DIR   préfixe de /run et /sys (essais : scripts/test-zcodec-ecran-b1lte.sh)
 *     --param        le paramètre (défaut
 *                    /sys/module/snd_zrn_abox_b1lte/parameters/codec_screen)
 * Journal sur la sortie d'erreur (journald), en ASCII.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/signalfd.h>
#include <unistd.h>

static const char *racine = "";
static const char *param = "/sys/module/snd_zrn_abox_b1lte/parameters/codec_screen";
static int simulation;

static void journal(const char *f, ...)
{
	va_list a;

	fputs("zcodec-ecran: ", stderr);
	va_start(a, f);
	vfprintf(stderr, f, a);
	va_end(a);
	fputc('\n', stderr);
}

static const char *chemin(const char *p)
{
	static char b[4][512];
	static int i;

	i = (i + 1) % 4;
	snprintf(b[i], sizeof(b[i]), "%s%s", racine, p);
	return b[i];
}

static int lire(const char *p, char *b, size_t n)
{
	int fd = open(p, O_RDONLY | O_CLOEXEC);
	ssize_t l;

	if (fd < 0)
		return -1;
	l = read(fd, b, n - 1);
	close(fd);
	if (l < 0)
		return -1;
	b[l] = 0;
	return 0;
}

/* 1 allumé, 0 éteint, -1 inconnu : /run/zenergie-b1lte, clé screen= */
static int ecran_publie(void)
{
	char b[512];

	if (lire(chemin("/run/zenergie-b1lte"), b, sizeof(b)) < 0)
		return -1;
	for (char *p = b; p && *p; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL) {
		if (!strncmp(p, "screen=", 7)) {
			if (!strncmp(p + 7, "on", 2) && (p[9] == '\n' || !p[9]))
				return 1;
			if (!strncmp(p + 7, "off", 3) && (p[10] == '\n' || !p[10]))
				return 0;
			return -1;
		}
	}
	return -1;
}

static int ecran_au_depart(void)
{
	glob_t g;
	int allume = 1;

	if (!glob(chemin("/sys/class/drm/card*-DSI-*/enabled"), 0, NULL, &g)) {
		char b[32];

		if (g.gl_pathc && !lire(g.gl_pathv[0], b, sizeof(b)))
			allume = !strncmp(b, "enabled", 7);
		globfree(&g);
	}
	return allume;
}

static int ecrit = -1;	/* dernier état écrit avec succès ; -1 aucun */

static void appliquer(int allume, const char *pourquoi)
{
	const char *v = allume ? "on" : "off";
	int fd;

	if (allume == ecrit)
		return;
	if (simulation) {
		journal("ecran %s (%s) : ecrirait %s dans %s", v, pourquoi, v, param);
		ecrit = allume;
		return;
	}
	fd = open(chemin(param), O_WRONLY | O_TRUNC | O_CLOEXEC);
	if (fd < 0 || write(fd, v, strlen(v)) != (ssize_t)strlen(v)) {
		/* pilote absent, ou jack_mode=0 (EOPNOTSUPP) : réessayé au prochain changement */
		journal("ecran %s (%s) : %s non ecrit : %s", v, pourquoi, param, strerror(errno));
		if (fd >= 0)
			close(fd);
		return;
	}
	close(fd);
	ecrit = allume;
	journal("ecran %s (%s) : %s <- %s", v, pourquoi, param, v);
}

int main(int argc, char **argv)
{
	struct pollfd pf[2];
	sigset_t m;
	int i, e, fin = 0;

	for (i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--simulation"))
			simulation = 1;
		else if (!strcmp(argv[i], "--racine") && i + 1 < argc)
			racine = argv[++i];
		else if (!strcmp(argv[i], "--param") && i + 1 < argc)
			param = argv[++i];
		else {
			fprintf(stderr, "usage : %s [--simulation] [--racine DIR] [--param CHEMIN]\n", argv[0]);
			return 2;
		}
	}
	sigemptyset(&m);
	sigaddset(&m, SIGTERM);
	sigaddset(&m, SIGINT);
	sigprocmask(SIG_BLOCK, &m, NULL);
	pf[0].fd = signalfd(-1, &m, SFD_CLOEXEC);
	pf[1].fd = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
	if (pf[0].fd < 0 || pf[1].fd < 0 ||
	    inotify_add_watch(pf[1].fd, chemin("/run"), IN_MOVED_TO | IN_CLOSE_WRITE | IN_ONLYDIR) < 0) {
		journal("depart impossible : %s", strerror(errno));
		return 1;
	}
	pf[0].events = pf[1].events = POLLIN;
	journal("en marche%s ; suit %s, ecrit %s", simulation ? " (simulation)" : "",
		chemin("/run/zenergie-b1lte"), param);
	e = ecran_publie();
	if (e >= 0)
		appliquer(e, "zenergie-b1lte");
	else
		appliquer(ecran_au_depart(), "depart, DSI");

	while (!fin) {
		if (poll(pf, 2, -1) < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		if (pf[0].revents)
			fin = 1;
		if (pf[1].revents) {
			char b[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
			ssize_t l;
			int vu = 0;

			while ((l = read(pf[1].fd, b, sizeof(b))) > 0) {
				for (char *p = b; p < b + l;) {
					struct inotify_event *ev = (struct inotify_event *)p;

					if (ev->len && !strcmp(ev->name, "zenergie-b1lte"))
						vu = 1;
					p += sizeof(*ev) + ev->len;
				}
			}
			if (vu && (e = ecran_publie()) >= 0)
				appliquer(e, "zenergie-b1lte");
		}
	}
	journal("arret");
	return 0;
}
