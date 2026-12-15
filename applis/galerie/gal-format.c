// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : lecture de l'en-tête d'un média sans le décoder. Format réel
 * (par sa signature, pas son extension), dimensions, bloc EXIF, et pour un
 * MP4 ou un MOV : durée, date, rotation, position. Seuls les octets utiles
 * sont lus (pread) ; un fichier faux ou coupé rend « illisible », rien d'autre.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "gal.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <math.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define EXIF_MAX	(256 * 1024)
#define META_MAX	(1024 * 1024)
#define MOOV_MAX	(16 * 1024 * 1024)

static bool lire(int fd, uint64_t o, void *tampon, size_t n)
{
	uint8_t *p = tampon;

	while (n > 0) {
		ssize_t r = pread(fd, p, n, (off_t)o);

		if (r <= 0)
			return false;
		p += r;
		o += (uint64_t)r;
		n -= (size_t)r;
	}
	return true;
}

static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
static uint32_t be32(const uint8_t *p)
{
	return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}
static uint64_t be64(const uint8_t *p) { return (uint64_t)be32(p) << 32 | be32(p + 4); }
static uint32_t le16(const uint8_t *p) { return (uint32_t)p[1] << 8 | p[0]; }
static uint32_t le32(const uint8_t *p)
{
	return (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0];
}
#define QUATRE(a, b, c, d) ((uint32_t)(a) << 24 | (uint32_t)(b) << 16 | (uint32_t)(c) << 8 | (d))

/* Lit `n` octets à `o` et les donne au lecteur EXIF. */
static void exif_du_fichier(int fd, uint64_t o, size_t n, struct gal_meta *m)
{
	uint8_t *bloc;

	if (n < 8 || n > EXIF_MAX)
		return;
	bloc = malloc(n);
	if (!bloc)
		return;
	if (lire(fd, o, bloc, n)) {
		size_t saut = n > 6 && memcmp(bloc, "Exif\0\0", 6) == 0 ? 6 : 0;

		gal_exif_lire(bloc + saut, n - saut, m);
	}
	free(bloc);
}

/* ---- JPEG ---- */
static int jpeg(int fd, struct gal_meta *m)
{
	uint64_t o = 2;
	int largeur = 0, hauteur = 0;

	for (int i = 0; i < 2000; i++) {
		uint8_t e[9];
		uint32_t marque, lg;

		if (!lire(fd, o, e, 4) || e[0] != 0xff)
			break;
		marque = e[1];
		if (marque == 0xff) {		/* bourrage */
			o++;
			continue;
		}
		if (marque == 0x01 || (marque >= 0xd0 && marque <= 0xd8)) {
			o += 2;
			continue;
		}
		lg = be16(e + 2);
		if (lg < 2 || marque == 0xda || marque == 0xd9)
			break;
		if (marque >= 0xc0 && marque <= 0xcf && marque != 0xc4 && marque != 0xc8
				&& marque != 0xcc) {
			if (lire(fd, o + 4, e, 5)) {
				hauteur = (int)be16(e + 1);
				largeur = (int)be16(e + 3);
			}
			break;
		}
		if (marque == 0xe1 && lg >= 16 && lire(fd, o + 4, e, 6)
				&& memcmp(e, "Exif\0\0", 6) == 0)
			exif_du_fichier(fd, o + 10, lg - 8, m);
		o += 2 + lg;
	}
	if (largeur <= 0 || hauteur <= 0)
		return -1;
	m->largeur = largeur;	/* l'en-tête de l'image fait foi, pas l'EXIF */
	m->hauteur = hauteur;
	m->genre = GAL_PHOTO;
	strcpy(m->format, "jpeg");
	return 0;
}

/* ---- PNG ---- */
static int png(int fd, struct gal_meta *m)
{
	uint64_t o = 8;
	uint8_t e[16];
	bool vu_image = false;

	for (int i = 0; i < 100000; i++) {
		uint32_t lg, type;

		if (!lire(fd, o, e, 8))
			break;
		lg = be32(e);
		type = be32(e + 4);
		if (lg > 0x7fffffff)
			break;
		if (type == QUATRE('I', 'H', 'D', 'R') && lg >= 8 && lire(fd, o + 8, e, 8)) {
			m->largeur = (int)be32(e);
			m->hauteur = (int)be32(e + 4);
		} else if (type == QUATRE('a', 'c', 'T', 'L') && !vu_image) {
			m->genre = GAL_ANIMEE;
		} else if (type == QUATRE('I', 'D', 'A', 'T')) {
			vu_image = true;
		} else if (type == QUATRE('e', 'X', 'I', 'f')) {
			int l = m->largeur, h = m->hauteur;

			exif_du_fichier(fd, o + 8, lg, m);
			m->largeur = l;
			m->hauteur = h;
		} else if (type == QUATRE('I', 'E', 'N', 'D')) {
			break;
		}
		o += 12 + (uint64_t)lg;
	}
	if (m->largeur <= 0 || m->hauteur <= 0)
		return -1;
	if (!m->genre)
		m->genre = GAL_PHOTO;
	strcpy(m->format, "png");
	return 0;
}

