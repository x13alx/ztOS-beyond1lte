// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/commun : le cache de vignettes (voir zc-vignettes.h, par
 * chemin, et zc-vignettes-cles.h, par clé). Un seul cache pour les deux.
 * Une vignette demandée et absente est mise sur une pile (la dernière
 * demandée est faite la première) ; une seule tâche à la fois part au fil de
 * travail (zc-travail), qui la lit sur disque si elle y est et n'est pas
 * périmée, sinon la décode par gdk-pixbuf (à la taille utile dès le
 * décodage, orientation EXIF appliquée), la rogne au centre en carré et
 * l'écrit sur disque en JPEG (écriture atomique ; la date du fichier dit sa
 * version). Elle est rangée en mémoire sur le fil de la boucle.
 * En mémoire : un nombre et un poids bornés ; la moins récemment servie part
 * la première, sous zmc_list_lock (une ligne de liste en cours de dessin sur
 * le fil du cœur ne perd pas sa surface : le cache tient une référence, la
 * voie par clé en rend une autre à l'appelant).
 * Modèles lus : comm/contact-photo.h, et la galerie du shell 25
 * (applis/galerie/ecran-vignettes.c : pile, tailles, budget, corbeille).
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "zrnmetrocore.h"
#include "zc.h"
#include "zc-vignettes-cles.h"

#define N_PILE          96              /* demandes en attente, au plus */
#define BUDGET_DEFAUT   ((size_t)64 << 20)
#define QUALITE         "82"
#define N_MAX_DEFAUT    400


struct vignette {
	uint64_t cle;
	int cote;
	char *chemin;                   /* voie par chemin ; NULL : par clé */
	int64_t version;
	cairo_surface_t *surface;       /* le cache en tient une référence */
	size_t octets;
	uint64_t servie;
	bool echec;
};

struct demande {
	uint64_t cle;
	int cote;
	char *chemin;                   /* voie par chemin : le fichier ; sinon NULL */
	int64_t version;
};

static pthread_mutex_t verrou = PTHREAD_MUTEX_INITIALIZER;
static struct vignette *table;
static int capacite, n_table;
static size_t poids, budget = BUDGET_DEFAUT;
static uint64_t horloge;
static int cote_chemins;               /* côté de la voie par chemin */
static void (*prete_chemin)(const char *chemin);
static void (*prete_cle)(uint64_t cle);
static bool (*chemin_cle)(uint64_t cle, char *sortie, size_t n);
static cairo_surface_t *(*decodeur_cle)(uint64_t cle, int cote);   /* facultatif */
static struct demande pile[N_PILE];
static int n_pile;
static struct demande en_cours;         /* sur le fil ; cote 0 : rien */
static bool pompe;                      /* une tâche est au fil de travail */

static bool table_prete(int voulue)
{
	if (table)
		return true;
	capacite = voulue > 0 ? voulue : N_MAX_DEFAUT;
	table = calloc((size_t)capacite, sizeof(*table));
	return table != NULL;
}

void zc_vignettes_init(int cote, int en_memoire, void (*prete)(const char *chemin))
{
	pthread_mutex_lock(&verrou);
	if (cote > 0 && en_memoire > 0 && table_prete(en_memoire))
		cote_chemins = cote;
	prete_chemin = prete;
	pthread_mutex_unlock(&verrou);
}

void zc_vignettes_cles_init(bool (*chemin)(uint64_t cle, char *sortie, size_t n),
                            void (*pretes)(uint64_t cle), size_t b)
{
	pthread_mutex_lock(&verrou);
	table_prete(N_MAX_DEFAUT);
	chemin_cle = chemin;
	prete_cle = pretes;
	budget = b ? b : BUDGET_DEFAUT;
	pthread_mutex_unlock(&verrou);
}

/* ---- sur le fil de travail ---- */

static uint64_t empreinte(const char *s)
{
	uint64_t h = 1469598103934665603ULL;
	for (; *s; s++) {
		h ^= (unsigned char)*s;
		h *= 1099511628211ULL;
	}
	return h;
}

static bool chemin_disque(char *sortie, size_t n, const struct demande *d)
{
	char nom[80], dossier[PATH_MAX];
	const char *appli = zc_appli();
	snprintf(nom, sizeof(nom), "vignettes/%c%016llx-%d.jpg", d->chemin ? 'f' : 'k',
		(unsigned long long)d->cle, d->cote);
	return appli && appli[0] && zc_chemin_cache(dossier, sizeof(dossier), appli, "vignettes") &&
		zc_creer_dossier(dossier) && zc_chemin_cache(sortie, n, appli, nom);
}

/* d'un pixbuf à une surface RGB24 ; la transparence posée sur du noir */
static cairo_surface_t *surface_de(GdkPixbuf *pb)
{
	int l = gdk_pixbuf_get_width(pb), h = gdk_pixbuf_get_height(pb);
	int n = gdk_pixbuf_get_n_channels(pb), pas = gdk_pixbuf_get_rowstride(pb);
	const guchar *px = gdk_pixbuf_read_pixels(pb);
	if (!px || n < 3 || gdk_pixbuf_get_bits_per_sample(pb) != 8 || l < 1 || h < 1)
		return NULL;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, l, h);
	if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(s);
		return NULL;
	}
	cairo_surface_flush(s);
	unsigned char *d = cairo_image_surface_get_data(s);
	int dpas = cairo_image_surface_get_stride(s);
	for (int y = 0; y < h; y++) {
		const guchar *q = px + (size_t)y * pas;
		uint32_t *ligne = (uint32_t *)(d + (size_t)y * dpas);
		for (int x = 0; x < l; x++, q += n) {
			uint32_t a = n == 4 ? q[3] : 255;
			ligne[x] = 0xff000000u | (q[0] * a / 255) << 16 | (q[1] * a / 255) << 8 | (q[2] * a / 255);
		}
	}
	cairo_surface_mark_dirty(s);
	return s;
}

