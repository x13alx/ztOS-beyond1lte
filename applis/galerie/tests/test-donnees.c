// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie : essais sans écran de la couche de données. Tout se passe dans un
 * dossier personnel jetable (mkdtemp) : dates, EXIF, en-têtes des formats,
 * balayage différentiel, extraction, mise en page, albums, corbeille, base.
 * Les fichiers d'essai sont fabriqués ici, octet par octet.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include "../gal.h"
#include "zc-corbeille.h"

#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static int fautes, controles;
#define VERIFIER(c) do { controles++; if (!(c)) { fautes++; \
	fprintf(stderr, "FAUTE %s:%d : %s\n", __FILE__, __LINE__, #c); } } while (0)

static char maison[256];

/* ---- fabrication des fichiers ---- */
struct tampon { uint8_t d[4096]; size_t n; };

static void oct(struct tampon *t, const void *p, size_t n)
{
	memcpy(t->d + t->n, p, n);
	t->n += n;
}
static void b32(struct tampon *t, uint32_t v)
{
	uint8_t e[4] = { v >> 24, v >> 16, v >> 8, v };

	oct(t, e, 4);
}
static void b16(struct tampon *t, uint32_t v)
{
	uint8_t e[2] = { v >> 8, v };

	oct(t, e, 2);
}
static void l16(uint8_t *p, uint32_t v) { p[0] = v; p[1] = v >> 8; }
static void l32(uint8_t *p, uint32_t v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }

/* Une entrée de répertoire TIFF petit-boutiste ; les valeurs longues vont au tas. */
static void entree(uint8_t *bloc, size_t *pos, size_t *tas, uint32_t etiquette, uint32_t type,
		uint32_t nombre, const void *donnees, size_t octets, uint32_t valeur)
{
	uint8_t *e = bloc + *pos;

	l16(e, etiquette);
	l16(e + 2, type);
	l32(e + 4, nombre);
	if (donnees && octets > 4) {
		l32(e + 8, (uint32_t)*tas);
		memcpy(bloc + *tas, donnees, octets);
		*tas += octets + (octets & 1);
	} else if (donnees) {
		memset(e + 8, 0, 4);
		memcpy(e + 8, donnees, octets);
	} else if (type == 3) {
		l16(e + 8, valeur);
		l16(e + 10, 0);
	} else {
		l32(e + 8, valeur);
	}
	*pos += 12;
}

/* Un bloc EXIF complet : appareil, orientation 6, date, exposition, position
 * 43°28'48" N, 1°33'36" O (43,48 ; -1,56). Rend sa taille. */
static size_t exif_essai(uint8_t *bloc)
{
	static const uint32_t ouverture[2] = { 15, 10 }, pose[2] = { 1, 250 }, focale[2] = { 43, 10 };
	static const uint32_t lat[6] = { 43, 1, 28, 1, 48, 1 }, lon[6] = { 1, 1, 33, 1, 36, 1 };
	size_t pos, tas = 320;

	memset(bloc, 0, 600);
	memcpy(bloc, "II*\0", 4);
	l32(bloc + 4, 8);
	pos = 8;
	l16(bloc + pos, 5);
	pos += 2;
	entree(bloc, &pos, &tas, 0x10f, 2, 5, "ztOS", 5, 0);
	entree(bloc, &pos, &tas, 0x110, 2, 9, "ztCamera", 9, 0);
	entree(bloc, &pos, &tas, 0x112, 3, 1, NULL, 0, 6);
	entree(bloc, &pos, &tas, 0x8769, 4, 1, NULL, 0, 100);
	entree(bloc, &pos, &tas, 0x8825, 4, 1, NULL, 0, 200);
	pos = 100;
	l16(bloc + pos, 5);
	pos += 2;
	entree(bloc, &pos, &tas, 0x829a, 5, 1, pose, 8, 0);
	entree(bloc, &pos, &tas, 0x829d, 5, 1, ouverture, 8, 0);
	entree(bloc, &pos, &tas, 0x8827, 3, 1, NULL, 0, 50);
	entree(bloc, &pos, &tas, 0x9003, 2, 20, "2026:12:08 14:32:10", 20, 0);
	entree(bloc, &pos, &tas, 0x920a, 5, 1, focale, 8, 0);
	pos = 200;
	l16(bloc + pos, 4);
	pos += 2;
	entree(bloc, &pos, &tas, 1, 2, 2, "N", 2, 0);
	entree(bloc, &pos, &tas, 2, 5, 3, lat, 24, 0);
	entree(bloc, &pos, &tas, 3, 2, 2, "W", 2, 0);
	entree(bloc, &pos, &tas, 4, 5, 3, lon, 24, 0);
	return tas;
}

static void jpeg_essai(struct tampon *t, int largeur, int hauteur, bool avec_exif)
{
	uint8_t bloc[600];

	t->n = 0;
	oct(t, "\xff\xd8", 2);
	oct(t, "\xff\xe0\x00\x10JFIF\0\1\1\0\0\1\0\1\0\0", 18);
	if (avec_exif) {
		size_t n = exif_essai(bloc);

		oct(t, "\xff\xe1", 2);
		b16(t, (uint32_t)n + 8);
		oct(t, "Exif\0\0", 6);
		oct(t, bloc, n);
	}
	oct(t, "\xff\xc0\x00\x11\x08", 5);
	b16(t, (uint32_t)hauteur);
	b16(t, (uint32_t)largeur);
	oct(t, "\3\1\x22\0\2\x11\1\3\x11\1", 10);
	oct(t, "\xff\xda\x00\x02\xff\xd9", 6);
}

static void png_essai(struct tampon *t, int largeur, int hauteur, bool anime)
{
	t->n = 0;
	oct(t, "\x89PNG\r\n\x1a\n", 8);
	b32(t, 13);
	oct(t, "IHDR", 4);
	b32(t, (uint32_t)largeur);
	b32(t, (uint32_t)hauteur);
	oct(t, "\x08\x02\0\0\0", 5);
	b32(t, 0);
	if (anime) {
		b32(t, 8);
		oct(t, "acTL\0\0\0\2\0\0\0\0", 12);
		b32(t, 0);
	}
	b32(t, 4);
	oct(t, "IDATabcd", 8);
	b32(t, 0);
	b32(t, 0);
	oct(t, "IEND", 4);
	b32(t, 0);
}

static void gif_essai(struct tampon *t, int images)
{
	t->n = 0;
	oct(t, "GIF89a", 6);
	oct(t, "\x20\0\x10\0\x80\0\0", 7);		/* 32 × 16, table de 2 couleurs */
	oct(t, "\0\0\0\xff\xff\xff", 6);
	for (int i = 0; i < images; i++) {
		oct(t, "\x21\xf9\4\0\x0a\0\0\0", 8);	/* extension de contrôle */
		oct(t, "\x2c\0\0\0\0\x20\0\x10\0\0", 10);
		oct(t, "\2\2\x4c\1\0", 5);		/* code LZW, un sous-bloc, fin */
	}
	oct(t, "\x3b", 1);
}

static void webp_essai(struct tampon *t, bool anime)
{
	t->n = 0;
	oct(t, "RIFF\x1e\0\0\0WEBPVP8X\x0a\0\0\0", 20);
	oct(t, anime ? "\2" : "\0", 1);
	oct(t, "\0\0\0\x3f\1\0\xef\0\0", 9);		/* 320 × 240 */
}

static void boite_ouvrir(struct tampon *t, const char *type, size_t *marque)
{
	*marque = t->n;
	b32(t, 0);
	oct(t, type, 4);
}
static void boite_fermer(struct tampon *t, size_t marque)
{
	uint32_t n = (uint32_t)(t->n - marque);

	t->d[marque] = n >> 24;
	t->d[marque + 1] = n >> 16;
	t->d[marque + 2] = n >> 8;
	t->d[marque + 3] = n;
}

/* MP4 : 1920 × 1080 tourné d'un quart de tour, `duree_ms`, créé le
 * 2026-12-11 18:15:02 UTC, position +43.4800-001.5600. */
static void mp4_essai(struct tampon *t, const char *marque, uint32_t duree_ms)
{
	size_t moov, b, trak;

	t->n = 0;
	boite_ouvrir(t, "ftyp", &b);
	oct(t, marque, 4);
	b32(t, 0);
	oct(t, "isom", 4);
	boite_fermer(t, b);
	boite_ouvrir(t, "mdat", &b);
	oct(t, "donnees!", 8);
	boite_fermer(t, b);
	boite_ouvrir(t, "moov", &moov);
	boite_ouvrir(t, "mvhd", &b);
	b32(t, 0);
	b32(t, (uint32_t)(1797012902u + 2082844800u));	/* 2026-12-11 18:15:02 UTC */
	b32(t, 0);
	b32(t, 1000);
	b32(t, duree_ms);
	for (int i = 0; i < 20; i++)
		b32(t, 0);
	boite_fermer(t, b);
	boite_ouvrir(t, "trak", &trak);
	boite_ouvrir(t, "tkhd", &b);
	b32(t, 0);
	for (int i = 0; i < 9; i++)
		b32(t, 0);
	b32(t, 0);		/* a */
	b32(t, 0x00010000);	/* b */
	b32(t, 0);
	b32(t, 0xffff0000);	/* c = -1 */
	b32(t, 0);		/* d */
	b32(t, 0);
	b32(t, 0);
	b32(t, 0);
	b32(t, 0x40000000);
	b32(t, 1920u << 16);
	b32(t, 1080u << 16);
	boite_fermer(t, b);
	boite_fermer(t, trak);
	boite_ouvrir(t, "udta", &b);
	b32(t, 8 + 4 + 18);
	oct(t, "\xa9xyz", 4);
	oct(t, "\0\x12\x15\xc7", 4);
	oct(t, "+43.4800-001.5600/", 18);
	boite_fermer(t, b);
	boite_fermer(t, moov);
}

/* HEIC : 4032 × 3024 avec un élément Exif situé par iloc. */
static void heic_essai(struct tampon *t)
{
	size_t meta, b, c, d, lieu_ou;
	uint8_t bloc[600];
	size_t n = exif_essai(bloc);

	t->n = 0;
	boite_ouvrir(t, "ftyp", &b);
	oct(t, "heic", 4);
	b32(t, 0);
	oct(t, "mif1heic", 8);
	boite_fermer(t, b);
	boite_ouvrir(t, "meta", &meta);
	b32(t, 0);
	boite_ouvrir(t, "iinf", &b);
	b32(t, 0);
	b16(t, 1);
	boite_ouvrir(t, "infe", &c);
	b32(t, 2u << 24);
	b16(t, 7);		/* identifiant de l'élément */
	b16(t, 0);
	oct(t, "Exif", 4);
	oct(t, "\0", 1);
	boite_fermer(t, c);
	boite_fermer(t, b);
	boite_ouvrir(t, "iloc", &b);
	b32(t, 0);
	oct(t, "\x44\x00", 2);	/* décalage et longueur sur 4 octets, pas de base */
	b16(t, 1);
	b16(t, 7);
	b16(t, 0);
	b16(t, 1);
	lieu_ou = t->n;
	b32(t, 0);
	b32(t, (uint32_t)n + 10);
	boite_fermer(t, b);
	boite_ouvrir(t, "iprp", &b);
	boite_ouvrir(t, "ipco", &c);
	boite_ouvrir(t, "ispe", &d);
	b32(t, 0);
	b32(t, 320);
	b32(t, 240);
	boite_fermer(t, d);
	boite_ouvrir(t, "ispe", &d);
	b32(t, 0);
	b32(t, 4032);
	b32(t, 3024);
	boite_fermer(t, d);
	boite_fermer(t, c);
	boite_fermer(t, b);
	boite_fermer(t, meta);
	/* l'élément Exif : 4 octets de décalage, « Exif\0\0 », puis le TIFF */
	t->d[lieu_ou] = t->n >> 24;
	t->d[lieu_ou + 1] = t->n >> 16;
	t->d[lieu_ou + 2] = t->n >> 8;
	t->d[lieu_ou + 3] = t->n;
	b32(t, 6);
	oct(t, "Exif\0\0", 6);
	oct(t, bloc, n);
}

/* ---- le dossier personnel d'essai ---- */
static void chemin_abs(const char *rel, char *sortie, size_t n)
{
	snprintf(sortie, n, "%s/%s", maison, rel);
}

static void dater(const char *rel, int64_t secondes)
{
	struct timespec ts[2] = { { secondes, 123456789 }, { secondes, 123456789 } };
	char c[512];

	chemin_abs(rel, c, sizeof c);
	utimensat(AT_FDCWD, c, ts, 0);
}

static void poser(const char *rel, const void *d, size_t n, int64_t secondes)
{
	char c[512], *barre;
	int fd;

	chemin_abs(rel, c, sizeof c);
	barre = strrchr(c, '/');
	*barre = 0;
	gal_mkdir_p(c, 0755);
	*barre = '/';
	fd = open(c, O_WRONLY | O_CREAT | O_TRUNC, 0644);
	if (fd < 0 || write(fd, d, n) != (ssize_t)n) {
		fprintf(stderr, "essai: écriture de %s impossible\n", c);
		exit(2);
	}
	close(fd);
	dater(rel, secondes);
}

static bool existe(const char *rel)
{
	char c[512];

	chemin_abs(rel, c, sizeof c);
	return access(c, F_OK) == 0;
}

static int64_t un_entier(struct gal *g, const char *sql)
{
	sqlite3_stmt *st;
	int64_t v = -1;

	if (sqlite3_prepare_v2(g->db, sql, -1, &st, NULL) != SQLITE_OK) {
		fprintf(stderr, "essai: %s : %s\n", sql, sqlite3_errmsg(g->db));
		return -1;
	}
	if (sqlite3_step(st) == SQLITE_ROW)
		v = sqlite3_column_int64(st, 0);
	sqlite3_finalize(st);
	return v;
}

static int64_t id_de(struct gal *g, const char *nom)
{
	char sql[256];

	snprintf(sql, sizeof sql, "SELECT id FROM media WHERE CAST(nom AS TEXT)='%s'", nom);
	return un_entier(g, sql);
}

static void tout_extraire(struct gal *g)
{
	int n;

	while ((n = gal_extraire(g, 3, NULL)) > 0)
		;
	VERIFIER(n == 0);
}

/* ---- les essais ---- */
static void essai_temps(void)
{
	int an, mois, jour, h, mi, s;

	VERIFIER(gal_civil(1970, 1, 1, 0, 0, 0) == 0);
	VERIFIER(gal_civil(2000, 3, 1, 0, 0, 0) == 951868800);
	VERIFIER(gal_civil(2026, 12, 11, 18, 15, 2) == 1797012902);
	gal_civil_inverse(1797012902, &an, &mois, &jour, &h, &mi, &s);
	VERIFIER(an == 2026 && mois == 12 && jour == 11 && h == 18 && mi == 15 && s == 2);
	gal_civil_inverse(-1, &an, &mois, &jour, &h, &mi, &s);
	VERIFIER(an == 1969 && mois == 12 && jour == 31 && h == 23 && s == 59);
	VERIFIER(gal_mois(1797012902) == 202612);
	VERIFIER(gal_date_du_nom("IMG_20261208_143210.jpg", 23) == gal_civil(2026, 12, 8, 14, 32, 10));
	VERIFIER(gal_date_du_nom("IMG_261208_143210_0.png", 23) == gal_civil(2026, 12, 8, 14, 32, 10));
	VERIFIER(gal_date_du_nom("Screenshot_20261101_080000.png", 30)
		== gal_civil(2026, 11, 1, 8, 0, 0));
	VERIFIER(gal_date_du_nom("vacances.jpg", 12) == 0);
	VERIFIER(gal_date_du_nom("IMG_20261308_143210.jpg", 23) == 0);	/* mois 13 */
	VERIFIER(gal_date_du_nom("123456789_123456.jpg", 20) == 0);	/* 9 chiffres */
	VERIFIER(gal_date_du_nom("20261208_1432101.jpg", 20) == 0);	/* 7 chiffres */
	VERIFIER(gal_local(1797012902) == 1797012902);			/* TZ=UTC dans cet essai */
}

static void essai_exif(void)
{
	uint8_t bloc[600], gros[] = { 'M', 'M', 0, 42, 0, 0, 0, 8, 0, 1,
		0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 8, 0, 0, 0, 0, 0, 0 };
	size_t n = exif_essai(bloc);
	struct gal_meta m;
	int64_t mx, my;

	memset(&m, 0, sizeof m);
	m.orientation = 1;
	gal_exif_lire(bloc, n, &m);
	VERIFIER(m.date == gal_civil(2026, 12, 8, 14, 32, 10) && m.date_source == GAL_DATE_EXIF);
	VERIFIER(m.orientation == 6);
	VERIFIER(strcmp(m.marque, "ztOS") == 0 && strcmp(m.modele, "ztCamera") == 0);
	VERIFIER(fabs(m.ouverture - 1.5) < 1e-9 && fabs(m.pose - 0.004) < 1e-9 && m.iso == 50);
	VERIFIER(fabs(m.focale - 4.3) < 1e-9);
	VERIFIER(m.a_lieu && fabs(m.lat - 43.48) < 1e-9 && fabs(m.lon + 1.56) < 1e-9);
	/* gros-boutiste */
	memset(&m, 0, sizeof m);
	gal_exif_lire(gros, sizeof gros, &m);
	VERIFIER(m.orientation == 8);
	/* bloc coupé à chaque longueur, puis chaque octet abîmé : aucune lecture hors du bloc */
	for (size_t l = 0; l <= n; l++) {
		uint8_t *copie = malloc(l ? l : 1);

		memcpy(copie, bloc, l);
		memset(&m, 0, sizeof m);
		gal_exif_lire(copie, l, &m);
		free(copie);
	}
	for (size_t i = 0; i < n; i++) {
		uint8_t *copie = malloc(n);

		memcpy(copie, bloc, n);
		copie[i] ^= 0xff;
		memset(&m, 0, sizeof m);
		gal_exif_lire(copie, n, &m);
		VERIFIER(!m.a_lieu || (fabs(m.lat) <= 90 && fabs(m.lon) <= 180));
		free(copie);
	}
	gal_mercator(0, 0, &mx, &my);
	VERIFIER(mx == 536870912 && my == 536870912);
	gal_mercator(85.06, -180, &mx, &my);
	VERIFIER(mx == 0 && my == 0);
	gal_mercator(-89, 180, &mx, &my);
	VERIFIER(mx == 1073741823 && my == 1073741823);
	gal_mercator(48.8566, 2.3522, &mx, &my);	/* Paris : tuile 518, 352 au zoom 10 */
	VERIFIER(mx >> 20 == 518 && my >> 20 == 352);
}

static int lire_tampon(const struct tampon *t, size_t n, struct gal_meta *m)
{
	char c[512];
	int fd, r;

	snprintf(c, sizeof c, "%s/essai.bin", maison);
	fd = open(c, O_RDWR | O_CREAT | O_TRUNC, 0600);
	if (fd < 0 || write(fd, t->d, n) != (ssize_t)n)
		exit(2);
	r = gal_format_lire(fd, m);
	close(fd);
	unlink(c);
	return r;
}

static void essai_formats(void)
{
	struct tampon t;
	struct gal_meta m;

	jpeg_essai(&t, 4032, 3024, true);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0);
	VERIFIER(m.genre == GAL_PHOTO && strcmp(m.format, "jpeg") == 0);
	VERIFIER(m.largeur == 4032 && m.hauteur == 3024 && m.orientation == 6 && m.a_lieu);
	VERIFIER(m.date == gal_civil(2026, 12, 8, 14, 32, 10) && m.duree_ms == -1);
	jpeg_essai(&t, 640, 480, false);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.largeur == 640 && m.date == 0 && !m.a_lieu);
	/* tout fichier coupé : jamais de plantage, et un JPEG sans son en-tête d'image est refusé */
	jpeg_essai(&t, 4032, 3024, true);
	for (size_t l = 0; l < t.n; l++)
		lire_tampon(&t, l, &m);
	VERIFIER(lire_tampon(&t, 40, &m) == -1 && m.genre == 0);

	png_essai(&t, 1440, 3040, false);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_PHOTO);
	VERIFIER(strcmp(m.format, "png") == 0 && m.largeur == 1440 && m.hauteur == 3040);
	png_essai(&t, 100, 50, true);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_ANIMEE);
	for (size_t l = 0; l < t.n; l++)
		lire_tampon(&t, l, &m);

	gif_essai(&t, 1);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_PHOTO);
	VERIFIER(strcmp(m.format, "gif") == 0 && m.largeur == 32 && m.hauteur == 16);
	gif_essai(&t, 3);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_ANIMEE);
	for (size_t l = 0; l < t.n; l++)
		lire_tampon(&t, l, &m);

	webp_essai(&t, false);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_PHOTO);
	VERIFIER(strcmp(m.format, "webp") == 0 && m.largeur == 320 && m.hauteur == 240);
	webp_essai(&t, true);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_ANIMEE);

	mp4_essai(&t, "isom", 42000);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_VIDEO);
	VERIFIER(strcmp(m.format, "mp4") == 0 && m.duree_ms == 42000);
	VERIFIER(m.largeur == 1920 && m.hauteur == 1080 && m.orientation == 6);
	VERIFIER(m.date == 1797012902 && m.date_source == GAL_DATE_CONTENEUR);
	VERIFIER(m.a_lieu && fabs(m.lat - 43.48) < 1e-9 && fabs(m.lon + 1.56) < 1e-9);
	mp4_essai(&t, "qt  ", 2000);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && strcmp(m.format, "mov") == 0);
	for (size_t l = 0; l < t.n; l++)
		lire_tampon(&t, l, &m);

	heic_essai(&t);
	VERIFIER(lire_tampon(&t, t.n, &m) == 0 && m.genre == GAL_PHOTO);
	VERIFIER(strcmp(m.format, "heic") == 0 && m.largeur == 4032 && m.hauteur == 3024);
	VERIFIER(m.orientation == 1 && m.a_lieu && m.iso == 50);
	VERIFIER(m.date == gal_civil(2026, 12, 8, 14, 32, 10));
	for (size_t l = 0; l < t.n; l++)
		lire_tampon(&t, l, &m);

	memcpy(t.d, "ceci n'est pas une image, juste du texte", 40);
	VERIFIER(lire_tampon(&t, 40, &m) == -1 && m.genre == 0);
	VERIFIER(gal_genre_extension("a.JPG", 5) == GAL_PHOTO);
	VERIFIER(gal_genre_extension("a.gif", 5) == GAL_ANIMEE);
	VERIFIER(gal_genre_extension("a.Mp4", 5) == GAL_VIDEO);
	VERIFIER(gal_genre_extension("a.txt", 5) == 0 && gal_genre_extension("jpg", 3) == 0);
	VERIFIER(gal_genre_extension(".jpg", 4) == 0);
}