/* ---- GIF : il faut marcher dans le fichier pour savoir s'il est animé ---- */
struct flux {
	int fd;
	uint64_t base;
	size_t n;
	uint8_t t[32768];
};

static int flux_octet(struct flux *f, uint64_t o)
{
	if (o < f->base || o >= f->base + f->n) {
		ssize_t r = pread(f->fd, f->t, sizeof f->t, (off_t)o);

		if (r <= 0)
			return -1;
		f->base = o;
		f->n = (size_t)r;
	}
	return f->t[o - f->base];
}

static int gif(int fd, const uint8_t *tete, struct gal_meta *m)
{
	struct flux *f;
	uint64_t o = 13;
	int images = 0;

	m->largeur = (int)le16(tete + 6);
	m->hauteur = (int)le16(tete + 8);
	if (m->largeur <= 0 || m->hauteur <= 0)
		return -1;
	strcpy(m->format, "gif");
	m->genre = GAL_PHOTO;
	if (tete[10] & 0x80)
		o += 3u << ((tete[10] & 7) + 1);
	f = calloc(1, sizeof *f);
	if (!f)
		return 0;
	f->fd = fd;
	while (images < 2) {
		int c = flux_octet(f, o++), t;

		if (c == 0x2c) {		/* une image */
			int drapeaux;

			images++;
			drapeaux = flux_octet(f, o + 8);
			if (drapeaux < 0)
				break;
			o += 9;
			if (drapeaux & 0x80)
				o += 3u << ((drapeaux & 7) + 1);
			o++;			/* taille de code LZW */
		} else if (c == 0x21) {		/* une extension */
			o++;
		} else {
			break;			/* fin (0x3b) ou fichier coupé */
		}
		while ((t = flux_octet(f, o++)) > 0)
			o += (uint64_t)t;
		if (t < 0)
			break;
	}
	if (images >= 2)
		m->genre = GAL_ANIMEE;
	free(f);
	return 0;
}

/* ---- WEBP ---- */
static int webp(int fd, struct gal_meta *m)
{
	uint64_t o = 12;
	uint8_t e[18];
	int l = 0, h = 0;

	m->genre = GAL_PHOTO;
	for (int i = 0; i < 1000; i++) {
		uint32_t type, lg;

		if (!lire(fd, o, e, 8))
			break;
		type = be32(e);
		lg = le32(e + 4);
		if (type == QUATRE('V', 'P', '8', 'X') && lg >= 10 && lire(fd, o + 8, e, 10)) {
			if (e[0] & 0x02)
				m->genre = GAL_ANIMEE;
			l = 1 + (int)(e[4] | e[5] << 8 | e[6] << 16);
			h = 1 + (int)(e[7] | e[8] << 8 | e[9] << 16);
		} else if (type == QUATRE('V', 'P', '8', ' ') && !l && lg >= 10
				&& lire(fd, o + 8, e, 10)) {
			if (e[3] == 0x9d && e[4] == 0x01 && e[5] == 0x2a) {
				l = (int)(le16(e + 6) & 0x3fff);
				h = (int)(le16(e + 8) & 0x3fff);
			}
		} else if (type == QUATRE('V', 'P', '8', 'L') && !l && lg >= 5
				&& lire(fd, o + 8, e, 5)) {
			if (e[0] == 0x2f) {
				uint32_t b = le32(e + 1);

				l = (int)(b & 0x3fff) + 1;
				h = (int)(b >> 14 & 0x3fff) + 1;
			}
		} else if (type == QUATRE('E', 'X', 'I', 'F')) {
			exif_du_fichier(fd, o + 8, lg, m);
		}
		o += 8 + (uint64_t)lg + (lg & 1);
	}
	if (l <= 0 || h <= 0)
		return -1;
	m->largeur = l;
	m->hauteur = h;
	strcpy(m->format, "webp");
	return 0;
}

