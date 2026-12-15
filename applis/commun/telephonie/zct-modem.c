// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zct : le contrat avec zmodemd, côté applis. L'état publié (clé=valeur,
 * remplacé par rename) se suit par inotify, sans relecture périodique ; les
 * commandes partent sur le tube de la session, sans attendre ; le code PIN
 * de la carte a son tube à part et n'est gardé nulle part.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <ctype.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/wait.h>
#include <unistd.h>

#include "zct-interne.h"

static const char *chemin_etat(const char *chemin)
{
	const char *env = getenv("ZT_CELL_STATUS");
	if (chemin && chemin[0])
		return chemin;
	return env && env[0] ? env : ZCT_MODEM_ETAT;
}

void zct_modem_lire(struct zct_modem *m, const char *chemin)
{
	char ligne[256];
	FILE *f = fopen(chemin_etat(chemin), "re");
	memset(m, 0, sizeof(*m));
	m->sim_essais = -1;
	snprintf(m->appel, sizeof(m->appel), "idle");
	if (!f)
		return;
	m->present = true;
	while (fgets(ligne, sizeof(ligne), f)) {
		char *v = strchr(ligne, '=');
		if (!v)
			continue;
		*v++ = 0;
		v[strcspn(v, "\r\n")] = 0;
#define TXT(cle, champ) if (!strcmp(ligne, cle)) zct__copie(m->champ, sizeof(m->champ), v)
		TXT("modem", modem);
		TXT("sim", sim);
		TXT("operator", operateur);
		TXT("tech", tech);
		TXT("call", appel);
		TXT("call_number", appel_numero);
		TXT("call_result", appel_resultat);
		TXT("sim_pin", sim_pin);
		TXT("sim_country", pays);
		TXT("call_path", chemin_appel);
		TXT("ecc", ecc);
#undef TXT
		if (!strcmp(ligne, "mcc") && !m->pays[0])
			zct__copie(m->pays, sizeof(m->pays), v);
		if (!strcmp(ligne, "bars"))
			m->barres = atoi(v);
		if (!strcmp(ligne, "registered"))
			m->enregistre = atoi(v) != 0 || !strcmp(v, "yes") || !strcmp(v, "true");
		if (!strcmp(ligne, "airplane"))
			m->avion = atoi(v) != 0 || !strcmp(v, "on") || !strcmp(v, "yes");
		if (!strcmp(ligne, "sim_retries") && v[0])
			m->sim_essais = atoi(v);
		if (!strcmp(ligne, "sms_jeton"))
			m->sms_jeton = !strcmp(v, "1");
	}
	fclose(f);
	if (!m->appel[0])
		snprintf(m->appel, sizeof(m->appel), "idle");
}

static bool ecrire_tube(const char *tube, const char *ligne, size_t n)
{
	int fd = open(tube, O_WRONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0)
		return false;	/* personne ne lit : zmodemd n'est pas là */
	bool ok = write(fd, ligne, n) == (ssize_t)n;
	close(fd);
	return ok;
}

static const char *chemin_tube(const char *tube)
{
	const char *env = getenv("ZT_CELL_CTL");
	if (tube && tube[0])
		return tube;
	return env && env[0] ? env : ZCT_MODEM_TUBE;
}

bool zct_modem_dire(const char *tube, const char *fmt, ...)
{
	char ligne[4096];
	va_list ap;
	va_start(ap, fmt);
	int n = vsnprintf(ligne, sizeof(ligne) - 1, fmt, ap);
	va_end(ap);
	/* zmodemd écarte une ligne de plus de 4 096 octets : ne pas l'envoyer coupée */
	if (n <= 0 || n >= (int)sizeof(ligne) - 1)
		return false;
	for (int i = 0; i < n; i++)
		if ((unsigned char)ligne[i] < 0x20 || ligne[i] == 0x7f)
			return false;	/* une commande par ligne, sans caractère de contrôle */
	ligne[n++] = '\n';
	return ecrire_tube(chemin_tube(tube), ligne, (size_t)n);
}

/* Ce qui part au modem : chiffres, +, *, # ; rien d'autre n'entre dans une commande. */
static bool numero_net(char *out, size_t n, const char *numero)
{
	size_t o = 0;
	if (!zct_composable(numero))
		return false;
	for (; *numero && o + 1 < n; numero++)
		if (isdigit((unsigned char)*numero) || *numero == '+' || *numero == '*' || *numero == '#')
			out[o++] = *numero;
	out[o] = 0;
	return o > 0;
}