static void bibliotheque(void)
{
	struct tampon t;

	png_essai(&t, 1440, 3040, false);
	poser("Pictures/ztCamera/IMG_261208_143210_0.png", t.d, t.n, 1797000000);
	poser("Pictures/Screenshots/Screenshot_20261101_080000.png", t.d, t.n, 1797000001);
	jpeg_essai(&t, 4032, 3024, true);
	poser("Pictures/ztCamera/photo-exif.jpg", t.d, t.n, 1797000002);
	jpeg_essai(&t, 800, 600, false);
	poser("Pictures/voyage/a.jpg", t.d, t.n, 1790000000);		/* 2026-09-21 */
	jpeg_essai(&t, 801, 600, false);
	poser("Pictures/voyage/b.jpg", t.d, t.n, 1790000500);
	poser("Pictures/voyage/.cache.jpg", t.d, t.n, 1790000600);
	poser("Pictures/secret/x.jpg", t.d, t.n, 1790000700);
	poser("Pictures/secret/.nomedia", "", 0, 1790000700);
	poser("Pictures/secret/dessous/y.jpg", t.d, t.n, 1790000700);
	mp4_essai(&t, "isom", 42000);
	poser("Videos/VID_20261211_181502.mp4", t.d, t.n, 1797100000);
	gif_essai(&t, 3);
	poser("Downloads/anim.gif", t.d, t.n, 1780000000);
	poser("Downloads/note.txt", "bonjour", 7, 1780000000);
	poser("Downloads/faux.jpg", "pas une image du tout, non", 26, 1780000100);
	heic_essai(&t);
	poser("Pictures/voyage/IMG_0001.heic", t.d, t.n, 1790001000);
	mp4_essai(&t, "qt  ", 2000);
	poser("Pictures/voyage/IMG_0001.mov", t.d, t.n, 1790001001);
}

