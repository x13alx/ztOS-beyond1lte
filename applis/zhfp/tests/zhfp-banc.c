// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zhfp-banc : le banc de zhfp (shell 16, suite 1). Un faux bluetoothd sur le
 * bus de session (org.bluez, ProfileManager1), le vrai zhfp lancé ici, et un
 * faux casque : l'autre bout d'une paire de sockets donnée à zhfp par
 * Profile1.NewConnection. Faux zmodemd : un fichier d'état remplacé d'un coup
 * et un tube lu ici. Faux son : le programme « voie » du dossier, qui note
 * ses arguments et rend le code écrit dans voie.code.
 *
 *   zhfp-banc ZHFP DOSSIER      (sous dbus-run-session ; scripts/test-s16-zhfp.sh)
 *
 * Aucune adresse ni aucun numéro réels : 02:00:00:00:00:01, +33600000000.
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
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <systemd/sd-bus.h>

#define APPAREIL "/org/bluez/hci0/dev_02_00_00_00_00_01"
#define PROFIL   "/org/zrn/zhfp/profil"
#define NUMERO   "+33600000000"

static sd_bus *b;
static const char *D;
static char zhfp_nom[64], profil_chemin[128], profil_uuid[64], profil_role[16];
static int enregistrements, desenregistrements, nok, nko;
static int casque = -1, ctl = -1;
static char recu[16384];
static size_t nrecu;
static char tube[4096];
static size_t ntube;

static void ok(bool c, const char *fmt, ...)
{
	va_list ap;

	printf(c ? "OK  " : "KO  ");
	va_start(ap, fmt);
	vprintf(fmt, ap);
	va_end(ap);
	printf("\n");
	if (c)
		nok++;
	else
		nko++;
	fflush(stdout);
}

static long long ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return (long long)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

/* ---- faux bluetoothd ---------------------------------------------------------- */

static int pm_register(sd_bus_message *m, void *u, sd_bus_error *e)
{
	const char *chemin, *uuid;

	(void)u;
	(void)e;
	sd_bus_message_read(m, "os", &chemin, &uuid);
	snprintf(profil_chemin, sizeof(profil_chemin), "%s", chemin);
	snprintf(profil_uuid, sizeof(profil_uuid), "%s", uuid);
	snprintf(zhfp_nom, sizeof(zhfp_nom), "%s", sd_bus_message_get_sender(m));
	sd_bus_message_enter_container(m, 'a', "{sv}");
	while (sd_bus_message_enter_container(m, 'e', "sv") > 0) {
		const char *cle, *v;

		sd_bus_message_read(m, "s", &cle);
		if (!strcmp(cle, "Role") && sd_bus_message_read(m, "v", "s", &v) >= 0)
			snprintf(profil_role, sizeof(profil_role), "%s", v);
		else
			sd_bus_message_skip(m, "v");
		sd_bus_message_exit_container(m);
	}
	enregistrements++;
	return sd_bus_reply_method_return(m, NULL);
}

static int pm_unregister(sd_bus_message *m, void *u, sd_bus_error *e)
{
	(void)u;
	(void)e;
	desenregistrements++;
	return sd_bus_reply_method_return(m, NULL);
}

static const sd_bus_vtable vt_pm[] = {
	SD_BUS_VTABLE_START(0),
	SD_BUS_METHOD("RegisterProfile", "osa{sv}", "", pm_register, 0),
	SD_BUS_METHOD("UnregisterProfile", "o", "", pm_unregister, 0),
	SD_BUS_VTABLE_END
};

static void pompe(int duree)
{
	long long fin = ms() + duree;

	while (ms() < fin) {
		if (sd_bus_process(b, NULL) > 0)
			continue;
		sd_bus_wait(b, 20000);
	}
}

/* ---- faux casque ---------------------------------------------------------------- */

static void lit_casque(int duree)
{
	long long fin = ms() + duree;

	while (ms() < fin) {
		struct pollfd p = { .fd = casque, .events = POLLIN };

		sd_bus_process(b, NULL);
		if (poll(&p, 1, 20) > 0) {
			ssize_t n = recv(casque, recu + nrecu, sizeof(recu) - 1 - nrecu, MSG_DONTWAIT);

			if (n > 0) {
				nrecu += (size_t)n;
				recu[nrecu] = 0;
			}
		}
	}
}

