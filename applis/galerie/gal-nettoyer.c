// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : « effacer les métadonnées » (B11). Une copie est écrite à
 * côté de l'original, sans rien recompresser :
 *  - JPEG : sans APP1 (EXIF, XMP), APP13 (IPTC), COM ni les autres segments
 *    d'application, sauf JFIF (APP0), le profil de couleur (APP2 ICC) et
 *    Adobe (APP14, qui dit comment lire les couleurs). L'orientation est
 *    gardée par un EXIF réduit à elle seule, sinon la photo se coucherait.
 *    Ce qui suit la fin de l'image (vidéo d'une photo animée, autre image)
 *    n'est pas recopié.
 *  - PNG : sans eXIf, tEXt, iTXt, zTXt ni tIME.
 * La copie garde la date du fichier d'origine : sans elle, une photo sans
 * EXIF tomberait à « aujourd'hui » dans la chronologie (étude, 3.8).
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include "gal.h"

#define MAX_FICHIER	((size_t)512 << 20)

struct tampon { uint8_t *p; size_t n, max; };

static bool ajouter(struct tampon *t, const void *d, size_t n) {
	if (t->n + n > t->max) {
		size_t m = t->max ? t->max : 1 << 16;
		while (m < t->n + n) m *= 2;
		uint8_t *q = realloc(t->p, m);
		if (!q) return false;
		t->p = q;
		t->max = m;
	}
	memcpy(t->p + t->n, d, n);
	t->n += n;
	return true;
}

static uint8_t *lire_tout(int fd, size_t *n) {
	struct stat st;
	if (fstat(fd, &st) < 0 || !S_ISREG(st.st_mode) || (size_t)st.st_size > MAX_FICHIER) return NULL;
	uint8_t *p = malloc((size_t)st.st_size + 1);
	size_t lu = 0;
	while (p && lu < (size_t)st.st_size) {
		ssize_t r = read(fd, p + lu, (size_t)st.st_size - lu);
		if (r <= 0) {
			free(p);
			return NULL;
		}
		lu += (size_t)r;
	}
	*n = lu;
	return p;
}

/* L'orientation d'un bloc EXIF (1 si absente). */
static int orientation_de(const uint8_t *d, size_t n) {
	struct gal_meta m = { .orientation = 1 };
	if (n > 6 && !memcmp(d, "Exif\0\0", 6)) gal_exif_lire(d + 6, n - 6, &m);
	return m.orientation >= 1 && m.orientation <= 8 ? m.orientation : 1;
}

/* Un APP1 « Exif » qui ne dit que l'orientation : en-tête TIFF petit-boutiste,
 * un IFD d'une entrée (0x0112, SHORT, 1 valeur), pas d'IFD suivant. */
static bool exif_orientation(struct tampon *t, int o) {
	static const uint8_t debut[] = {
		0xff, 0xe1, 0x00, 0x22, 'E', 'x', 'i', 'f', 0, 0,
		'I', 'I', 0x2a, 0x00, 0x08, 0x00, 0x00, 0x00,
		0x01, 0x00,
		0x12, 0x01, 0x03, 0x00, 0x01, 0x00, 0x00, 0x00 };
	uint8_t fin[8] = { (uint8_t)o, 0, 0, 0, 0, 0, 0, 0 };
	return ajouter(t, debut, sizeof(debut)) && ajouter(t, fin, sizeof(fin));
}

/* Avance sur les octets de remplissage 0xFF qui peuvent précéder un marqueur. */
static size_t sauter_remplissage(const uint8_t *d, size_t n, size_t i) {
	while (i + 2 < n && d[i] == 0xff && d[i + 1] == 0xff) i++;
	return i;
}