/* ---- ISO BMFF : HEIC, AVIF, MP4, MOV, 3GP ---- */
struct boite {
	uint32_t type;
	const uint8_t *d;	/* le contenu, après l'en-tête */
	size_t n;
};

/* La boîte qui commence à *o dans p[0..n) ; avance *o. Faux à la fin. */
static bool boite_suivante(const uint8_t *p, size_t n, size_t *o, struct boite *b)
{
	uint64_t taille;
	size_t tete = 8;

	if (*o + 8 > n)
		return false;
	taille = be32(p + *o);
	b->type = be32(p + *o + 4);
	if (taille == 1) {
		if (*o + 16 > n)
			return false;
		taille = be64(p + *o + 8);
		tete = 16;
	} else if (taille == 0) {
		taille = n - *o;
	}
	if (taille < tete || taille > n - *o)
		return false;
	b->d = p + *o + tete;
	b->n = (size_t)taille - tete;
	*o += (size_t)taille;
	return true;
}

static bool boite_trouver(const uint8_t *p, size_t n, uint32_t type, struct boite *b)
{
	size_t o = 0;

	while (boite_suivante(p, n, &o, b))
		if (b->type == type)
			return true;
	return false;
}

/* La boîte de premier niveau `type`, lue en mémoire si elle tient dans `max`. */
static uint8_t *boite_du_fichier(int fd, uint32_t type, size_t max, size_t *n)
{
	uint64_t o = 0;
	struct stat st;

	if (fstat(fd, &st) < 0)
		return NULL;
	for (int i = 0; i < 1000; i++) {
		uint8_t e[16];
		uint64_t taille, tete = 8;

		if (!lire(fd, o, e, 8))
			return NULL;
		taille = be32(e);
		if (taille == 1) {
			if (!lire(fd, o + 8, e + 8, 8))
				return NULL;
			taille = be64(e + 8);
			tete = 16;
		} else if (taille == 0) {
			taille = (uint64_t)st.st_size - o;
		}
		if (taille < tete || taille > (uint64_t)st.st_size - o)
			return NULL;
		if (be32(e + 4) == type) {
			uint8_t *p;

			if (taille - tete > max)
				return NULL;
			*n = (size_t)(taille - tete);
			p = malloc(*n ? *n : 1);
			if (p && !lire(fd, o + tete, p, *n)) {
				free(p);
				p = NULL;
			}
			return p;
		}
		o += taille;
	}
	return NULL;
}

static uint64_t entier_be(const uint8_t *p, int octets)
{
	uint64_t v = 0;

	for (int i = 0; i < octets; i++)
		v = v << 8 | p[i];
	return v;
}

/* Où est l'élément `id` d'après la boîte iloc. Faux s'il n'y est pas, ou
 * s'il n'est pas rangé simplement dans le fichier. */
static bool iloc_chercher(const struct boite *iloc, uint32_t id, uint64_t *ou, uint64_t *lg)
{
	const uint8_t *p = iloc->d;
	size_t n = iloc->n, o = 4;
	int version, t_ou, t_lg, t_base, t_index;
	uint32_t nombre;

	if (n < 8)
		return false;
	version = p[0];
	t_ou = p[4] >> 4;
	t_lg = p[4] & 15;
	t_base = p[5] >> 4;
	t_index = version ? p[5] & 15 : 0;
	o = 6;
	if (version < 2) {
		nombre = be16(p + o);
		o += 2;
	} else {
		nombre = be32(p + o);
		o += 4;
	}
	for (uint32_t i = 0; i < nombre; i++) {
		uint32_t courant, methode = 0, etendues;
		size_t tete = (version < 2 ? 2 : 4) + (version ? 2 : 0) + 2 + (size_t)t_base + 2;
		uint64_t base;

		if (o + tete > n)
			return false;
		if (version < 2) {
			courant = be16(p + o);
			o += 2;
		} else {
			courant = be32(p + o);
			o += 4;
		}
		if (version) {
			methode = be16(p + o) & 15;
			o += 2;
		}
		o += 2;		/* référence de données */
		base = entier_be(p + o, t_base);
		o += (size_t)t_base;
		etendues = be16(p + o);
		o += 2;
		if (o + (size_t)etendues * (size_t)(t_index + t_ou + t_lg) > n)
			return false;
		if (courant == id) {
			if (methode != 0 || etendues < 1)
				return false;
			*ou = base + entier_be(p + o + t_index, t_ou);
			*lg = entier_be(p + o + t_index + t_ou, t_lg);
			return true;
		}
		o += (size_t)etendues * (size_t)(t_index + t_ou + t_lg);
	}
	return false;
}

