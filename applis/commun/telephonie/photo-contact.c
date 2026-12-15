// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun/telephonie : les photos des contacts (photo-contact.h).
 * Idée reprise de comm/contact-photo.h de ztMETRO (quelques vignettes gardées
 * décodées, la plus anciennement servie remplacée) ; code à nous.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/random.h>
#include <sys/stat.h>
#include <unistd.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "photo-contact.h"

#define GARDEES 24

static struct {
	char nom[80];
	int px;
	cairo_surface_t *s;	/* NULL : pas de photo lisible */
	unsigned servie;
} gardees[GARDEES];
static unsigned horloge;

static cairo_surface_t *depuis_pixbuf(GdkPixbuf *pix)
{
	int w = gdk_pixbuf_get_width(pix), h = gdk_pixbuf_get_height(pix);
	int n = gdk_pixbuf_get_n_channels(pix), pas = gdk_pixbuf_get_rowstride(pix);
	const guchar *src = gdk_pixbuf_read_pixels(pix);
	cairo_surface_t *out = cairo_image_surface_create(CAIRO_FORMAT_RGB24, w, h);
	if (cairo_surface_status(out) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(out);
		return NULL;
	}
	unsigned char *dst = cairo_image_surface_get_data(out);
	int vers = cairo_image_surface_get_stride(out);
	cairo_surface_flush(out);
	for (int y = 0; y < h; y++) {
		const guchar *s = src + (size_t)y * pas;
		uint32_t *d = (uint32_t *)(dst + (size_t)y * vers);
		for (int x = 0; x < w; x++, s += n)
			d[x] = (uint32_t)s[0] << 16 | (uint32_t)s[1] << 8 | s[2];
	}
	cairo_surface_mark_dirty(out);
	return out;
}

static bool chemin_photo(zct *t, const char *nom, char *out, size_t n)
{
	if (!nom || !nom[0] || strchr(nom, '/') || nom[0] == '.')
		return false;
	return (size_t)snprintf(out, n, "%s/photos/%s", zct_dossier(t), nom) < n;
}

cairo_surface_t *photo_contact(zct *t, const char *nom, int px)
{
	char chemin[600];
	int vieille = 0;
	if (!nom || !nom[0] || px <= 0)
		return NULL;
	for (int i = 0; i < GARDEES; i++) {
		if (gardees[i].servie && gardees[i].px == px && !strcmp(gardees[i].nom, nom)) {
			gardees[i].servie = ++horloge;
			return gardees[i].s;
		}
		if (gardees[i].servie < gardees[vieille].servie)
			vieille = i;
	}
	if (gardees[vieille].s)
		cairo_surface_destroy(gardees[vieille].s);
	gardees[vieille].s = NULL;
	snprintf(gardees[vieille].nom, sizeof(gardees[vieille].nom), "%s", nom);
	gardees[vieille].px = px;
	gardees[vieille].servie = ++horloge;
	if (chemin_photo(t, nom, chemin, sizeof(chemin))) {
		GdkPixbuf *pix = gdk_pixbuf_new_from_file_at_scale(chemin, px, px, TRUE, NULL);
		if (pix) {
			gardees[vieille].s = depuis_pixbuf(pix);
			g_object_unref(pix);
		}
	}
	return gardees[vieille].s;
}

void photo_contact_oublier(void)
{
	for (int i = 0; i < GARDEES; i++) {
		if (gardees[i].s)
			cairo_surface_destroy(gardees[i].s);
		memset(&gardees[i], 0, sizeof(gardees[i]));
	}
}

static int retirer_fichier(zct *t, int64_t id)
{
	struct zct_contact c;
	char chemin[600];
	if (zct_contact_lire(t, id, &c) != ZCT_OK)
		return ZCT_ABSENT;
	if (c.photo[0] && chemin_photo(t, c.photo, chemin, sizeof(chemin)))
		unlink(chemin);
	zct_contact_liberer(&c);
	return ZCT_OK;
}

int photo_contact_poser(zct *t, int64_t id, const char *image)
{
	GError *e = NULL;
	GdkPixbuf *pix = gdk_pixbuf_new_from_file(image, &e);
	unsigned char hasard[8];
	char nom[40], dossier[520], chemin[600], tmp[620];
	if (!pix) {
		if (e)
			g_error_free(e);
		return ZCT_REFUS;
	}
	/* une photo prise de travers se redresse (orientation EXIF) */
	GdkPixbuf *droite = gdk_pixbuf_apply_embedded_orientation(pix);
	g_object_unref(pix);
	pix = droite;
	int w = gdk_pixbuf_get_width(pix), h = gdk_pixbuf_get_height(pix);
	int c = w < h ? w : h;
	GdkPixbuf *carre = gdk_pixbuf_new_subpixbuf(pix, (w - c) / 2, (h - c) / 2, c, c);
	int px = c > PHOTO_COTE_MAX ? PHOTO_COTE_MAX : c;
	GdkPixbuf *final = gdk_pixbuf_scale_simple(carre, px, px, GDK_INTERP_BILINEAR);
	g_object_unref(carre);
	g_object_unref(pix);
	if (!final)
		return ZCT_ERREUR;
	if (getrandom(hasard, sizeof(hasard), 0) != (ssize_t)sizeof(hasard))
		memset(hasard, 0x5a, sizeof(hasard));
	snprintf(nom, sizeof(nom), "%02x%02x%02x%02x%02x%02x%02x%02x.jpg", hasard[0], hasard[1], hasard[2],
		hasard[3], hasard[4], hasard[5], hasard[6], hasard[7]);
	snprintf(dossier, sizeof(dossier), "%s/photos", zct_dossier(t));
	mkdir(dossier, 0700);
	snprintf(chemin, sizeof(chemin), "%s/%s", dossier, nom);
	snprintf(tmp, sizeof(tmp), "%s.neuf", chemin);
	mode_t masque = umask(077);
	gboolean ok = gdk_pixbuf_save(final, tmp, "jpeg", NULL, "quality", "90", NULL);
	umask(masque);
	g_object_unref(final);
	int fd = ok ? open(tmp, O_RDONLY | O_CLOEXEC) : -1;
	if (fd < 0 || fsync(fd) != 0 || rename(tmp, chemin) != 0) {
		if (fd >= 0)
			close(fd);
		unlink(tmp);
		return ZCT_ERREUR;
	}
	close(fd);
	chmod(chemin, 0600);
	retirer_fichier(t, id);
	int rc = zct_contact_photo(t, id, nom, "local");
	if (rc != ZCT_OK)
		unlink(chemin);
	photo_contact_oublier();
	return rc;
}

int photo_contact_retirer(zct *t, int64_t id)
{
	int rc = retirer_fichier(t, id);
	if (rc != ZCT_OK)
		return rc;
	photo_contact_oublier();
	return zct_contact_photo(t, id, "", NULL);
}
