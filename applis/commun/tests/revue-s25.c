// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS : revue croisée de la Galerie (shell 25) par le shell 6 (vague 2,
 * lot 4). Des fichiers fabriqués ici, donnés aux sources de la Galerie
 * telles qu'elles sont sur sa branche (compilées à part par revue-s25.sh,
 * avec ASan et UBSan) : chaque cas dit DÉFAUT ou BON. Ce n'est pas un essai
 * de check-commun (le Makefile ne le prend pas).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#define _GNU_SOURCE
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "gal.h"

static char dossier[512];
static int defauts;

static void verdict(bool defaut, const char *cas, const char *detail)
{
	printf("%s  %s : %s\n", defaut ? "DÉFAUT" : "BON   ", cas, detail);
	defauts += defaut;
}

static void ecrire(const char *nom, const void *d, size_t n)
{
	char c[700];
	snprintf(c, sizeof(c), "%s/%s", dossier, nom);
	FILE *f = fopen(c, "wb");
	fwrite(d, 1, n, f);
	fclose(f);
}

static int lire_meta(const char *nom, struct gal_meta *m)
{
	char c[700];
	snprintf(c, sizeof(c), "%s/%s", dossier, nom);
	int fd = open(c, O_RDONLY);
	int r = gal_format_lire(fd, m);
	close(fd);
	return r;
}

static void be32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = v; }
static void le32(uint8_t *p, uint32_t v) { p[0] = v; p[1] = v >> 8; p[2] = v >> 16; p[3] = v >> 24; }
static void le16(uint8_t *p, uint16_t v) { p[0] = v; p[1] = v >> 8; }

/* A. Une vidéo dont le lieu (boîte ©xyz, ISO 6709) vaut « +nan+nan/ » */
static void cas_nan(void)
{
	uint8_t f[64] = { 0 };
	const char *lieu = "+nan+nan/";
	size_t ll = strlen(lieu), o = 0;
	be32(f + o, 16); memcpy(f + o + 4, "ftypisom", 8); o += 16;
	uint32_t xyz = 8 + 4 + (uint32_t)ll, udta = 8 + xyz, moov = 8 + udta;
	be32(f + o, moov); memcpy(f + o + 4, "moov", 4); o += 8;
	be32(f + o, udta); memcpy(f + o + 4, "udta", 4); o += 8;
	be32(f + o, xyz); f[o + 4] = 0xa9; memcpy(f + o + 5, "xyz", 3); o += 8;
	f[o] = 0; f[o + 1] = (uint8_t)ll; f[o + 2] = 0x15; f[o + 3] = 0xc7; o += 4;
	memcpy(f + o, lieu, ll); o += ll;
	ecrire("nan.mp4", f, o);
	struct gal_meta m;
	lire_meta("nan.mp4", &m);
	bool nan = m.a_lieu && (isnan(m.lat) || isnan(m.lon));
	verdict(nan, "A. vidéo au lieu « +nan+nan/ » (gal-format.c, position_iso6709)",
		nan ? "a_lieu vrai avec lat et lon NaN : la plage n'arrête pas NaN ; gal-balayage.c appelle alors gal_mercator, "
		      "qui convertit NaN en int64_t (comportement indéfini, UBSan le dit ci-dessous) et range le résultat dans media.mx/my"
		    : "lieu refusé");
	if (nan) {
		int64_t mx, my;
		gal_mercator(m.lat, m.lon, &mx, &my);
		printf("        gal_mercator(NaN, NaN) a rendu mx=%lld my=%lld\n", (long long)mx, (long long)my);
	}
}

/* B. Un BMP de hauteur 0x80000000 */
static void cas_bmp(void)
{
	uint8_t f[54] = { 'B', 'M' };
	le32(f + 18, 10);
	le32(f + 22, 0x80000000u);
	ecrire("haut.bmp", f, sizeof(f));
	/* le verdict vient de UBSan lui-même : sa sortie (stderr) est prise dans
	 * un fichier pendant la lecture, puis recopiée ; « runtime error » = défaut
	 * (remarque du shell 25 : l'ancien verdict était écrit en dur) */
	char journal[700];
	snprintf(journal, sizeof(journal), "%s/ubsan-b.txt", dossier);
	fflush(stderr);
	int garde = dup(2), fd = open(journal, O_CREAT | O_TRUNC | O_WRONLY, 0600);
	if (fd >= 0)
		dup2(fd, 2);
	struct gal_meta m;
	int r = lire_meta("haut.bmp", &m);
	fflush(stderr);
	if (garde >= 0) {
		dup2(garde, 2);
		close(garde);
	}
	if (fd >= 0)
		close(fd);
	char dit[4096] = "";
	FILE *j = fopen(journal, "r");
	if (j) {
		size_t n = fread(dit, 1, sizeof(dit) - 1, j);
		dit[n] = '\0';
		fclose(j);
	}
	fputs(dit, stderr);
	bool ub = strstr(dit, "runtime error") != NULL;
	printf("        (gal_format_lire a rendu %d, hauteur %d ; UBSan : %s)\n", r, m.hauteur, ub ? "« runtime error »" : "rien");
	verdict(ub || fd < 0, "B. BMP de hauteur INT32_MIN (gal-format.c, ancienne l. 671 : h < 0 ? -h : h)",
		fd < 0 ? "sortie de UBSan non capturée, cas non jugé"
		: ub ? "négation de -2147483648 : débordement signé, comportement indéfini"
		: "UBSan se tait : la hauteur est lue sans débordement");
}