static int image_bmff(int fd, const char *format, struct gal_meta *m)
{
	struct boite meta, b, c;
	size_t n, o;
	uint8_t *p = boite_du_fichier(fd, QUATRE('m', 'e', 't', 'a'), META_MAX, &n);
	uint32_t id_exif = 0;
	int tourne = 0;
	int64_t surface = 0;

	if (!p)
		return -1;
	if (n < 4) {
		free(p);
		return -1;
	}
	meta.d = p + 4;		/* version et drapeaux */
	meta.n = n - 4;
	/* dimensions : la plus grande image décrite ; rotation appliquée par le décodeur */
	if (boite_trouver(meta.d, meta.n, QUATRE('i', 'p', 'r', 'p'), &b)
			&& boite_trouver(b.d, b.n, QUATRE('i', 'p', 'c', 'o'), &b)) {
		o = 0;
		while (boite_suivante(b.d, b.n, &o, &c)) {
			if (c.type == QUATRE('i', 's', 'p', 'e') && c.n >= 12) {
				int64_t l = be32(c.d + 4), h = be32(c.d + 8);

				if (l > 0 && h > 0 && l < 65536 && h < 65536 && l * h > surface) {
					surface = l * h;
					m->largeur = (int)l;
					m->hauteur = (int)h;
				}
			} else if (c.type == QUATRE('i', 'r', 'o', 't') && c.n >= 1) {
				tourne = c.d[0] & 3;
			}
		}
	}
	/* EXIF : un élément de type « Exif », situé par iloc */
	if (boite_trouver(meta.d, meta.n, QUATRE('i', 'i', 'n', 'f'), &b) && b.n >= 6) {
		o = b.d[0] ? 8 : 6;
		while (boite_suivante(b.d, b.n, &o, &c)) {
			if (c.type != QUATRE('i', 'n', 'f', 'e') || c.n < 12)
				continue;
			if (c.d[0] == 2 && be32(c.d + 8) == QUATRE('E', 'x', 'i', 'f'))
				id_exif = be16(c.d + 4);
			else if (c.d[0] == 3 && c.n >= 14
					&& be32(c.d + 10) == QUATRE('E', 'x', 'i', 'f'))
				id_exif = be32(c.d + 4);
		}
	}
	if (id_exif && boite_trouver(meta.d, meta.n, QUATRE('i', 'l', 'o', 'c'), &b)) {
		uint64_t ou, lg;
		uint8_t e[4];

		if (iloc_chercher(&b, id_exif, &ou, &lg) && lg > 12 && lire(fd, ou, e, 4)) {
			uint64_t saut = 4 + (uint64_t)be32(e);
			int l = m->largeur, h = m->hauteur;

			if (saut < lg)
				exif_du_fichier(fd, ou + saut, (size_t)(lg - saut), m);
			m->largeur = l;
			m->hauteur = h;
		}
	}
	free(p);
	if (m->largeur <= 0 || m->hauteur <= 0)
		return -1;
	if (tourne & 1) {
		int t = m->largeur;

		m->largeur = m->hauteur;
		m->hauteur = t;
	}
	m->orientation = 1;	/* le décodeur rend l'image déjà droite */
	m->genre = GAL_PHOTO;
	snprintf(m->format, sizeof m->format, "%s", format);
	return 0;
}

/* « +43.4800-001.5600/ » (ISO 6709) : latitude puis longitude signées. */
static void position_iso6709(const uint8_t *p, size_t n, struct gal_meta *m)
{
	char t[64], *fin;
	double lat, lon;

	if (n >= sizeof t)
		n = sizeof t - 1;
	memcpy(t, p, n);
	t[n] = 0;
	if (t[0] != '+' && t[0] != '-')
		return;
	lat = strtod(t, &fin);
	if (fin == t || (*fin != '+' && *fin != '-'))
		return;
	lon = strtod(fin, &fin);
	/* (NaN passe toutes les comparaisons : écarté d'abord ; revue du shell 6, défaut 4) */
	if (!isfinite(lat) || !isfinite(lon) || lat < -90 || lat > 90 || lon < -180 || lon > 180
			|| (lat == 0 && lon == 0))
		return;
	m->a_lieu = true;
	m->lat = lat;
	m->lon = lon;
}

