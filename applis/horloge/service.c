// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/horloge : la conversation avec zalarmd, par son socket
 * ($XDG_RUNTIME_DIR/zalarmd.sock, protocole dans applis/zalarmd/LISEZ-MOI.md).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Une demande : une connexion, une ligne, la réponse jusqu'à « ok » ou
 * « err », la connexion fermée. Le service est local et répond tout de
 * suite ; une attente d'une seconde au plus protège l'appli d'un service
 * figé. La connexion « watch » reste ouverte tant que l'appli est devant :
 * le service dit ce qui a changé, l'appli ne l'interroge jamais en boucle.
 */
#include <errno.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "horloge.h"

struct h_alarme h_alarmes[H_MAX_ALARMES];
int h_n_alarmes;
struct h_minuteur h_minuteurs[H_MAX_MINUTEURS];
int h_n_minuteurs;
struct h_etat h_etat;

static int fd_veille = -1;

long long h_boot_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_BOOTTIME, &ts);
	return (long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static int connecte(void)
{
	struct sockaddr_un adr = { .sun_family = AF_UNIX };
	const char *r = getenv("XDG_RUNTIME_DIR");
	int fd;

	if (!r || r[0] != '/')
		return -1;
	snprintf(adr.sun_path, sizeof(adr.sun_path), "%s/zalarmd.sock", r);
	fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
	if (fd < 0)
		return -1;
	if (connect(fd, (struct sockaddr *)&adr, sizeof(adr)) < 0) {
		close(fd);
		return -1;
	}
	return fd;
}

static bool envoie(int fd, const char *s)
{
	size_t n = strlen(s);

	while (n) {
		ssize_t w = send(fd, s, n, MSG_NOSIGNAL);

		if (w < 0 && errno == EINTR)
			continue;
		if (w <= 0)
			return false;
		s += w;
		n -= (size_t)w;
	}
	return true;
}

/*
 * Envoie `ligne` (terminée par \n) et rend chaque ligne de réponse à
 * `chaque`, jusqu'à « ok » (vrai) ou « err » (faux).
 */
static bool echange(const char *ligne, void (*chaque)(char *l, void *d), void *d, char *err, size_t taille_err)
{
	char tampon[16384];
	size_t len = 0;
	bool fini = false, bon = false;
	int fd = connecte();

	if (err && taille_err)
		snprintf(err, taille_err, "err service");
	if (fd < 0)
		return false;
	if (!envoie(fd, ligne)) {
		close(fd);
		return false;
	}
	while (!fini) {
		struct pollfd p = { .fd = fd, .events = POLLIN };
		ssize_t r;
		char *debut, *fin;

		if (poll(&p, 1, 1000) <= 0)
			break;
		r = recv(fd, tampon + len, sizeof(tampon) - 1 - len, 0);
		if (r <= 0)
			break;
		len += (size_t)r;
		tampon[len] = 0;
		debut = tampon;
		while (!fini && (fin = strchr(debut, '\n'))) {
			*fin = 0;
			if (!strcmp(debut, "ok")) {
				fini = bon = true;
			} else if (!strncmp(debut, "err", 3)) {
				fini = true;
				if (err && taille_err)
					snprintf(err, taille_err, "%s", debut);
			} else if (chaque) {
				chaque(debut, d);
			}
			debut = fin + 1;
		}
		len = strlen(debut);
		memmove(tampon, debut, len + 1);
		if (len == sizeof(tampon) - 1)
			len = 0;
	}
	close(fd);
	return bon;
}

/* les %XX d'une valeur reçue */
static void deschappe(char *s)
{
	char *d = s;

	for (; *s; s++) {
		unsigned v;

		if (*s == '%' && s[1] && s[2] && sscanf(s + 1, "%2x", &v) == 1 && v) {
			*d++ = (char)v;
			s += 2;
		} else {
			*d++ = *s;
		}
	}
	*d = 0;
}

/* la valeur de `cle` dans « a=1|b=2 », copiée et déséchappée ; "" si absente */
static void valeur(const char *ligne, const char *cle, char *out, size_t n)
{
	size_t l = strlen(cle);
	const char *p = ligne;

	out[0] = 0;
	while (p && *p) {
		if (!strncmp(p, cle, l) && p[l] == '=') {
			const char *fin = strchr(p + l + 1, '|');
			size_t k = fin ? (size_t)(fin - p - l - 1) : strlen(p + l + 1);

			if (k >= n)
				k = n - 1;
			memcpy(out, p + l + 1, k);
			out[k] = 0;
			deschappe(out);
			return;
		}
		p = strchr(p, '|');
		if (p)
			p++;
	}
}

static long long entier(const char *ligne, const char *cle)
{
	char v[32];

	valeur(ligne, cle, v, sizeof(v));
	return atoll(v);
}

size_t h_echappe(const char *src, char *dst, size_t taille)
{
	static const char hex[] = "0123456789ABCDEF";
	size_t n = 0;

	for (; *src && n + 4 < taille; src++) {
		unsigned char c = (unsigned char)*src;

		if (c == '|' || c == '%' || c < 0x20 || c == 0x7f) {
			dst[n++] = '%';
			dst[n++] = hex[c >> 4];
			dst[n++] = hex[c & 15];
		} else {
			dst[n++] = (char)c;
		}
	}
	dst[n] = 0;
	return n;
}

static void ligne_status(char *l, void *d)
{
	(void)d;
	h_etat.heure_sure = entier(l, "heure_sure") != 0;
	h_etat.prochaine = entier(l, "prochaine");
	valeur(l, "sonne", h_etat.sonne, sizeof(h_etat.sonne));
	valeur(l, "reveil", h_etat.reveil, sizeof(h_etat.reveil));
}

static void ligne_alarme(char *l, void *d)
{
	struct h_alarme *a;
	char proprio[32];

	(void)d;
	valeur(l, "proprio", proprio, sizeof(proprio));
	if (strcmp(proprio, "zthorloge") || h_n_alarmes >= H_MAX_ALARMES)
		return;	/* les échéances d'une autre appli ne sont pas montrées ici */
	a = &h_alarmes[h_n_alarmes++];
	memset(a, 0, sizeof(*a));
	a->id = entier(l, "id");
	a->h = (int)entier(l, "h");
	a->m = (int)entier(l, "m");
	a->jours = (int)entier(l, "jours");
	a->date = (int)entier(l, "date");
	valeur(l, "libelle", a->libelle, sizeof(a->libelle));
	valeur(l, "son", a->son, sizeof(a->son));
	a->vib = (int)entier(l, "vib");
	a->report = (int)entier(l, "report");
	a->active = (int)entier(l, "active");
	a->sonne = (int)entier(l, "sonne");
	a->prochaine = entier(l, "prochaine");
	a->reporte = entier(l, "reporte");
}

static void ligne_minuteur(char *l, void *d)
{
	struct h_minuteur *m;

	(void)d;
	if (h_n_minuteurs >= H_MAX_MINUTEURS)
		return;
	m = &h_minuteurs[h_n_minuteurs++];
	memset(m, 0, sizeof(*m));
	m->id = entier(l, "id");
	valeur(l, "libelle", m->libelle, sizeof(m->libelle));
	m->duree = (int)entier(l, "duree");
	m->etat = (int)entier(l, "etat");
	m->restant_ms = entier(l, "restant_ms");
	m->fin_boot_ms = entier(l, "fin_boot_ms");
	m->fin = entier(l, "fin");
}

static int par_heure(const void *x, const void *y)
{
	const struct h_alarme *a = x, *b = y;

	return (a->h * 60 + a->m) - (b->h * 60 + b->m);
}

bool h_service_charge(void)
{
	if (h_exemple)
		return true;
	h_n_alarmes = h_n_minuteurs = 0;
	h_etat.joint = echange("status\n", ligne_status, NULL, NULL, 0)
		&& echange("list proprio=zthorloge\n", ligne_alarme, NULL, NULL, 0)
		&& echange("timer list\n", ligne_minuteur, NULL, NULL, 0);
	if (!h_etat.joint) {
		h_n_alarmes = h_n_minuteurs = 0;
		snprintf(h_etat.sonne, sizeof(h_etat.sonne), "0");
	}
	qsort(h_alarmes, (size_t)h_n_alarmes, sizeof(h_alarmes[0]), par_heure);
	return h_etat.joint;
}

static void premiere(char *l, void *d)
{
	char **sortie = d;

	if (sortie[0] && !sortie[0][0])
		snprintf(sortie[0], (size_t)(uintptr_t)sortie[1], "%s", l);
}

bool h_service_demande(char *rep, size_t taille, const char *fmt, ...)
{
	char ligne[2048];
	void *d[2] = { rep, (void *)(uintptr_t)taille };
	va_list ap;
	int n;

	if (rep && taille)
		rep[0] = 0;
	if (h_exemple)
		return true;
	va_start(ap, fmt);
	n = vsnprintf(ligne, sizeof(ligne) - 1, fmt, ap);
	va_end(ap);
	if (n < 0 || n >= (int)sizeof(ligne) - 1)
		return false;
	ligne[n] = '\n';
	ligne[n + 1] = 0;
	{
		char err[96];
		bool bon = echange(ligne, rep ? premiere : NULL, d, err, sizeof(err));

		if (!bon && rep && taille)
			snprintf(rep, taille, "%s", err);
		return bon;
	}
}

static void veille_lit(int fd, void *data)
{
	char t[512];
	ssize_t r = recv(fd, t, sizeof(t) - 1, MSG_DONTWAIT);

	(void)data;
	if (r <= 0) {
		/* le service est parti (au repos, ou relancé) : on ne suit plus */
		zmc_watch_fd(fd, NULL, NULL);
		close(fd);
		fd_veille = -1;
		h_rafraichit();
		return;
	}
	t[r] = 0;
	if (strstr(t, "changed"))
		h_rafraichit();
}

void h_service_veille(bool oui)
{
	if (h_exemple)
		return;
	if (oui && fd_veille < 0) {
		fd_veille = connecte();
		if (fd_veille >= 0 && envoie(fd_veille, "watch\n"))
			zmc_watch_fd(fd_veille, veille_lit, NULL);
		else if (fd_veille >= 0) {
			close(fd_veille);
			fd_veille = -1;
		}
	} else if (!oui && fd_veille >= 0) {
		zmc_watch_fd(fd_veille, NULL, NULL);
		close(fd_veille);
		fd_veille = -1;
	}
}

struct h_alarme *h_alarme_par_id(long long id)
{
	for (int i = 0; i < h_n_alarmes; i++)
		if (h_alarmes[i].id == id)
			return &h_alarmes[i];
	return NULL;
}

struct h_minuteur *h_minuteur_par_id(long long id)
{
	for (int i = 0; i < h_n_minuteurs; i++)
		if (h_minuteurs[i].id == id)
			return &h_minuteurs[i];
	return NULL;
}