static void essai_balayage(struct gal *g)
{
	struct gal_bilan b;
	struct tampon t;
	char c[512], d[512];
	int64_t a, id;

	VERIFIER(gal_balayer(g, &b, NULL) == 0);
	VERIFIER(b.nouveaux == 10 && b.modifies == 0 && b.disparus == 0 && b.deplaces == 0);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE etat=0") == 10);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM dossier") == 5);
	/* avant toute lecture : la date vient du nom, sinon du fichier */
	VERIFIER(un_entier(g, "SELECT date_tri FROM media WHERE CAST(nom AS TEXT)"
		" LIKE 'Screenshot%'") == gal_civil(2026, 11, 1, 8, 0, 0));
	VERIFIER(un_entier(g, "SELECT date_source FROM media WHERE CAST(nom AS TEXT)='a.jpg'") == 0);
	VERIFIER(un_entier(g, "SELECT genre FROM dossier WHERE CAST(chemin AS TEXT)"
		"='Pictures/ztCamera'") == GAL_DOSSIER_APPAREIL);
	VERIFIER(un_entier(g, "SELECT genre FROM dossier WHERE CAST(chemin AS TEXT)"
		"='Pictures/Screenshots'") == GAL_DOSSIER_CAPTURES);

	tout_extraire(g);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE etat=1") == 9);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE etat=2") == 1);
	VERIFIER(un_entier(g, "SELECT etat FROM media WHERE CAST(nom AS TEXT)='faux.jpg'") == 2);
	VERIFIER(un_entier(g, "SELECT date_tri FROM media WHERE CAST(nom AS TEXT)='photo-exif.jpg'")
		== gal_civil(2026, 12, 8, 14, 32, 10));
	VERIFIER(un_entier(g, "SELECT largeur*10000+hauteur FROM media WHERE CAST(nom AS TEXT)"
		"='photo-exif.jpg'") == 40323024);
	VERIFIER(un_entier(g, "SELECT orientation FROM media WHERE CAST(nom AS TEXT)"
		"='photo-exif.jpg'") == 6);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE mx IS NOT NULL") == 4);
	VERIFIER(un_entier(g, "SELECT duree_ms FROM media WHERE CAST(nom AS TEXT) LIKE 'VID%'")
		== 42000);
	VERIFIER(un_entier(g, "SELECT genre FROM media WHERE CAST(nom AS TEXT)='anim.gif'")
		== GAL_ANIMEE);
	VERIFIER(un_entier(g, "SELECT mois FROM media WHERE CAST(nom AS TEXT)='a.jpg'") == 202609);
	/* photo animée : la photo retient la petite vidéo de même nom */
	VERIFIER(un_entier(g, "SELECT paire_id FROM media WHERE CAST(nom AS TEXT)='IMG_0001.heic'")
		== id_de(g, "IMG_0001.mov"));
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE paire_id IS NOT NULL") == 1);

	/* rien n'a changé : rien n'est écrit */
	VERIFIER(gal_balayer(g, &b, NULL) == 0);
	VERIFIER(b.nouveaux == 0 && b.modifies == 0 && b.disparus == 0 && b.inchanges == 10);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE etat=0") == 0);

	/* un fichier retouché sur place repasse « à lire » */
	jpeg_essai(&t, 1024, 768, false);
	poser("Pictures/voyage/b.jpg", t.d, t.n, 1790009999);
	/* un fichier déplacé garde sa ligne, son favori et son album */
	a = id_de(g, "a.jpg");
	VERIFIER(gal_favori(g, a, true) == 0);
	chemin_abs("Pictures/voyage/a.jpg", c, sizeof c);
	chemin_abs("Pictures/ailleurs", d, sizeof d);
	mkdir(d, 0755);
	chemin_abs("Pictures/ailleurs/renomme.jpg", d, sizeof d);
	VERIFIER(rename(c, d) == 0);
	/* un fichier supprimé perd sa ligne */
	chemin_abs("Downloads/anim.gif", c, sizeof c);
	unlink(c);
	VERIFIER(gal_balayer(g, &b, NULL) == 0);
	VERIFIER(b.nouveaux == 0 && b.modifies == 1 && b.deplaces == 1 && b.disparus == 1);
	VERIFIER(id_de(g, "renomme.jpg") == a && id_de(g, "a.jpg") == -1);
	VERIFIER(un_entier(g, "SELECT favori FROM media WHERE CAST(nom AS TEXT)='renomme.jpg'") == 1);
	VERIFIER(un_entier(g, "SELECT CAST(d.chemin AS TEXT)='Pictures/ailleurs' FROM media m"
		" JOIN dossier d ON d.id=m.dossier_id WHERE m.id=(SELECT id FROM media"
		" WHERE favori=1)") == 1);
	VERIFIER(id_de(g, "anim.gif") == -1);
	VERIFIER(un_entier(g, "SELECT etat FROM media WHERE CAST(nom AS TEXT)='b.jpg'") == 0);
	tout_extraire(g);
	VERIFIER(un_entier(g, "SELECT largeur FROM media WHERE CAST(nom AS TEXT)='b.jpg'") == 1024);

	/* un dossier qu'on ne peut plus lire : le balayage échoue, rien n'est retiré */
	if (geteuid() != 0) {
		chemin_abs("Pictures/ailleurs", d, sizeof d);
		chmod(d, 0);
		VERIFIER(gal_balayer(g, &b, NULL) == -1);
		chmod(d, 0755);
		VERIFIER(id_de(g, "renomme.jpg") == a);
	}
	/* un « .nomedia » cache le dossier : ses médias sortent de l'index */
	id = un_entier(g, "SELECT COUNT(*) FROM media");
	poser("Pictures/ailleurs/.nomedia", "", 0, 1790000700);
	VERIFIER(gal_balayer(g, &b, NULL) == 0 && b.disparus == 1);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media") == id - 1);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM dossier WHERE CAST(chemin AS TEXT)"
		"='Pictures/ailleurs'") == 0);
	chemin_abs("Pictures/ailleurs/.nomedia", c, sizeof c);
	unlink(c);
	VERIFIER(gal_balayer(g, &b, NULL) == 0 && b.nouveaux == 1);
	tout_extraire(g);
	/* (revenu comme un nouveau média : son favori est à redonner) */
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE favori=1") == 0);
	VERIFIER(gal_favori(g, id_de(g, "renomme.jpg"), true) == 0);
	/* arrêt demandé : tout est annulé */
	{
		volatile bool arret = true;

		jpeg_essai(&t, 10, 10, false);
		poser("Pictures/voyage/tard.jpg", t.d, t.n, 1790000000);
		VERIFIER(gal_balayer(g, &b, &arret) == -1 && id_de(g, "tard.jpg") == -1);
		chemin_abs("Pictures/voyage/tard.jpg", c, sizeof c);
		unlink(c);
	}
}