static void piste(const struct boite *trak, struct gal_meta *m)
{
	struct boite t;
	const uint8_t *q;
	int32_t a, b, c, d;
	uint32_t l, h;

	if (!boite_trouver(trak->d, trak->n, QUATRE('t', 'k', 'h', 'd'), &t) || t.n < 84)
		return;
	q = t.d + (t.d[0] == 1 ? 52 : 40);
	if ((size_t)(q - t.d) + 44 > t.n)
		return;
	l = be32(q + 36) >> 16;
	h = be32(q + 40) >> 16;
	if (!l || !h || m->largeur)	/* pas une piste d'image, ou déjà trouvée */
		return;
	a = (int32_t)be32(q);
	b = (int32_t)be32(q + 4);
	c = (int32_t)be32(q + 12);
	d = (int32_t)be32(q + 16);
	m->largeur = (int)l;
	m->hauteur = (int)h;
	if (a == 0 && d == 0 && b > 0 && c < 0)
		m->orientation = 6;	/* quart de tour à droite */
	else if (a == 0 && d == 0 && b < 0 && c > 0)
		m->orientation = 8;
	else if (a < 0 && d < 0)
		m->orientation = 3;
}

static int video_bmff(int fd, const char *format, struct gal_meta *m)
{
	size_t n, o = 0;
	uint8_t *p = boite_du_fichier(fd, QUATRE('m', 'o', 'o', 'v'), MOOV_MAX, &n);
	struct boite b, c;

	m->genre = GAL_VIDEO;
	snprintf(m->format, sizeof m->format, "%s", format);
	if (!p)
		return 0;	/* reconnu, mais sans table lisible : durée inconnue */
	while (boite_suivante(p, n, &o, &b)) {
		if (b.type == QUATRE('m', 'v', 'h', 'd') && b.n >= 20) {
			uint64_t cree, echelle, duree;

			if (b.d[0] == 1 && b.n >= 32) {
				cree = be64(b.d + 4);
				echelle = be32(b.d + 20);
				duree = be64(b.d + 24);
			} else {
				cree = be32(b.d + 4);
				echelle = be32(b.d + 12);
				duree = be32(b.d + 16);
			}
			if (echelle && duree < UINT64_MAX / 1000)
				m->duree_ms = (int64_t)(duree * 1000 / echelle);
			/* secondes depuis 1904, en UTC */
			if (cree > 2082844800u && !m->date) {
				m->date = gal_local((int64_t)(cree - 2082844800u));
				m->date_source = GAL_DATE_CONTENEUR;
			}
		} else if (b.type == QUATRE('t', 'r', 'a', 'k')) {
			piste(&b, m);
		} else if (b.type == QUATRE('u', 'd', 't', 'a')) {
			if (boite_trouver(b.d, b.n, QUATRE(0xa9, 'x', 'y', 'z'), &c) && c.n > 4)
				position_iso6709(c.d + 4, c.n - 4, m);
		}
	}
	free(p);
	return 0;
}

static bool marque_parmi(const uint8_t *tete, size_t n, const char *const *liste)
{
	size_t fin = be32(tete);

	if (fin > n)
		fin = n;
	for (size_t o = 8; o + 4 <= fin; o += o == 8 ? 8 : 4)
		for (int i = 0; liste[i]; i++)
			if (memcmp(tete + o, liste[i], 4) == 0)
				return true;
	return false;
}

static int bmff(int fd, const uint8_t *tete, size_t n, struct gal_meta *m)
{
	static const char *const avif[] = { "avif", "avis", NULL };
	static const char *const heic[] = { "heic", "heix", "hevc", "hevx", "heim", "heis",
		"mif1", "msf1", NULL };
	uint32_t type = be32(tete + 4);

	if (type == QUATRE('f', 't', 'y', 'p')) {
		if (marque_parmi(tete, n, avif))
			return image_bmff(fd, "avif", m);
		if (marque_parmi(tete, n, heic))
			return image_bmff(fd, "heic", m);
		if (memcmp(tete + 8, "qt  ", 4) == 0)
			return video_bmff(fd, "mov", m);
		if (memcmp(tete + 8, "3g", 2) == 0)
			return video_bmff(fd, "3gp", m);
		return video_bmff(fd, "mp4", m);
	}
	/* vieux MOV sans « ftyp » */
	if (type == QUATRE('m', 'o', 'o', 'v') || type == QUATRE('m', 'd', 'a', 't')
			|| type == QUATRE('w', 'i', 'd', 'e') || type == QUATRE('f', 'r', 'e', 'e')
			|| type == QUATRE('s', 'k', 'i', 'p'))
		return video_bmff(fd, "mov", m);
	return -1;
}