static void lit_tube(void)
{
	ssize_t n;

	while ((n = read(ctl, tube + ntube, sizeof(tube) - 1 - ntube)) > 0) {
		ntube += (size_t)n;
		tube[ntube] = 0;
	}
}

static void vide(void)
{
	nrecu = 0;
	recu[0] = 0;
	lit_tube();
	ntube = 0;
	tube[0] = 0;
}

/* envoie une commande, attend que la réponse contienne « attendu » (1,5 s au plus) */
static bool dit(const char *cmd, const char *attendu)
{
	char l[1024];
	long long fin = ms() + 1500;

	snprintf(l, sizeof(l), "%s\r", cmd);
	if (send(casque, l, strlen(l), MSG_NOSIGNAL) < 0)
		return false;
	while (ms() < fin) {
		lit_casque(30);
		if (attendu && strstr(recu, attendu))
			return true;
	}
	return !attendu;
}

static bool attend(const char *motif, int duree)
{
	long long fin = ms() + duree;

	while (ms() < fin) {
		lit_casque(30);
		if (strstr(recu, motif))
			return true;
	}
	return false;
}

/* ---- faux zmodemd, faux son ----------------------------------------------------- */

static void etat(const char *appel, const char *numero)
{
	char chemin[600], neuf[610];
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/run/status", D);
	snprintf(neuf, sizeof(neuf), "%s.new", chemin);
	f = fopen(neuf, "w");
	fprintf(f, "modem=en ligne\nsim=ready\noperator=Essai \"FR\"\nbars=4\nregistered=home\n"
		"call=%s\ncall_number=%s\ncall_result=\nvolte=off\n", appel, numero);
	fclose(f);
	rename(neuf, chemin);
}

/* la durée de la fausse « voie », en secondes (revue Z2 : une voie lente) */
static void delai_voie(int s)
{
	char chemin[600];
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/voie.delai", D);
	f = fopen(chemin, "w");
	fprintf(f, "%d\n", s);
	fclose(f);
}

static void code_voie(int c)
{
	char chemin[600];
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/voie.code", D);
	f = fopen(chemin, "w");
	fprintf(f, "%d\n", c);
	fclose(f);
}

static bool fichier_contient(const char *nom, const char *motif)
{
	char chemin[600], t[16384];
	size_t n;
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/%s", D, nom);
	f = fopen(chemin, "r");
	if (!f)
		return false;
	n = fread(t, 1, sizeof(t) - 1, f);
	fclose(f);
	t[n] = 0;
	return strstr(t, motif) != NULL;
}

static int lignes(const char *nom)
{
	char chemin[600];
	int c, n = 0;
	FILE *f;

	snprintf(chemin, sizeof(chemin), "%s/%s", D, nom);
	f = fopen(chemin, "r");
	if (!f)
		return 0;
	while ((c = fgetc(f)) != EOF)
		n += c == '\n';
	fclose(f);
	return n;
}

/* donne une liaison neuve à zhfp ; rend l'erreur D-Bus ou NULL */
static const char *relie(sd_bus *par, int *bout)
{
	static char nom_err[128];
	sd_bus_error e = SD_BUS_ERROR_NULL;
	int sv[2], r;

	socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sv);
	r = sd_bus_call_method(par, zhfp_nom, PROFIL, "org.bluez.Profile1", "NewConnection",
			       &e, NULL, "oha{sv}", APPAREIL, sv[0], 0);
	close(sv[0]);
	if (r < 0) {
		snprintf(nom_err, sizeof(nom_err), "%s", e.name ? e.name : "?");
		sd_bus_error_free(&e);
		close(sv[1]);
		return nom_err;
	}
	*bout = sv[1];
	return NULL;
}