static void essai_index(struct gal *g)
{
	struct gal_filtre f = { .type = GAL_F_TOUT };
	struct gal_liste l;
	struct gal_page p;
	uint32_t recent;
	int n;

	/* 7 médias visibles : 9 lignes, moins la vidéo jumelle et le fichier illisible */
	VERIFIER(gal_lister(g, &f, &l) == 0 && l.n == 7);
	for (int i = 1; i < l.n; i++)
		VERIFIER(l.v[i - 1].date >= l.v[i].date);
	VERIFIER(l.v[0].genre == GAL_VIDEO && l.v[0].duree_s == 42);
	VERIFIER(sizeof(struct gal_item) == 24);	/* avec la version de sa vignette */
	VERIFIER(gal_compter(g, &f, &n, &recent) == 0 && n == 7 && recent == l.v[0].id);
	/* aujourd'hui = 2026-12-11 : la vidéo seule ; puis décembre (3), novembre (1), septembre (2) */
	VERIFIER(gal_page_calculer(&l, 3, gal_civil(2026, 12, 11, 20, 0, 0), true, &p) == 0);
	VERIFIER(p.n_sections == 4 && p.sections[0].cle == 0 && p.sections[0].n == 1);
	VERIFIER(p.sections[1].cle == 202612 && p.sections[1].n == 3);
	VERIFIER(p.sections[2].cle == 202611 && p.sections[2].n == 1);
	VERIFIER(p.sections[3].cle == 202609 && p.sections[3].n == 2);
	VERIFIER(p.n_rangees == 8);	/* 4 en-têtes + 4 rangées */
	VERIFIER(p.rangees[0].n == 0 && p.rangees[1].n == 1 && p.rangees[3].n == 3);
	VERIFIER(p.rangees[7].n == 2 && p.rangees[7].debut == 5 && p.rangees[7].section == 3);
	VERIFIER(gal_page_rangee_de(&p, 0) == 1 && gal_page_rangee_de(&p, 2) == 3);
	VERIFIER(gal_page_rangee_de(&p, 6) == 7 && gal_page_rangee_de(&p, 7) == -1);
	gal_page_liberer(&p);
	/* à 2 par ligne et sans « aujourd'hui » : décembre (4) prend deux rangées */
	VERIFIER(gal_page_calculer(&l, 2, 0, true, &p) == 0 && p.n_sections == 3);
	VERIFIER(p.n_rangees == 3 + 2 + 1 + 1);
	gal_page_liberer(&p);
	VERIFIER(gal_page_calculer(&l, 2, 0, false, &p) == 0 && p.n_rangees == 4);
	VERIFIER(p.n_sections == 1 && gal_page_rangee_de(&p, 5) == 2);
	gal_page_liberer(&p);
	gal_liste_liberer(&l);
	/* réglage « captures d'écran dans la chronologie » coupé */
	f.sans_captures = true;
	VERIFIER(gal_lister(g, &f, &l) == 0 && l.n == 6);
	gal_liste_liberer(&l);
	f = (struct gal_filtre){ .type = GAL_F_VIDEOS };
	VERIFIER(gal_lister(g, &f, &l) == 0 && l.n == 1);
	gal_liste_liberer(&l);
	f = (struct gal_filtre){ .type = GAL_F_FAVORIS };
	VERIFIER(gal_lister(g, &f, &l) == 0 && l.n == 1 && (l.v[0].bits & GAL_BIT_FAVORI));
	gal_liste_liberer(&l);
	/* une case de la carte : les quatre médias du même lieu, moins la jumelle */
	f = (struct gal_filtre){ .type = GAL_F_CASE, .x0 = 0, .x1 = 1 << 30, .y0 = 0, .y1 = 1 << 30 };
	VERIFIER(gal_lister(g, &f, &l) == 0 && l.n == 3 && (l.v[0].bits & GAL_BIT_LIEU));
	gal_liste_liberer(&l);
	f = (struct gal_filtre){ .type = GAL_F_TOUT };
	VERIFIER(gal_page_calculer(&(struct gal_liste){ NULL, 0 }, 4, 0, true, &p) == 0);
	VERIFIER(p.n_rangees == 0 && gal_page_rangee_de(&p, 0) == -1);
}