static int jpeg(const uint8_t *d, size_t n, struct tampon *t) {
	int o = 1;
	bool exif_mis = false;
	if (n < 4 || d[0] != 0xff || d[1] != 0xd8) return -1;
	/* l'orientation d'abord : elle peut être dans n'importe quel APP1 avant l'image */
	for (size_t j = 2; j + 4 <= n;) {
		j = sauter_remplissage(d, n, j);
		if (j + 4 > n || d[j] != 0xff) break;
		uint8_t m = d[j + 1];
		if (m == 0xda || m == 0xd9) break;
		size_t l = (size_t)d[j + 2] << 8 | d[j + 3];
		if (l < 2 || j + 2 + l > n) return -1;
		if (m == 0xe1 && o == 1) o = orientation_de(d + j + 4, l - 2);
		j += 2 + l;
	}
	if (!ajouter(t, d, 2)) return -1;
	size_t i = 2;
	while (i + 2 <= n) {
		i = sauter_remplissage(d, n, i);
		if (d[i] != 0xff) return -1;
		uint8_t m = d[i + 1];
		if (m == 0xd9) return ajouter(t, d + i, 2) ? 0 : -1;
		if (i + 4 > n) return -1;
		size_t l = (size_t)d[i + 2] << 8 | d[i + 3];
		if (l < 2 || i + 2 + l > n) return -1;
		bool garder = !(m >= 0xe0 && m <= 0xef) && m != 0xfe;	/* hors APPn et COM */
		if (m == 0xe0 && l >= 7 && !memcmp(d + i + 4, "JFIF\0", 5)) garder = true;
		if (m == 0xe2 && l >= 14 && !memcmp(d + i + 4, "ICC_PROFILE\0", 12)) garder = true;
		if (m == 0xee && l >= 7 && !memcmp(d + i + 4, "Adobe", 5)) garder = true;
		/* l'EXIF réduit, juste après JFIF s'il y en a un (sa place dans la norme) */
		if (!exif_mis && o != 1 && !(m == 0xe0 && garder)) {
			if (!exif_orientation(t, o)) return -1;
			exif_mis = true;
		}
		if (garder && !ajouter(t, d + i, 2 + l)) return -1;
		i += 2 + l;
		if (m != 0xda) continue;
		/* Les données d'un balayage, recopiées jusqu'au marqueur suivant (les
		 * RSTn et les 0xFF 0x00 en font partie). Après lui, la lecture des
		 * segments reprend : entre deux balayages d'un JPEG progressif, un
		 * APPn ou un COM est retiré comme les autres (revue du shell 6, défaut 7). */
		size_t a = i;
		while (i + 1 < n) {
			if (d[i] == 0xff && d[i + 1] != 0x00 && d[i + 1] != 0xff && !(d[i + 1] >= 0xd0 && d[i + 1] <= 0xd7)) break;
			i += d[i] == 0xff && d[i + 1] != 0xff ? 2 : 1;
		}
		if (i + 1 >= n) return -1;	/* coupé avant la fin : on n'écrit pas une image abîmée */
		if (!ajouter(t, d + a, i - a)) return -1;
	}
	return -1;
}