int main(int argc, char **argv)
{
	char arg_etat[600], arg_ctl[600], arg_voie[600], arg_bat[600], log[600], arg_svc[600];
	const char *err;
	pid_t z;
	int st;

	if (argc != 3) {
		fprintf(stderr, "usage : zhfp-banc ZHFP DOSSIER\n");
		return 2;
	}
	D = argv[2];
	if (sd_bus_open_user(&b) < 0 || sd_bus_request_name(b, "org.bluez", 0) < 0) {
		fprintf(stderr, "pas de bus privé (dbus-run-session)\n");
		return 2;
	}
	sd_bus_add_object_vtable(b, NULL, "/org/bluez", "org.bluez.ProfileManager1", vt_pm, NULL);
	snprintf(arg_etat, sizeof(arg_etat), "%s/run/status", D);
	snprintf(arg_ctl, sizeof(arg_ctl), "%s/ctl", D);
	snprintf(arg_voie, sizeof(arg_voie), "%s/voie", D);
	snprintf(arg_bat, sizeof(arg_bat), "%s/capacite", D);
	snprintf(log, sizeof(log), "%s/zhfp.log", D);
	snprintf(arg_svc, sizeof(arg_svc), "%s/run-zhfp/en-service", D);
	etat("idle", "");
	code_voie(0);
	mkfifo(arg_ctl, 0600);
	ctl = open(arg_ctl, O_RDWR | O_NONBLOCK | O_CLOEXEC);

	/* le témoin : sans lui, rien */
	z = fork();
	if (z == 0) {
		int fd = open(log, O_WRONLY | O_CREAT | O_APPEND, 0600);

		dup2(fd, 2);
		execl(argv[1], argv[1], "--session", "--temoin", "/nulle-part/hfp.on",
		      "--service", arg_svc, (char *)NULL);
		_exit(127);
	}
	waitpid(z, &st, 0);
	ok(WIFEXITED(st) && WEXITSTATUS(st) == 0 && fichier_contient("zhfp.log", "coupé"),
	   "sans témoin : zhfp sort tout de suite (code 0), « coupé »");
	pompe(200);
	ok(enregistrements == 0, "sans témoin : aucun profil enregistré");
	ok(access(arg_svc, F_OK) != 0, "sans témoin : pas de /run/zhfp/en-service (revue Z1)");

	z = fork();
	if (z == 0) {
		int fd = open(log, O_WRONLY | O_CREAT | O_APPEND, 0600);

		dup2(fd, 2);
		execl(argv[1], argv[1], "--session", "--sans-temoin", "--sco-faux", "--etat", arg_etat,
		      "--ctl", arg_ctl, "--voie", arg_voie, "--batterie", arg_bat,
		      "--service", arg_svc, (char *)NULL);
		_exit(127);
	}
	for (int i = 0; i < 100 && !enregistrements; i++)
		pompe(50);
	ok(enregistrements == 1, "profil enregistré auprès de bluetoothd");
	for (int i = 0; i < 40 && access(arg_svc, F_OK) != 0; i++)
		pompe(25);
	ok(access(arg_svc, F_OK) == 0, "témoin /run/zhfp/en-service posé après l'enregistrement (revue Z1)");
	ok(!strcmp(profil_uuid, "0000111f-0000-1000-8000-00805f9b34fb"), "UUID : HFP passerelle (0x111f)");
	ok(!strcmp(profil_chemin, PROFIL) && !strcmp(profil_role, "server"), "chemin du profil, rôle « server »");

	/* un intrus sur le bus ne relie rien */
	{
		sd_bus *intrus = NULL;
		int bout = -1;

		sd_bus_open_user(&intrus);
		err = relie(intrus, &bout);
		ok(err && strstr(err, "Rejected"), "NewConnection d'un autre que bluetoothd : refusée (%s)", err ? err : "acceptée");
		sd_bus_flush_close_unref(intrus);
	}

	err = relie(b, &casque);
	ok(!err, "NewConnection de bluetoothd : acceptée");
	if (err)
		goto fin;
	{
		int autre = -1;

		err = relie(b, &autre);
		ok(err && strstr(err, "Rejected"), "second casque pendant le premier : refusé");
	}

	/* liaison de service */
	ok(dit("AT+BRSF=191", "+BRSF: 352") && strstr(recu, "OK"), "AT+BRSF : +BRSF: 352 (rejet, état détaillé, erreurs étendues) puis OK");
	vide();
	ok(dit("AT+CIND=?", "OK") && strstr(recu, "(\"call\",(0,1))") && strstr(recu, "(\"battchg\",(0-5))"),
	   "AT+CIND=? : les sept indicateurs");
	vide();
	ok(dit("AT+CIND?", "OK") && strstr(recu, "+CIND: 1,0,0,0,4,0,3"),
	   "AT+CIND? : service 1, pas d'appel, signal 4, batterie 3 (65 %%)");
	vide();
	ok(dit("AT+CMER=3,0,0,1", "OK"), "AT+CMER : OK, liaison de service établie");
	ok(dit("AT+CLIP=1", "OK"), "AT+CLIP=1 : OK");
	ok(dit("AT+CMEE=1", "OK"), "AT+CMEE=1 : OK");
	vide();
	ok(dit("AT+CHLD=?", "+CME ERROR: 4"), "AT+CHLD=? : refusé (pas d'appels multiples)");
	vide();
	ok(dit("AT+COPS?", "OK") && strstr(recu, "+COPS: 0,0,\"Essai FR\""), "AT+COPS? : l'opérateur, sans guillemet venu de l'état");
	vide();
	ok(dit("ATA", "+CME ERROR: 3"), "ATA sans appel : refusé (CME 3)");
	ok(dit("AT+CHUP", "+CME ERROR: 3"), "AT+CHUP sans appel : refusé");
	lit_tube();
	ok(ntube == 0, "rien dans le tube de zmodemd");

	/* appel entrant */
	vide();
	etat("incoming", NUMERO);
	ok(attend("+CIEV: 3,1", 1500), "appel entrant : +CIEV: 3,1 (callsetup)");
	ok(attend("RING", 1500) && attend("+CLIP: \"" NUMERO "\",145", 1500), "RING et +CLIP avec le numéro (type 145)");
	vide();
	ok(attend("RING", 4000), "RING répété (toutes les 3 s)");
	vide();
	ok(dit("AT+CLCC", "OK") && strstr(recu, "+CLCC: 1,1,4,0,0,\"" NUMERO "\",145"), "AT+CLCC : appel entrant, qui sonne, son numéro");
	vide();
	ok(dit("ATA", "OK"), "ATA pendant que ça sonne : OK");
	usleep(100000);
	lit_tube();
	ok(!strcmp(tube, "answer\n"), "le tube de zmodemd reçoit « answer » (vu : « %.*s »)", (int)strcspn(tube, "\n"), tube);

	/* décroché */
	vide();
	etat("active", NUMERO);
	ok(attend("+CIEV: 2,1", 1500) && attend("+CIEV: 3,0", 1500), "appel en cours : +CIEV: 2,1 puis 3,0");
	usleep(300000);
	ok(fichier_contient("voie.log", "voie on") && lignes("voie.log") == 1, "voix au casque : « zson-bt-appel voie on », une fois");
	vide();
	ok(dit("AT+VTS=5", "OK"), "AT+VTS=5 en cours d'appel : OK");
	usleep(100000);
	lit_tube();
	ok(!strcmp(tube, "dtmf 5\n"), "le tube reçoit « dtmf 5 »");
	vide();
	ok(dit("AT+VTS=55", "+CME ERROR: 3") && dit("AT+VTS=x", "+CME ERROR: 3"), "AT+VTS avec plus d'une touche ou une touche fausse : refusé");
	vide();
	ok(dit("ATD0612345678;", "+CME ERROR: 3") && dit("AT+BLDN", "+CME ERROR: 3"), "ATD et AT+BLDN : refusés (aucun appel lancé par un casque)");
	usleep(100000);
	lit_tube();
	ok(ntube == 0, "rien de composé dans le tube");
	vide();
	ok(dit("AT+CHUP", "OK"), "AT+CHUP en cours d'appel : OK");
	usleep(100000);
	lit_tube();
	ok(!strcmp(tube, "hangup\n"), "le tube reçoit « hangup »");

	/* fin d'appel */
	vide();
	etat("idle", "");
	ok(attend("+CIEV: 2,0", 1500), "fin d'appel : +CIEV: 2,0");
	usleep(300000);
	ok(fichier_contient("voie.log", "voie off") && lignes("voie.log") == 2, "voix rendue : « voie off », après « voie on »");

	/* entrées hostiles */
	vide();
	{
		char long_[700];

		memset(long_, 'A', sizeof(long_) - 1);
		long_[sizeof(long_) - 1] = 0;
		ok(dit(long_, "+CME ERROR: 4"), "ligne de 699 octets : rejetée en entier");
	}
	vide();
	ok(dit("AT+CIND?\x01\x02", "+CME ERROR: 4"), "octets de contrôle : ligne rejetée");
	vide();
	ok(dit("AT+CIND?", "+CIND:"), "après les deux : la liaison répond toujours");
	vide();
	ok(dit("AT+ZZZ", "+CME ERROR: 4") && dit("bonjour", "+CME ERROR: 4"), "commande inconnue, texte sans AT : refusés");

	/* la voie du son refusée : l'appel reste à l'écouteur, pas de « voie off » sans « voie on » réussi */
	code_voie(1);
	etat("active", NUMERO);
	usleep(500000);
	etat("idle", "");
	usleep(500000);
	ok(lignes("voie.log") == 3, "voie refusée (code 1) : un seul essai, pas de « voie off » après (vu %d lignes)", lignes("voie.log"));
	code_voie(0);

	/* Z2 : une « voie » lente (1 s) ne bloque pas la boucle */
	delai_voie(1);
	{
		long long t0;
		int avant = lignes("voie.log");

		vide();
		etat("active", NUMERO);
		usleep(150000);
		t0 = ms();
		ok(dit("AT+CIND?", "+CIND:") && ms() - t0 < 500,
		   "Z2 pendant « voie on » (1 s) : AT+CIND? servi en %lld ms", ms() - t0);
		usleep(1500000);
		ok(lignes("voie.log") == avant + 1 && fichier_contient("zhfp.log", "voix : au casque"),
		   "Z2 « voie on » lente finie : voix au casque");
		vide();
		etat("idle", "");
		usleep(150000);
		t0 = ms();
		ok(dit("AT+CLCC", "OK") && ms() - t0 < 500,
		   "Z2 pendant « voie off » (1 s) : AT+CLCC servi en %lld ms", ms() - t0);
		usleep(1500000);
		ok(lignes("voie.log") == avant + 2, "Z2 « voie off » lente finie");
	}
	delai_voie(0);

	/* Z4 : capacité illisible : la dernière valeur lue (65 % : 3), jamais « pleine » */
	{
		char cap[600];

		snprintf(cap, sizeof(cap), "%s/capacite", D);
		unlink(cap);
		vide();
		ok(dit("AT+CIND?", "OK") && strstr(recu, "+CIND: 1,0,0,0,4,0,3"),
		   "Z4 capacité illisible : battchg garde 3, pas 5");
	}

	/* déconnexion demandée par bluetoothd */
	{
		sd_bus_error e = SD_BUS_ERROR_NULL;
		char c;
		ssize_t n;

		sd_bus_call_method(b, zhfp_nom, PROFIL, "org.bluez.Profile1", "RequestDisconnection",
				   &e, NULL, "o", APPAREIL);
		sd_bus_error_free(&e);
		usleep(200000);
		/* ce qui restait à lire (les +CIEV d'avant), puis la fin de la liaison */
		do
			n = recv(casque, &c, 1, MSG_DONTWAIT);
		while (n > 0);
		ok(n == 0, "RequestDisconnection : la liaison est fermée");
		close(casque);
		casque = -1;
		err = relie(b, &casque);
		ok(!err, "un casque se relie de nouveau après");
	}
	ok(!fichier_contient("zhfp.log", "600000000"), "le numéro n'est jamais au journal de zhfp");

fin:
	kill(z, SIGTERM);
	for (int i = 0; i < 40; i++) {
		pompe(50);
		if (waitpid(z, &st, WNOHANG) == z)
			break;
	}
	ok(WIFEXITED(st) && WEXITSTATUS(st) == 0, "arrêt par SIGTERM : code 0");
	ok(desenregistrements == 1, "profil rendu à bluetoothd à l'arrêt");
	ok(access(arg_svc, F_OK) != 0, "témoin /run/zhfp/en-service retiré à l'arrêt (revue Z1)");
	printf("== %d OK, %d KO\n", nok, nko);
	return nko != 0;
}
