// SPDX-License-Identifier: GPL-2.0
/*
 * zveille : la veille légère (s2idle) du Galaxy S10 (beyond1lte) sous ztOS.
 * 0.6, veille légère (docs/versions/06-veille.md, section 3.1 ; reprise par
 * le shell 12, lot 3 : docs/versions/06-journal-s12.md). Écrit pour ztOS
 * beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12 et 2026-12-14.
 * Inspiré de la règle de s10e-sleepd (pulpoff/linux-beyond0lte afb7f3a2a,
 * mobian/sleepd), lu en entier ; rien n'en est repris.
 *
 * Règle : le téléphone dort quand l'écran est éteint depuis --delai secondes
 * et que rien ne le retient. Le retiennent :
 *  - l'écran allumé (« screen on|off » reçu sur la file /run/zveille/ctl, que
 *    zenergie-b1lte relaie depuis ztMETRO ; l'état de départ est lu une fois
 *    dans le fichier « enabled » du connecteur DSI de /sys/class/drm) ;
 *  - un inhibiteur « block » de logind sur « sleep » (fichiers de /run/systemd/inhibit,
 *    suivi par inotify) ;
 *  - une alarme dans moins de 60 s (décision de x13alx, etude-veille, choix
 *    1.5 ; /run/zveille/alarme : l'heure Unix de la prochaine alarme, écrite
 *    par l'horloge de ztMETRO, suivie par inotify ; et l'alarme ou le
 *    minuteur de zalarmd, /run/user/UID/zalarmd-prochaine, demande du
 *    shell 23) ; et toute échéance armée que zalarmd dit ne pas pouvoir
 *    réveiller (reveil= autre que « alarm ») ;
 *  - le câble branché, ou la batterie à 43 °C ou plus (la garde de chaleur
 *    et les règles de charge seraient gelées : voir secteur()) ;
 *  - un son joué ou capté (/proc/asound/card*\/pcm*\/sub*\/status, lu au
 *    moment de décider seulement ; tant qu'il joue, nouvel essai dans
 *    --relance secondes : c'est le seul cas où zveille revient sans
 *    événement, et seulement écran éteint pendant un son) ;
 *  - une source de réveil du noyau (appel, SMS : notre démon du modem) : la
 *    lecture de /sys/power/wakeup_count attend qu'elle cesse ;
 *  - --grace secondes après le démarrage, --apres secondes après un réveil.
 * Aucune boucle de sondage : poll() sur la file, une minuterie (timerfd,
 * armée seulement écran éteint), inotify et les signaux.
 *
 * Coupure : sans « legere » dans /var/lib/ztos/veille.on, zveille sort tout
 * de suite (code 0) et ne touche à rien. Au départ, il met à 1
 * l'interrupteur du noyau /sys/module/kernel/parameters/zt_veille
 * (scripts/patch-cpuidle-s2idle.py : en veille, les cœurs gèlent leur tick,
 * le temps du noyau s'arrête) ; à la sortie, il le remet à 0. Chaque sommeil
 * est mesuré : durée (CLOCK_BOOTTIME) et temps resté gelé (ce que
 * CLOCK_MONOTONIC n'a pas compté).
 * Ne dort jamais tant que le chien de garde du SoC n'est pas au noyau
 * (s3c2410_wdt lié à 10050000.watchdog, zchien-b1lte) : la veille gèlerait la boucle
 * de wdt-pet et le téléphone redémarrerait en 30 s. Autour de chaque gel,
 * le crochet de veille (--crochet, défaut /usr/local/lib/zveille/crochet ;
 * kernel/beyond1lte/zveille-b1lte.sh) est appelé « pre suspend » puis
 * « post suspend » : tactile, Wi-Fi, chien de garde du chargeur. Absent :
 * pas de veille.
 * --simulation : tout, sauf le crochet et l'écriture de « freeze » (journal
 * « dormirait »).
 * --pour N : essai borné, dort seulement pendant N secondes, puis reste
 * éveillé (la connexion USB tombe pendant la veille).
 * --racine R : tous les chemins sous R (essais à vide).
 * SIGUSR1 : écrit au journal ce qui le retient. SIGTERM, SIGINT : sortie.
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
#include <sys/stat.h>
#include <sys/timerfd.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static struct {
	const char *racine, *crochet;
	double delai, apres, grace, relance;
	int simulation;
	double pour;		/* essai borné : secondes, 0 sinon */
	double fin_essai;	/* temps monotone de fin d'essai */
	int ecran_eteint;
	double eteint_depuis;	/* monotone */
	double retenu_jusqu;	/* monotone */
	char retenu[160];	/* dernière raison écrite au journal */
	int fd_ctl, fd_tim, fd_sig, fd_ino;
	unsigned sommeils;
} z = { .racine = "", .crochet = "/usr/local/lib/zveille/crochet", .delai = 5, .apres = 5, .grace = 120, .relance = 10 };