/* le petit côté à `cote` (jamais agrandi), droit, puis le carré du milieu */
static GdkPixbuf *decoder(const char *chemin, int cote)
{
	int l = 0, h = 0;
	if (!gdk_pixbuf_get_file_info(chemin, &l, &h) || l < 1 || h < 1)
		return NULL;
	int petit = l < h ? l : h, cible = petit < cote ? petit : cote;
	GdkPixbuf *brut = l < h ? gdk_pixbuf_new_from_file_at_scale(chemin, cible, -1, TRUE, NULL) :
		gdk_pixbuf_new_from_file_at_scale(chemin, -1, cible, TRUE, NULL);
	if (!brut)
		return NULL;
	GdkPixbuf *droit = gdk_pixbuf_apply_embedded_orientation(brut);
	g_object_unref(brut);
	if (!droit)
		return NULL;
	int w = gdk_pixbuf_get_width(droit), hh = gdk_pixbuf_get_height(droit), c = w < hh ? w : hh;
	if (c > cote)
		c = cote;
	GdkPixbuf *carre = c > 0 ? gdk_pixbuf_new_subpixbuf(droit, (w - c) / 2, (hh - c) / 2, c, c) : NULL;
	g_object_unref(droit);          /* le carré garde ses pixels en vie */
	return carre;
}

static void garder(GdkPixbuf *p, const char *disque, int64_t version)
{
	char tmp[PATH_MAX + 8];
	snprintf(tmp, sizeof(tmp), "%s.XXXXXX", disque);
	int fd = mkostemp(tmp, O_CLOEXEC);
	if (fd < 0)
		return;
	close(fd);
	/* JPEG n'a pas de transparence : on la pose sur du noir avant */
	GdkPixbuf *opaque = gdk_pixbuf_get_has_alpha(p) ?
		gdk_pixbuf_composite_color_simple(p, gdk_pixbuf_get_width(p), gdk_pixbuf_get_height(p),
			GDK_INTERP_NEAREST, 255, 8, 0, 0) : g_object_ref(p);
	bool bon = opaque && gdk_pixbuf_save(opaque, tmp, "jpeg", NULL, "quality", QUALITE, NULL);
	if (opaque)
		g_object_unref(opaque);
	if (bon) {
		struct timespec t[2] = { { 0, UTIME_OMIT }, { (time_t)version, 0 } };
		utimensat(AT_FDCWD, tmp, t, 0);
		if (rename(tmp, disque) == 0)
			return;
	}
	unlink(tmp);
}

