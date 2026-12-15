// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd : alarmes et minuteurs de ztOS. Seul à décider de sonner ;
 * l'Horloge n'est qu'un réglage. Fermée ou tuée, l'alarme sonne.
 *
 * Une boucle poll, aucun fil, aucune minuterie périodique : entre deux
 * échéances le processus dort. Sans alarme active, sans minuteur en marche
 * et sans client, il sort (systemd le relance par son socket).
 *
 *   zalarmd            service (socket de systemd, ou le sien)
 *   zalarmd --reste    ne sort jamais au repos
 *   zalarmd --version
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 * Protocole : voir LISEZ-MOI.md. Codes de sortie : 0, 1 (faute), 3 (base
 * d'un schéma plus récent : systemd ne relance pas).
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "interne.h"
#include "sortie.h"
#include "langue.h"

/* ---- lancement -------------------------------------------------------------------- */

/* le socket donné par systemd (LISTEN_FDS), ou -1 */
int socket_de_systemd(void)
{
	const char *pid = getenv("LISTEN_PID"), *n = getenv("LISTEN_FDS");

	if (!pid || !n || atol(pid) != (long)getpid() || atoi(n) < 1)
		return -1;
	fcntl(3, F_SETFD, FD_CLOEXEC);
	fcntl(3, F_SETFL, fcntl(3, F_GETFL) | O_NONBLOCK);
	return 3;
}

int socket_a_nous(void)
{
	struct sockaddr_un adr = { .sun_family = AF_UNIX };
	const char *runtime = getenv("XDG_RUNTIME_DIR");
	int fd;

	if (!runtime || runtime[0] != '/'
	    || snprintf(adr.sun_path, sizeof(adr.sun_path), "%s/zalarmd.sock", runtime)
	    >= (int)sizeof(adr.sun_path)) {
		za_dit("XDG_RUNTIME_DIR absent ou trop long");
		return -1;
	}
	fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (fd < 0)
		return -1;
	/* un autre zalarmd répond déjà : on ne lui prend pas son socket */
	if (connect(fd, (struct sockaddr *)&adr, sizeof(adr)) == 0) {
		za_dit("un autre zalarmd tient déjà %s", adr.sun_path);
		close(fd);
		return -1;
	}
	close(fd);
	unlink(adr.sun_path);
	fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
	if (fd < 0 || bind(fd, (struct sockaddr *)&adr, sizeof(adr)) < 0 || listen(fd, 8) < 0) {
		za_dit("socket %s : %s", adr.sun_path, strerror(errno));
		if (fd >= 0)
			close(fd);
		return -1;
	}
	chmod(adr.sun_path, 0600);
	return fd;
}

bool au_repos(void)
{
	for (int i = 0; i < MAX_CLIENTS; i++)
		if (clients[i].fd)
			return false;
	for (int i = 0; i < n_alarmes; i++)
		if (alarmes[i].active)
			return false;
	for (int i = 0; i < n_minuteurs; i++)
		if (minuteurs[i].etat == ZA_EN_MARCHE || minuteurs[i].etat == ZA_SONNE)
			return false;
	return true;
}

/* le fuseau du système a-t-il été remplacé ? (vide le descripteur inotify) */
bool fuseau_change(int fd)
{
	char tampon[4096] __attribute__((aligned(__alignof__(struct inotify_event))));
	bool oui = false;
	ssize_t n;

	while ((n = read(fd, tampon, sizeof(tampon))) > 0)
		for (char *p = tampon; p < tampon + n;) {
			struct inotify_event *e = (struct inotify_event *)p;

			if (e->len && (!strcmp(e->name, "localtime") || !strcmp(e->name, "fuseau")))
				oui = true;
			p += sizeof(*e) + e->len;
		}
	return oui;
}

int main(int argc, char **argv)
{
	bool reste = false, fin = false, par_systemd;
	struct pollfd pfd[5 + MAX_CLIENTS];
	int ecoute, fd_sig, r;
	sigset_t masque;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--version")) {
			printf("zalarmd, protocole %d, schéma %d\n", ZA_PROTOCOLE, ZA_SCHEMA);
			return 0;
		} else if (!strcmp(argv[i], "--reste")) {
			reste = true;
		} else {
			fprintf(stderr, "usage : zalarmd [--reste] [--version]\n");
			return 2;
		}
	}
	umask(077);
	setvbuf(stderr, NULL, _IOLBF, 0);
	signal(SIGPIPE, SIG_IGN);
	sigemptyset(&masque);
	sigaddset(&masque, SIGCHLD);
	sigaddset(&masque, SIGTERM);
	sigaddset(&masque, SIGINT);
#ifdef ZA_BANC
	sigaddset(&masque, SIGUSR1);
#endif
	sigprocmask(SIG_BLOCK, &masque, NULL);
	fd_sig = signalfd(-1, &masque, SFD_NONBLOCK | SFD_CLOEXEC);

	za_banc_relit();
	za_fuseau_relit();
#ifdef ZA_BANC
	if (getenv("ZALARMD_BANC_SON_MS"))
		phase_ms = atoll(getenv("ZALARMD_BANC_SON_MS"));
	if (getenv("ZALARMD_BANC_MINUTE_MS"))
		minute_ms = atoll(getenv("ZALARMD_BANC_MINUTE_MS"));
