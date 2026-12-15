// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : les images. Les vignettes sont celles du cache commun
 * (zc-vignettes-cles, shell 6 : clé = identifiant du média, version = date de
 * modification du fichier, JPEG de qualité 82) ; la galerie ne lui donne que
 * le chemin d'une photo, sur le fil de travail commun, et pour une vidéo son
 * décodeur : une image tirée par libmpv (à 10 % de sa durée), que le cache
 * commun range comme les autres. Reste ici l'image entière de la visionneuse : à la taille
 * de l'écran, trois au plus (la courante et ses voisines), décodée sur le
 * même fil de travail.
 *
 * Sur le GPU (suite de 20 h 10 : la Galerie figeait le téléphone en passant
 * d'une capture d'écran à l'autre), chaque image entière a sa texture à elle
 * (zmc_gpu_texture_new), remplie par bandes depuis .overlay quand rien ne
 * bouge, quelques millisecondes par image d'écran : un geste ne pose que des
 * textures déjà pleines, et rien de 17,5 Mo ne passe au GPU pendant qu'il se
 * joue. Avant, l'image passait par zmc_gpu_quad : le cœur l'envoyait en entier
 * dans l'image d'écran où elle paraissait pour la première fois (la voisine, à
 * la première image d'un glissement). Une image pas encore envoyée a son
 * aperçu, au quart, fait sur le fil de travail.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <dirent.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/stat.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include "ecran.h"
#include "zc-travail.h"
#include "zc-util.h"
#include "zc-vignettes-cles.h"

#define N_ENTIERES	3
#define N_DEMANDES	8
#define APERCU_DIV	4	/* l'aperçu : un quart de côté (1,1 Mo pour une capture) */
#define BANDE_MIN	16	/* lignes par envoi au GPU, ajustées au temps mesuré */
#define BANDE_MAX	512

static struct gal gi;		/* la connexion du fil de travail commun */
static bool gi_ouvert;
static void (*rappel)(void);
static void (*rappel_entiere)(uint32_t id);
static pthread_mutex_t verrou = PTHREAD_MUTEX_INITIALIZER;

static struct entiere {
	uint32_t id;
	cairo_surface_t *s;	/* NULL : échec, pas redemandé */
	cairo_surface_t *apercu;
	unsigned tex;		/* sa texture (0 : pas encore, ou pas de GPU) */
	int faites;		/* lignes déjà dans la texture */
	uint64_t servie;
} ent[N_ENTIERES];
static int n_ent;
static uint64_t horloge;
static uint32_t demandes[N_DEMANDES];
static int n_demandes;
static int cadre_l, cadre_h;
/* Les textures d'images sorties du cache, rendues au GPU sur le fil de la
 * boucle (oter_entiere peut tourner sur le fil où le cœur dessine une page). */
static unsigned *a_liberer;
static int n_a_liberer, place_a_liberer;

static cairo_surface_t *surface_de(GdkPixbuf *p) {
	int w = gdk_pixbuf_get_width(p), h = gdk_pixbuf_get_height(p);
	int n = gdk_pixbuf_get_n_channels(p), pas = gdk_pixbuf_get_rowstride(p);
	const guchar *px = gdk_pixbuf_read_pixels(p);
	if (!px || n < 3 || gdk_pixbuf_get_bits_per_sample(p) != 8) return NULL;
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, w, h);
	if (cairo_surface_status(s) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(s);
		return NULL;
	}
	unsigned char *d = cairo_image_surface_get_data(s);
	int dpas = cairo_image_surface_get_stride(s);
	for (int y = 0; y < h; y++) {
		const guchar *q = px + (size_t)y * pas;
		uint32_t *ligne = (uint32_t *)(d + (size_t)y * dpas);
		for (int x = 0; x < w; x++, q += n) {
			unsigned a = n == 4 ? q[3] : 255;
			ligne[x] = 0xff000000u | (q[0] * a / 255) << 16 | (q[1] * a / 255) << 8 | (q[2] * a / 255);
		}
	}
	cairo_surface_mark_dirty(s);
	return s;
}

/* Le chemin absolu du fichier d'un média ; dans la corbeille, là où il est. */
static bool source(uint32_t id, char *sortie, size_t n, int *orientation, int *genre) {
	sqlite3_stmt *st;
	bool bon = false;
	if (!gi_ouvert || sqlite3_prepare_v2(gi.db, "SELECT d.chemin, m.nom, m.genre, c.fichier, m.orientation"
			" FROM media m JOIN dossier d ON d.id = m.dossier_id"
			" LEFT JOIN corbeille c ON c.media_id = m.id AND m.corbeille_le IS NOT NULL"
			" WHERE m.id = ?", -1, &st, NULL) != SQLITE_OK) {
		return false;
	}
	sqlite3_bind_int64(st, 1, id);
	if (sqlite3_step(st) == SQLITE_ROW) {
		int r;
		if (genre) *genre = sqlite3_column_int(st, 2);
		if (orientation) *orientation = sqlite3_column_int(st, 4);
		if (sqlite3_column_type(st, 3) != SQLITE_NULL) {
			r = snprintf(sortie, n, "%s/files/%.*s", gi.l.corbeille,
				sqlite3_column_bytes(st, 3), (const char *)sqlite3_column_blob(st, 3));
		} else {
			r = snprintf(sortie, n, "%s/%.*s/%.*s", gi.l.maison,
				sqlite3_column_bytes(st, 0), (const char *)sqlite3_column_blob(st, 0),
				sqlite3_column_bytes(st, 1), (const char *)sqlite3_column_blob(st, 1));
		}
		bon = r > 0 && (size_t)r < n;
	}
	sqlite3_finalize(st);
	return bon;
}

/* ---- pour le cache commun, sur le fil de travail ---- */

/* Une vidéo : une image tirée par libmpv (le décodeur facultatif du cache,
 * essayé avant gdk-pixbuf ; demande du shell 25 livrée par le shell 6). Une
 * photo : NULL, le cache la lit par son chemin. */
static cairo_surface_t *decodeur_media(uint64_t cle, int cote) {
	char src[8400];
	int genre = 0;
	if (!source((uint32_t)cle, src, sizeof(src), NULL, &genre) || genre != GAL_VIDEO) return NULL;
	return video_vignette(src, cote);
}

/* Le fichier d'une photo à décoder ; une vidéo n'en a pas (son décodeur). */
static bool chemin_media(uint64_t cle, char *sortie, size_t n) {
	char src[8400];
	int genre = 0;
	if (!source((uint32_t)cle, src, sizeof(src), NULL, &genre) || genre == GAL_VIDEO) return false;
	if (strlen(src) >= n) return false;
	memcpy(sortie, src, strlen(src) + 1);
	return true;
}

static void vignette_arrivee(uint64_t cle) {
	(void)cle;
	if (rappel) rappel();
}

/* ---- l'image entière de la visionneuse ---- */

/* À la taille du cadre (l'écran), jamais plus grande que l'original, tournée
 * droite (étude 3.7 : 17,5 Mo au plus au lieu de 48 pour 12 mégapixels). */
static GdkPixbuf *decoder_entier(uint32_t id, int cl, int ch) {
	char src[8400];
	int w0 = 0, h0 = 0, o = 1, genre = 0;
	if (cl <= 0 || ch <= 0 || !source(id, src, sizeof(src), &o, &genre) || genre == GAL_VIDEO ||
			!gdk_pixbuf_get_file_info(src, &w0, &h0) || w0 <= 0 || h0 <= 0) {
		return NULL;
	}
	if (o >= 5 && o <= 8) {	/* couchée dans le fichier : le cadre aussi */
		int t = cl;
		cl = ch;
		ch = t;
	}
	double k = (double)cl / w0 < (double)ch / h0 ? (double)cl / w0 : (double)ch / h0;
	if (k > 1) k = 1;
	int w = (int)(w0 * k + 0.5), h = (int)(h0 * k + 0.5);
	GdkPixbuf *brut = gdk_pixbuf_new_from_file_at_scale(src, w > 0 ? w : 1, h > 0 ? h : 1, TRUE, NULL);
	if (!brut) return NULL;
	GdkPixbuf *droit = gdk_pixbuf_apply_embedded_orientation(brut);
	g_object_unref(brut);
	return droit;
}

struct tache_entiere { uint32_t id; int cl, ch; cairo_surface_t *s, *apercu; };

/* L'image au quart de côté : ce qu'un geste montre d'elle tant que sa texture
 * n'est pas pleine (une petite image, envoyée au GPU en une fois). La moyenne
 * de chaque carré de APERCU_DIV × APERCU_DIV pixels, faite ici à la main : ce
 * fil ne dessine pas avec cairo (le cœur enveloppe cairo_paint pour son style
 * DotMatrix, et cette enveloppe lit l'état du fil qui dessine). */
static cairo_surface_t *apercu_de(cairo_surface_t *s) {
	int w = cairo_image_surface_get_width(s), h = cairo_image_surface_get_height(s);
	int aw = w / APERCU_DIV, ah = h / APERCU_DIV;
	if (aw <= 0 || ah <= 0) return NULL;
	cairo_surface_t *a = cairo_image_surface_create(CAIRO_FORMAT_RGB24, aw, ah);
	if (cairo_surface_status(a) != CAIRO_STATUS_SUCCESS) {
		cairo_surface_destroy(a);
		return NULL;
	}
	cairo_surface_flush(s);
	const unsigned char *d = cairo_image_surface_get_data(s);
	unsigned char *o = cairo_image_surface_get_data(a);
	int pas = cairo_image_surface_get_stride(s), opas = cairo_image_surface_get_stride(a);
	for (int y = 0; y < ah; y++) {
		uint32_t *sortie = (uint32_t *)(o + (size_t)y * opas);
		for (int x = 0; x < aw; x++) {
			unsigned r = 0, v = 0, b = 0;
			for (int j = 0; j < APERCU_DIV; j++) {
				const uint32_t *l = (const uint32_t *)(d + (size_t)(y * APERCU_DIV + j) * pas) + x * APERCU_DIV;
				for (int i = 0; i < APERCU_DIV; i++) {
					r += (l[i] >> 16) & 255;
					v += (l[i] >> 8) & 255;
					b += l[i] & 255;
				}
			}
			const unsigned n = APERCU_DIV * APERCU_DIV;
			sortie[x] = 0xff000000u | (r / n) << 16 | (v / n) << 8 | (b / n);
		}
	}
	cairo_surface_mark_dirty(a);
	return a;
}

static void faire_entiere(void *arg) {
	struct tache_entiere *t = arg;
	GdkPixbuf *p = decoder_entier(t->id, t->cl, t->ch);
	if (p) {
		t->s = surface_de(p);
		g_object_unref(p);
		if (t->s) t->apercu = apercu_de(t->s);
	}
}

/* (verrou tenu) Sa texture n'est pas rendue ici : ce fil n'a peut-être pas le
 * GPU. Elle attend vig_televerser, sur le fil de la boucle. */
static void oter_entiere(int i) {
	if (ent[i].s) cairo_surface_destroy(ent[i].s);
	if (ent[i].apercu) cairo_surface_destroy(ent[i].apercu);
	if (ent[i].tex) {
		if (n_a_liberer == place_a_liberer) {
			int p = place_a_liberer ? 2 * place_a_liberer : 8;
			unsigned *a = realloc(a_liberer, (size_t)p * sizeof(*a));
			if (a) {
				a_liberer = a;
				place_a_liberer = p;
			}
		}
		if (n_a_liberer < place_a_liberer) a_liberer[n_a_liberer++] = ent[i].tex;
	}
	ent[i] = ent[--n_ent];
}

static void fini_entiere(void *arg) {
	struct tache_entiere *t = arg;
	pthread_mutex_lock(&verrou);
	for (int k = 0; k < n_demandes; k++) {
		if (demandes[k] == t->id) demandes[k--] = demandes[--n_demandes];
	}
	if (t->cl == cadre_l && t->ch == cadre_h) {	/* (sinon : un cadre d'avant) */
		if (n_ent == N_ENTIERES) {
			int vieille = 0;
			for (int i = 1; i < n_ent; i++) {
				if (ent[i].servie < ent[vieille].servie) vieille = i;
			}
			oter_entiere(vieille);
		}
		ent[n_ent] = (struct entiere){ .id = t->id, .s = t->s, .apercu = t->apercu, .servie = ++horloge };
		n_ent++;
		t->s = t->apercu = NULL;
	}
	pthread_mutex_unlock(&verrou);
	if (t->s) cairo_surface_destroy(t->s);
	if (t->apercu) cairo_surface_destroy(t->apercu);
	uint32_t id = t->id;
	free(t);
	if (rappel_entiere) rappel_entiere(id);
	else if (rappel) rappel();
}

void vig_entieres_rappel(void (*f)(uint32_t id)) {
	rappel_entiere = f;
}

cairo_surface_t *vig_apercu(uint32_t id) {
	cairo_surface_t *s = NULL;
	pthread_mutex_lock(&verrou);
	for (int i = 0; i < n_ent; i++) {
		if (ent[i].id == id && ent[i].apercu) s = cairo_surface_reference(ent[i].apercu);
	}
	pthread_mutex_unlock(&verrou);
	return s;
}

/* ---- les textures, sur le fil de la boucle (le GPU du cœur y est courant) ---- */

typedef void (*gl_lier_f)(unsigned cible, unsigned tex);
typedef void (*gl_ranger_f)(unsigned nom, int valeur);
typedef void (*gl_bande_f)(unsigned cible, int niveau, int x, int y, int l, int h, unsigned format,
	unsigned type, const void *px);
typedef unsigned (*gl_erreur_f)(void);
#define GL_TEXTURE_2D_		0x0DE1
#define GL_UNPACK_ALIGNMENT_	0x0CF5
#define GL_RGBA_		0x1908
#define GL_UNSIGNED_BYTE_	0x1401

static int gpu_etat;	/* 0 pas encore vu, 1 textures à nous, -1 non (pas de GPU) */
static struct vig_gpu gpu;
static int bande = 128;
static unsigned char *tampon;
static size_t tampon_n;

bool vig_gpu_textures(void) {
	return gpu_etat > 0;
}

void vig_gpu_essai(const struct vig_gpu *g) {
	pthread_mutex_lock(&verrou);
	if (g) {
		gpu = *g;
		gpu_etat = 1;
	} else {
		memset(&gpu, 0, sizeof(gpu));
		gpu_etat = 0;
	}
	bande = 128;
	pthread_mutex_unlock(&verrou);
}

static bool gpu_voir(void) {
	if (gpu_etat == 0) {
		gpu.nouvelle = zmc_gpu_texture_new;
		gpu.liberer = zmc_gpu_texture_free;
		gpu.lier = (gl_lier_f)zmc_gpu_proc("glBindTexture");
		gpu.ranger = (gl_ranger_f)zmc_gpu_proc("glPixelStorei");
		gpu.bande = (gl_bande_f)zmc_gpu_proc("glTexSubImage2D");
		gpu.erreur = (gl_erreur_f)zmc_gpu_proc("glGetError");
		gpu_etat = gpu.lier && gpu.ranger && gpu.bande && gpu.erreur ? 1 : -1;
	}
	return gpu_etat > 0;
}

/* Les lignes [y, y + n) d'une image cairo RGB24 (0xXXRRGGBB, dans l'ordre de
 * la machine) en octets R, V, B, A, l'ordre de GL : ce que la texture attend
 * (zmc_gpu_texture_draw la lit dans l'ordre de GL, pas dans celui de cairo). */
void vig_bande_rgba(cairo_surface_t *s, int y, int n, unsigned char *sortie) {
	int w = cairo_image_surface_get_width(s), pas = cairo_image_surface_get_stride(s);
	const unsigned char *d = cairo_image_surface_get_data(s);
	for (int j = 0; j < n; j++) {
		const uint32_t *l = (const uint32_t *)(d + (size_t)(y + j) * pas);
		unsigned char *o = sortie + (size_t)j * w * 4;
		for (int x = 0; x < w; x++, o += 4) {
			uint32_t p = l[x];
			o[0] = (unsigned char)(p >> 16);
			o[1] = (unsigned char)(p >> 8);
			o[2] = (unsigned char)p;
			o[3] = 255;
		}
	}
}

static double ms_depuis(const struct timespec *a) {
	struct timespec b;
	clock_gettime(CLOCK_MONOTONIC, &b);
	return (b.tv_sec - a->tv_sec) * 1e3 + (b.tv_nsec - a->tv_nsec) / 1e6;
}

/* (verrou tenu) Une bande de plus dans la texture de ent[i] ; faux : le GPU
 * l'a refusée (on revient alors à zmc_gpu_quad, comme avant). */
static bool une_bande(int i) {
	int w = cairo_image_surface_get_width(ent[i].s), h = cairo_image_surface_get_height(ent[i].s);
	if (!ent[i].tex) {
		ent[i].tex = gpu.nouvelle(w, h);
		ent[i].faites = 0;
		if (!ent[i].tex) return false;
	}
	int n = h - ent[i].faites < bande ? h - ent[i].faites : bande;
	size_t octets = (size_t)w * n * 4;
	if (octets > tampon_n) {
		unsigned char *t = realloc(tampon, octets);
		if (!t) return true;	/* rien de fait : réessayé à l'image suivante */
		tampon = t;
		tampon_n = octets;
	}
	cairo_surface_flush(ent[i].s);
	vig_bande_rgba(ent[i].s, ent[i].faites, n, tampon);
	gpu.lier(GL_TEXTURE_2D_, ent[i].tex);
	gpu.ranger(GL_UNPACK_ALIGNMENT_, 4);
	gpu.bande(GL_TEXTURE_2D_, 0, 0, ent[i].faites, w, n, GL_RGBA_, GL_UNSIGNED_BYTE_, tampon);
	if (gpu.erreur() != 0) return false;
	ent[i].faites += n;
	return true;
}

bool vig_televerser(const uint32_t *ids, int n, double budget_ms) {
	if (!gpu_voir()) return false;
	struct timespec t0;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	bool reste = false, premiere = true;
	pthread_mutex_lock(&verrou);
	for (int k = 0; k < n_a_liberer; k++) gpu.liberer(a_liberer[k]);
	n_a_liberer = 0;
	for (int k = 0; k < n; k++) {
		for (int i = 0; i < n_ent; i++) {
			if (ent[i].id != ids[k] || !ent[i].s) continue;
			int h = cairo_image_surface_get_height(ent[i].s);
			/* une bande au moins par appel, puis tant que le temps permis dure */
			while (ent[i].faites < h && (premiere || ms_depuis(&t0) < budget_ms)) {
				premiere = false;
				struct timespec b0;
				clock_gettime(CLOCK_MONOTONIC, &b0);
				if (!une_bande(i)) {
					/* le GPU n'en veut pas : plus de textures à nous */
					if (ent[i].tex) gpu.liberer(ent[i].tex);
					ent[i].tex = 0;
					gpu_etat = -1;
					pthread_mutex_unlock(&verrou);
					return false;
				}
				/* la bande suivante à la mesure de celle-ci : environ un
				 * quart du temps permis par image */
				double ms = ms_depuis(&b0);
				if (ms > budget_ms / 2 && bande > BANDE_MIN) bande /= 2;
				else if (ms < budget_ms / 8 && bande < BANDE_MAX) bande *= 2;
			}
			if (ent[i].faites < h) reste = true;
		}
	}
	pthread_mutex_unlock(&verrou);
	return reste;
}

unsigned vig_texture(uint32_t id, int *w, int *h) {
	unsigned t = 0;
	pthread_mutex_lock(&verrou);
	for (int i = 0; i < n_ent; i++) {
		if (ent[i].id == id && ent[i].s && ent[i].tex &&
				ent[i].faites == cairo_image_surface_get_height(ent[i].s)) {
			t = ent[i].tex;
			*w = cairo_image_surface_get_width(ent[i].s);
			*h = cairo_image_surface_get_height(ent[i].s);
		}
	}
	pthread_mutex_unlock(&verrou);
	return t;
}

cairo_surface_t *vig_entiere(uint32_t id) {
	cairo_surface_t *s = NULL;
	if (!id || !zc_travail_actif()) return NULL;
	pthread_mutex_lock(&verrou);
	for (int i = 0; i < n_ent; i++) {
		if (ent[i].id == id) {
			ent[i].servie = ++horloge;
			s = ent[i].s ? cairo_surface_reference(ent[i].s) : NULL;
			pthread_mutex_unlock(&verrou);
			return s;
		}
	}
	bool demandee = false;
	for (int k = 0; k < n_demandes && !demandee; k++) demandee = demandes[k] == id;
	struct tache_entiere *t = NULL;
	if (!demandee && n_demandes < N_DEMANDES && (t = calloc(1, sizeof(*t)))) {
		*t = (struct tache_entiere){ id, cadre_l, cadre_h, NULL };
		demandes[n_demandes++] = id;
	}
	pthread_mutex_unlock(&verrou);
	if (t) zc_travail(faire_entiere, fini_entiere, t);
	return NULL;
}

void vig_cadre(int lpx, int hpx) {
	pthread_mutex_lock(&verrou);
	if (lpx != cadre_l || hpx != cadre_h) {
		cadre_l = lpx;
		cadre_h = hpx;
		while (n_ent > 0) oter_entiere(n_ent - 1);
	}
	pthread_mutex_unlock(&verrou);
}

/* ---- le reste de l'interface ---- */

void vig_retirer(uint32_t id) {
	zc_vignette_cle_retirer(id);
	pthread_mutex_lock(&verrou);
	for (int i = n_ent - 1; i >= 0; i--) {
		if (ent[i].id == id) oter_entiere(i);
	}
	pthread_mutex_unlock(&verrou);
}

static void oubli(int64_t id) {
	vig_retirer((uint32_t)id);
}

void vig_oublier(void) {
	zc_vignettes_oublier();
}

void vig_echecs_oublier(void) {
	zc_vignettes_echecs_oublier();
	pthread_mutex_lock(&verrou);
	for (int i = n_ent - 1; i >= 0; i--) {
		if (!ent[i].s) oter_entiere(i);
	}
	pthread_mutex_unlock(&verrou);
}

void vig_attendre(void) {
	for (int k = 0; k < 600 && zc_travail_attendre(50) > 0; k++) {
	}
}

/* Les vignettes d'avant le cache commun (vignettes/256 et vignettes/512, à
 * nous, régénérables) : effacées une fois, comme le shell 6 le demande. Rien
 * d'autre n'est touché. */
static void anciennes_vignettes(void) {
	for (int t = 256; t <= 512; t += 256) {
		char d[4200];
		snprintf(d, sizeof(d), "%s/vignettes/%d", gi.l.cache, t);
		DIR *a = opendir(d);
		if (!a) continue;
		for (struct dirent *e; (e = readdir(a));) {
			if (e->d_name[0] == '.') continue;
			int sfd = openat(dirfd(a), e->d_name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
			DIR *b = sfd >= 0 ? fdopendir(sfd) : NULL;
			if (!b) {
				if (sfd >= 0) close(sfd);
				continue;
			}
			for (struct dirent *f; (f = readdir(b));) {
				size_t l = strlen(f->d_name);
				if (l > 4 && !strcmp(f->d_name + l - 4, ".jpg")) unlinkat(dirfd(b), f->d_name, 0);
			}
			closedir(b);
			unlinkat(dirfd(a), e->d_name, AT_REMOVEDIR);
		}
		closedir(a);
		rmdir(d);
	}
	/* les images tirées des vidéos (vague 2) : le décodeur du cache les remplace */
	char v[4200];
	snprintf(v, sizeof(v), "%s/images-video", gi.l.cache);
	DIR *a = opendir(v);
	if (a) {
		for (struct dirent *e; (e = readdir(a));) {
			size_t l = strlen(e->d_name);
			if (l > 4 && !strcmp(e->d_name + l - 4, ".jpg")) unlinkat(dirfd(a), e->d_name, 0);
		}
		closedir(a);
		rmdir(v);
	}
}

int vig_init(const struct gal_lieux *l, void (*pretes)(void)) {
	if (gi_ouvert) return 0;
	if (gal_ouvrir(&gi, l) < 0) return -1;
	gi_ouvert = true;
	rappel = pretes;
	anciennes_vignettes();
	gal_vignette_oubli = oubli;
	zc_vignettes_cles_init(chemin_media, vignette_arrivee, (size_t)64 << 20);
	zc_vignettes_decodeur(decodeur_media);
	return 0;
}

void vig_fin(void) {
	vig_attendre();
	gal_vignette_oubli = NULL;
	pthread_mutex_lock(&verrou);
	while (n_ent > 0) oter_entiere(n_ent - 1);
	/* les textures partent avec le GPU du cœur, à la sortie : rien à rendre */
	free(a_liberer);
	a_liberer = NULL;
	n_a_liberer = place_a_liberer = 0;
	pthread_mutex_unlock(&verrou);
	free(tampon);
	tampon = NULL;
	tampon_n = 0;
	rappel_entiere = NULL;
	if (gi_ouvert) gal_fermer(&gi);
	gi_ouvert = false;
}