static void essai_albums(struct gal *g)
{
	struct gal_album *v;
	struct gal_filtre f;
	struct gal_liste l;
	int64_t vacances, autre, a = id_de(g, "renomme.jpg"), b = id_de(g, "b.jpg");
	int n;

	VERIFIER(gal_albums(g, &v, &n) == 0);
	/* appareil photo (2), captures (1), vidéos (1), favoris (1), puis 3 dossiers */
	VERIFIER(n == 7 && v[0].type == GAL_ALB_APPAREIL && v[0].n == 2);
	VERIFIER(v[1].type == GAL_ALB_CAPTURES && v[1].n == 1);
	VERIFIER(v[2].type == GAL_ALB_VIDEOS && v[3].type == GAL_ALB_FAVORIS);
	VERIFIER(v[4].type == GAL_ALB_DOSSIER && strcmp(v[4].nom, "Videos") == 0);
	VERIFIER(v[0].couverture == (uint32_t)id_de(g, "photo-exif.jpg"));
	gal_album_filtre(&v[0], &f);
	VERIFIER(gal_lister(g, &f, &l) == 0 && l.n == 2);
	gal_liste_liberer(&l);
	free(v);

	vacances = gal_album_creer(g, "  Vacances ");
	VERIFIER(vacances > 0 && gal_album_creer(g, "Vacances") == -1);
	VERIFIER(gal_album_creer(g, "   ") == -1);
	autre = gal_album_creer(g, "Tizzy");
	VERIFIER(autre > 0 && gal_album_renommer(g, autre, "Vacances") == -1);
	VERIFIER(gal_album_renommer(g, autre, "Chat") == 0);
	VERIFIER(gal_album_ajouter(g, vacances, a) == 0 && gal_album_ajouter(g, vacances, b) == 0);
	VERIFIER(gal_album_ajouter(g, vacances, a) == 0);	/* deux fois : une seule ligne */
	VERIFIER(gal_album_ajouter(g, autre, a) == 0);		/* un média, deux albums */
	VERIFIER(gal_album_ajouter(g, vacances, 99999) == -1);	/* média inconnu */
	VERIFIER(gal_albums(g, &v, &n) == 0 && n == 9);
	VERIFIER(v[7].type == GAL_ALB_PERSO && strcmp(v[7].nom, "Chat") == 0 && v[7].n == 1);
	VERIFIER(strcmp(v[8].nom, "Vacances") == 0 && v[8].n == 2 && v[8].couverture == (uint32_t)b);
	gal_album_filtre(&v[8], &f);
	free(v);
	VERIFIER(gal_album_couverture(g, vacances, a) == 0);
	VERIFIER(gal_albums(g, &v, &n) == 0 && v[8].couverture == (uint32_t)a);
	free(v);
	VERIFIER(gal_album_retirer(g, vacances, a) == 0);
	VERIFIER(gal_albums(g, &v, &n) == 0 && v[8].n == 1 && v[8].couverture == (uint32_t)b);
	free(v);
	VERIFIER(gal_album_ajouter(g, vacances, a) == 0);
	VERIFIER(gal_album_supprimer(g, autre) == 0);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM album_media") == 2);
	VERIFIER(id_de(g, "renomme.jpg") == a);		/* supprimer un album ne supprime aucun média */
}

