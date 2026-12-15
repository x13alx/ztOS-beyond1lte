// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : petits utilitaires (voir zc-util.h) : chemins XDG,
 * dossiers, écriture atomique, lecture d'un fichier, pliage de recherche,
 * comparaison de noms, lancement d'un programme.
 * Ni le cœur, ni cairo, ni GLib : un démon s'y lie. Ce qui passe par la
 * langue (taille, date, durée) est dans zc-util-langue.c, qui demande le
 * cœur (ztlang).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pwd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include "zc-util.h"
#include "zc-tri.h"

/* ---- chemins ---- */

static const char *maison(void)
{
	const char *h = getenv("HOME");
	if (h && h[0] == '/')
		return h;
	struct passwd *pw = getpwuid(getuid());
	return pw && pw->pw_dir && pw->pw_dir[0] == '/' ? pw->pw_dir : NULL;
}

bool zc_creer_dossier(const char *chemin)
{
	char c[PATH_MAX];
	size_t l = chemin ? strlen(chemin) : 0;
	if (l == 0 || l >= sizeof(c))
		return false;
	memcpy(c, chemin, l + 1);
	while (l > 1 && c[l - 1] == '/')
		c[--l] = '\0';
	for (char *p = c + 1; ; p++) {
		if (*p != '/' && *p != '\0')
			continue;
		char garde = *p;
		*p = '\0';
		if (mkdir(c, 0700) != 0 && errno != EEXIST)
			return false;
		*p = garde;
		if (garde == '\0')
			break;
	}
	struct stat st;
	return stat(c, &st) == 0 && S_ISDIR(st.st_mode);
}

/* Un nom d'appli : pas de « / », pas de « . » en tête (ni « .. ») */
static bool nom_sur(const char *s)
{
	return s && s[0] && s[0] != '.' && !strchr(s, '/');
}

/* $VAR/ztos/<appli>[/<nom>], ou ~/<defaut>/ztos/<appli>[/<nom>] */
static bool chemin(char *sortie, size_t n, const char *var, const char *defaut,
                   const char *appli, const char *nom)
{
	if (!sortie || n == 0)
		return false;
	sortie[0] = '\0';
	if (!nom_sur(appli) || (nom && (nom[0] == '/' || strstr(nom, ".."))))
		return false;
	const char *base = getenv(var);
	char dossier[PATH_MAX];
	int l;
	if (base && base[0] == '/')     /* la norme XDG : un chemin relatif est ignoré */
		l = snprintf(dossier, sizeof(dossier), "%s/ztos/%s", base, appli);
	else {
		const char *h = maison();
		if (!h)
			return false;
		l = snprintf(dossier, sizeof(dossier), "%s/%s/ztos/%s", h, defaut, appli);
	}
	if (l < 0 || (size_t)l >= sizeof(dossier) || !zc_creer_dossier(dossier))
		return false;
	l = nom && nom[0] ? snprintf(sortie, n, "%s/%s", dossier, nom) : snprintf(sortie, n, "%s", dossier);
	if (l < 0 || (size_t)l >= n) {
		sortie[0] = '\0';
		return false;
	}
	return true;
}

bool zc_chemin_donnees(char *sortie, size_t n, const char *appli, const char *nom)
{
	return chemin(sortie, n, "XDG_DATA_HOME", ".local/share", appli, nom);
}

bool zc_chemin_cache(char *sortie, size_t n, const char *appli, const char *nom)
{
	return chemin(sortie, n, "XDG_CACHE_HOME", ".cache", appli, nom);
}

bool zc_chemin_reglages(char *sortie, size_t n, const char *appli, const char *nom)
{
	return chemin(sortie, n, "XDG_CONFIG_HOME", ".config", appli, nom);
}

/* ---- fichiers ---- */

static bool tout_ecrire(int fd, const void *donnees, size_t taille)
{
	const char *p = donnees;
	while (taille > 0) {
		ssize_t k = write(fd, p, taille);
		if (k < 0 && errno == EINTR)
			continue;
		if (k <= 0)
			return false;
		p += k;
		taille -= (size_t)k;
	}
	return true;
}

bool zc_ecrire_atomique(const char *chemin, const void *donnees, size_t taille, int mode)
{
	char tmp[PATH_MAX];
	if (!chemin || (!donnees && taille > 0))
		return false;
	int l = snprintf(tmp, sizeof(tmp), "%s.XXXXXX", chemin);
	if (l < 0 || (size_t)l >= sizeof(tmp))
		return false;
	int fd = mkostemp(tmp, O_CLOEXEC);
	if (fd < 0)
		return false;
	bool bon = fchmod(fd, (mode_t)(mode & 07777)) == 0 && tout_ecrire(fd, donnees, taille) && fsync(fd) == 0;
	bon = close(fd) == 0 && bon;
	if (!bon || rename(tmp, chemin) != 0) {
		unlink(tmp);
		return false;
	}
	/* le renommage lui-même, sur le disque : fsync du dossier */
	char dossier[PATH_MAX];
	memcpy(dossier, chemin, strlen(chemin) + 1);
	char *barre = strrchr(dossier, '/');
	if (barre == dossier)
		barre[1] = '\0';
	else if (barre)
		*barre = '\0';
	else
		strcpy(dossier, ".");
	int d = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (d >= 0) {
		fsync(d);
		close(d);
	}
	return true;
}

