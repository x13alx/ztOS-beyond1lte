// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zalarmd, ce qui sort du service : journal, tube de ztMETRO, tuile vivante,
 * son. zalarmd ne dessine rien : il demande au shell (etude-06-horloge.md
 * 3.1, 3.6, 3.7).
 *
 * Son : le fichier est joué en boucle par pw-play, au volume de la sonnerie
 * (décision de x13alx : volume d'emblée, pas de montée). Le principe est celui
 * de sound_play (phone/ztphone.c de ztMETRO) : un enfant qui relance le
 * lecteur ; le code est le nôtre.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "zalarmd.h"
#include "sortie.h"

/* où sont les sons, dans l'ordre (les trois derniers : ceux de la sonnerie,
 * core/zrnvibe.h de ztMETRO) ; le premier attend les sons d'alarme de ztOS */
static const char *const dossiers_sons[] = {
	"/usr/local/share/sounds/ztos/alarm",
	"/usr/local/share/sounds/ztos/phone",
	"/usr/local/share/sounds/ztos/ring",
	"/var/local/share/sounds/ztos/phone",
};
static const char *const sons_defaut[] = { "ztos-alarme.wav", "omonullos-ring.wav" };

static pid_t son_pid;
static char tuile_ecrite[700];
static bool tuile_connue;

void za_dit(const char *fmt, ...)
{
	va_list ap;

	fputs("zalarmd: ", stderr);
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	fputc('\n', stderr);
}

static const char *runtime(void)
{
	const char *r = getenv("XDG_RUNTIME_DIR");

	return r && r[0] == '/' ? r : "/tmp";
}

/* Une ligne sur $XDG_RUNTIME_DIR/ztmetro.ctl. Sans shell, rien ne se passe. */
void za_ctl(const char *fmt, ...)
{
	char chemin[512], ligne[600];
	va_list ap;
	int fd, n;

	va_start(ap, fmt);
	n = vsnprintf(ligne, sizeof(ligne) - 1, fmt, ap);
	va_end(ap);
	if (n < 0)
		return;
	if (n > (int)sizeof(ligne) - 2)
		n = sizeof(ligne) - 2;
	for (int i = 0; i < n; i++)
		if (ligne[i] == '\n' || ligne[i] == '\r')
			ligne[i] = ' ';
	ligne[n++] = '\n';
	snprintf(chemin, sizeof(chemin), "%s/ztmetro.ctl", runtime());
	fd = open(chemin, O_WRONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) {
		za_dit("tube de ztMETRO absent (%s) : %.*s", strerror(errno), n - 1, ligne);
		return;
	}
	if (write(fd, ligne, (size_t)n) != n)
		za_dit("tube de ztMETRO : écriture refusée (%s)", strerror(errno));
	close(fd);
}

/* une notification du centre de notifications : « notify APPLI|TITRE|TEXTE » */
void za_notifie(const char *appli, const char *titre, const char *texte)
{
	char t[160], x[320];
	size_t i;

	snprintf(t, sizeof(t), "%s", titre);
	snprintf(x, sizeof(x), "%s", texte);
	for (i = 0; t[i]; i++)
		if (t[i] == '|')
			t[i] = ' ';
	for (i = 0; x[i]; i++)
		if (x[i] == '|')
			x[i] = ' ';
	za_ctl("notify %s|%s|%s", appli, t, x);
}

/*
 * La tuile vivante : $XDG_RUNTIME_DIR/ztos-live/CLE, écrite par CLE.new puis
 * rename (TILE-SIGNALS.md). Contenu vide : le fichier est retiré. Rien n'est
 * réécrit si le contenu n'a pas changé.
 */
void za_tuile(const char *cle, const char *contenu)
{
	char dossier[512], chemin[600], neuf[610];
	FILE *f;

	if (tuile_connue && !strcmp(contenu, tuile_ecrite))
		return;
	snprintf(dossier, sizeof(dossier), "%s/ztos-live", runtime());
	snprintf(chemin, sizeof(chemin), "%s/%s", dossier, cle);
	if (!contenu[0]) {
		unlink(chemin);
	} else {
		mkdir(dossier, 0700);
		snprintf(neuf, sizeof(neuf), "%s.new", chemin);
		f = fopen(neuf, "w");
		if (!f) {
			za_dit("tuile : %s : %s", neuf, strerror(errno));
			return;
		}
		fputs(contenu, f);
		if (fclose(f) || rename(neuf, chemin)) {
			za_dit("tuile : %s : %s", chemin, strerror(errno));
			unlink(neuf);
			return;
		}
	}
	snprintf(tuile_ecrite, sizeof(tuile_ecrite), "%s", contenu);
	tuile_connue = true;
}

/* Un petit fichier d'état dans $XDG_RUNTIME_DIR, remplacé d'un coup (NOM.new
 * puis rename), seulement s'il change ; contenu vide : retiré. */
void za_publie(const char *nom, const char *contenu)
{
	static char ecrit[400];
	static bool connu;
	char chemin[512], neuf[520];
	FILE *f;

	if (connu && !strcmp(contenu, ecrit))
		return;
	snprintf(chemin, sizeof(chemin), "%s/%s", runtime(), nom);
	if (!contenu[0]) {
		unlink(chemin);
	} else {
		snprintf(neuf, sizeof(neuf), "%s.new", chemin);
		bool bon;

		f = fopen(neuf, "w");
		bon = f && fputs(contenu, f) >= 0;
		if (f && fclose(f))
			bon = false;
		if (!bon || rename(neuf, chemin)) {
			za_dit("%s : %s", chemin, strerror(errno));
			unlink(neuf);
			return;
		}
	}
	snprintf(ecrit, sizeof(ecrit), "%s", contenu);
	connu = true;
}

/* le volume de la sonnerie (ring_volume de ~/.config/ztmetro/config), 0 à 100 */
static int volume_sonnerie(void)
{
	char chemin[512], ligne[160];
	int volume = 70, v;
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/.config/ztmetro/config", getenv("HOME") ? getenv("HOME") : "");
	f = fopen(chemin, "r");
	while (f && fgets(ligne, sizeof(ligne), f))
		if (sscanf(ligne, "ring_volume = %d", &v) == 1)
			volume = v < 0 ? 0 : v > 100 ? 100 : v;
	if (f)
		fclose(f);
	/* une sonnerie réglée sur zéro ne doit pas rendre l'alarme muette */
	return volume ? volume : 50;
}

/* le fichier à jouer : chemin absolu, nom nu cherché dans les dossiers, ou le son par défaut */
static bool trouve_son(const char *son, char *out, size_t taille)
{
	const char *dossier_banc = NULL;

#ifdef ZA_BANC
	dossier_banc = getenv("ZALARMD_BANC_SONS");
#endif
	if (son[0] == '/') {
		snprintf(out, taille, "%s", son);
		return access(out, R_OK) == 0;
	}
	for (unsigned k = 0; k < (son[0] ? 1 : sizeof(sons_defaut) / sizeof(sons_defaut[0])); k++) {
		const char *nom = son[0] ? son : sons_defaut[k];

		if (dossier_banc) {
			snprintf(out, taille, "%s/%s", dossier_banc, nom);
			if (access(out, R_OK) == 0)
				return true;
			continue;
		}
		for (unsigned i = 0; i < sizeof(dossiers_sons) / sizeof(dossiers_sons[0]); i++) {
			snprintf(out, taille, "%s/%s", dossiers_sons[i], nom);
			if (access(out, R_OK) == 0)
				return true;
		}
	}
	/* un son choisi qui a disparu : le son par défaut plutôt que le silence */
	return son[0] ? trouve_son("", out, taille) : false;
}

static long long mono_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

/*
 * L'alarme toujours audible (revue du shell 16, Z8 ; contrat du shell 14) :
 * « zson-alarme debut » rend le haut-parleur audible le temps de l'alarme et
 * écrit la sortie où jouer ; « zson-alarme fin » remet l'état d'avant. Rend
 * son code (127 : l'outil n'est pas là, et l'on joue comme avant), la
 * première ligne écrite dans `sortie`. Trois secondes au plus.
 */
static bool cible_prise;

static int zson(const char *quoi, char *sortie, size_t n)
{
	const char *outil = "zson-alarme";
	int tube[2], etat = 0;
	size_t lu = 0;
	pid_t pid;

#ifdef ZA_BANC
	if (getenv("ZALARMD_BANC_ZSON"))
		outil = getenv("ZALARMD_BANC_ZSON");
#endif
	if (sortie && n)
		sortie[0] = 0;
	if (pipe2(tube, O_CLOEXEC) < 0)
		return -1;
	pid = fork();
	if (pid < 0) {
		close(tube[0]);
		close(tube[1]);
		return -1;
	}
	if (pid == 0) {
		sigset_t vide;

		dup2(tube[1], 1);
		close_range(3, ~0U, 0);
		sigemptyset(&vide);
		sigprocmask(SIG_SETMASK, &vide, NULL);
		execlp(outil, outil, quoi, (char *)NULL);
		_exit(127);
	}
	close(tube[1]);
	for (long long fin = mono_ms() + 3000; sortie && lu + 1 < n && mono_ms() < fin;) {
		struct pollfd p = { .fd = tube[0], .events = POLLIN };
		ssize_t r;

		if (poll(&p, 1, (int)(fin - mono_ms())) <= 0)
			break;
		r = read(tube[0], sortie + lu, n - 1 - lu);
		if (r <= 0)
			break;
		lu += (size_t)r;
	}
	close(tube[0]);
	if (sortie && n) {
		sortie[lu] = 0;
		sortie[strcspn(sortie, "\r\n")] = 0;
	}
	/* (bloqué au plus le temps de l'outil, qui ne fait que deux appels à wpctl) */
	if (waitpid(pid, &etat, 0) < 0)
		return -1;
	return WIFEXITED(etat) ? WEXITSTATUS(etat) : -1;
}

static void zson_fin(void)
{
	if (!cible_prise)
		return;
	cible_prise = false;
	if (zson("fin", NULL, 0) != 0)
		za_dit("son : zson-alarme fin a échoué (le haut-parleur garde le volume de l'alarme)");
}

/* Lance le son en boucle. Faux s'il n'y a rien à jouer (écran seul, décidé). */
bool za_son_demarre(const char *son)
{
	const char *joueur = "pw-play";
	char chemin[512], volume[16], cible[64];
	sigset_t vide;
	pid_t pid;

	if (son_pid > 0)
		return true;
#ifdef ZA_BANC
	if (getenv("ZALARMD_BANC_JOUEUR"))
		joueur = getenv("ZALARMD_BANC_JOUEUR");
#endif
	if (!trouve_son(son, chemin, sizeof(chemin))) {
		za_dit("sans son : aucun fichier pour « %s »", son);
		return false;
	}
	snprintf(volume, sizeof(volume), "%.2f", volume_sonnerie() / 100.0);
	{
		int r = zson("debut", cible, sizeof(cible));

		if (r == 0 && cible[0] && !strchr(cible, '/') && cible[0] != '-') {
			cible_prise = true;
		} else {
			if (r != 127)
				za_dit("son : zson-alarme debut a répondu %d : alarme sur la sortie du moment", r);
			cible[0] = 0;
		}
	}
	pid = fork();
	if (pid < 0) {
		za_dit("sans son : fork : %s", strerror(errno));
		zson_fin();
		return false;
	}
	if (pid == 0) {
		setpgid(0, 0);
		prctl(PR_SET_PDEATHSIG, SIGTERM);
		if (getppid() == 1)
			_exit(0);
		/* ni le socket, ni les minuteries, ni les clients ne passent à l'enfant */
		close_range(3, ~0U, 0);
		sigemptyset(&vide);
		sigprocmask(SIG_SETMASK, &vide, NULL);
		for (;;) {
			long long debut = mono_ms();
			pid_t lecteur = fork();
			int etat = 0;

			if (lecteur == 0) {
				prctl(PR_SET_PDEATHSIG, SIGTERM);
				if (getppid() == 1)
					_exit(0);
				if (cible[0])
					execlp(joueur, joueur, "--target", cible, "--volume", volume, chemin, (char *)NULL);
				else
					execlp(joueur, joueur, "--volume", volume, chemin, (char *)NULL);
				_exit(127);
			}
			if (lecteur < 0 || waitpid(lecteur, &etat, 0) < 0)
				_exit(1);
			if (!WIFEXITED(etat) || WEXITSTATUS(etat))
				_exit(2);
			if (mono_ms() - debut < 200)
				_exit(3);	/* un fichier vide ne fait pas une boucle folle */
		}
	}
	setpgid(pid, pid);
	son_pid = pid;
	za_dit("son : %s, volume %s%s%s", chemin, volume, cible[0] ? ", sortie " : "", cible);
	return true;
}

void za_son_arrete(void)
{
	if (son_pid <= 0)
		return;
	kill(-son_pid, SIGTERM);
	waitpid(son_pid, NULL, 0);
	son_pid = 0;
	zson_fin();
}

bool za_son_joue(void)
{
	return son_pid > 0;
}

/* SIGCHLD : ramasse l'enfant. Vrai si le son s'est arrêté de lui-même sur une faute. */
bool za_son_enfant(void)
{
	bool faute = false;
	int etat;
	pid_t p;

	while ((p = waitpid(-1, &etat, WNOHANG)) > 0) {
		za_vib_enfant(p);
		if (p != son_pid)
			continue;
		son_pid = 0;
		faute = true;
		zson_fin();	/* (une relance refera « debut ») */
		za_dit("sans son : le lecteur s'est arrêté (code %d)",
		       WIFEXITED(etat) ? WEXITSTATUS(etat) : -1);
	}
	return faute;
}