static void essai_corbeille(struct gal *g)
{
	struct gal_filtre tout = { .type = GAL_F_TOUT }, corb = { .type = GAL_F_CORBEILLE };
	int64_t a = id_de(g, "renomme.jpg"), b = id_de(g, "b.jpg"), h = id_de(g, "IMG_0001.heic");
	int64_t maintenant = (int64_t)time(NULL);
	struct gal_bilan bilan;
	struct gal_liste l;
	struct tampon t;
	char c[512], texte[512];
	FILE *fi;

	VERIFIER(gal_corbeille_jeter(g, a) == 0);
	VERIFIER(!existe("Pictures/ailleurs/renomme.jpg"));
	VERIFIER(existe(".local/share/Trash/files/renomme.jpg"));
	chemin_abs(".local/share/Trash/info/renomme.jpg.trashinfo", c, sizeof c);
	fi = fopen(c, "r");
	VERIFIER(fi != NULL);
	if (fi) {
		size_t n = fread(texte, 1, sizeof texte - 1, fi);

		texte[n] = 0;
		fclose(fi);
		snprintf(c, sizeof c, "Path=%s/Pictures/ailleurs/renomme.jpg\n", maison);
		VERIFIER(strncmp(texte, "[Trash Info]\n", 13) == 0 && strstr(texte, c));
		VERIFIER(strstr(texte, "\nDeletionDate=20") != NULL);
	}
	VERIFIER(gal_lister(g, &tout, &l) == 0 && l.n == 6);
	gal_liste_liberer(&l);
	VERIFIER(gal_lister(g, &corb, &l) == 0 && l.n == 1 && l.v[0].id == (uint32_t)a);
	gal_liste_liberer(&l);
	/* le balayage ne touche pas à un média de la corbeille */
	VERIFIER(gal_balayer(g, &bilan, NULL) == 0 && bilan.disparus == 0 && id_de(g, "renomme.jpg") == a);
	/* restauration : au même endroit, avec son favori et son album */
	VERIFIER(gal_corbeille_restaurer(g, a) == 0);
	VERIFIER(existe("Pictures/ailleurs/renomme.jpg"));
	VERIFIER(!existe(".local/share/Trash/files/renomme.jpg"));
	VERIFIER(!existe(".local/share/Trash/info/renomme.jpg.trashinfo"));
	VERIFIER(un_entier(g, "SELECT favori FROM media WHERE corbeille_le IS NULL AND"
		" CAST(nom AS TEXT)='renomme.jpg'") == 1);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM album_media") == 2);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM corbeille") == 0);
	VERIFIER(gal_balayer(g, &bilan, NULL) == 0 && bilan.nouveaux == 0 && bilan.modifies == 0);
	/* le nom est repris pendant le séjour à la corbeille : « renomme (2).jpg » */
	VERIFIER(gal_corbeille_jeter(g, a) == 0);
	jpeg_essai(&t, 50, 50, false);
	poser("Pictures/ailleurs/renomme.jpg", t.d, t.n, 1790000000);
	VERIFIER(gal_balayer(g, &bilan, NULL) == 0 && bilan.nouveaux == 1);
	VERIFIER(gal_corbeille_restaurer(g, a) == 0 && existe("Pictures/ailleurs/renomme (2).jpg"));
	VERIFIER(id_de(g, "renomme (2).jpg") == a);
	/* deux fichiers de même nom à la corbeille : deux noms distincts */
	VERIFIER(gal_corbeille_jeter(g, id_de(g, "renomme.jpg")) == 0);
	poser("Pictures/ailleurs/renomme.jpg", t.d, t.n, 1790000000);
	VERIFIER(gal_balayer(g, &bilan, NULL) == 0 && bilan.nouveaux == 1);
	VERIFIER(gal_corbeille_jeter(g, un_entier(g, "SELECT id FROM media WHERE corbeille_le"
		" IS NULL AND CAST(nom AS TEXT)='renomme.jpg'")) == 0);
	VERIFIER(existe(".local/share/Trash/files/renomme.jpg"));
	VERIFIER(existe(".local/share/Trash/files/renomme (2).jpg"));	/* le nommage de la corbeille commune */
	/* une photo animée part et revient avec sa vidéo */
	VERIFIER(gal_corbeille_jeter(g, h) == 0);
	VERIFIER(!existe("Pictures/voyage/IMG_0001.mov") && !existe("Pictures/voyage/IMG_0001.heic"));
	VERIFIER(gal_lister(g, &corb, &l) == 0 && l.n == 3);
	gal_liste_liberer(&l);
	VERIFIER(gal_corbeille_restaurer(g, h) == 0);
	VERIFIER(existe("Pictures/voyage/IMG_0001.mov") && existe("Pictures/voyage/IMG_0001.heic"));
	/* purge : rien avant 30 jours, tout après */
	VERIFIER(gal_corbeille_purger(g, maintenant + 29 * 86400) == 0);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM corbeille") == 2);
	VERIFIER(gal_corbeille_jeter(g, b) == 0);
	sqlite3_exec(g->db, "UPDATE media SET corbeille_le = corbeille_le - 86400 * 40"
		" WHERE CAST(nom AS TEXT)='renomme.jpg'", NULL, NULL, NULL);
	VERIFIER(gal_corbeille_purger(g, maintenant) == 2);
	VERIFIER(!existe(".local/share/Trash/files/renomme.jpg"));
	VERIFIER(!existe(".local/share/Trash/info/renomme (2).jpg.trashinfo"));
	VERIFIER(existe(".local/share/Trash/files/b.jpg"));
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM corbeille") == 1);
	/* Fichiers a restauré b.jpg de son côté (par la corbeille commune) : la
	 * galerie le retrouve vivant, avec ses albums */
	VERIFIER(zc_corbeille_restaurer("b.jpg") == ZC_CORBEILLE_OK);
	VERIFIER(gal_corbeille_accorder(g) == 1);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE corbeille_le IS NOT NULL") == 0);
	VERIFIER(id_de(g, "b.jpg") == b && un_entier(g, "SELECT COUNT(*) FROM album_media") == 2);
	/* Fichiers a vidé la corbeille : la ligne part */
	VERIFIER(gal_corbeille_jeter(g, b) == 0);
	VERIFIER(zc_corbeille_supprimer("b.jpg") == ZC_CORBEILLE_OK);
	VERIFIER(gal_corbeille_purger(g, maintenant) == 0 && id_de(g, "b.jpg") == -1);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM album_media") == 1);
	/* tout vider */
	VERIFIER(gal_corbeille_jeter(g, a) == 0 && gal_corbeille_vider(g) == 1);
	VERIFIER(un_entier(g, "SELECT COUNT(*) FROM corbeille") == 0 && id_de(g, "renomme (2).jpg") == -1);
	VERIFIER(gal_corbeille_restaurer(g, a) == -1 && gal_corbeille_jeter(g, 99999) == -1);
	/* Fichiers jette une photo : le balayage la trouve dans la corbeille
	 * commune et la garde, à la corbeille, avec son album et son favori */
	{
		struct gal_bilan bl;

		jpeg_essai(&t, 40, 40, false);
		poser("Pictures/ailleurs/depuis-fichiers.jpg", t.d, t.n, 1790000000);
		VERIFIER(gal_balayer(g, &bl, NULL) == 0 && bl.nouveaux == 1);
		int64_t e = id_de(g, "depuis-fichiers.jpg");
		int64_t alb = gal_album_creer(g, "Fichiers");

		VERIFIER(e > 0 && alb > 0 && gal_album_ajouter(g, alb, e) == 0 && gal_favori(g, e, true) == 0);
		chemin_abs("Pictures/ailleurs/depuis-fichiers.jpg", c, sizeof c);
		VERIFIER(zc_corbeille_jeter(c, NULL) == ZC_CORBEILLE_OK);
		VERIFIER(gal_balayer(g, &bl, NULL) == 0 && bl.jetes == 1 && bl.disparus == 0);
		VERIFIER(un_entier(g, "SELECT COUNT(*) FROM media WHERE corbeille_le IS NOT NULL") == 1);
		VERIFIER(gal_lister(g, &corb, &l) == 0 && l.n == 1 && l.v[0].id == (uint32_t)e);
		gal_liste_liberer(&l);
		/* restaurée par la galerie : de retour, toujours favorite et dans l'album */
		VERIFIER(gal_corbeille_restaurer(g, e) == 0 && existe("Pictures/ailleurs/depuis-fichiers.jpg"));
		VERIFIER(un_entier(g, "SELECT favori FROM media WHERE CAST(nom AS TEXT)='depuis-fichiers.jpg'") == 1);
		VERIFIER(un_entier(g, "SELECT COUNT(*) FROM album_media WHERE album_id IN"
			" (SELECT id FROM album WHERE nom='Fichiers')") == 1);
		VERIFIER(!existe(".local/share/Trash/files/depuis-fichiers.jpg"));
	}
}

static void essai_base(struct gal_lieux *l)
{
	struct gal_bilan b;
	struct stat st;
	struct gal g;
	char c[512];

	VERIFIER(gal_ouvrir(&g, l) == 0);
	VERIFIER(un_entier(&g, "PRAGMA user_version") == GAL_VERSION_SCHEMA);
	VERIFIER(un_entier(&g, "PRAGMA application_id") == GAL_ID_APPLICATION);
	VERIFIER(un_entier(&g, "PRAGMA foreign_keys") == 1);
	VERIFIER(gal_reglage_entier(&g, "colonnes", 4) == 4);
	VERIFIER(gal_reglage_poser(&g, "colonnes", 6) == 0 && gal_reglage_entier(&g, "colonnes", 4) == 6);
	snprintf(c, sizeof c, "%s/galerie.db", l->donnees);
	VERIFIER(stat(c, &st) == 0 && (st.st_mode & 0777) == 0600);
	VERIFIER(stat(l->donnees, &st) == 0 && (st.st_mode & 0777) == 0700);
	gal_fermer(&g);
	/* réouverture : les données sont là, pas de seconde migration */
	VERIFIER(gal_ouvrir(&g, l) == 0 && gal_reglage_entier(&g, "colonnes", 4) == 6);
	/* une base plus récente que le programme : lecture seule, aucune écriture */
	sqlite3_exec(g.db, "PRAGMA user_version=99", NULL, NULL, NULL);
	gal_fermer(&g);
	VERIFIER(gal_ouvrir(&g, l) == 0 && g.lecture_seule);
	VERIFIER(gal_balayer(&g, &b, NULL) == -1 && gal_extraire(&g, 5, NULL) == -1);
	VERIFIER(gal_album_creer(&g, "x") == -1 && gal_reglage_entier(&g, "colonnes", 4) == 6);
	gal_fermer(&g);
}