/* C. Un TIFF valide dont le répertoire est au-delà de 256 Kio */
static void cas_tiff(void)
{
	const uint32_t ifd = 300000;
	size_t n = ifd + 2 + 2 * 12 + 4;
	uint8_t *f = calloc(1, n);
	memcpy(f, "II*\0", 4);
	le32(f + 4, ifd);
	uint8_t *e = f + ifd;
	le16(e, 2);
	le16(e + 2, 0x100); le16(e + 4, 4); le32(e + 6, 1); le32(e + 10, 640);
	le16(e + 14, 0x101); le16(e + 16, 4); le32(e + 18, 1); le32(e + 22, 480);
	ecrire("loin.tif", f, n);
	free(f);
	struct gal_meta m;
	int r = lire_meta("loin.tif", &m);
	verdict(r < 0, "C. TIFF au répertoire à 300 000 octets (gal-format.c, l. 678 : EXIF_MAX = 256 Kio)",
		r < 0 ? "déclaré illisible, donc caché de la galerie ; libtiff range souvent le répertoire après l'image"
		      : "lu");
	/* le même avec un vrai TIFF, s'il se fabrique ici */
	GdkPixbuf *p = gdk_pixbuf_new(GDK_COLORSPACE_RGB, FALSE, 8, 600, 400);
	gdk_pixbuf_fill(p, 0x3366ccff);
	char c[700];
	snprintf(c, sizeof(c), "%s/vrai.tif", dossier);
	if (gdk_pixbuf_save(p, c, "tiff", NULL, NULL)) {
		r = lire_meta("vrai.tif", &m);
		struct stat st;
		stat(c, &st);
		verdict(r < 0, "C'. TIFF de 600 × 400 écrit par gdk-pixbuf (libtiff)",
			r < 0 ? "illisible pour la galerie" : "lu");
		printf("        (%lld octets)\n", (long long)st.st_size);
	}
	g_object_unref(p);
}

/* Un JPEG de 600 × 400 avec un EXIF qui porte DateTimeOriginal (et, si
 * `orientation`, l'étiquette d'orientation) */
static void jpeg_date(const char *nom, bool orientation)
{
	GdkPixbuf *p = gdk_pixbuf_new(GDK_COLORSPACE_RGB, FALSE, 8, 600, 400);
	gdk_pixbuf_fill(p, 0xc06030ff);
	gchar *buf;
	gsize n;
	gdk_pixbuf_save_to_buffer(p, &buf, &n, "jpeg", NULL, "quality", "90", NULL);
	g_object_unref(p);
	/* TIFF petit-boutiste : IFD0 (orientation ?, pointeur EXIF), IFD EXIF (0x9003) */
	uint8_t t[128] = { 'I', 'I', 0x2a, 0, 8, 0, 0, 0 };
	size_t o = 8;
	int n0 = orientation ? 2 : 1;
	le16(t + o, (uint16_t)n0); o += 2;
	if (orientation) {
		le16(t + o, 0x112); le16(t + o + 2, 3); le32(t + o + 4, 1); le16(t + o + 8, 1); o += 12;
	}
	uint32_t exif = (uint32_t)(o + 12 + 4);
	le16(t + o, 0x8769); le16(t + o + 2, 4); le32(t + o + 4, 1); le32(t + o + 8, exif); o += 12;
	le32(t + o, 0); o += 4;
	le16(t + o, 1); o += 2;
	uint32_t texte = (uint32_t)(o + 12 + 4);
	le16(t + o, 0x9003); le16(t + o + 2, 2); le32(t + o + 4, 20); le32(t + o + 8, texte); o += 12;
	le32(t + o, 0); o += 4;
	memcpy(t + o, "2019:07:14 10:00:00", 20); o += 20;
	size_t app = 2 + 6 + o;
	uint8_t *j = malloc(n + 2 + app);
	memcpy(j, buf, 2);                              /* SOI */
	j[2] = 0xff; j[3] = 0xe1; j[4] = (uint8_t)(app >> 8); j[5] = (uint8_t)app;
	memcpy(j + 6, "Exif\0\0", 6);
	memcpy(j + 12, t, o);
	memcpy(j + 12 + o, buf + 2, n - 2);
	ecrire(nom, j, n + 2 + app);
	free(j);
	g_free(buf);
}

