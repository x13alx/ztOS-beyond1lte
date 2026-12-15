// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : la retouche simple (B13) : pivoter, retourner, rogner.
 *
 * Sans perte chaque fois que c'est possible (étude, 3.9 et question 8) :
 *  - JPEG pivoté ou retourné sans rognage : seule l'étiquette d'orientation
 *    change (ou s'ajoute à l'EXIF), les pixels ne sont pas touchés ;
 *  - PNG : décodé, transformé, réécrit en PNG (sans perte par nature) ;
 *  - JPEG rogné : décodé, transformé, réenregistré en qualité 92 ;
 *  - HEIC, AVIF, WEBP, GIF… : la copie est un JPEG de qualité 92 ; remplacer
 *    l'original n'est pas proposé pour eux (l'appli s'en charge).
 * Une image réencodée garde l'EXIF de son original JPEG ou PNG (orientation
 * remise à 1, vignette EXIF retirée).
 * Les huit orientations EXIF forment un groupe (les symétries du rectangle) :
 * on les tient pour des matrices 2 × 2 et on les compose.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "gal.h"

/* x' = a x + b y, y' = c x + d y (y vers le bas) : du stocké vers l'affiché */
struct m { int a, b, c, d; };
static const struct m TAG[9] = {
	{ 1, 0, 0, 1 },
	{ 1, 0, 0, 1 },		/* 1 : droit */
	{ -1, 0, 0, 1 },	/* 2 : miroir gauche-droite */
	{ -1, 0, 0, -1 },	/* 3 : demi-tour */
	{ 1, 0, 0, -1 },	/* 4 : miroir haut-bas */
	{ 0, 1, 1, 0 },		/* 5 : transposée */
	{ 0, -1, 1, 0 },	/* 6 : quart de tour horaire */
	{ 0, -1, -1, 0 },	/* 7 : transverse */
	{ 0, 1, -1, 0 },	/* 8 : quart de tour antihoraire */
};

static struct m fois(struct m p, struct m q) {
	return (struct m){ p.a * q.a + p.b * q.c, p.a * q.b + p.b * q.d,
		p.c * q.a + p.d * q.c, p.c * q.b + p.d * q.d };
}

void gal_retouche_neutre(struct gal_retouche *r) {
	*r = (struct gal_retouche){ 0, false, 0, 0, 1, 1 };
}

bool gal_retouche_rognee(const struct gal_retouche *r) {
	return r->x0 > 0.0005 || r->y0 > 0.0005 || r->x1 < 0.9995 || r->y1 < 0.9995;
}

bool gal_retouche_vide(const struct gal_retouche *r) {
	return r->quarts % 4 == 0 && !r->miroir && !gal_retouche_rognee(r);
}

void gal_retouche_pivoter(struct gal_retouche *r) {
	/* R·F^m·R^q = F^m·R^(q ± 1) : R·F = F·R⁻¹ */
	r->quarts = (r->quarts + (r->miroir ? 3 : 1)) % 4;
	double x0 = r->x0, y0 = r->y0, x1 = r->x1, y1 = r->y1;
	r->x0 = 1 - y1;
	r->y0 = x0;
	r->x1 = 1 - y0;
	r->y1 = x1;
}

void gal_retouche_retourner(struct gal_retouche *r) {
	r->miroir = !r->miroir;
	double x0 = r->x0;
	r->x0 = 1 - r->x1;
	r->x1 = 1 - x0;
}

int gal_orientation_composee(int o, const struct gal_retouche *r) {
	struct m e = TAG[1];
	for (int k = 0; k < (r->quarts % 4 + 4) % 4; k++) e = fois(TAG[6], e);
	if (r->miroir) e = fois(TAG[2], e);
	struct m t = fois(e, TAG[o >= 1 && o <= 8 ? o : 1]);
	for (int k = 1; k <= 8; k++) {
		if (!memcmp(&TAG[k], &t, sizeof(t))) return k;
	}
	return 1;
}

const char *gal_retouche_format(const char *format) {
	return format && !strcmp(format, "png") ? "png" : "jpeg";
}