void zc_vignettes_decodeur(cairo_surface_t *(*decodeur)(uint64_t cle, int cote))
{
	pthread_mutex_lock(&verrou);
	decodeur_cle = decodeur;
	pthread_mutex_unlock(&verrou);
}

/* Une image rendue par l'appli : le carré du milieu, réduit à `cote` au
 * plus (jamais agrandi), en RGB24 (la transparence sur du noir) */
static GdkPixbuf *carre_de_surface(cairo_surface_t *s, int cote)
{
	if (!s || cairo_surface_status(s) != CAIRO_STATUS_SUCCESS || cairo_surface_get_type(s) != CAIRO_SURFACE_TYPE_IMAGE)
		return NULL;
	int l = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
	int c = l < h ? l : h;
	if (c < 1)
		return NULL;
	int sortie = c < cote ? c : cote;
	cairo_surface_t *o = cairo_image_surface_create(CAIRO_FORMAT_RGB24, sortie, sortie);
	cairo_t *cr = cairo_create(o);
	cairo_set_source_rgb(cr, 0, 0, 0);
	cairo_paint(cr);
	cairo_scale(cr, (double)sortie / c, (double)sortie / c);
	cairo_set_source_surface(cr, s, -(l - c) / 2.0, -(h - c) / 2.0);
	cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_GOOD);
	cairo_paint(cr);
	cairo_destroy(cr);
	cairo_surface_flush(o);
	/* de cairo (xRGB sur 32 bits) à un pixbuf RGB */
	GdkPixbuf *p = gdk_pixbuf_new(GDK_COLORSPACE_RGB, FALSE, 8, sortie, sortie);
	if (p) {
		const unsigned char *src = cairo_image_surface_get_data(o);
		int spas = cairo_image_surface_get_stride(o), dpas = gdk_pixbuf_get_rowstride(p);
		guchar *dst = gdk_pixbuf_get_pixels(p);
		for (int y = 0; y < sortie; y++) {
			const uint32_t *ligne = (const uint32_t *)(src + (size_t)y * spas);
			guchar *q = dst + (size_t)y * dpas;
			for (int x = 0; x < sortie; x++, q += 3) {
				q[0] = (guchar)(ligne[x] >> 16);
				q[1] = (guchar)(ligne[x] >> 8);
				q[2] = (guchar)ligne[x];
			}
		}
	}
	cairo_surface_destroy(o);
	return p;
}

struct travail { struct demande d; cairo_surface_t *surface; };

static void faire(void *arg)
{
	struct travail *w = arg;
	struct demande *d = &w->d;
	char disque[PATH_MAX], source[PATH_MAX];
	bool a_disque = chemin_disque(disque, sizeof(disque), d);
	struct stat st;
	if (a_disque && stat(disque, &st) == 0 && (int64_t)st.st_mtime == d->version) {
		GdkPixbuf *p = gdk_pixbuf_new_from_file(disque, NULL);
		if (p) {
			w->surface = surface_de(p);
			g_object_unref(p);
			if (w->surface)
				return;
		}
	}
	GdkPixbuf *p = NULL;
	pthread_mutex_lock(&verrou);
	cairo_surface_t *(*decodeur)(uint64_t, int) = decodeur_cle;
	pthread_mutex_unlock(&verrou);
	if (!d->chemin && decodeur) {
		/* l'appli d'abord (une vidéo : une image qu'elle en tire) */
		cairo_surface_t *s = decodeur(d->cle, d->cote);
		if (s) {
			p = carre_de_surface(s, d->cote);
			cairo_surface_destroy(s);
		}
	}
	if (!p) {
		if (d->chemin)
			snprintf(source, sizeof(source), "%s", d->chemin);
		else if (!chemin_cle || !chemin_cle(d->cle, source, sizeof(source)))
			return;
		p = decoder(source, d->cote);
	}
	if (!p)
		return;
	if (a_disque)
		garder(p, disque, d->version);
	w->surface = surface_de(p);
	g_object_unref(p);
}