/* D. La retouche d'un JPEG daté par son EXIF */
static void cas_retouche(void)
{
	struct gal_meta m;
	jpeg_date("date.jpg", true);
	lire_meta("date.jpg", &m);
	printf("        original : date %lld (EXIF : %s)\n", (long long)m.date, m.date_source == GAL_DATE_EXIF ? "oui" : "non");
	int64_t date = m.date;
	char src[700];
	snprintf(src, sizeof(src), "%s/date.jpg", dossier);
	struct gal_retouche r;
	gal_retouche_neutre(&r);
	r.x0 = r.y0 = 0.1;
	r.x1 = r.y1 = 0.9;
	int res = gal_retoucher(src, &r, dossier, "rognee.jpg");
	lire_meta("rognee.jpg", &m);
	verdict(res == 0 && m.date != date, "D. rognage d'un JPEG (gal-retouche.c, réencodage en qualité 92)",
		m.date != date ? "la copie n'a plus d'EXIF : date de prise de vue, lieu, appareil perdus ; avec « remplacer l'original », "
		                 "ils le sont pour de bon quand la corbeille purge l'original (30 jours) ; la chronologie retombe sur la date du fichier"
		               : "date gardée");
	/* pivoter un JPEG dont l'EXIF n'a pas d'étiquette d'orientation */
	jpeg_date("sans-orientation.jpg", false);
	snprintf(src, sizeof(src), "%s/sans-orientation.jpg", dossier);
	gal_retouche_neutre(&r);
	gal_retouche_pivoter(&r);
	res = gal_retoucher(src, &r, dossier, "pivotee.jpg");
	lire_meta("pivotee.jpg", &m);
	struct stat a, b;
	char c[700];
	snprintf(c, sizeof(c), "%s/pivotee.jpg", dossier);
	stat(src, &a);
	stat(c, &b);
	verdict(res == 0 && m.date != date, "D'. pivoter un JPEG dont l'EXIF n'a pas l'étiquette 0x0112 (gal-nettoyer.c, gal_jpeg_orienter rend -1)",
		"repli sur le réencodage : rotation avec perte (l'en-tête promet « sans perte pour un JPEG non rogné ») et EXIF perdu");
	printf("        (%lld octets avant, %lld après)\n", (long long)a.st_size, (long long)b.st_size);
}

/* E. Effacer les métadonnées : l'original intact, l'orientation gardée */
static void cas_nettoyer(void)
{
	jpeg_date("a-nettoyer.jpg", true);
	char src[700], sortie[1200];
	snprintf(src, sizeof(src), "%s/a-nettoyer.jpg", dossier);
	struct stat avant, apres;
	stat(src, &avant);
	size_t n0;
	struct stat st0;
	uint8_t *d0 = gal_lire_tout(src, &n0, &st0);
	int r = gal_nettoyer(src, "clean", sortie, sizeof(sortie));
	size_t n1;
	struct stat st1;
	uint8_t *d1 = gal_lire_tout(src, &n1, &st1);
	stat(src, &apres);
	bool intact = d0 && d1 && n0 == n1 && memcmp(d0, d1, n0) == 0;
	struct gal_meta m = { 0 };
	int fd = open(sortie, O_RDONLY);
	if (fd >= 0) {
		gal_format_lire(fd, &m);
		close(fd);
	}
	verdict(!(r == 0 && intact && m.date == 0), "E. effacer les métadonnées (gal-nettoyer.c)",
		r == 0 && intact && m.date == 0 ? "copie sans date EXIF, original identique octet pour octet" : "écart");
	/* un JPEG coupé avant la fin : rien n'est écrit */
	FILE *f = fopen(src, "r+b");
	if (ftruncate(fileno(f), (off_t)(n0 * 2 / 3)) == 0)
		r = gal_nettoyer(src, "clean", sortie, sizeof(sortie));
	fclose(f);
	verdict(r == 0, "E'. JPEG coupé", r == 0 ? "une copie abîmée écrite" : "refusé, rien d'écrit");
	free(d0);
	free(d1);
}

int main(void)
{
	snprintf(dossier, sizeof(dossier), "%s", getenv("DOSSIER") ? getenv("DOSSIER") : "/tmp");
	cas_nan();
	cas_bmp();
	cas_tiff();
	cas_retouche();
	cas_nettoyer();
	printf("%d défaut(s) montré(s)\n", defauts);
	return 0;
}