#endif
	ecoute = socket_de_systemd();
	par_systemd = ecoute >= 0;
	if (!par_systemd)
		ecoute = socket_a_nous();
	if (ecoute < 0 || fd_sig < 0)
		return 1;
	r = za_base_charge(alarmes, ZA_MAX_ALARMES, &n_alarmes, minuteurs, ZA_MAX_MINUTEURS, &n_minuteurs);
	if (r < 0) {
		char mise[700];

		r = za_base_ouvre();	/* redit le motif : faute, ou schéma trop récent */
		za_base_ferme();
		if (r == -2)
			return 3;	/* plus récente : jamais touchée, systemd ne relance pas */
		/*
		 * Base abîmée ou illisible (revue du shell 16, Z3) : mise de côté,
		 * JAMAIS supprimée (décision de x13alx : ne jamais supprimer ses
		 * données), dit à l'écran, et le service repart d'une base neuve
		 * plutôt que de ne plus rien sonner.
		 */
		if (za_base_met_de_cote(mise, sizeof(mise)) == 0) {
			char texte[800];

			za_remplit(texte, sizeof(texte), za_mot(ZM_BASE_T), mise);
			za_notifie(za_mot(ZM_APPLI), za_mot(ZM_BASE), texte);
			za_dit("base illisible, mise de côté : %s ; reprise sur une base neuve", mise);
			r = za_base_charge(alarmes, ZA_MAX_ALARMES, &n_alarmes, minuteurs, ZA_MAX_MINUTEURS,
					   &n_minuteurs);
		}
		if (r < 0) {
			za_notifie(za_mot(ZM_APPLI), za_mot(ZM_BASE), za_mot(ZM_BASE_KO));
			za_dit("base : rien ne s'ouvre, le service s'arrête (aucune alarme ne sonnera)");
			return 1;
		}
	}
	fd_mur = za_minuterie_ouvre(true, &reveil_mur);
	fd_boot = za_minuterie_ouvre(false, &reveil_boot);
	if (fd_mur < 0 || fd_boot < 0) {
		za_dit("minuteries du noyau refusées : %s", strerror(errno));
		return 1;
	}
	reveil_suit();	/* dit dans le journal, dès le lancement, si le réveil depuis la veille marche */
	fd_ino = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (fd_ino < 0 || inotify_add_watch(fd_ino, za_dossier_fuseau(),
					    IN_CREATE | IN_MOVED_TO | IN_CLOSE_WRITE | IN_DELETE) < 0)
		za_dit("fuseau non surveillé (%s) : %s", za_dossier_fuseau(), strerror(errno));
	za_dit("lancé : %d alarme(s), %d minuteur(s), base %s", n_alarmes, n_minuteurs, za_base_chemin());
	reprise();
	recalcule();

	while (!fin) {
		int n = 0, premier_client;

		za_base_ferme();	/* aucune base ouverte au repos */
		if (par_systemd && !reste && au_repos())
			break;
		pfd[n++] = (struct pollfd){ .fd = ecoute, .events = POLLIN };
		pfd[n++] = (struct pollfd){ .fd = fd_mur, .events = POLLIN };
		pfd[n++] = (struct pollfd){ .fd = fd_boot, .events = POLLIN };
		pfd[n++] = (struct pollfd){ .fd = fd_ino, .events = POLLIN };
		pfd[n++] = (struct pollfd){ .fd = fd_sig, .events = POLLIN };
		premier_client = n;
		for (int i = 0; i < MAX_CLIENTS; i++)
			if (clients[i].fd)
				pfd[n++] = (struct pollfd){ .fd = clients[i].fd, .events = POLLIN };
		if (poll(pfd, (nfds_t)n, -1) < 0) {
			if (errno == EINTR)
				continue;
			za_dit("poll : %s", strerror(errno));
			return 1;
		}
		if (pfd[1].revents) {
			unsigned long long tours;

			/* ECANCELED : l'heure du système a été réglée */
			if (read(fd_mur, &tours, sizeof(tours)) < 0 && errno == ECANCELED)
				saut_d_heure();
		}
		if (pfd[2].revents) {
			unsigned long long tours;

			(void)!read(fd_boot, &tours, sizeof(tours));
		}
		if (pfd[3].revents && fuseau_change(fd_ino)) {
			za_dit("le fuseau a changé : recalcul");
			za_fuseau_relit();
			change |= CH_ALARMES;
			annoncee = -1;
		}
		if (pfd[4].revents) {
			struct signalfd_siginfo si;

			while (read(fd_sig, &si, sizeof(si)) == sizeof(si)) {
				if (si.ssi_signo == SIGCHLD) {
					if (za_son_enfant()) {
						change |= CH_SONNERIE;
						son_mort();	/* relance, puis « sans son » et vibreur (Z1) */
					}
				} else if (si.ssi_signo == SIGUSR1) {
					za_banc_relit();
					saut_d_heure();
				} else {
					fin = true;
				}
			}
		}
		/* les échéances et les sauts d'abord : un client lit un état à jour */
		recalcule();
		for (int k = premier_client; k < n; k++) {
			if (!pfd[k].revents)
				continue;
			for (int i = 0; i < MAX_CLIENTS; i++)
				if (clients[i].fd == pfd[k].fd) {
					lit_client(&clients[i]);
					break;
				}
		}
		if (pfd[0].revents)
			accepte(ecoute);
		recalcule();
	}
	/* la sonnerie en cours reste écrite en base : relancé dans les 10 min, le service la reprend */
	za_son_arrete();
	za_tuile(ZA_PROPRIO_DEFAUT, "");	/* service arrêté : plus rien n'est promis */
	za_publie("zalarmd-prochaine", "");
	za_base_ferme();
	za_dit(fin ? "arrêté" : "au repos : sortie");
	return 0;
}