static int ecrire_fichier(const char *chemin, const struct tampon *t, time_t date)
{
	FILE *f = fopen(chemin, "wb");
	struct timespec d[2] = { { date, 0 }, { date, 0 } };

	if (!f)
		return -1;
	fwrite(t->d, 1, t->n, f);
	fclose(f);
	return utimensat(AT_FDCWD, chemin, d, 0);
}

static void meta_de(const char *chemin, struct gal_meta *m)
{
	int fd = open(chemin, O_RDONLY);

	memset(m, 0, sizeof *m);
	m->orientation = 1;
	if (fd >= 0) {
		gal_format_lire(fd, m);
		close(fd);
	}
}

/* « effacer les métadonnées » : copies sans EXIF ni textes, datées comme l'original */
/* le fond d'écran, par la ligne de la configuration du shell, comme Paramètres */
/* les défauts trouvés par la revue du shell 6 (vague 2), au banc du shell 25 */
static void essai_revue(void)
{
	struct tampon t;
	struct gal_meta m;
	char d[300], c[512], sortie[600];
	int64_t mx = 7, my = 7;

	snprintf(d, sizeof d, "%s/revue", maison);
	mkdir(d, 0700);
	/* 4 : NaN n'a pas de place sur la carte */
	gal_mercator(NAN, NAN, &mx, &my);
	VERIFIER(mx == 0 && my == 0);
	/* 5 : un BMP de hauteur INT32_MIN est refusé, sans débordement */
	t.n = 0;
	memset(t.d, 0, 54);
	t.d[0] = 'B';
	t.d[1] = 'M';
	l32(t.d + 18, 10);
	l32(t.d + 22, 0x80000000u);
	t.n = 54;
	snprintf(c, sizeof c, "%s/haut.bmp", d);
	VERIFIER(ecrire_fichier(c, &t, 1765000000) == 0);
	meta_de(c, &m);
	VERIFIER(m.genre == 0);
	/* 7 : un COM entre deux balayages d'un JPEG progressif est retiré, les
	 * deux balayages gardés ; un bloc PNG privé (caBX) est retiré */
	t.n = 0;
	oct(&t, "\xff\xd8", 2);
	oct(&t, "\xff\xe0\x00\x10JFIF\0\1\1\0\0\1\0\1\0\0", 18);
	oct(&t, "\xff\xc2\x00\x11\x08\x00\x10\x00\x10\3\1\x22\0\2\x11\1\3\x11\1", 19);
	oct(&t, "\xff\xda\x00\x02\x12\x34\xff\x00\x56", 9);
	oct(&t, "\xff\xfe\x00\x08secret", 10);
	oct(&t, "\xff\xff\xda\x00\x02\x78\xff\xd0\x9a", 9);	/* remplissage, RST0 */
	oct(&t, "\xff\xd9", 2);
	snprintf(c, sizeof c, "%s/progressif.jpg", d);
	VERIFIER(ecrire_fichier(c, &t, 1765000000) == 0 && gal_nettoyer(c, "propre", sortie, sizeof sortie) == 0);
	{
		FILE *f = fopen(sortie, "rb");
		uint8_t b[512];
		size_t n = f ? fread(b, 1, sizeof b, f) : 0;

		if (f)
			fclose(f);
		VERIFIER(n > 0 && !memmem(b, n, "secret", 6));
		VERIFIER(memmem(b, n, "\x12\x34\xff\x00\x56", 5) && memmem(b, n, "\x78\xff\xd0\x9a", 4));
		VERIFIER(n >= 2 && b[n - 2] == 0xff && b[n - 1] == 0xd9);
	}
	{
		struct tampon p;
		uint8_t prive[16] = { 0, 0, 0, 4, 'c', 'a', 'B', 'X', 'C', '2', 'P', 'A', 0, 0, 0, 0 };

		png_essai(&p, 8, 8, false);
		memcpy(t.d, p.d, 33);
		t.n = 33;
		oct(&t, prive, 16);
		oct(&t, p.d + 33, p.n - 33);
		snprintf(c, sizeof c, "%s/prive.png", d);
		VERIFIER(ecrire_fichier(c, &t, 1765000000) == 0 && gal_nettoyer(c, "propre", sortie, sizeof sortie) == 0);
		struct stat st;
		VERIFIER(stat(sortie, &st) == 0 && (size_t)st.st_size == p.n);
	}
	/* 2 : un EXIF sans étiquette d'orientation : elle est ajoutée, sans
	 * réencoder (le reste du fichier à l'identique) */
	{
		uint8_t tiff[32] = { 'I', 'I', 0x2a, 0, 8, 0, 0, 0, 1, 0,
			0x0f, 0x01, 2, 0, 4, 0, 0, 0, 'z', 't', 'O', 0, 0, 0, 0, 0 };
		uint8_t *o = NULL;
		size_t no = 0;

		t.n = 0;
		oct(&t, "\xff\xd8\xff\xe1", 4);
		b16(&t, 2 + 6 + 26);
		oct(&t, "Exif\0\0", 6);
		oct(&t, tiff, 26);
		oct(&t, "\xff\xc0\x00\x11\x08\x00\x20\x00\x30\3\1\x22\0\2\x11\1\3\x11\1", 19);
		oct(&t, "\xff\xda\x00\x02\xab\xcd\xff\xd9", 8);
		VERIFIER(gal_jpeg_orienter(t.d, t.n, 6, &o, &no) == 0 && o);
		if (o) {
			snprintf(c, sizeof c, "%s/oriente.jpg", d);
			struct tampon u;

			u.n = no < sizeof u.d ? no : 0;
			memcpy(u.d, o, u.n);
			VERIFIER(ecrire_fichier(c, &u, 1765000000) == 0);
			meta_de(c, &m);
			VERIFIER(m.orientation == 6 && !strcmp(m.marque, "ztO") && m.largeur == 48 && m.hauteur == 32);
			VERIFIER(no == t.n + 2 + 12 * 2 + 4);	/* le nouvel IFD0 au bout du bloc */
			VERIFIER(!memcmp(o + no - 27, t.d + t.n - 27, 27));	/* l'image : octet pour octet */
			free(o);
		}
	}
}