/* ---- sur le fil de la boucle (et sous le verrou) ---- */

static struct vignette *chercher(uint64_t cle, int cote, bool par_chemin)
{
	for (int i = 0; i < n_table; i++)
		if (table[i].cle == cle && table[i].cote == cote && (table[i].chemin != NULL) == par_chemin)
			return &table[i];
	return NULL;
}

static void oter(int i)
{
	if (table[i].surface)
		cairo_surface_destroy(table[i].surface);
	free(table[i].chemin);
	poids -= table[i].octets;
	table[i] = table[--n_table];
	memset(&table[n_table], 0, sizeof(table[n_table]));
}

/* place pour une entrée de plus et `octets` de plus ; sous zmc_list_lock */
static void faire_place(size_t octets)
{
	while (n_table > 0 && (n_table == capacite || poids + octets > budget)) {
		int vieille = 0;
		for (int i = 1; i < n_table; i++)
			if (table[i].servie < table[vieille].servie)
				vieille = i;
		oter(vieille);
	}
}

static void pomper(void);

static void fini(void *arg)
{
	struct travail *w = arg;
	struct demande *d = &w->d;
	size_t octets = w->surface ? (size_t)cairo_image_surface_get_stride(w->surface) *
		cairo_image_surface_get_height(w->surface) : 0;
	zmc_list_lock(true);
	pthread_mutex_lock(&verrou);
	en_cours.cote = 0;
	pompe = false;
	struct vignette *v = chercher(d->cle, d->cote, d->chemin != NULL);
	if (v)                          /* une version d'avant, ou un échec oublié depuis */
		oter((int)(v - table));
	faire_place(octets);
	table[n_table++] = (struct vignette){ d->cle, d->cote, d->chemin, d->version, w->surface, octets,
		++horloge, w->surface == NULL };
	d->chemin = NULL;               /* passé à la table */
	poids += octets;
	/* ce qu'il faut aux rappels, copié sous le verrou */
	bool arrivee = w->surface != NULL;
	uint64_t cle = d->cle;
	char *chemin = arrivee && table[n_table - 1].chemin ? strdup(table[n_table - 1].chemin) : NULL;
	bool par_chemin = table[n_table - 1].chemin != NULL;
	pthread_mutex_unlock(&verrou);
	zmc_list_lock(false);
	if (arrivee && par_chemin && chemin && prete_chemin)
		prete_chemin(chemin);
	else if (arrivee && !par_chemin && prete_cle)
		prete_cle(cle);
	free(chemin);
	free(w);
	pthread_mutex_lock(&verrou);
	pomper();
	pthread_mutex_unlock(&verrou);
}

/* sous le verrou : une seule tâche au fil, la dernière demande d'abord */
static void pomper(void)
{
	if (pompe || n_pile == 0)
		return;
	struct travail *w = calloc(1, sizeof(*w));
	if (!w)
		return;
	w->d = pile[--n_pile];
	en_cours = w->d;
	pompe = true;
	/* zc_travail ne rappelle jamais sur place ici : le fil tourne (vérifié
	 * à la demande) */
	pthread_mutex_unlock(&verrou);
	zc_travail(faire, fini, w);
	pthread_mutex_lock(&verrou);
}

static bool demandee(uint64_t cle, int cote, bool par_chemin)
{
	if (en_cours.cote == cote && en_cours.cle == cle && (en_cours.chemin != NULL) == par_chemin)
		return true;
	for (int i = 0; i < n_pile; i++)
		if (pile[i].cle == cle && pile[i].cote == cote && (pile[i].chemin != NULL) == par_chemin)
			return true;
	return false;
}