static void journal(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	fputs("zveille: ", stdout);
	vprintf(fmt, ap);
	putchar('\n');
	fflush(stdout);
	va_end(ap);
}

static const char *chemin(const char *p)
{
	static char b[4][512];
	static int i;

	i = (i + 1) % 4;
	snprintf(b[i], sizeof(b[i]), "%s%s", z.racine, p);
	return b[i];
}

static double maintenant(clockid_t c)
{
	struct timespec t;

	clock_gettime(c, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

/* lit un petit fichier ; rend la longueur, ou -1 */
static int lire(const char *p, char *b, size_t n)
{
	int fd = open(p, O_RDONLY | O_CLOEXEC);
	ssize_t r;

	if (fd < 0)
		return -1;
	r = read(fd, b, n - 1);
	close(fd);
	if (r < 0)
		return -1;
	b[r] = 0;
	return (int)r;
}

static int ecrire(const char *p, const char *s)
{
	int fd = open(p, O_WRONLY | O_CLOEXEC);
	ssize_t r;
	int e;

	if (fd < 0)
		return -errno;
	r = write(fd, s, strlen(s));
	e = errno;
	close(fd);
	return r == (ssize_t)strlen(s) ? 0 : -(e ? e : EIO);
}

/* ---- coupure et interrupteur zt_veille du noyau ---- */

static int temoin_legere(void)
{
	char b[256];

	return lire(chemin("/var/lib/ztos/veille.on"), b, sizeof(b)) >= 0 && strstr(b, "legere");
}

#define ZT_VEILLE "/sys/module/kernel/parameters/zt_veille"

/* pose (1) ou retire (0) l'interrupteur du noyau, puis le relit ; rend 1 s'il
 * vaut ce qui est demandé, 0 sinon (noyau sans le correctif : absent) */
static int interrupteur(int pose)
{
	char b[8];

	if (ecrire(chemin(ZT_VEILLE), pose ? "1" : "0"))
		return 0;
	return lire(chemin(ZT_VEILLE), b, sizeof(b)) > 0 && (b[0] == 'Y' || b[0] == '1') == !!pose;
}

/* ---- ce qui retient ---- */

static int ecran_au_depart(void)
{
	glob_t g;
	int allume = 1;	/* inconnu : allumé, on ne dort pas sans savoir */

	if (!glob(chemin("/sys/class/drm/card*-DSI-*/enabled"), 0, NULL, &g)) {
		char b[32];

		if (g.gl_pathc && lire(g.gl_pathv[0], b, sizeof(b)) >= 0)
			allume = !strncmp(b, "enabled", 7);
		globfree(&g);
	}
	return allume;
}

static int valeur(const char *b, const char *cle, char *v, size_t n);

/* l'écran tel que zenergie-b1lte le publie (/run/zenergie-b1lte, screen=on
 * ou off, posé par mv : un IN_MOVED_TO sur /run le signale) ; -1 inconnu */
static int ecran_publie(void)
{
	char b[512], v[8];

	if (lire(chemin("/run/zenergie-b1lte"), b, sizeof(b)) < 0 || !valeur(b, "screen", v, sizeof(v)))
		return -1;
	if (!strcmp(v, "off"))
		return 1;
	if (!strcmp(v, "on"))
		return 0;
	return -1;
}

/* valeur de la clé CLE= d'un fichier « CLE=valeur » par ligne, dans v */
static int valeur(const char *b, const char *cle, char *v, size_t n)
{
	size_t l = strlen(cle);

	for (const char *p = b; p && *p; p = strchr(p, '\n') ? strchr(p, '\n') + 1 : NULL) {
		if (!strncmp(p, cle, l) && p[l] == '=') {
			snprintf(v, n, "%.*s", (int)strcspn(p + l + 1, "\n"), p + l + 1);
			return 1;
		}
	}
	return 0;
}

/* inhibiteur de logind en mode block dont WHAT contient « sleep » */
static int inhibiteur(char *pourquoi, size_t n)
{
	glob_t g;
	int trouve = 0;

	if (glob(chemin("/run/systemd/inhibit/*"), 0, NULL, &g))
		return 0;
	for (size_t i = 0; i < g.gl_pathc && !trouve; i++) {
		char b[2048], quoi[256], mode[32], qui[96] = "?";

		if (lire(g.gl_pathv[i], b, sizeof(b)) < 0 || !valeur(b, "WHAT", quoi, sizeof(quoi)) ||
		    !valeur(b, "MODE", mode, sizeof(mode)) || strcmp(mode, "block"))
			continue;
		for (char *s = NULL, *w = strtok_r(quoi, ":", &s); w; w = strtok_r(NULL, ":", &s)) {
			if (!strcmp(w, "sleep")) {
				valeur(b, "WHO", qui, sizeof(qui));
				snprintf(pourquoi, n, "inhibiteur de %s", qui);
				trouve = 1;
				break;
			}
		}
	}
	globfree(&g);
	return trouve;
}

static int son(char *pourquoi, size_t n)
{
	glob_t g;
	int trouve = 0;

	if (glob(chemin("/proc/asound/card*/pcm*/sub*/status"), 0, NULL, &g))
		return 0;
	for (size_t i = 0; i < g.gl_pathc && !trouve; i++) {
		char b[512];

		if (lire(g.gl_pathv[i], b, sizeof(b)) >= 0 &&
		    (strstr(b, "state: RUNNING") || strstr(b, "state: DRAINING"))) {
			snprintf(pourquoi, n, "son (%s)", g.gl_pathv[i] + strlen(z.racine));
			trouve = 1;
		}
	}
	globfree(&g);
	return trouve;
}

/* garde dans *m l'échéance « quand » (heure Unix) si elle est à venir et
 * plus proche ; 0 ou passée : rien */
static void plus_proche(double quand, double *m)
{
	double a = quand - maintenant(CLOCK_REALTIME);

	if (quand > 0 && a >= 0 && (*m < 0 || a < *m))
		*m = a;
}

/* secondes avant la prochaine échéance, ou -1 sans rien à venir. Deux
 * sources : /run/zveille/alarme (une heure Unix) et, demande du shell 23
 * (06-s23-reveil.md § 2), le fichier de zalarmd dans le dossier d'exécution
 * de chaque session (/run/user/UID/zalarmd-prochaine : alarme=, minuteur=,
 * en heure Unix, 0 sans ; reveil=alarm quand l'échéance réveillera le
 * téléphone endormi). Dans *sans_reveil, la valeur de reveil= d'une session
 * qui a une échéance armée et ne peut pas réveiller le téléphone (vide sinon). */
static double alarme_dans(char *sans_reveil, size_t n)
{
	char b[256], v[32];
	double m = -1;
	glob_t g;

	*sans_reveil = 0;
	if (lire(chemin("/run/zveille/alarme"), b, sizeof(b)) >= 0)
		plus_proche(strtod(b, NULL), &m);
	if (glob(chemin("/run/user/*/zalarmd-prochaine"), 0, NULL, &g))
		return m;
	for (size_t i = 0; i < g.gl_pathc; i++) {
		double s = -1;

		if (lire(g.gl_pathv[i], b, sizeof(b)) < 0)
			continue;
		if (valeur(b, "alarme", v, sizeof(v)))
			plus_proche(strtod(v, NULL), &s);
		if (valeur(b, "minuteur", v, sizeof(v)))
			plus_proche(strtod(v, NULL), &s);
		if (s < 0)
			continue;
		if (m < 0 || s < m)
			m = s;
		/* reveil= absent : compté comme « ne réveillera pas » (prudence) */
		if (!valeur(b, "reveil", v, sizeof(v)))
			snprintf(v, sizeof(v), "inconnu");
		if (strcmp(v, "alarm"))
			snprintf(sans_reveil, n, "%s", v);
	}
	globfree(&g);
	return m;
}

/* suit /run/user et chaque dossier de session (zalarmd-prochaine) : une
 * session ouverte après le départ est ajoutée à l'événement suivant */
static void suivre_sessions(void)
{
	glob_t g;

	inotify_add_watch(z.fd_ino, chemin("/run/user"), IN_CREATE | IN_ONLYDIR);
	if (glob(chemin("/run/user/*"), GLOB_ONLYDIR, NULL, &g))
		return;
	for (size_t i = 0; i < g.gl_pathc; i++)
		inotify_add_watch(z.fd_ino, g.gl_pathv[i], IN_CLOSE_WRITE | IN_MOVED_TO | IN_DELETE | IN_ONLYDIR);
	globfree(&g);
}

/* Pendant la veille, tout l'espace utilisateur est gelé : la garde de
 * chaleur (zchaleur-b1lte), la sonde de la batterie (zsonde-b1lte) et les
 * règles de charge (zchg). La sonde est sur l'ADC du SoC : le chargeur ne la
 * voit pas. Donc (revue de la garde de température, suite 2 du shell 12) :
 * pas de veille câble branché (une alimentation autre que la batterie
 * « online »), ni batterie à 43,0 °C ou plus (sous l'alerte de zchaleur,
 * 45,0 °C, de son écart de 2,0 °C ; /run/zsonde/batterie, 0,1 °C). Aucun
 * des deux ne prévient : revu toutes les minutes, écran éteint. */
#define CHAUD_VEILLE 430

static int secteur(char *pourquoi, size_t n)
{
	char b[32], t[32];
	glob_t g;
	int trouve = 0;

	if (glob(chemin("/sys/class/power_supply/*/online"), 0, NULL, &g))
		return 0;
	for (size_t i = 0; i < g.gl_pathc && !trouve; i++) {
		char *d = g.gl_pathv[i], type[600];

		snprintf(type, sizeof(type), "%.*stype", (int)(strlen(d) - strlen("online")), d);
		if (lire(type, t, sizeof(t)) < 0 || !strncmp(t, "Battery", 7))
			continue;
		if (lire(d, b, sizeof(b)) > 0 && b[0] == '1') {
			*strrchr(d, '/') = 0;
			snprintf(pourquoi, n, "câble branché (%s) : la garde de chaleur et zchg seraient gelés",
				 strrchr(d, '/') ? strrchr(d, '/') + 1 : d);
			trouve = 1;
		}
	}
	globfree(&g);
	return trouve;
}

static int batterie_chaude(char *pourquoi, size_t n)
{
	char b[32];
	long t;

	if (lire(chemin("/run/zsonde/batterie"), b, sizeof(b)) <= 0)
		return 0;
	t = strtol(b, NULL, 10);
	if (t < CHAUD_VEILLE)
		return 0;
	snprintf(pourquoi, n, "batterie à %ld,%ld °C (sonde) : la garde de chaleur serait gelée", t / 10, t % 10);
	return 1;
}

/* ce qui retient maintenant (hors écran et sources de réveil), et dans
 * combien de secondes revoir sans événement (0 : un événement le dira) */
static int retenu(char *pourquoi, size_t n, double *revoir)
{
	double a;
	char sr[32];

	*revoir = 0;
	/* ni l'un ni l'autre ne prévient : revu toutes les minutes, écran
	 * éteint, dans ce seul cas (témoin posé, pièce manquante) */
	if (access(chemin("/sys/bus/platform/drivers/s3c2410-wdt/10050000.watchdog"), F_OK)) {
		snprintf(pourquoi, n, "chien de garde du SoC pas au noyau (s3c2410_wdt non lié)");
		*revoir = 60;
		return 1;
	}
	if (!z.simulation && access(chemin(z.crochet), X_OK)) {
		snprintf(pourquoi, n, "crochet de veille absent (%s)", z.crochet);
		*revoir = 60;
		return 1;
	}
	if (secteur(pourquoi, n) || batterie_chaude(pourquoi, n)) {
		*revoir = 60;
		return 1;
	}
	if (inhibiteur(pourquoi, n))
		return 1;
	a = alarme_dans(sr, sizeof(sr));
	if (a >= 0 && a < 60) {
		snprintf(pourquoi, n, "alarme dans %.0f s", a);
		*revoir = a + 1;
		return 1;
	}
	/* une échéance armée que la veille ferait manquer (zalarmd sans
	 * CAP_WAKE_ALARM, sans RTC…) : pas de veille tant qu'elle l'est */
	if (a >= 0 && *sr) {
		snprintf(pourquoi, n, "alarme dans %.0f s, réveil impossible (reveil=%s)", a, sr);
		*revoir = a + 1;
		return 1;
	}
	if (son(pourquoi, n)) {
		*revoir = z.relance;
		return 1;
	}
	return 0;
}

static void note(const char *pourquoi)
{
	if (strcmp(pourquoi, z.retenu)) {
		if (*pourquoi)
			journal("éveillé : %s", pourquoi);
		else if (*z.retenu)
			journal("plus rien ne le retient");
		snprintf(z.retenu, sizeof(z.retenu), "%s", pourquoi);
	}
}

/* ---- la minuterie ---- */

static void armer(double dans)
{
	struct itimerspec it = { 0 };

	if (dans >= 0) {
		if (dans < 0.001)
			dans = 0.001;
		it.it_value.tv_sec = (time_t)dans;
		it.it_value.tv_nsec = (long)((dans - (time_t)dans) * 1e9);
	}
	timerfd_settime(z.fd_tim, 0, &it, NULL);
}

static void ecran(int eteint)
{
	if (eteint == z.ecran_eteint)
		return;
	z.ecran_eteint = eteint;
	journal("écran %s", eteint ? "éteint" : "allumé");
	if (eteint) {
		z.eteint_depuis = maintenant(CLOCK_MONOTONIC);
		armer(z.delai);
	} else {
		armer(-1);
	}
}

/* lit ce qui attend sur la file, sans bloquer */
static void lire_ctl(void)
{
	char b[256];
	ssize_t r;

	while ((r = read(z.fd_ctl, b, sizeof(b) - 1)) > 0) {
		char *l, *s = NULL;

		b[r] = 0;
		for (l = strtok_r(b, "\n", &s); l; l = strtok_r(NULL, "\n", &s)) {
			if (!strcmp(l, "screen off"))
				ecran(1);
			else if (!strcmp(l, "screen on"))
				ecran(0);
			else
				journal("commande ignorée : %.40s", l);
		}
	}
}

/* ---- dormir ---- */

/* le crochet de veille, « pre » ou « post » ; son code de sortie */
static int crochet(const char *quand)
{
	const char *c = chemin(z.crochet);
	pid_t p = fork();
	int st;

	if (p == 0) {
		sigset_t vide;

		sigemptyset(&vide);
		sigprocmask(SIG_SETMASK, &vide, NULL);
		execl(c, c, quand, "suspend", (char *)NULL);
		_exit(127);
	}
	if (p < 0 || waitpid(p, &st, 0) < 0) {
		journal("crochet %s : %s", quand, strerror(errno));
		return -1;
	}
	st = WIFEXITED(st) ? WEXITSTATUS(st) : 128;
	if (st)
		journal("crochet %s : code %d", quand, st);
	return st;
}

static void essayer(void)
{
	char pourquoi[160] = "", compte[32];
	double t = maintenant(CLOCK_MONOTONIC), up = maintenant(CLOCK_BOOTTIME), revoir, t0, m0;
	int r;

	if (!z.ecran_eteint)
		return;
	if (z.pour && t >= z.fin_essai) {
		journal("essai fini : reste éveillé");
		z.pour = -1;
	}
	if (z.pour < 0)
		return;
	if (t < z.eteint_depuis + z.delai) {
		armer(z.eteint_depuis + z.delai - t);
		return;
	}
	if (up < z.grace) {
		note("démarrage récent");
		armer(z.grace - up);
		return;
	}
	if (t < z.retenu_jusqu) {
		armer(z.retenu_jusqu - t);
		return;
	}
	if (retenu(pourquoi, sizeof(pourquoi), &revoir)) {
		note(pourquoi);
		armer(revoir > 0 ? revoir : -1);
		return;
	}
	/* le crochet d'abord (le Wi-Fi peut prendre quelques secondes) :
	 * wakeup_count doit être lu et rendu juste avant le gel */
	if (!z.simulation && crochet("pre")) {
		crochet("post");
		z.retenu_jusqu = maintenant(CLOCK_MONOTONIC) + z.relance;
		armer(z.relance);
		return;
	}
	/* attend que les sources de réveil du noyau se taisent */
	if (lire(chemin("/sys/power/wakeup_count"), compte, sizeof(compte)) < 0) {
		journal("wakeup_count illisible : %s ; nouvel essai dans %.0f s", strerror(errno), z.relance);
		revoir = z.relance;
		goto reveil;
	}
	compte[strcspn(compte, "\n")] = 0;
	/* pendant l'attente, l'écran a pu se rallumer ou autre chose commencer */
	lire_ctl();
	if (!z.ecran_eteint) {
		revoir = -1;
		goto reveil;
	}
	if (retenu(pourquoi, sizeof(pourquoi), &revoir)) {
		note(pourquoi);
		if (revoir <= 0)
			revoir = -1;
		goto reveil;
	}
	note("");
	if (ecrire(chemin("/sys/power/wakeup_count"), compte)) {
		/* un événement est arrivé entre-temps : lui laisser son temps */
		z.retenu_jusqu = maintenant(CLOCK_MONOTONIC) + 1;
		revoir = 1;
		goto reveil;
	}
	if (z.simulation) {
		journal("dormirait (wakeup_count %s)", compte);
		z.sommeils++;
		z.retenu_jusqu = maintenant(CLOCK_MONOTONIC) + z.apres;
		armer(z.apres);
		return;
	}
	t0 = maintenant(CLOCK_BOOTTIME);
	m0 = maintenant(CLOCK_MONOTONIC);
	r = ecrire(chemin("/sys/power/state"), "freeze");
	if (r == -EBUSY || r == -EAGAIN) {
		z.retenu_jusqu = maintenant(CLOCK_MONOTONIC) + 1;
		revoir = 1;
		goto reveil;
	}
	if (r) {
		journal("veille refusée : %s", strerror(-r));
		z.retenu_jusqu = maintenant(CLOCK_MONOTONIC) + z.relance;
		revoir = z.relance;
		goto reveil;
	}
	z.sommeils++;
	{
		char irq[32] = "?";

		double duree = maintenant(CLOCK_BOOTTIME) - t0, gele = duree - (maintenant(CLOCK_MONOTONIC) - m0);

		if (lire(chemin("/sys/power/pm_wakeup_irq"), irq, sizeof(irq)) >= 0)
			irq[strcspn(irq, "\n")] = 0;
		/* gelé : ce que CLOCK_MONOTONIC n'a pas compté (tick et temps arrêtés) */
		journal("a dormi %.1f s, dont %.1f s temps gelé, réveillé par l'interruption %s", duree, gele > 0 ? gele : 0, irq);
	}
	z.retenu_jusqu = maintenant(CLOCK_MONOTONIC) + z.apres;
	revoir = z.apres;
reveil:
	/* toujours après un « pre » : tactile, Wi-Fi, chargeur rendus */
	if (!z.simulation)
		crochet("post");
	armer(revoir);
}

/* ---- démarrage ---- */

static int ouvrir_ctl(void)
{
	const char *d = chemin("/run/zveille"), *f = chemin("/run/zveille/ctl");
	struct stat st;

	mkdir(d, 0755);
	if (stat(f, &st) || !S_ISFIFO(st.st_mode)) {
		unlink(f);
		if (mkfifo(f, 0620))
			return -1;
	}
	/* O_RDWR : la file reste ouverte même sans écrivain */
	return open(f, O_RDWR | O_NONBLOCK | O_CLOEXEC);
}

static double option(char **argv, int *i, int argc)
{
	if (*i + 1 >= argc) {
		fprintf(stderr, "zveille: %s sans valeur\n", argv[*i]);
		exit(2);
	}
	return strtod(argv[++*i], NULL);
}

int main(int argc, char **argv)
{
	sigset_t m;
	struct pollfd pf[4];
	int fin = 0, n, e;

	for (int i = 1; i < argc; i++) {
		if (!strcmp(argv[i], "--racine") && i + 1 < argc)
			z.racine = argv[++i];
		else if (!strcmp(argv[i], "--delai"))
			z.delai = option(argv, &i, argc);
		else if (!strcmp(argv[i], "--apres"))
			z.apres = option(argv, &i, argc);
		else if (!strcmp(argv[i], "--grace"))
			z.grace = option(argv, &i, argc);
		else if (!strcmp(argv[i], "--relance"))
			z.relance = option(argv, &i, argc);
		else if (!strcmp(argv[i], "--pour"))
			z.pour = option(argv, &i, argc);
		else if (!strcmp(argv[i], "--crochet") && i + 1 < argc)
			z.crochet = argv[++i];
		else if (!strcmp(argv[i], "--simulation"))
			z.simulation = 1;
		else {
			fprintf(stderr, "zveille: option inconnue : %s\n", argv[i]);
			return 2;
		}
	}
	if (!temoin_legere()) {
		journal("coupé (pas de « legere » dans /var/lib/ztos/veille.on) : rien n'est fait");
		return 0;
	}
	if (z.pour > 0) {
		z.fin_essai = maintenant(CLOCK_MONOTONIC) + z.pour;
		z.grace = 0;
	}
	sigemptyset(&m);
	sigaddset(&m, SIGTERM);
	sigaddset(&m, SIGINT);
	sigaddset(&m, SIGUSR1);
	sigprocmask(SIG_BLOCK, &m, NULL);
	z.fd_sig = signalfd(-1, &m, SFD_CLOEXEC);
	z.fd_tim = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK);
	z.fd_ctl = ouvrir_ctl();
	z.fd_ino = inotify_init1(IN_CLOEXEC | IN_NONBLOCK);
	if (z.fd_sig < 0 || z.fd_tim < 0 || z.fd_ctl < 0 || z.fd_ino < 0) {
		journal("départ impossible : %s", strerror(errno));
		return 1;
	}
	/* inhibiteurs et alarme : un changement relance la décision */
	inotify_add_watch(z.fd_ino, chemin("/run/systemd/inhibit"), IN_CREATE | IN_DELETE | IN_CLOSE_WRITE | IN_MOVED_TO);
	inotify_add_watch(z.fd_ino, chemin("/run/zveille"), IN_CLOSE_WRITE | IN_MOVED_TO | IN_DELETE);
	/* l'écran publié par zenergie-b1lte (renommé dans /run) */
	inotify_add_watch(z.fd_ino, chemin("/run"), IN_MOVED_TO | IN_ONLYDIR);
	/* les échéances de zalarmd, dans chaque session */
	suivre_sessions();

	n = interrupteur(1);
	journal("en marche%s : dort %.0f s après l'extinction de l'écran, %.0f s éveillé après un réveil ; interrupteur zt_veille %s",
		z.simulation ? " (simulation)" : "", z.delai, z.apres, n ? "posé" : "ABSENT");
	if (!n)
		journal("pas d'interrupteur zt_veille (noyau sans le correctif) : la veille ne gèlera pas les minuteries");
	if (z.pour > 0)
		journal("essai borné : %.0f s", z.pour);
	e = ecran_publie();
	ecran(e >= 0 ? e : !ecran_au_depart());

	pf[0] = (struct pollfd){ .fd = z.fd_ctl, .events = POLLIN };
	pf[1] = (struct pollfd){ .fd = z.fd_tim, .events = POLLIN };
	pf[2] = (struct pollfd){ .fd = z.fd_sig, .events = POLLIN };
	pf[3] = (struct pollfd){ .fd = z.fd_ino, .events = POLLIN };
	while (!fin) {
		if (poll(pf, 4, -1) < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		if (pf[2].revents) {
			struct signalfd_siginfo si;

			if (read(z.fd_sig, &si, sizeof(si)) == sizeof(si)) {
				if (si.ssi_signo == SIGUSR1) {
					char p[160] = "";
					double rv;

					if (!z.ecran_eteint)
						snprintf(p, sizeof(p), "écran allumé");
					else if (!retenu(p, sizeof(p), &rv) && maintenant(CLOCK_MONOTONIC) < z.retenu_jusqu)
						snprintf(p, sizeof(p), "réveil récent");
					journal("état : %s ; %u sommeil(s)", *p ? p : "rien ne le retient", z.sommeils);
				} else {
					fin = 1;
				}
			}
		}
		if (pf[0].revents)
			lire_ctl();
		if (pf[3].revents) {
			char b[4096];

			while (read(z.fd_ino, b, sizeof(b)) > 0)
				;
			suivre_sessions();	/* une session nouvelle */
			e = ecran_publie();
			if (e >= 0)
				ecran(e);
			if (z.ecran_eteint)
				armer(0);
		}
		if (pf[1].revents) {
			unsigned long long k;

			if (read(z.fd_tim, &k, sizeof(k)) == sizeof(k))
				essayer();
		}
	}
	n = interrupteur(0);
	journal("arrêt ; interrupteur zt_veille %s ; %u sommeil(s)", n ? "retiré" : "non retiré", z.sommeils);
	return 0;
}