static GdkPixbuf *transformer(const char *src, const struct gal_retouche *r) {
	GdkPixbuf *p = gdk_pixbuf_new_from_file(src, NULL);
	if (!p) return NULL;
	GdkPixbuf *q = gdk_pixbuf_apply_embedded_orientation(p);
	g_object_unref(p);
	for (int k = 0; q && k < (r->quarts % 4 + 4) % 4; k++) {
		GdkPixbuf *t = gdk_pixbuf_rotate_simple(q, GDK_PIXBUF_ROTATE_CLOCKWISE);
		g_object_unref(q);
		q = t;
	}
	if (q && r->miroir) {
		GdkPixbuf *t = gdk_pixbuf_flip(q, TRUE);
		g_object_unref(q);
		q = t;
	}
	if (q && gal_retouche_rognee(r)) {
		int w = gdk_pixbuf_get_width(q), h = gdk_pixbuf_get_height(q);
		int x0 = (int)(r->x0 * w + 0.5), y0 = (int)(r->y0 * h + 0.5);
		int x1 = (int)(r->x1 * w + 0.5), y1 = (int)(r->y1 * h + 0.5);
		x0 = x0 < 0 ? 0 : x0;
		y0 = y0 < 0 ? 0 : y0;
		x1 = x1 > w ? w : x1;
		y1 = y1 > h ? h : y1;
		if (x1 - x0 < 1 || y1 - y0 < 1) {
			g_object_unref(q);
			return NULL;
		}
		/* une copie : la sous-image garderait toute l'image en mémoire */
		GdkPixbuf *sous = gdk_pixbuf_new_subpixbuf(q, x0, y0, x1 - x0, y1 - y0);
		GdkPixbuf *t = gdk_pixbuf_copy(sous);
		g_object_unref(sous);
		g_object_unref(q);
		q = t;
	}
	return q;
}

int gal_retoucher(const char *src, const struct gal_retouche *r, const char *dossier, const char *nom) {
	struct gal_meta m = { .orientation = 1 };
	struct stat st;
	size_t n;
	int fd = open(src, O_RDONLY | O_CLOEXEC);
	if (fd < 0) return -1;
	gal_format_lire(fd, &m);
	close(fd);
	if (m.genre != GAL_PHOTO) return -1;
	uint8_t *d = gal_lire_tout(src, &n, &st);
	if (!d) return -1;
	int res = -1;
	if (!strcmp(m.format, "jpeg") && !gal_retouche_rognee(r)) {
		uint8_t *o;
		size_t no;
		if (gal_jpeg_orienter(d, n, gal_orientation_composee(m.orientation, r), &o, &no) == 0) {
			res = gal_ecrire_a_cote(dossier, nom, o, no, &st);
			free(o);
			free(d);
			return res;
		}
	}
	GdkPixbuf *p = transformer(src, r);
	if (!p) {
		free(d);
		return -1;
	}
	gchar *buf = NULL;
	gsize taille = 0;
	gboolean bon = !strcmp(gal_retouche_format(m.format), "png") ?
		gdk_pixbuf_save_to_buffer(p, &buf, &taille, "png", NULL, NULL) :
		gdk_pixbuf_save_to_buffer(p, &buf, &taille, "jpeg", NULL, "quality", "92", NULL);
	g_object_unref(p);
	if (bon) {
		/* l'EXIF de l'original suit (date de prise de vue, lieu, appareil) :
		 * sans lui, « remplacer » le perdrait pour de bon à la purge de la
		 * corbeille (revue du shell 6, défaut 1) */
		uint8_t *avec;
		size_t na;
		int e = gal_exif_reporter(d, n, (const uint8_t *)buf, taille, &avec, &na);
		if (e == 0) {
			res = gal_ecrire_a_cote(dossier, nom, avec, na, &st);
			free(avec);
		} else if (e == 1) {
			res = gal_ecrire_a_cote(dossier, nom, buf, taille, &st);
		}
	}
	g_free(buf);
	free(d);
	return res;
}