static uint32_t be32(const uint8_t *p) {
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

/* Les blocs d'un PNG gardés par le nettoyage : ceux qui disent comment
 * afficher l'image. Les autres blocs annexes (textes, date, EXIF, et tout
 * bloc privé inconnu : caBX, C2PA…) partent ; un bloc critique inconnu est
 * gardé (l'image ne se lirait plus sans lui). Revue du shell 6, défaut 7. */
static bool png_garde(const uint8_t *type) {
	static const char *const utiles[] = { "tRNS", "gAMA", "cHRM", "sRGB", "iCCP", "sBIT", "bKGD",
		"pHYs", "acTL", "fcTL", "fdAT", "cICP", "mDCV", "cLLI" };
	if (!(type[0] & 0x20)) return true;	/* critique : IHDR, PLTE, IDAT, IEND… */
	for (size_t k = 0; k < sizeof(utiles) / sizeof(utiles[0]); k++) {
		if (!memcmp(type, utiles[k], 4)) return true;
	}
	return false;
}

static int png(const uint8_t *d, size_t n, struct tampon *t) {
	static const uint8_t sig[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' };
	size_t i = 8;
	if (n < 8 || memcmp(d, sig, 8) || !ajouter(t, d, 8)) return -1;
	while (i + 12 <= n) {
		uint32_t l = be32(d + i);
		if (l > n - i - 12) return -1;
		if (png_garde(d + i + 4) && !ajouter(t, d + i, 12 + (size_t)l)) return -1;
		bool fin = !memcmp(d + i + 4, "IEND", 4);
		i += 12 + (size_t)l;
		if (fin) return 0;
	}
	return -1;
}

bool gal_nettoyable(const char *format) {
	return format && (!strcmp(format, "jpeg") || !strcmp(format, "png"));
}

/* « nom (suffixe).ext », « nom (suffixe 2).ext »… un nom libre du dossier */
int gal_nom_libre(int dfd, const char *nom, const char *suffixe, char *sortie, size_t n) {
	const char *point = strrchr(nom, '.');
	size_t base = point && point != nom ? (size_t)(point - nom) : strlen(nom);
	const char *ext = point && point != nom ? point : "";
	for (int k = 1; k < 1000; k++) {
		int r = k == 1 ? snprintf(sortie, n, "%.*s (%s)%s", (int)base, nom, suffixe, ext) :
			snprintf(sortie, n, "%.*s (%s %d)%s", (int)base, nom, suffixe, k, ext);
		if (r < 0 || (size_t)r >= n) return -1;
		if (faccessat(dfd, sortie, F_OK, AT_SYMLINK_NOFOLLOW) < 0 && errno == ENOENT) return 0;
	}
	return -1;
}

uint8_t *gal_lire_tout(const char *chemin, size_t *n, struct stat *st) {
	int fd = open(chemin, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
	if (fd < 0) return NULL;
	uint8_t *d = fstat(fd, st) == 0 ? lire_tout(fd, n) : NULL;
	close(fd);
	return d;
}

int gal_ecrire_a_cote(const char *dossier, const char *nom, const void *d, size_t n,
		const struct stat *modele) {
	char prov[1100];
	int r = -1, dfd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC), ofd = -1;
	if (dfd < 0) return -1;
	snprintf(prov, sizeof(prov), ".%.900s.%d.part", nom, (int)getpid());
	ofd = openat(dfd, prov, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, modele->st_mode & 0666);
	if (ofd < 0) goto fin;
	size_t ecrit = 0;
	while (ecrit < n) {
		ssize_t w = write(ofd, (const uint8_t *)d + ecrit, n - ecrit);
		if (w <= 0) goto efface;
		ecrit += (size_t)w;
	}
	struct timespec dates[2] = { modele->st_atim, modele->st_mtim };
	if (futimens(ofd, dates) < 0 || fsync(ofd) < 0) goto efface;
	if (renameat2(dfd, prov, dfd, nom, RENAME_NOREPLACE) < 0) goto efface;
	fsync(dfd);
	r = 0;
	goto fin;
efface:
	unlinkat(dfd, prov, 0);
fin:
	if (ofd >= 0) close(ofd);
	close(dfd);
	return r;
}

int gal_coupe_chemin(const char *chemin, char *dossier, size_t nd, char *nom, size_t nn) {
	const char *barre = strrchr(chemin, '/');
	if (!barre || (size_t)(barre - chemin) >= nd || strlen(barre + 1) >= nn || !barre[1]) return -1;
	memcpy(dossier, chemin, (size_t)(barre - chemin));
	dossier[barre - chemin] = 0;
	snprintf(nom, nn, "%s", barre + 1);
	return 0;
}

/* ---- un bloc TIFF/EXIF (« II » ou « MM ») ---- */

struct tiff { const uint8_t *p; size_t n; bool le; };

static uint32_t t16(const struct tiff *t, const uint8_t *p) {
	return t->le ? (uint32_t)p[0] | (uint32_t)p[1] << 8 : (uint32_t)p[0] << 8 | p[1];
}

static uint32_t t32(const struct tiff *t, const uint8_t *p) {
	return t->le ? (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24 :
		(uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

static void e16(const struct tiff *t, uint8_t *p, uint32_t v) {
	p[t->le ? 0 : 1] = (uint8_t)v;
	p[t->le ? 1 : 0] = (uint8_t)(v >> 8);
}

static void e32(const struct tiff *t, uint8_t *p, uint32_t v) {
	for (int k = 0; k < 4; k++) p[t->le ? k : 3 - k] = (uint8_t)(v >> (8 * k));
}

/* L'IFD0 d'un bloc : son décalage et son nombre d'entrées, bornés. */
static bool ifd0(const struct tiff *t, uint32_t *o, uint32_t *k) {
	if (t->n < 8 || (memcmp(t->p, "II*\0", 4) && memcmp(t->p, "MM\0*", 4))) return false;
	*o = t32(t, t->p + 4);
	if (*o < 8 || (size_t)*o + 2 > t->n) return false;
	*k = t16(t, t->p + *o);
	return *k <= 1000 && (size_t)*o + 2 + 12 * (size_t)*k + 4 <= t->n;
}

/* Le bloc TIFF, recopié : orientation posée à `orientation` (l'étiquette est
 * ajoutée si elle manque, par un nouvel IFD0 mis au bout du bloc : les
 * décalages des autres valeurs ne bougent pas) ; `sans_ifd1` : l'IFD suivant
 * (la vignette EXIF, périmée après une retouche) n'est plus pointé.
 * *sortie à libérer ; faux si le bloc est mal formé ou trop grand. */
static bool tiff_orienter(const uint8_t *src, size_t n, int orientation, bool sans_ifd1, uint8_t **sortie, size_t *ns) {
	struct tiff t = { src, n, n >= 2 && src[0] == 'I' };
	uint32_t o, k;
	if (!ifd0(&t, &o, &k)) return false;
	int trouve = -1;
	for (uint32_t e = 0; e < k && trouve < 0; e++) {
		const uint8_t *en = src + o + 2 + 12 * e;
		if (t16(&t, en) == 0x0112) trouve = (int)e;
	}
	size_t fin = n + (n & 1), nouveau = trouve >= 0 ? 0 : 2 + 12 * ((size_t)k + 1) + 4;
	if (fin + nouveau > 65533 - 8) return false;	/* il doit tenir dans un APP1 */
	uint8_t *c = calloc(1, fin + nouveau);
	if (!c) return false;
	memcpy(c, src, n);
	struct tiff tc = { c, fin + nouveau, t.le };
	if (trouve >= 0) {
		uint8_t *en = c + o + 2 + 12 * trouve;
		e16(&tc, en + 2, 3);	/* SHORT, une valeur */
		e32(&tc, en + 4, 1);
		memset(en + 8, 0, 4);
		e16(&tc, en + 8, (uint32_t)orientation);
		if (sans_ifd1) e32(&tc, c + o + 2 + 12 * k, 0);
	} else {
		/* un nouvel IFD0 : les entrées d'avant, et 0x0112 à sa place (triées) */
		uint8_t *ni = c + fin, *q = ni + 2;
		bool mise = false;
		e16(&tc, ni, k + 1);
		for (uint32_t e = 0; e <= k; e++) {
			const uint8_t *en = src + o + 2 + 12 * e;
			if (!mise && (e == k || t16(&t, en) > 0x0112)) {
				e16(&tc, q, 0x0112);
				e16(&tc, q + 2, 3);
				e32(&tc, q + 4, 1);
				e16(&tc, q + 8, (uint32_t)orientation);
				q += 12;
				mise = true;
			}
			if (e < k) {
				memcpy(q, en, 12);
				q += 12;
			}
		}
		e32(&tc, q, sans_ifd1 ? 0 : t32(&t, src + o + 2 + 12 * k));
		e32(&tc, c + 4, (uint32_t)fin);
	}
	*sortie = c;
	*ns = fin + nouveau;
	return true;
}

/* Où commence un JPEG après SOI et son APP0 JFIF (sa place pour l'APP1) ;
 * un APP0 mal formé n'est pas sauté (revue du shell 6, défaut 8). */
static size_t apres_jfif(const uint8_t *d, size_t n) {
	size_t i = sauter_remplissage(d, n, 2);
	if (i + 4 <= n && d[i] == 0xff && d[i + 1] == 0xe0) {
		size_t l = (size_t)d[i + 2] << 8 | d[i + 3];
		if (l >= 2 && i + 2 + l <= n) return i + 2 + l;
	}
	return 2;
}

/* Le JPEG `d` avec l'APP1 « Exif » remplacé (à l'indice a, longueur l ; l = 0 :
 * inséré à a) par ce bloc TIFF. */
static bool jpeg_avec_exif(const uint8_t *d, size_t n, size_t a, size_t l, const uint8_t *tf, size_t tl,
		uint8_t **sortie, size_t *ns) {
	struct tampon t = {0};
	uint8_t tete[10] = { 0xff, 0xe1, (uint8_t)((tl + 8) >> 8), (uint8_t)(tl + 8), 'E', 'x', 'i', 'f', 0, 0 };
	if (tl + 8 > 65535 || !ajouter(&t, d, a) || !ajouter(&t, tete, sizeof(tete)) || !ajouter(&t, tf, tl) ||
			!ajouter(&t, d + a + l, n - a - l)) {
		free(t.p);
		return false;
	}
	*sortie = t.p;
	*ns = t.n;
	return true;
}

/* Le premier APP1 « Exif » d'un JPEG avant l'image : son indice et sa longueur totale. */
static bool app1_exif(const uint8_t *d, size_t n, size_t *a, size_t *l) {
	for (size_t j = 2; j + 4 <= n;) {
		j = sauter_remplissage(d, n, j);
		if (j + 4 > n || d[j] != 0xff) return false;
		uint8_t m = d[j + 1];
		if (m == 0xda || m == 0xd9) return false;
		size_t s = (size_t)d[j + 2] << 8 | d[j + 3];
		if (s < 2 || j + 2 + s > n) return false;
		if (m == 0xe1 && s >= 16 && !memcmp(d + j + 4, "Exif\0\0", 6)) {
			*a = j;
			*l = 2 + s;
			return true;
		}
		j += 2 + s;
	}
	return false;
}

int gal_jpeg_orienter(const uint8_t *d, size_t n, int orientation, uint8_t **sortie, size_t *ns) {
	size_t a, l;
	if (n < 4 || d[0] != 0xff || d[1] != 0xd8 || orientation < 1 || orientation > 8) return -1;
	if (app1_exif(d, n, &a, &l)) {
		/* l'étiquette changée, ou ajoutée si elle manque : sans réencoder
		 * (revue du shell 6, défaut 2) */
		uint8_t *tf;
		size_t tl;
		if (!tiff_orienter(d + a + 10, l - 10, orientation, false, &tf, &tl)) return -1;
		bool bon = jpeg_avec_exif(d, n, a, l, tf, tl, sortie, ns);
		free(tf);
		return bon ? 0 : -1;
	}
	/* aucun EXIF : un EXIF réduit à l'orientation, juste après SOI (et JFIF) */
	struct tampon t = {0};
	size_t apres = apres_jfif(d, n);
	if (!ajouter(&t, d, apres) || !exif_orientation(&t, orientation) || !ajouter(&t, d + apres, n - apres)) {
		free(t.p);
		return -1;
	}
	*sortie = t.p;
	*ns = t.n;
	return 0;
}

/* ---- l'EXIF d'un original reporté dans sa retouche (revue du shell 6, défaut 1) ---- */

static uint32_t crc_png(const uint8_t *p, size_t n) {
	uint32_t c = 0xffffffffu;
	for (size_t i = 0; i < n; i++) {
		c ^= p[i];
		for (int k = 0; k < 8; k++) c = c & 1 ? 0xedb88320u ^ (c >> 1) : c >> 1;
	}
	return c ^ 0xffffffffu;
}

/* Le bloc TIFF de l'EXIF d'un JPEG (APP1) ou d'un PNG (eXIf). */
static bool exif_de(const uint8_t *d, size_t n, const uint8_t **tf, size_t *tl) {
	size_t a, l;
	if (n > 4 && d[0] == 0xff && d[1] == 0xd8) {
		if (!app1_exif(d, n, &a, &l)) return false;
		*tf = d + a + 10;
		*tl = l - 10;
		return true;
	}
	if (n > 8 && !memcmp(d, "\x89PNG\r\n\x1a\n", 8)) {
		for (size_t i = 8; i + 12 <= n;) {
			uint32_t c = be32(d + i);
			if (c > n - i - 12) return false;
			if (!memcmp(d + i + 4, "eXIf", 4)) {
				*tf = d + i + 8;
				*tl = c;
				return true;
			}
			if (!memcmp(d + i + 4, "IDAT", 4)) return false;
			i += 12 + (size_t)c;
		}
	}
	return false;
}

int gal_exif_reporter(const uint8_t *src, size_t nsrc, const uint8_t *d, size_t n, uint8_t **sortie, size_t *ns) {
	const uint8_t *tf;
	size_t tl, a, l;
	uint8_t *neuf;
	size_t nn;
	if (!exif_de(src, nsrc, &tf, &tl)) return 1;	/* rien à reporter */
	/* les pixels sont maintenant droits : orientation 1 ; la vignette EXIF ne
	 * montre plus l'image : elle n'est plus pointée */
	if (!tiff_orienter(tf, tl, 1, true, &neuf, &nn)) return -1;
	int r = -1;
	if (n > 4 && d[0] == 0xff && d[1] == 0xd8) {
		bool deja = app1_exif(d, n, &a, &l);
		r = jpeg_avec_exif(d, n, deja ? a : apres_jfif(d, n), deja ? l : 0, neuf, nn, sortie, ns) ? 0 : -1;
	} else if (n > 33 && !memcmp(d, "\x89PNG\r\n\x1a\n", 8) && !memcmp(d + 12, "IHDR", 4)) {
		/* un bloc eXIf juste après IHDR */
		struct tampon t = {0};
		uint8_t tete[8] = { (uint8_t)(nn >> 24), (uint8_t)(nn >> 16), (uint8_t)(nn >> 8), (uint8_t)nn,
			'e', 'X', 'I', 'f' };
		uint8_t *corps = malloc(nn + 4);
		if (corps) {
			memcpy(corps, tete + 4, 4);
			memcpy(corps + 4, neuf, nn);
			uint32_t c = crc_png(corps, nn + 4);
			uint8_t q[4] = { (uint8_t)(c >> 24), (uint8_t)(c >> 16), (uint8_t)(c >> 8), (uint8_t)c };
			if (ajouter(&t, d, 33) && ajouter(&t, tete, 8) && ajouter(&t, neuf, nn) && ajouter(&t, q, 4) &&
					ajouter(&t, d + 33, n - 33)) {
				*sortie = t.p;
				*ns = t.n;
				r = 0;
			} else {
				free(t.p);
			}
			free(corps);
		}
	}
	free(neuf);
	return r;
}

int gal_nettoyer(const char *chemin, const char *suffixe, char *sortie, size_t n) {
	char dossier[4096], nom[1024], final[1024];
	struct tampon t = {0};
	struct stat st;
	size_t taille;
	int r = -1, dfd;
	if (gal_coupe_chemin(chemin, dossier, sizeof(dossier), nom, sizeof(nom)) < 0) return -1;
	uint8_t *d = gal_lire_tout(chemin, &taille, &st);
	if (!d) return -1;
	if ((taille > 2 && d[0] == 0xff && d[1] == 0xd8 ? jpeg(d, taille, &t) : png(d, taille, &t)) < 0) goto fin;
	dfd = open(dossier, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (dfd < 0) goto fin;
	int libre = gal_nom_libre(dfd, nom, suffixe, final, sizeof(final));
	close(dfd);
	if (libre < 0 || gal_ecrire_a_cote(dossier, final, t.p, t.n, &st) < 0) goto fin;
	if ((size_t)snprintf(sortie, n, "%s/%s", dossier, final) < n) r = 0;
fin:
	free(d);
	free(t.p);
	return r;
}