int gal_format_lire(int fd, struct gal_meta *m)
{
	uint8_t tete[64];
	ssize_t n;

	memset(m, 0, sizeof *m);
	m->orientation = 1;
	m->duree_ms = -1;
	n = pread(fd, tete, sizeof tete, 0);
	if (n < 12)
		return -1;
	if (tete[0] == 0xff && tete[1] == 0xd8 && tete[2] == 0xff)
		return jpeg(fd, m);
	if (memcmp(tete, "\x89PNG\r\n\x1a\n", 8) == 0)
		return png(fd, m);
	if (n >= 13 && (memcmp(tete, "GIF87a", 6) == 0 || memcmp(tete, "GIF89a", 6) == 0))
		return gif(fd, tete, m);
	if (memcmp(tete, "RIFF", 4) == 0 && memcmp(tete + 8, "WEBP", 4) == 0)
		return webp(fd, m);
	if (memcmp(tete, "RIFF", 4) == 0 && memcmp(tete + 8, "AVI ", 4) == 0) {
		m->genre = GAL_VIDEO;
		strcpy(m->format, "avi");
		return 0;
	}
	if (tete[0] == 'B' && tete[1] == 'M' && n >= 26) {
		/* en 64 bits : -INT32_MIN déborderait (revue du shell 6, défaut 5) */
		int64_t l = (int32_t)le32(tete + 18), h = (int32_t)le32(tete + 22);

		h = h < 0 ? -h : h;
		if (l <= 0 || h <= 0 || l > INT32_MAX || h > INT32_MAX)
			return -1;
		m->largeur = (int)l;
		m->hauteur = (int)h;
		m->genre = GAL_PHOTO;
		strcpy(m->format, "bmp");
		return 0;
	}
	if (memcmp(tete, "II*\0", 4) == 0 || memcmp(tete, "MM\0*", 4) == 0) {
		struct stat st;

		/* Le répertoire d'un TIFF est souvent après l'image (libtiff) : le
		 * fichier entier est projeté en mémoire, et le lecteur EXIF (borné)
		 * n'en touche que les pages qu'il lit (revue du shell 6, défaut 3). */
		if (fstat(fd, &st) == 0 && st.st_size >= 8 && (uint64_t)st.st_size <= ((uint64_t)1 << 31)) {
			void *p = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);

			if (p != MAP_FAILED) {
				gal_exif_lire(p, (size_t)st.st_size, m);
				munmap(p, (size_t)st.st_size);
			}
		}
		if (m->largeur <= 0 || m->hauteur <= 0)
			return -1;
		m->genre = GAL_PHOTO;
		strcpy(m->format, "tiff");
		return 0;
	}
	if (be32(tete) == 0x1a45dfa3) {		/* Matroska ou WebM */
		m->genre = GAL_VIDEO;
		strcpy(m->format, memmem(tete, (size_t)n, "webm", 4) ? "webm" : "mkv");
		return 0;
	}
	return bmff(fd, tete, (size_t)n, m);
}

int gal_genre_extension(const char *nom, size_t n)
{
	static const char *const photos[] = { "jpg", "jpeg", "png", "webp", "heic", "heif",
		"avif", "bmp", "tif", "tiff", NULL };
	static const char *const videos[] = { "mp4", "m4v", "mov", "3gp", "mkv", "webm", "avi",
		NULL };
	size_t p = n;
	char ext[8];

	while (p > 0 && nom[p - 1] != '.')
		p--;
	if (p < 2 || n - p == 0 || n - p >= sizeof ext)
		return 0;
	memcpy(ext, nom + p, n - p);
	ext[n - p] = 0;
	for (int i = 0; photos[i]; i++)
		if (strcasecmp(ext, photos[i]) == 0)
			return GAL_PHOTO;
	if (strcasecmp(ext, "gif") == 0)
		return GAL_ANIMEE;
	for (int i = 0; videos[i]; i++)
		if (strcasecmp(ext, videos[i]) == 0)
			return GAL_VIDEO;
	return 0;
}