static void essai_fond(void)
{
	char c[512], l[600], longue[300];
	FILE *f;
	int vus = 0;

	snprintf(c, sizeof c, "%s/.config/ztmetro", maison);
	gal_mkdir_p(c, 0700);
	snprintf(c, sizeof c, "%s/.config/ztmetro/config", maison);
	f = fopen(c, "w");
	fputs("accent = 0050ef\nstart_wallpaper = /ancien.jpg\n  start_wallpaper=/autre.jpg\ncolumns = 6\n", f);
	fclose(f);
	VERIFIER(gal_fond_poser(maison, false, "/home/x/Pictures/a.jpg") == 0);
	VERIFIER(gal_fond_poser(maison, true, "/home/x/Pictures/b.jpg") == 0);
	f = fopen(c, "r");
	while (f && fgets(l, sizeof l, f)) {
		vus += !strcmp(l, "accent = 0050ef\n") + !strcmp(l, "columns = 6\n");
		vus += 10 * !strcmp(l, "start_wallpaper = /home/x/Pictures/a.jpg\n");
		vus += 100 * !strcmp(l, "lock_wallpaper = /home/x/Pictures/b.jpg\n");
		VERIFIER(!strstr(l, "ancien") && !strstr(l, "autre"));
	}
	if (f)
		fclose(f);
	VERIFIER(vus == 112);
	/* refusés : relatif, retour à la ligne, trop long pour les lignes du shell
	 * (4 096 octets depuis 0415) ; un chemin de 299 octets passe maintenant */
	memset(longue, 'a', sizeof longue - 1);
	longue[0] = '/';
	longue[sizeof longue - 1] = 0;
	VERIFIER(gal_fond_poser(maison, false, "relatif.jpg") == -1);
	VERIFIER(gal_fond_poser(maison, false, "/a\nb.jpg") == -1);
	VERIFIER(gal_fond_poser(maison, false, longue) == 0);
	{
		static char trop[4100], juste[4100];
		size_t max = 4096 - strlen("start_wallpaper = ") - 1 - 1;	/* la ligne, saut compris, sous 4 096 */

		memset(trop, 'b', sizeof trop - 1);
		trop[0] = '/';
		VERIFIER(gal_fond_poser(maison, false, trop) == -1);
		memset(juste, 'c', max);
		juste[0] = '/';
		juste[max] = 0;
		VERIFIER(gal_fond_poser(maison, false, juste) == 0);
		juste[max] = 'c';
		juste[max + 1] = 0;
		VERIFIER(gal_fond_poser(maison, false, juste) == -1);
	}
	VERIFIER(gal_nom_valide("a.jpg") && !gal_nom_valide("") && !gal_nom_valide(".cache") &&
		!gal_nom_valide("a/b.jpg") && !gal_nom_valide(".."));
}

static void essai_nettoyer(void)
{
	struct tampon t;
	struct gal_meta m;
	struct stat a, b;
	char d[300], c[512], sortie[600];
	const time_t date = 1765000000;

	snprintf(d, sizeof d, "%s/nettoyer", maison);
	mkdir(d, 0700);
	VERIFIER(gal_nettoyable("jpeg") && gal_nettoyable("png") && !gal_nettoyable("heic"));

	/* JPEG : EXIF complet (lieu, appareil, orientation 6) et un commentaire */
	jpeg_essai(&t, 64, 48, true);
	memmove(t.d + 2 + 18 + 9, t.d + 2 + 18, t.n - 20);
	memcpy(t.d + 20, "\xff\xfe\x00\x07note", 9);
	t.n += 9;
	snprintf(c, sizeof c, "%s/IMG_1.jpg", d);
	VERIFIER(ecrire_fichier(c, &t, date) == 0);
	meta_de(c, &m);
	VERIFIER(m.a_lieu && m.marque[0] && m.orientation == 6);
	VERIFIER(gal_nettoyer(c, "propre", sortie, sizeof sortie) == 0);
	VERIFIER(strstr(sortie, "/nettoyer/IMG_1 (propre).jpg") != NULL);
	meta_de(sortie, &m);
	VERIFIER(m.genre == GAL_PHOTO && m.largeur == 64 && m.hauteur == 48);
	VERIFIER(!m.a_lieu && !m.marque[0] && !m.modele[0] && m.date == 0 && m.iso == 0);
	VERIFIER(m.orientation == 6);	/* gardée : la photo ne se couche pas */
	VERIFIER(stat(c, &a) == 0 && stat(sortie, &b) == 0 && b.st_mtime == date && b.st_size < a.st_size);
	{	/* plus de commentaire ni de bloc « Exif » autre que l'orientation */
		FILE *f = fopen(sortie, "rb");
		uint8_t buf[4096];
		size_t n = f ? fread(buf, 1, sizeof buf, f) : 0;

		if (f)
			fclose(f);
		VERIFIER(n > 0 && !memmem(buf, n, "note", 4) && !memmem(buf, n, "ztCamera", 8));
		VERIFIER(n > 4 && buf[n - 2] == 0xff && buf[n - 1] == 0xd9);
	}
	/* une seconde copie prend le nom suivant */
	VERIFIER(gal_nettoyer(c, "propre", sortie, sizeof sortie) == 0 &&
		strstr(sortie, "IMG_1 (propre 2).jpg") != NULL);
	/* sans EXIF : rien à garder, l'image reste entière */
	jpeg_essai(&t, 32, 32, false);
	snprintf(c, sizeof c, "%s/IMG_2.jpg", d);
	VERIFIER(ecrire_fichier(c, &t, date) == 0 && gal_nettoyer(c, "propre", sortie, sizeof sortie) == 0);
	meta_de(sortie, &m);
	VERIFIER(m.largeur == 32 && m.orientation == 1);
	/* coupé avant la fin de l'image : refusé, rien n'est laissé */
	jpeg_essai(&t, 32, 32, true);
	t.n -= 2;
	snprintf(c, sizeof c, "%s/IMG_3.jpg", d);
	VERIFIER(ecrire_fichier(c, &t, date) == 0 && gal_nettoyer(c, "propre", sortie, sizeof sortie) == -1);
	snprintf(c, sizeof c, "%s/IMG_3 (propre).jpg", d);
	VERIFIER(access(c, F_OK) == -1);

	/* PNG : eXIf et tEXt retirés, IHDR, IDAT et IEND gardés */
	{
		size_t n = exif_essai(t.d + 1024);	/* bloc à part, recopié derrière IHDR */
		struct tampon p;

		png_essai(&p, 20, 10, false);
		memcpy(t.d, p.d, 33);	/* signature et IHDR */
		t.n = 33;
		b32(&t, (uint32_t)n);
		oct(&t, "eXIf", 4);
		memmove(t.d + t.n, t.d + 1024, n);
		t.n += n;
		b32(&t, 0);
		b32(&t, 8);
		oct(&t, "tEXtAuthor\0x", 12);
		b32(&t, 0);
		oct(&t, p.d + 33, p.n - 33);
	}
	snprintf(c, sizeof c, "%s/image.png", d);
	VERIFIER(ecrire_fichier(c, &t, date) == 0);
	meta_de(c, &m);
	VERIFIER(m.a_lieu && m.largeur == 20);
	VERIFIER(gal_nettoyer(c, "propre", sortie, sizeof sortie) == 0);
	meta_de(sortie, &m);
	VERIFIER(m.genre == GAL_PHOTO && m.largeur == 20 && m.hauteur == 10 && !m.a_lieu && !m.marque[0]);
	VERIFIER(stat(sortie, &b) == 0 && (size_t)b.st_size == 8 + 25 + 16 + 12);
	/* ni JPEG ni PNG : refusé */
	gif_essai(&t, 1);
	snprintf(c, sizeof c, "%s/a.gif", d);
	VERIFIER(ecrire_fichier(c, &t, date) == 0 && gal_nettoyer(c, "propre", sortie, sizeof sortie) == -1);
}

int main(void)
{
	struct gal_lieux l;
	struct gal g;
	char c[512];

	setenv("TZ", "UTC", 1);
	tzset();
	snprintf(maison, sizeof maison, "%s/essai-galerie-XXXXXX",
		getenv("TMPDIR") ? getenv("TMPDIR") : "/tmp");
	if (!mkdtemp(maison)) {
		perror("mkdtemp");
		return 2;
	}
	setenv("HOME", maison, 1);
	unsetenv("XDG_DATA_HOME");
	unsetenv("XDG_CACHE_HOME");
	VERIFIER(gal_lieux_defaut(&l) == 0);
	snprintf(c, sizeof c, "%s/.local/share/ztos/galerie", maison);
	VERIFIER(strcmp(l.donnees, c) == 0);
	snprintf(c, sizeof c, "%s/.local/share/Trash", maison);
	VERIFIER(strcmp(l.corbeille, c) == 0);

	essai_temps();
	essai_exif();
	essai_formats();
	essai_nettoyer();
	essai_fond();
	essai_revue();
	bibliotheque();
	VERIFIER(gal_ouvrir(&g, &l) == 0);
	essai_balayage(&g);
	essai_index(&g);
	essai_albums(&g);
	essai_corbeille(&g);
	gal_fermer(&g);
	essai_base(&l);
	gal_lieux_liberer(&l);

	printf("galerie, couche de données : %d contrôles, %d faute(s) ; dossier d'essai %s\n",
		controles, fautes, maison);
	return fautes ? 1 : 0;
}