bool zct_modem_appeler(const char *tube, const char *numero)
{
	char net[48];
	return numero_net(net, sizeof(net), numero) && zct_modem_dire(tube, "call %s", net);
}

bool zct_modem_sms(const char *tube, const char *numero, const char *texte, const char *jeton)
{
	char net[48], *plat;
	size_t cap;
	bool ok;
	if (!numero_net(net, sizeof(net), numero) || !texte || !texte[0])
		return false;
	cap = strlen(texte) * 2 + 8;
	plat = malloc(cap);
	if (!plat)
		return false;
	zct_echapper(plat, cap, texte);
	if (jeton && jeton[0])
		ok = zct_modem_dire(tube, "smsj %s %s %s", jeton, net, plat);
	else
		ok = zct_modem_dire(tube, "smse %s %s", net, plat);
	free(plat);
	return ok;
}

bool zct_modem_pin(const char *tube, const char *code)
{
	char ligne[16];
	size_t l = code ? strlen(code) : 0;
	const char *env = getenv("ZT_CELL_PIN");
	bool ok;
	if (l < 4 || l > 8 || strspn(code, "0123456789") != l)
		return false;
	if (!tube || !tube[0])
		tube = env && env[0] ? env : ZCT_MODEM_TUBE_PIN;
	int n = snprintf(ligne, sizeof(ligne), "pin %s\n", code);
	ok = ecrire_tube(tube, ligne, (size_t)n);
	explicit_bzero(ligne, sizeof(ligne));	/* le code ne reste pas en mémoire */
	return ok;
}

int zct_modem_fd(const char *chemin)
{
	char dossier[300];
	int fd;
	snprintf(dossier, sizeof(dossier), "%s", chemin_etat(chemin));
	char *b = strrchr(dossier, '/');
	if (!b || b == dossier)
		return -1;
	*b = 0;
	fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
	if (fd < 0)
		return -1;
	/* l'état est remplacé par rename ; un banc peut aussi le réécrire en place */
	if (inotify_add_watch(fd, dossier, IN_MOVED_TO | IN_CLOSE_WRITE | IN_CREATE) < 0) {
		close(fd);
		return -1;
	}
	return fd;
}

bool zct_modem_change(int fd)
{
	char tampon[2048];
	bool change = false;
	if (fd < 0)
		return false;
	while (read(fd, tampon, sizeof(tampon)) > 0)
		change = true;
	return change;
}


/* La liste des numéros d'urgence. RÉFÉRENCE : NUMEROS de
 * kernel/beyond1lte/modem/zmodemd/zims_urgence.py (shell 15 : c'est zmodemd qui
 * décide qu'un appel est d'urgence). Cette copie la suit, numéro pour numéro ;
 * scripts/test-urgences-s21.sh casse si les deux divergent.
 * Ne pas changer l'une sans l'autre. */
static const char *const urgences[] = {
	/* URGENCES : début */
	"112", "911", "15", "17", "18", "114", "115", "119", "191", "196", "197",
	/* URGENCES : fin */
	NULL
};

const char *const *zct_urgences(void)
{
	return urgences;
}

bool zct_urgence(const char *numero)
{
	char net[16];
	size_t o = 0;
	if (!numero)
		return false;
	for (; *numero && o + 1 < sizeof(net); numero++) {
		if (isdigit((unsigned char)*numero))
			net[o++] = *numero;
		else if (*numero != ' ')
			return false;
	}
	net[o] = 0;
	for (int i = 0; urgences[i]; i++)
		if (!strcmp(net, urgences[i]))
			return true;
	return false;
}

bool zct_urgence_carte(const char *numero, const struct zct_modem *m)
{
	char net[16], liste[sizeof(m->ecc) + 2];
	size_t o = 0;
	if (zct_urgence(numero))
		return true;
	if (!numero || !m || !m->ecc[0])
		return false;
	for (; *numero && o + 1 < sizeof(net); numero++)
		if (*numero != ' ')
			net[o++] = *numero;
	net[o] = 0;
	if (!o || strspn(net, "0123456789") != o)
		return false;
	/* « ,112,999, » : chaque numéro de la carte entre deux virgules */
	snprintf(liste, sizeof(liste), ",%s,", m->ecc);
	char cherche[20];
	snprintf(cherche, sizeof(cherche), ",%s,", net);
	return strstr(liste, cherche) != NULL;
}
