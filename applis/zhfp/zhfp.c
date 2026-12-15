// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zhfp : la passerelle mains libres (HFP, côté téléphone) de ztOS (0.6,
 * shell 16, suite 1 ; docs/versions/06-s16-zhfp.md). Accord avec le shell 14
 * (06-s14-hfp-bouton.md, voie B) : zhfp tient la liaison de commande d'un
 * casque, le shell 14 la voie du son (zson-bt-appel voie on|off).
 *
 *   - profil « HFP passerelle » (UUID 0x111f) enregistré auprès de bluetoothd
 *     (org.bluez.ProfileManager1.RegisterProfile) ; bluetoothd nous donne la
 *     liaison RFCOMM d'un casque par org.bluez.Profile1.NewConnection ;
 *   - commandes AT du casque : liaison de service (BRSF, CIND, CMER), état
 *     des appels (CIND, CIEV, CLCC, RING, CLIP), et le bouton : ATA ->
 *     « answer », AT+CHUP -> « hangup », AT+VTS -> « dtmf », écrits dans le
 *     tube de zmodemd (/run/ztoscorenetworking.ctl) ;
 *   - état des appels lu dans /run/ztoscorenetworking/status (zmodemd, remplacé
 *     d'un coup : suivi par inotify) ;
 *   - appel en cours et casque relié : liaison SCO ouverte vers le casque, puis
 *     « zson-bt-appel voie on » (la voix par les broches PCM de la puce, comme
 *     Samsung) ; fin : « voie off », puis la liaison SCO fermée.
 *
 * Refusé exprès : ATD (composer) et AT+BLDN (rappeler) : aucun appareil
 * Bluetooth ne lance un appel (une entrée venue de l'extérieur). Le numéro
 * de l'appelant va au casque (+CLIP, +CLCC), jamais au journal.
 *
 * Né coupé : rien ne se fait sans /var/lib/ztos/hfp.on (et l'unité n'est liée
 * nulle part). Modèle lu, rien de repris : PipeWire 1.6.12,
 * spa/plugins/bluez5/backend-native.c (rfcomm_hfp_ag, l.1100-1530 ; envoi
 * des indicateurs) et modemmanager.c ; BlueZ 5.88 doc/org.bluez.Profile1.rst,
 * org.bluez.ProfileManager1.rst.
 *
 *   zhfp [--session] [--sans-temoin] [--etat F] [--ctl F] [--voie PROG]
 *        [--batterie F] [--sco-faux]
 * Les options servent au banc (tests/zhfp-banc.c) ; en service, aucune.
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
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/inotify.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <systemd/sd-bus.h>

#define UUID_HFP_AG   "0000111f-0000-1000-8000-00805f9b34fb"
#define CHEMIN_PROFIL "/org/zrn/zhfp/profil"
#define TEMOIN        "/var/lib/ztos/hfp.on"
#define LIGNE_MAX     256          /* une commande AT plus longue est rejetée */
#define RING_MS       3000

/* +BRSF de la passerelle (HFP 1.7, § 4.34.1) : rejet d'appel (bit 5),
 * état d'appel détaillé (bit 6), codes d'erreur étendus (bit 8). Ni appels
 * multiples, ni reconnaissance vocale, ni sonnerie dans le casque, ni
 * négociation de codec (CVSD seul) : 0x160. */
#define AG_FONCTIONS  0x160

/* AF_BLUETOOTH, SCO (include/net/bluetooth/sco.h, bluetooth.h du noyau) */
#ifndef AF_BLUETOOTH
#define AF_BLUETOOTH 31
#endif
#define BTPROTO_SCO 2
struct sockaddr_sco {
	sa_family_t sco_family;
	unsigned char sco_bdaddr[6];
};

static struct {
	bool session, sans_temoin, sco_faux;
	const char *etat, *ctl, *voie, *batterie, *temoin, *service;
} opt = {
	/* témoin « zhfp tient le casque » (accord du shell 14,
	 * 06-s14-passerelle-hfp.md § 2 ; revue Z1) : zmodemd ne lance alors pas
	 * la voie PipeWire. Posé quand le profil est enregistré, retiré sinon. */
	.service = "/run/zhfp/en-service",
	.etat = "/run/ztoscorenetworking/status",
	.ctl = "/run/ztoscorenetworking.ctl",
	.voie = "/usr/local/sbin/zson-bt-appel",
	.batterie = "/sys/class/power_supply/battery/capacity",
	.temoin = TEMOIN,
};

/* l'état de zmodemd, la partie qui compte au casque */
struct etat {
	char appel[16];      /* idle dialing ringing incoming active */
	char numero[32];     /* [0-9+*#], 31 au plus */
	char inscrit[16];    /* home roaming ... */
	char operateur[48];
	int barres;
};

static struct {
	int fd;                    /* liaison RFCOMM, -1 sans casque */
	char appareil[160];        /* chemin D-Bus du casque */
	unsigned char bdaddr[6];
	char tampon[LIGNE_MAX + 2];
	size_t n;
	bool trop_long;
	bool cmer, clip, cmee, slc;
	int ind[8];                /* 1..7 : service call callsetup callheld signal roam battchg */
	int sco;                   /* liaison SCO, -1 */
	long long ring_ms;         /* prochain RING, 0 : pas d'appel qui sonne */
} hf = { .fd = -1, .sco = -1 };

static struct etat e;
static sd_bus *bus;
static char bluez[64];             /* nom unique de bluetoothd sur le bus */
static volatile sig_atomic_t fin;

static void dit(const char *fmt, ...)
{
	va_list ap;

	fputs("zhfp: ", stderr);
	va_start(ap, fmt);
	vfprintf(stderr, fmt, ap);
	va_end(ap);
	fputc('\n', stderr);
}

static long long ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (long long)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* ---- l'état de zmodemd ---------------------------------------------------- */

static void copie(char *d, size_t n, const char *s, const char *permis)
{
	size_t k = 0;

	for (; *s && k + 1 < n; s++)
		if (!permis || strchr(permis, *s))
			d[k++] = *s;
	d[k] = 0;
}

static void lit_etat(struct etat *x)
{
	char ligne[256];
	FILE *f = fopen(opt.etat, "r");

	memset(x, 0, sizeof(*x));
	strcpy(x->appel, "idle");
	if (!f)
		return;
	while (fgets(ligne, sizeof(ligne), f)) {
		char *v = strchr(ligne, '=');

		if (!v)
			continue;
		*v++ = 0;
		v[strcspn(v, "\r\n")] = 0;
		if (!strcmp(ligne, "call")) {
			if (!strcmp(v, "idle") || !strcmp(v, "dialing") || !strcmp(v, "ringing")
			    || !strcmp(v, "incoming") || !strcmp(v, "active"))
				copie(x->appel, sizeof(x->appel), v, NULL);
		} else if (!strcmp(ligne, "call_number")) {
			copie(x->numero, sizeof(x->numero), v, "0123456789+*#");
		} else if (!strcmp(ligne, "registered")) {
			copie(x->inscrit, sizeof(x->inscrit), v, "abcdefghijklmnopqrstuvwxyz");
		} else if (!strcmp(ligne, "operator")) {
			/* pas de guillemet ni de caractère de contrôle vers le casque */
			size_t k = 0;

			for (char *p = v; *p && k + 1 < sizeof(x->operateur); p++)
				if ((unsigned char)*p >= 0x20 && *p != '"' && *p != 0x7f)
					x->operateur[k++] = *p;
			x->operateur[k] = 0;
		} else if (!strcmp(ligne, "bars")) {
			x->barres = atoi(v);
		}
	}
	fclose(f);
}

/* battchg (0 à 5). Illisible : la dernière valeur lue, 0 si aucune ; jamais
 * « pleine » par défaut (revue du shell 14, Z4). */
static int batterie(void)
{
	static int dernier;
	FILE *f = fopen(opt.batterie, "r");
	int c = -1;

	if (f) {
		if (fscanf(f, "%d", &c) != 1)
			c = -1;
		fclose(f);
	}
	if (c < 0 || c > 100)
		return dernier;
	dernier = c >= 100 ? 5 : c / 20;
	return dernier;
}

/* les indicateurs, dans l'ordre de +CIND (1 à 7) */
static void indicateurs(const struct etat *x, int *v)
{
	v[1] = !strcmp(x->inscrit, "home") || !strcmp(x->inscrit, "roaming");
	v[2] = !strcmp(x->appel, "active");
	v[3] = !strcmp(x->appel, "incoming") ? 1 : !strcmp(x->appel, "dialing") ? 2
		: !strcmp(x->appel, "ringing") ? 3 : 0;
	v[4] = 0;
	v[5] = x->barres < 0 ? 0 : x->barres > 5 ? 5 : x->barres;
	v[6] = !strcmp(x->inscrit, "roaming");
	v[7] = batterie();
}

/* ---- vers le casque --------------------------------------------------------- */

static void envoie(const char *fmt, ...)
{
	char t[LIGNE_MAX + 8];
	va_list ap;
	int n;

	if (hf.fd < 0)
		return;
	t[0] = '\r';
	t[1] = '\n';
	va_start(ap, fmt);
	n = vsnprintf(t + 2, sizeof(t) - 4, fmt, ap);
	va_end(ap);
	if (n < 0)
		return;
	if (n > (int)sizeof(t) - 5)
		n = (int)sizeof(t) - 5;
	t[n + 2] = '\r';
	t[n + 3] = '\n';
	if (send(hf.fd, t, (size_t)n + 4, MSG_NOSIGNAL | MSG_DONTWAIT) < 0)
		dit("casque : envoi refusé (%s)", strerror(errno));
}

static void ok(void)
{
	envoie("OK");
}

/* +CME ERROR (CMEE=1) ou ERROR : 3 opération non permise, 4 non prise en charge */
static void erreur(int cme)
{
	if (hf.cmee)
		envoie("+CME ERROR: %d", cme);
	else
		envoie("ERROR");
}

static int type_numero(const char *n)
{
	return n[0] == '+' ? 145 : 129;
}

static void ring(void)
{
	envoie("RING");
	if (hf.clip && e.numero[0])
		envoie("+CLIP: \"%s\",%d", e.numero, type_numero(e.numero));
}

/* ---- vers zmodemd et le son ----------------------------------------------- */

/* une ligne dans le tube de zmodemd ; faux si elle ne part pas */
static bool commande(const char *mot, const char *arg)
{
	char l[64];
	int fd, n;

	n = snprintf(l, sizeof(l), "%s%s%s\n", mot, arg ? " " : "", arg ? arg : "");
	fd = open(opt.ctl, O_WRONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) {
		dit("tube de zmodemd absent (%s) : « %s » pas transmis", strerror(errno), mot);
		return false;
	}
	if (write(fd, l, (size_t)n) != n) {
		dit("tube de zmodemd : « %s » refusé (%s)", mot, strerror(errno));
		close(fd);
		return false;
	}
	close(fd);
	dit("bouton du casque : %s", mot);	/* le mot seul, jamais l'argument */
	return true;
}

/*
 * La voix, sans jamais bloquer la boucle (revue du shell 14, Z2) : la liaison
 * SCO s'ouvre en non bloquant et se suit dans la boucle (5 s au plus) ;
 * « zson-bt-appel voie on|off » tourne en enfant, suivi par un pidfd. Un
 * AT+CHUP, une sonnerie ou un appel D-Bus restent servis pendant ce temps.
 *
 *   REPOS --appel en cours--> SCO --SCO prêt--> ON (voie on) --0--> ACTIVE
 *   ACTIVE --fin d'appel--> OFF (voie off) --> REPOS (SCO fermé)
 *   SCO refusé, 5 s passées, voie on refusée : ECHEC (l'appel reste à
 *   l'écouteur, pas de nouvel essai pour cet appel) --fin d'appel--> REPOS
 */
enum { V_REPOS, V_SCO, V_ON, V_ACTIVE, V_OFF, V_ECHEC };
static int voix = V_REPOS;
static long long sco_limite;       /* fin de l'attente du SCO */
static pid_t voie_pid = -1;        /* « zson-bt-appel voie » en cours */
static int voie_pidfd = -1;        /* -1 : suivi par waitpid toutes les 100 ms */

static bool voie_lance(const char *quoi)
{
	pid_t p = fork();

	if (p < 0)
		return false;
	if (p == 0) {
		int nul = open("/dev/null", O_RDWR);

		if (nul >= 0) {
			dup2(nul, 0);
			dup2(nul, 1);
		}
		execl(opt.voie, opt.voie, "voie", quoi, (char *)NULL);
		_exit(127);
	}
	voie_pid = p;
	voie_pidfd = (int)syscall(SYS_pidfd_open, p, 0);
	return true;
}

/* le code de « voie » s'il a fini (-1 : tué ou perdu) ; -2 s'il tourne encore */
static int voie_fini(bool attendre)
{
	pid_t r;
	int st = 0;

	if (voie_pid < 0)
		return -2;
	do
		r = waitpid(voie_pid, &st, attendre ? 0 : WNOHANG);
	while (r < 0 && errno == EINTR);
	if (r == 0)
		return -2;
	if (voie_pidfd >= 0)
		close(voie_pidfd);
	voie_pidfd = -1;
	voie_pid = -1;
	if (r < 0)
		return -1;
	return WIFEXITED(st) ? WEXITSTATUS(st) : -1;
}

static void sco_ferme(void)
{
	if (hf.sco >= 0)
		close(hf.sco);
	hf.sco = -1;
}

static bool sco_commence(void)
{
	struct sockaddr_sco a = { .sco_family = AF_BLUETOOTH };
	int fd;

	if (opt.sco_faux) {
		hf.sco = open("/dev/null", O_RDONLY | O_CLOEXEC);
		return hf.sco >= 0;
	}
	fd = socket(AF_BLUETOOTH, SOCK_SEQPACKET | SOCK_NONBLOCK | SOCK_CLOEXEC, BTPROTO_SCO);
	if (fd < 0)
		return false;
	memcpy(a.sco_bdaddr, hf.bdaddr, 6);
	if (connect(fd, (struct sockaddr *)&a, sizeof(a)) < 0 && errno != EINPROGRESS) {
		close(fd);
		return false;
	}
	hf.sco = fd;
	sco_limite = ms() + 5000;
	return true;
}

/* 1 : liaison SCO prête ; 0 : en cours ; -1 : refusée ou 5 s passées */
static int sco_etat(void)
{
	struct pollfd p = { .fd = hf.sco, .events = POLLOUT };
	int err = 0;
	socklen_t l = sizeof(err);

	if (opt.sco_faux)
		return 1;
	if (poll(&p, 1, 0) > 0) {
		if (getsockopt(hf.sco, SOL_SOCKET, SO_ERROR, &err, &l) < 0 || err) {
			dit("liaison SCO refusée (%s)", strerror(err ? err : errno));
			return -1;
		}
		return 1;
	}
	if (ms() >= sco_limite) {
		dit("liaison SCO : pas de réponse du casque en 5 s");
		return -1;
	}
	return 0;
}

/* appel en cours, casque relié : la voix au casque ; sinon rendue à l'écouteur */
static void suit_voix(void)
{
	bool veut = hf.fd >= 0 && hf.slc && !strcmp(e.appel, "active");
	int avant, r;

	do {
		avant = voix;
		switch (voix) {
		case V_REPOS:
			if (!veut)
				break;
			if (sco_commence()) {
				voix = V_SCO;
			} else {
				dit("voix : pas de liaison SCO, l'appel reste à l'écouteur");
				voix = V_ECHEC;
			}
			break;
		case V_SCO:
			if (!veut) {
				sco_ferme();
				voix = V_REPOS;
				break;
			}
			r = sco_etat();
			if (r < 0) {
				dit("voix : l'appel reste à l'écouteur");
				sco_ferme();
				voix = V_ECHEC;
			} else if (r > 0) {
				if (voie_lance("on")) {
					voix = V_ON;
				} else {
					dit("voix : « voie on » ne se lance pas, l'appel reste à l'écouteur");
					sco_ferme();
					voix = V_ECHEC;
				}
			}
			break;
		case V_ON:
			r = voie_fini(false);
			if (r == -2)
				break;
			if (r == 0) {
				dit("voix : au casque");
				voix = V_ACTIVE;
			} else {
				dit("voix : « voie on » refusée (code %d), l'appel reste à l'écouteur", r);
				sco_ferme();
				voix = V_ECHEC;
			}
			break;
		case V_ACTIVE:
			if (veut)
				break;
			if (voie_lance("off")) {
				voix = V_OFF;
			} else {
				dit("voix : « voie off » ne se lance pas");
				sco_ferme();
				voix = V_REPOS;
			}
			break;
		case V_OFF:
			r = voie_fini(false);
			if (r == -2)
				break;
			if (r != 0)
				dit("voix : « voie off » rend %d", r);
			sco_ferme();
			dit("voix : rendue à l'écouteur");
			voix = V_REPOS;
			break;
		case V_ECHEC:
			if (!veut)
				voix = V_REPOS;
			break;
		}
	} while (voix != avant);
}

/* à l'arrêt : la voix rendue à l'écouteur avant de sortir, en attendant cette fois */
static void voix_termine(void)
{
	int r;

	if (voix == V_ON && voie_fini(true) == 0)
		voix = V_ACTIVE;
	if (voix == V_OFF) {
		voie_fini(true);
		voix = V_REPOS;
	}
	if (voix == V_ACTIVE && voie_lance("off")) {
		r = voie_fini(true);
		dit("voix : rendue à l'écouteur à l'arrêt (code %d)", r);
	}
	sco_ferme();
	voix = V_REPOS;
}

/* l'état a changé : indicateurs, sonnerie, voix */
static void etat_change(void)
{
	int v[8];
	bool sonne_avant = !strcmp(e.appel, "incoming");

	lit_etat(&e);
	indicateurs(&e, v);
	for (int i = 1; i <= 7; i++)
		if (v[i] != hf.ind[i]) {
			hf.ind[i] = v[i];
			if (hf.cmer && hf.fd >= 0)
				envoie("+CIEV: %d,%d", i, v[i]);
		}
	if (!strcmp(e.appel, "incoming") && hf.fd >= 0 && hf.slc) {
		if (!sonne_avant || !hf.ring_ms) {
			ring();
			hf.ring_ms = ms() + RING_MS;
		}
	} else {
		hf.ring_ms = 0;
	}
	suit_voix();
}

/* ---- les commandes AT du casque ---------------------------------------------- */

static bool commence(const char *l, const char *p)
{
	return !strncasecmp(l, p, strlen(p));
}

static void clcc(void)
{
	int dir, st;

	if (!strcmp(e.appel, "idle"))
		return;
	dir = !strcmp(e.appel, "incoming") ? 1 : 0;
	st = !strcmp(e.appel, "active") ? 0 : !strcmp(e.appel, "dialing") ? 2
		: !strcmp(e.appel, "ringing") ? 3 : 4;
	if (e.numero[0])
		envoie("+CLCC: 1,%d,%d,0,0,\"%s\",%d", dir, st, e.numero, type_numero(e.numero));
	else
		envoie("+CLCC: 1,%d,%d,0,0", dir, st);
}

static void at(char *l)
{
	char *v;

	/* le nom seul au journal : jamais le reste (ATD porte un numéro) */
	if (!commence(l, "AT")) {
		erreur(4);
		return;
	}
	if (commence(l, "AT+BRSF=")) {
		envoie("+BRSF: %d", AG_FONCTIONS);
		ok();
	} else if (!strcasecmp(l, "AT+CIND=?")) {
		envoie("+CIND: (\"service\",(0,1)),(\"call\",(0,1)),(\"callsetup\",(0-3)),"
		       "(\"callheld\",(0-2)),(\"signal\",(0-5)),(\"roam\",(0,1)),(\"battchg\",(0-5))");
		ok();
	} else if (!strcasecmp(l, "AT+CIND?")) {
		lit_etat(&e);
		indicateurs(&e, hf.ind);
		envoie("+CIND: %d,%d,%d,%d,%d,%d,%d", hf.ind[1], hf.ind[2], hf.ind[3], hf.ind[4],
		       hf.ind[5], hf.ind[6], hf.ind[7]);
		ok();
	} else if (commence(l, "AT+CMER=")) {
		/* 3,0,0,1 : indicateurs envoyés ; 3,0,0,0 : coupés */
		v = strrchr(l, ',');
		hf.cmer = v && v[1] == '1';
		ok();
		if (!hf.slc) {
			hf.slc = true;	/* pas d'appels multiples : la liaison de service est faite */
			dit("casque : liaison de service établie");
			etat_change();
		}
	} else if (!strcasecmp(l, "AT+CHLD=?")) {
		erreur(4);	/* pas d'appels multiples (bit 0 de +BRSF à 0) */
	} else if (commence(l, "AT+CLIP=")) {
		hf.clip = l[8] == '1';
		ok();
	} else if (commence(l, "AT+CMEE=")) {
		hf.cmee = l[8] == '1';
		ok();
	} else if (commence(l, "AT+CCWA=") || commence(l, "AT+NREC=") || commence(l, "AT+VGS=")
		   || commence(l, "AT+VGM=") || commence(l, "AT+BIA=") || commence(l, "AT+XAPL=")
		   || commence(l, "AT+IPHONEACCEV=") || !strcasecmp(l, "AT+COPS=3,0")) {
		ok();
	} else if (!strcasecmp(l, "AT+COPS?")) {
		lit_etat(&e);
		envoie("+COPS: 0,0,\"%s\"", e.operateur);
		ok();
	} else if (!strcasecmp(l, "AT+CNUM")) {
		ok();	/* notre numéro ne va pas au casque */
	} else if (!strcasecmp(l, "AT+CLCC")) {
		lit_etat(&e);
		clcc();
		ok();
	} else if (!strcasecmp(l, "ATA")) {
		lit_etat(&e);
		if (strcmp(e.appel, "incoming"))
			erreur(3);
		else if (commande("answer", NULL))
			ok();
		else
			erreur(0);
	} else if (!strcasecmp(l, "AT+CHUP")) {
		lit_etat(&e);
		if (!strcmp(e.appel, "idle"))
			erreur(3);
		else if (commande("hangup", NULL))
			ok();
		else
			erreur(0);
	} else if (commence(l, "AT+VTS=")) {
		char c[2] = { l[7], 0 };

		lit_etat(&e);
		if (strcmp(e.appel, "active") || !c[0] || l[8] || !strchr("0123456789*#", c[0]))
			erreur(3);
		else if (commande("dtmf", c))
			ok();
		else
			erreur(0);
	} else if (commence(l, "ATD") || commence(l, "AT+BLDN")) {
		dit("casque : demande d'appel refusée (aucun appel lancé par un casque)");
		erreur(3);
	} else {
		erreur(4);
	}
}

/* lit la liaison RFCOMM ; faux si le casque est parti */
static bool lit_casque(void)
{
	char b[256];
	ssize_t n = recv(hf.fd, b, sizeof(b), MSG_DONTWAIT);

	if (n < 0 && (errno == EAGAIN || errno == EINTR))
		return true;
	if (n <= 0)
		return false;
	for (ssize_t i = 0; i < n; i++) {
		unsigned char c = (unsigned char)b[i];

		if (c == '\r' || c == '\n') {
			if (hf.trop_long) {
				hf.trop_long = false;
				erreur(4);
			} else if (hf.n) {
				hf.tampon[hf.n] = 0;
				at(hf.tampon);
			}
			hf.n = 0;
		} else if (c < 0x20 || c > 0x7e || hf.n >= LIGNE_MAX) {
			hf.trop_long = true;	/* rejetée en entier, jusqu'au prochain CR */
			hf.n = 0;
		} else if (!hf.trop_long) {
			hf.tampon[hf.n++] = (char)c;
		}
		if (hf.fd < 0)
			return false;
	}
	return true;
}

static void lache_casque(const char *pourquoi)
{
	if (hf.fd < 0)
		return;
	hf.slc = false;
	suit_voix();
	close(hf.fd);
	hf.fd = -1;
	hf.appareil[0] = 0;
	hf.cmer = hf.clip = hf.cmee = false;
	hf.ring_ms = 0;
	hf.n = 0;
	dit("casque : parti (%s)", pourquoi);
}

/* ---- D-Bus : le profil ------------------------------------------------------- */

/* seul bluetoothd (le propriétaire de org.bluez) nous parle */
static bool de_bluez(sd_bus_message *m)
{
	const char *s = sd_bus_message_get_sender(m);

	return s && bluez[0] && !strcmp(s, bluez);
}

static int p_release(sd_bus_message *m, void *u, sd_bus_error *er)
{
	(void)u;
	(void)er;
	if (!de_bluez(m))
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.Rejected", "non");
	lache_casque("profil rendu");
	return sd_bus_reply_method_return(m, NULL);
}

static bool adresse_du_chemin(const char *p, unsigned char *a)
{
	const char *d = strstr(p, "/dev_");
	unsigned v[6];

	if (!d || sscanf(d + 5, "%2x_%2x_%2x_%2x_%2x_%2x", &v[0], &v[1], &v[2], &v[3], &v[4], &v[5]) != 6)
		return false;
	for (int i = 0; i < 6; i++)
		a[i] = (unsigned char)v[5 - i];	/* bdaddr_t : l'octet de poids faible d'abord */
	return true;
}

static int p_nouvelle(sd_bus_message *m, void *u, sd_bus_error *er)
{
	const char *chemin;
	int fd, r;

	(void)u;
	(void)er;
	if (!de_bluez(m))
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.Rejected", "non");
	r = sd_bus_message_read(m, "oh", &chemin, &fd);
	if (r < 0)
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.InvalidArguments", "arguments");
	if (hf.fd >= 0)
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.Rejected", "un casque est déjà relié");
	if (!adresse_du_chemin(chemin, hf.bdaddr))
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.InvalidArguments", "appareil");
	hf.fd = fcntl(fd, F_DUPFD_CLOEXEC, 3);
	if (hf.fd < 0)
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.Failed", "%s", strerror(errno));
	fcntl(hf.fd, F_SETFL, fcntl(hf.fd, F_GETFL) | O_NONBLOCK);
	snprintf(hf.appareil, sizeof(hf.appareil), "%s", chemin);
	memset(hf.ind, -1, sizeof(hf.ind));
	dit("casque : relié");
	return sd_bus_reply_method_return(m, NULL);
}

static int p_deconnexion(sd_bus_message *m, void *u, sd_bus_error *er)
{
	const char *chemin = NULL;

	(void)u;
	(void)er;
	if (!de_bluez(m))
		return sd_bus_reply_method_errorf(m, "org.bluez.Error.Rejected", "non");
	sd_bus_message_read(m, "o", &chemin);
	if (chemin && !strcmp(chemin, hf.appareil))
		lache_casque("déconnexion demandée");
	return sd_bus_reply_method_return(m, NULL);
}

static const sd_bus_vtable vt_profil[] = {
	SD_BUS_VTABLE_START(0),
	SD_BUS_METHOD("Release", "", "", p_release, SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("NewConnection", "oha{sv}", "", p_nouvelle, SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_METHOD("RequestDisconnection", "o", "", p_deconnexion, SD_BUS_VTABLE_UNPRIVILEGED),
	SD_BUS_VTABLE_END
};

/* le témoin de service : posé (vrai) ou retiré (faux) */
static void temoin_service(bool oui)
{
	if (oui) {
		char dossier[512];
		int fd;

		snprintf(dossier, sizeof(dossier), "%s", opt.service);
		if (strrchr(dossier, '/')) {
			*strrchr(dossier, '/') = 0;
			mkdir(dossier, 0755);
		}
		fd = open(opt.service, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
		if (fd < 0) {
			dit("témoin %s : %s", opt.service, strerror(errno));
			return;
		}
		close(fd);
	} else if (unlink(opt.service) < 0 && errno != ENOENT) {
		dit("témoin %s : %s", opt.service, strerror(errno));
	}
}

static void enregistre(void)
{
	sd_bus_error er = SD_BUS_ERROR_NULL;
	sd_bus_message *m = NULL;
	int r;

	r = sd_bus_message_new_method_call(bus, &m, "org.bluez", "/org/bluez",
					   "org.bluez.ProfileManager1", "RegisterProfile");
	if (r >= 0)
		r = sd_bus_message_append(m, "os", CHEMIN_PROFIL, UUID_HFP_AG);
	if (r >= 0)
		r = sd_bus_message_append(m, "a{sv}", 5,
					  "Name", "s", "ztOS passerelle mains libres",
					  "Role", "s", "server",
					  "RequireAuthentication", "b", 1,
					  "RequireAuthorization", "b", 0,
					  "Version", "q", (uint16_t)0x0107);
	if (r >= 0)
		r = sd_bus_message_set_auto_start(m, 0);
	if (r >= 0)
		r = sd_bus_call(bus, m, 5000000, &er, NULL);
	sd_bus_message_unref(m);
	if (r < 0) {
		dit("profil : enregistrement refusé (%s)", er.name ? er.name : strerror(-r));
		temoin_service(false);
	} else {
		dit("profil : enregistré auprès de bluetoothd");
		temoin_service(true);
	}
	sd_bus_error_free(&er);
}

static void bluez_suit(void)
{
	const char *n = NULL;
	sd_bus_creds *c = NULL;

	bluez[0] = 0;
	if (sd_bus_get_name_creds(bus, "org.bluez", SD_BUS_CREDS_UNIQUE_NAME, &c) >= 0
	    && sd_bus_creds_get_unique_name(c, &n) >= 0)
		snprintf(bluez, sizeof(bluez), "%s", n);
	sd_bus_creds_unref(c);
	if (bluez[0])
		enregistre();
}

static int nom_change(sd_bus_message *m, void *u, sd_bus_error *er)
{
	const char *nom, *ancien, *nouveau;

	(void)u;
	(void)er;
	if (sd_bus_message_read(m, "sss", &nom, &ancien, &nouveau) < 0 || strcmp(nom, "org.bluez"))
		return 0;
	if (ancien[0]) {
		lache_casque("bluetoothd arrêté");
		bluez[0] = 0;
		temoin_service(false);	/* plus de profil : zhfp ne tient plus rien */
	}
	if (nouveau[0])
		bluez_suit();
	return 0;
}

/* ---- la boucle --------------------------------------------------------------------- */

static void arret(int s)
{
	(void)s;
	fin = 1;
}

int main(int argc, char **argv)
{
	char dossier[512];
	int ino = -1, r;

	for (int i = 1; i < argc; i++) {
		const char **cible = NULL;

		if (!strcmp(argv[i], "--session"))
			opt.session = true;
		else if (!strcmp(argv[i], "--sans-temoin"))
			opt.sans_temoin = true;
		else if (!strcmp(argv[i], "--sco-faux"))
			opt.sco_faux = true;
		else if (!strcmp(argv[i], "--etat"))
			cible = &opt.etat;
		else if (!strcmp(argv[i], "--ctl"))
			cible = &opt.ctl;
		else if (!strcmp(argv[i], "--voie"))
			cible = &opt.voie;
		else if (!strcmp(argv[i], "--batterie"))
			cible = &opt.batterie;
		else if (!strcmp(argv[i], "--temoin"))
			cible = &opt.temoin;
		else if (!strcmp(argv[i], "--service"))
			cible = &opt.service;
		else {
			fprintf(stderr, "usage : zhfp [--session] [--sans-temoin] [--etat F] [--ctl F] "
				"[--voie PROG] [--batterie F] [--temoin F] [--service F] [--sco-faux]\n");
			return 2;
		}
		if (cible) {
			if (++i >= argc)
				return 2;
			*cible = argv[i];
		}
	}
	setvbuf(stderr, NULL, _IOLBF, 0);
	if (!opt.sans_temoin && access(opt.temoin, F_OK) != 0) {
		dit("coupé : %s absent, rien n'est fait", opt.temoin);
		return 0;
	}
	signal(SIGPIPE, SIG_IGN);
	signal(SIGTERM, arret);
	signal(SIGINT, arret);
	r = opt.session ? sd_bus_open_user(&bus) : sd_bus_open_system(&bus);
	if (r < 0) {
		dit("bus : %s", strerror(-r));
		return 1;
	}
	sd_bus_add_object_vtable(bus, NULL, CHEMIN_PROFIL, "org.bluez.Profile1", vt_profil, NULL);
	sd_bus_match_signal(bus, NULL, "org.freedesktop.DBus", "/org/freedesktop/DBus",
			    "org.freedesktop.DBus", "NameOwnerChanged", nom_change, NULL);
	/* l'état de zmodemd est remplacé d'un coup (écrit à côté, renommé) */
	snprintf(dossier, sizeof(dossier), "%s", opt.etat);
	if (strrchr(dossier, '/'))
		*strrchr(dossier, '/') = 0;
	ino = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (ino < 0 || inotify_add_watch(ino, dossier, IN_MOVED_TO | IN_CLOSE_WRITE | IN_CREATE) < 0)
		dit("état de zmodemd non suivi (%s) : %s", dossier, strerror(errno));
	lit_etat(&e);
	memset(hf.ind, -1, sizeof(hf.ind));
	bluez_suit();
	if (!bluez[0])
		dit("bluetoothd absent : en attente");

	while (!fin) {
		struct pollfd p[5];
		int n = 0, att = -1, ib = -1, ii = -1, ic = -1;
		uint64_t t;

		while ((r = sd_bus_process(bus, NULL)) > 0)
			;
		if (r < 0) {
			dit("bus : %s", strerror(-r));
			break;
		}
		p[n] = (struct pollfd){ .fd = sd_bus_get_fd(bus), .events = (short)sd_bus_get_events(bus) };
		ib = n++;
		if (sd_bus_get_timeout(bus, &t) >= 0 && t != UINT64_MAX) {
			struct timespec ts;
			long long now_us;

			clock_gettime(CLOCK_MONOTONIC, &ts);
			now_us = (long long)ts.tv_sec * 1000000 + ts.tv_nsec / 1000;
			att = (long long)t > now_us ? (int)(((long long)t - now_us + 999) / 1000) : 0;
		}
		if (ino >= 0) {
			p[n] = (struct pollfd){ .fd = ino, .events = POLLIN };
			ii = n++;
		}
		if (hf.fd >= 0) {
			p[n] = (struct pollfd){ .fd = hf.fd, .events = POLLIN };
			ic = n++;
		}
		if (hf.ring_ms) {
			long long d = hf.ring_ms - ms();
			int a = d < 0 ? 0 : (int)d;

			att = att < 0 || a < att ? a : att;
		}
		/* la voix : le SCO qui s'ouvre, « voie » qui tourne (Z2) */
		if (voix == V_SCO && hf.sco >= 0 && !opt.sco_faux) {
			long long d = sco_limite - ms();
			int a = d < 0 ? 0 : (int)d;

			p[n++] = (struct pollfd){ .fd = hf.sco, .events = POLLOUT };
			att = att < 0 || a < att ? a : att;
		}
		if (voie_pid >= 0) {
			if (voie_pidfd >= 0)
				p[n++] = (struct pollfd){ .fd = voie_pidfd, .events = POLLIN };
			else
				att = att < 0 || att > 100 ? 100 : att;
		}
		if (poll(p, (nfds_t)n, att) < 0 && errno != EINTR)
			break;
		(void)ib;
		if (ii >= 0 && p[ii].revents) {
			char b[4096] __attribute__((aligned(__alignof__(struct inotify_event))));

			while (read(ino, b, sizeof(b)) > 0)
				;
			etat_change();
		}
		if (ic >= 0 && p[ic].revents && !lit_casque())
			lache_casque("liaison fermée");
		if (hf.ring_ms && ms() >= hf.ring_ms) {
			ring();
			hf.ring_ms = ms() + RING_MS;
		}
		if (voix == V_SCO || voix == V_ON || voix == V_OFF)
			suit_voix();
	}
	lache_casque("arrêt");
	voix_termine();
	temoin_service(false);
	if (bluez[0])
		sd_bus_call_method(bus, "org.bluez", "/org/bluez", "org.bluez.ProfileManager1",
				   "UnregisterProfile", NULL, NULL, "o", CHEMIN_PROFIL);
	sd_bus_flush_close_unref(bus);
	dit("arrêté");
	return 0;
}