/* sous le verrou */
static cairo_surface_t *prendre(uint64_t cle, int cote, const char *chemin, int64_t version)
{
	struct vignette *v = chercher(cle, cote, chemin != NULL);
	if (v && v->version == version) {
		v->servie = ++horloge;
		return v->surface;      /* NULL pour un échec : pas redemandé */
	}
	/* absente ou périmée : demandée (l'ancienne reste servie jusqu'à l'arrivée) */
	if (!demandee(cle, cote, chemin != NULL)) {
		char *copie = chemin ? strdup(chemin) : NULL;
		if (chemin && !copie)
			return v ? v->surface : NULL;
		if (n_pile == N_PILE) {         /* la plus ancienne est loin de l'écran : elle tombe */
			free(pile[0].chemin);
			memmove(&pile[0], &pile[1], sizeof(pile[0]) * (N_PILE - 1));
			n_pile--;
		}
		pile[n_pile++] = (struct demande){ cle, cote, copie, version };
		pomper();
	}
	return v && !v->echec ? v->surface : NULL;
}

cairo_surface_t *zc_vignette(const char *chemin, int64_t modifie_le)
{
	if (!chemin || !chemin[0] || !zc_travail_actif())
		return NULL;    /* sans fil, `fini` reprendrait zmc_list_lock déjà tenu : rien */
	pthread_mutex_lock(&verrou);
	cairo_surface_t *s = table && cote_chemins > 0 ? prendre(empreinte(chemin), cote_chemins, chemin, modifie_le) : NULL;
	pthread_mutex_unlock(&verrou);
	return s;
}

cairo_surface_t *zc_vignette_cle(uint64_t cle, int cote_px, int64_t version)
{
	if (cote_px <= 0 || !zc_travail_actif())
		return NULL;
	pthread_mutex_lock(&verrou);
	cairo_surface_t *s = table && chemin_cle ? prendre(cle, cote_px, NULL, version) : NULL;
	if (s)
		cairo_surface_reference(s);
	pthread_mutex_unlock(&verrou);
	return s;
}

void zc_vignettes_oublier(void)
{
	pthread_mutex_lock(&verrou);
	for (int i = 0; i < n_pile; i++)
		free(pile[i].chemin);
	n_pile = 0;
	pthread_mutex_unlock(&verrou);
}

static void retirer(uint64_t cle, bool par_chemin, const char *chemin)
{
	int cotes[16], n = 0;
	zmc_list_lock(true);
	pthread_mutex_lock(&verrou);
	for (int i = n_table - 1; i >= 0; i--)
		if (table[i].cle == cle && (table[i].chemin != NULL) == par_chemin) {
			if (n < 16)
				cotes[n++] = table[i].cote;
			oter(i);
		}
	if (par_chemin && cote_chemins > 0 && n == 0)
		cotes[n++] = cote_chemins;
	pthread_mutex_unlock(&verrou);
	zmc_list_lock(false);
	/* sur disque : les tailles vues, et les deux tailles usuelles */
	static const int usuelles[] = { 256, 512 };
	for (int k = 0; k < n + 2; k++) {
		struct demande d = { cle, k < n ? cotes[k] : usuelles[k - n], (char *)chemin, 0 };
		char disque[PATH_MAX];
		if (chemin_disque(disque, sizeof(disque), &d))
			unlink(disque);
	}
}

void zc_vignette_retirer(const char *chemin)
{
	if (chemin)
		retirer(empreinte(chemin), true, chemin);
}

void zc_vignette_cle_retirer(uint64_t cle)
{
	retirer(cle, false, NULL);
}

void zc_vignettes_echecs_oublier(void)
{
	zmc_list_lock(true);
	pthread_mutex_lock(&verrou);
	for (int i = n_table - 1; i >= 0; i--)
		if (table[i].echec)
			oter(i);
	pthread_mutex_unlock(&verrou);
	zmc_list_lock(false);
}