char *zc_lire_fichier(const char *chemin, size_t max, size_t *taille)
{
	if (taille)
		*taille = 0;
	if (!chemin)
		return NULL;
	int fd = open(chemin, O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return NULL;
	struct stat st;
	if (fstat(fd, &st) != 0 || S_ISDIR(st.st_mode) || (st.st_size > 0 && (uint64_t)st.st_size > max)) {
		close(fd);
		return NULL;
	}
	/* st_size peut mentir (/proc, /sys : 0) : on lit jusqu'au bout, au plus max + 1 */
	size_t cap = st.st_size > 0 ? (size_t)st.st_size + 1 : 4096, n = 0;
	if (cap > max + 1)
		cap = max + 1;
	char *buf = malloc(cap + 1);
	while (buf) {
		ssize_t k = read(fd, buf + n, cap - n);
		if (k < 0 && errno == EINTR)
			continue;
		if (k < 0) {
			free(buf);
			buf = NULL;
			break;
		}
		if (k == 0)
			break;
		n += (size_t)k;
		if (n > max) {          /* plus gros que permis */
			free(buf);
			buf = NULL;
			break;
		}
		if (n == cap) {
			size_t nc = cap * 2 > max + 1 ? max + 1 : cap * 2;
			char *nb = realloc(buf, nc + 1);
			if (!nb) {
				free(buf);
				buf = NULL;
				break;
			}
			buf = nb;
			cap = nc;
		}
	}
	close(fd);
	if (!buf)
		return NULL;
	buf[n] = '\0';
	if (taille)
		*taille = n;
	return buf;
}

/* ---- pliage ---- */

/* Lettres latines accentuées (U+00C0 à U+017F) : leur lettre de base, en
 * minuscules. Une plage par lettre ; ce qui n'est pas listé garde son code. */
static const struct { unsigned short de, a; const char *rendu; } latin[] = {
	{ 0x00C0, 0x00C5, "a" }, { 0x00C6, 0x00C6, "ae" }, { 0x00C7, 0x00C7, "c" }, { 0x00C8, 0x00CB, "e" },
	{ 0x00CC, 0x00CF, "i" }, { 0x00D0, 0x00D0, "d" }, { 0x00D1, 0x00D1, "n" }, { 0x00D2, 0x00D6, "o" },
	{ 0x00D8, 0x00D8, "o" }, { 0x00D9, 0x00DC, "u" }, { 0x00DD, 0x00DD, "y" }, { 0x00DE, 0x00DE, "th" },
	{ 0x00DF, 0x00DF, "ss" },
	{ 0x00E0, 0x00E5, "a" }, { 0x00E6, 0x00E6, "ae" }, { 0x00E7, 0x00E7, "c" }, { 0x00E8, 0x00EB, "e" },
	{ 0x00EC, 0x00EF, "i" }, { 0x00F0, 0x00F0, "d" }, { 0x00F1, 0x00F1, "n" }, { 0x00F2, 0x00F6, "o" },
	{ 0x00F8, 0x00F8, "o" }, { 0x00F9, 0x00FC, "u" }, { 0x00FD, 0x00FD, "y" }, { 0x00FE, 0x00FE, "th" },
	{ 0x00FF, 0x00FF, "y" },
	{ 0x0100, 0x0105, "a" }, { 0x0106, 0x010D, "c" }, { 0x010E, 0x0111, "d" }, { 0x0112, 0x011B, "e" },
	{ 0x011C, 0x0123, "g" }, { 0x0124, 0x0127, "h" }, { 0x0128, 0x0131, "i" }, { 0x0132, 0x0133, "ij" },
	{ 0x0134, 0x0135, "j" }, { 0x0136, 0x0138, "k" }, { 0x0139, 0x0142, "l" }, { 0x0143, 0x014B, "n" },
	{ 0x014C, 0x0151, "o" }, { 0x0152, 0x0153, "oe" }, { 0x0154, 0x0159, "r" }, { 0x015A, 0x0161, "s" },
	{ 0x0162, 0x0167, "t" }, { 0x0168, 0x0173, "u" }, { 0x0174, 0x0175, "w" }, { 0x0176, 0x0178, "y" },
	{ 0x0179, 0x017E, "z" }, { 0x017F, 0x017F, "s" },
	{ 0xFB00, 0xFB00, "ff" }, { 0xFB01, 0xFB01, "fi" }, { 0xFB02, 0xFB02, "fl" },
	{ 0xFB03, 0xFB03, "ffi" }, { 0xFB04, 0xFB04, "ffl" },
	{ 0x2018, 0x2019, "'" }, { 0x201C, 0x201D, "\"" },
};

/* Lit un caractère UTF-8 ; rend sa longueur (0 : octet invalide, sauté). */
static int lire_utf8(const unsigned char *s, uint32_t *c)
{
	if (s[0] < 0x80) {
		*c = s[0];
		return 1;
	}
	int n = (s[0] & 0xE0) == 0xC0 ? 2 : (s[0] & 0xF0) == 0xE0 ? 3 : (s[0] & 0xF8) == 0xF0 ? 4 : 0;
	if (n == 0)
		return 0;
	uint32_t v = s[0] & (0x7F >> n);
	for (int i = 1; i < n; i++) {
		if ((s[i] & 0xC0) != 0x80)
			return 0;
		v = (v << 6) | (s[i] & 0x3F);
	}
	static const uint32_t min[5] = { 0, 0, 0x80, 0x800, 0x10000 };
	if (v < min[n] || v > 0x10FFFF || (v >= 0xD800 && v <= 0xDFFF))
		return 0;
	*c = v;
	return n;
}

static int ecrire_utf8(uint32_t c, char *o)
{
	if (c < 0x80) {
		o[0] = (char)c;
		return 1;
	}
	if (c < 0x800) {
		o[0] = (char)(0xC0 | (c >> 6));
		o[1] = (char)(0x80 | (c & 0x3F));
		return 2;
	}
	if (c < 0x10000) {
		o[0] = (char)(0xE0 | (c >> 12));
		o[1] = (char)(0x80 | ((c >> 6) & 0x3F));
		o[2] = (char)(0x80 | (c & 0x3F));
		return 3;
	}
	o[0] = (char)(0xF0 | (c >> 18));
	o[1] = (char)(0x80 | ((c >> 12) & 0x3F));
	o[2] = (char)(0x80 | ((c >> 6) & 0x3F));
	o[3] = (char)(0x80 | (c & 0x3F));
	return 4;
}

static bool espace(uint32_t c)
{
	return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v' ||
		c == 0x00A0 || c == 0x202F || c == 0x2009 || c == 0x200A || c == 0x3000;
}

/* Minuscules de ce qui n'est pas dans la table : grec et cyrillique de base */
static uint32_t minuscule(uint32_t c)
{
	if (c >= 'A' && c <= 'Z')
		return c + 32;
	if ((c >= 0x0391 && c <= 0x03A9 && c != 0x03A2) || (c >= 0x0410 && c <= 0x042F))
		return c + 32;
	if (c >= 0x0400 && c <= 0x040F)
		return c + 80;
	return c;
}

void zc_plier(char *sortie, size_t n, const char *texte)
{
	if (!sortie || n == 0)
		return;
	size_t o = 0;
	bool blanc_en_attente = false;
	const unsigned char *s = (const unsigned char *)(texte ? texte : "");
	while (*s) {
		uint32_t c;
		int l = lire_utf8(s, &c);
		if (l == 0) {
			s++;
			continue;
		}
		s += l;
		if (espace(c)) {
			blanc_en_attente = o > 0;
			continue;
		}
		if (c >= 0x0300 && c <= 0x036F)  /* accents combinants (texte décomposé) */
			continue;
		char morceau[8];
		int lm = 0;
		const char *rendu = NULL;
		for (size_t i = 0; i < sizeof(latin) / sizeof(latin[0]); i++)
			if (c >= latin[i].de && c <= latin[i].a) {
				rendu = latin[i].rendu;
				break;
			}
		if (rendu) {
			lm = (int)strlen(rendu);
			memcpy(morceau, rendu, (size_t)lm);
		} else {
			lm = ecrire_utf8(minuscule(c), morceau);
		}
		size_t besoin = (size_t)lm + (blanc_en_attente ? 1 : 0);
		if (o + besoin >= n)
			break;                  /* jamais un caractère coupé */
		if (blanc_en_attente)
			sortie[o++] = ' ';
		blanc_en_attente = false;
		memcpy(sortie + o, morceau, (size_t)lm);
		o += (size_t)lm;
	}
	sortie[o] = '\0';
}

/* Ordre naturel de deux textes pliés : une suite de chiffres se compare par
 * sa valeur (« photo 2 » avant « photo 10 ») ; à valeur égale, le moins de
 * zéros en tête d'abord (« 7 » avant « 007 »). Le reste, octet par octet. */
static int naturel(const char *a, const char *b, char fin)
{
	int zeros = 0;          /* départage, si tout le reste est égal */
	while (*a && *a != fin && *b && *b != fin) {
		if (*a >= '0' && *a <= '9' && *b >= '0' && *b <= '9') {
			const char *da = a, *db = b;
			while (*da == '0')
				da++;
			while (*db == '0')
				db++;
			const char *fa = da, *fb = db;
			while (*fa >= '0' && *fa <= '9')
				fa++;
			while (*fb >= '0' && *fb <= '9')
				fb++;
			if (fa - da != fb - db)
				return fa - da < fb - db ? -1 : 1;      /* plus de chiffres : plus grand */
			int r = strncmp(da, db, (size_t)(fa - da));
			if (r)
				return r;
			if (!zeros && (da - a) != (db - b))
				zeros = (da - a) < (db - b) ? -1 : 1;
			a = fa;
			b = fb;
			continue;
		}
		if (*a != *b)
			return (unsigned char)*a < (unsigned char)*b ? -1 : 1;
		a++;
		b++;
	}
	bool fini_a = !*a || *a == fin, fini_b = !*b || *b == fin;
	if (fini_a != fini_b)
		return fini_a ? -1 : 1;
	return zeros;
}

int zc_comparer_noms(const char *a, const char *b)
{
	char pa[512], pb[512];
	zc_plier(pa, sizeof(pa), a);
	zc_plier(pb, sizeof(pb), b);
	int r = naturel(pa, pb, '\0');
	if (r)
		return r;
	/* même pliage (« Été » et « ete ») : un ordre stable quand même */
	return strcmp(a ? a : "", b ? b : "");
}

/* ---- clés de tri (zc-tri.h) ----
 * La clé : le nom plié, 0x01, le nom d'origine. 0x01 est plus petit que tout
 * caractère d'un nom plié : un nom plié qui est le début d'un autre reste
 * devant, comme dans zc_comparer_noms ; à pliage égal, la suite compare les
 * noms d'origine, dont les suites de chiffres sont alors les mêmes : l'ordre
 * naturel y revient à strcmp, le départage de zc_comparer_noms. */
#define SEPARATEUR '\x01'

size_t zc_cle_nom(char *sortie, size_t n, const char *nom)
{
	if (!sortie || n == 0)
		return 0;
	zc_plier(sortie, n, nom);
	size_t l = strlen(sortie);
	if (l + 1 < n) {
		sortie[l++] = SEPARATEUR;
		const char *o = nom ? nom : "";
		size_t lo = strlen(o);
		if (lo > n - 1 - l)
			lo = n - 1 - l;
		memcpy(sortie + l, o, lo);
		l += lo;
	}
	sortie[l] = '\0';
	return l;
}

int zc_comparer_cles(const char *a, const char *b)
{
	a = a ? a : "";
	b = b ? b : "";
	/* d'abord l'ordre naturel des noms pliés (jusqu'au séparateur), départage
	 * des zéros en tête compris, comme zc_comparer_noms ; puis les noms
	 * d'origine, par strcmp, son départage */
	int r = naturel(a, b, SEPARATEUR);
	if (r)
		return r;
	const char *sa = strchr(a, SEPARATEUR), *sb = strchr(b, SEPARATEUR);
	return strcmp(sa ? sa + 1 : "", sb ? sb + 1 : "");
}

/* ---- lancer ---- */

bool zc_lancer(const char *const *argv)
{
	if (!argv || !argv[0])
		return false;
	/* un tube fermé à l'exec : vide si exec a réussi, errno sinon */
	int tube[2];
	if (pipe2(tube, O_CLOEXEC) != 0)
		return false;
	pid_t p = fork();
	if (p < 0) {
		close(tube[0]);
		close(tube[1]);
		return false;
	}
	if (p == 0) {
		close(tube[0]);
		setsid();
		pid_t q = fork();
		if (q != 0)
			_exit(q < 0 ? 1 : 0);   /* le premier enfant s'en va : le petit-enfant n'a plus de parent à attendre */
		sigset_t tous;
		sigemptyset(&tous);
		sigprocmask(SIG_SETMASK, &tous, NULL);
		signal(SIGPIPE, SIG_DFL);
		signal(SIGCHLD, SIG_DFL);
		execvp(argv[0], (char *const *)argv);
		int e = errno;
		while (write(tube[1], &e, sizeof(e)) < 0 && errno == EINTR) {
		}
		_exit(127);
	}
	close(tube[1]);
	int statut;
	while (waitpid(p, &statut, 0) < 0 && errno == EINTR) {
	}
	int e = 0;
	ssize_t k;
	while ((k = read(tube[0], &e, sizeof(e))) < 0 && errno == EINTR) {
	}
	close(tube[0]);
	return WIFEXITED(statut) && WEXITSTATUS(statut) == 0 && k == 0;
}
