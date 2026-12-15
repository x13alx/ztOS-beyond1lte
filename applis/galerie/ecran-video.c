// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Galerie de ztOS : la vidéo intégrée (B12), par libmpv (décision de x13alx).
 *
 * mpv décode et tient le son et la synchronisation. Deux voies de rendu :
 *  - logicielle (par défaut) : chaque image rendue par MPV_RENDER_API_TYPE_SW
 *    dans une surface cairo à la taille où elle s'affiche, que la visionneuse
 *    pose sur le GPU depuis .overlay ; rien n'est demandé au cœur ;
 *  - OpenGL (étude 3.10), derrière GALERIE_VIDEO_GL, à 0 : mpv rend dans la
 *    cible de rendu du cœur (correctif 0307 du shell 3 : zmc_gpu_target),
 *    remplie et posée depuis .overlay ; le cœur remet son état après. La
 *    mesure en 1080p sur le téléphone dira laquelle garder.
 * Le décodage est logiciel (pas de décodeur matériel connu sur l'Exynos
 * 9820 en mainline, étude 3.10). Aucun minuteur : mpv réveille la boucle
 * par un tube quand il a un événement ou une image.
 *
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 */
#include <fcntl.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mpv/client.h>
#include <mpv/render.h>
#include "ecran.h"

static mpv_handle *mpv;
static mpv_render_context *rc;
static int tube[2] = { -1, -1 };
/* l'extrémité d'écriture, lue par les fils de mpv (rappels de réveil) : posée
 * et retirée de façon atomique (relevé par ThreadSanitizer, suite 1) */
static _Atomic int tube_ecriture = -1;
static void (*rappel)(void);
static bool prete;		/* une image nouvelle attend d'être rendue */

/* ---- la voie OpenGL (option à 0), sur la cible de rendu du cœur (0307) ---- */
#ifndef GALERIE_VIDEO_GL
#define GALERIE_VIDEO_GL 0
#endif
#if GALERIE_VIDEO_GL
#include <mpv/render_gl.h>
static bool gl;			/* le lecteur ouvert rend par OpenGL */
static struct zmc_gpu_target *cible;
static int gl_l, gl_h;

static void *proc(void *ctx, const char *nom) {
	(void)ctx;
	return zmc_gpu_proc(nom);
}

static bool contexte_gl(void) {
	if (!zmc.display || !zmc_gpu_proc("glGetString")) return false;	/* pas de GPU : logiciel */
	mpv_opengl_init_params ip = { .get_proc_address = proc };
	mpv_render_param p[] = {
		{ MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_OPENGL },
		{ MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &ip },
		{ MPV_RENDER_PARAM_INVALID, NULL },
	};
	return mpv_render_context_create(&rc, mpv, p) >= 0;
}

static void gl_liberer(void) {
	if (cible) zmc_gpu_target_free(cible);
	cible = NULL;
	gl_l = gl_h = 0;
}

/* rappelée par zmc_gpu_target_fill : le framebuffer de la cible, GL à son état par défaut */
static void remplir(void *rien, int fbo, int w, int h) {
	(void)rien;
	mpv_opengl_fbo f = { .fbo = fbo, .w = w, .h = h };
	int retourner = 1;	/* première ligne en haut, comme le veut zmc_gpu_target (0307) */
	mpv_render_param p[] = {
		{ MPV_RENDER_PARAM_OPENGL_FBO, &f },
		{ MPV_RENDER_PARAM_FLIP_Y, &retourner },
		{ MPV_RENDER_PARAM_INVALID, NULL },
	};
	mpv_render_context_render(rc, p);
}

/* Depuis .overlay : la cible à la taille d'affichage, remplie si une image est arrivée. */
bool video_gl_rendre(int lpx, int hpx) {
	if (!gl || !rc || lpx <= 0 || hpx <= 0) return false;
	if (lpx != gl_l || hpx != gl_h) {
		gl_liberer();
		cible = zmc_gpu_target_new(lpx, hpx);
		if (!cible) return false;
		gl_l = lpx;
		gl_h = hpx;
		prete = true;
	}
	if (!prete) return false;
	prete = false;
	return zmc_gpu_target_fill(cible, remplir, NULL);
}

void video_gl_poser(const double coins[4][3]) {
	if (gl && cible) zmc_gpu_target(cible, coins, 1);
}

bool video_gl(void) {
	return gl;
}
#else
static const bool gl = false;
static bool contexte_gl(void) { return false; }
static void gl_liberer(void) {}
bool video_gl_rendre(int lpx, int hpx) { (void)lpx; (void)hpx; return false; }
void video_gl_poser(const double coins[4][3]) { (void)coins; }
bool video_gl(void) { return false; }
#endif
static struct video_etat etat;

static void reveil(void *rien) {
	(void)rien;
	char c = 1;
	int fd = atomic_load(&tube_ecriture);	/* lu sur un fil de mpv : atomique */
	if (fd >= 0 && write(fd, &c, 1) != 1) {
		/* tube plein : la boucle a déjà de quoi se réveiller */
	}
}

void video_pomper(void) {
	while (mpv) {
		mpv_event *e = mpv_wait_event(mpv, 0);
		if (e->event_id == MPV_EVENT_NONE) break;
		if (e->event_id == MPV_EVENT_END_FILE) {
			mpv_event_end_file *f = e->data;
			if (f && f->reason == MPV_END_FILE_REASON_ERROR) etat.erreur = true;
		}
		if (e->event_id != MPV_EVENT_PROPERTY_CHANGE) continue;
		mpv_event_property *p = e->data;
		if (!p->data) continue;
		if (p->format == MPV_FORMAT_DOUBLE) {
			double v = *(double *)p->data;
			if (!strcmp(p->name, "time-pos")) etat.position = v;
			else if (!strcmp(p->name, "duration")) etat.duree = v;
		} else if (p->format == MPV_FORMAT_FLAG) {
			bool v = *(int *)p->data;
			if (!strcmp(p->name, "pause")) etat.lecture = !v;
			else if (!strcmp(p->name, "eof-reached")) etat.fin = v;
		} else if (p->format == MPV_FORMAT_INT64) {
			int v = (int)*(int64_t *)p->data;
			if (!strcmp(p->name, "dwidth")) etat.largeur = v;
			else if (!strcmp(p->name, "dheight")) etat.hauteur = v;
		}
	}
	if (rc && (mpv_render_context_update(rc) & MPV_RENDER_UPDATE_FRAME)) {
		prete = true;
	}
}

static void nouvelles(int fd, void *rien) {
	char tampon[64];
	(void)rien;
	while (read(fd, tampon, sizeof(tampon)) > 0) {
	}
	video_pomper();
	if (rappel) rappel();
}

void video_rappel(void (*r)(void)) {
	rappel = r;
}

void video_fermer(void) {
	if (rc) mpv_render_context_free(rc);	/* avant le lecteur, comme le veut render.h */
	rc = NULL;
	if (gl) gl_liberer();
#if GALERIE_VIDEO_GL
	gl = false;
#endif
	if (mpv) mpv_terminate_destroy(mpv);
	mpv = NULL;
	atomic_store(&tube_ecriture, -1);
	if (tube[0] >= 0) {
		zmc_watch_fd(tube[0], NULL, NULL);
		close(tube[0]);
		close(tube[1]);
		tube[0] = tube[1] = -1;
	}
	memset(&etat, 0, sizeof(etat));
	prete = false;
}

bool video_ouvrir(const char *chemin, bool muet) {
	video_fermer();
	mpv = mpv_create();
	if (!mpv) return false;
	static const char *const options[][2] = {
		{ "vo", "libmpv" }, { "hwdec", "no" }, { "keep-open", "yes" }, { "pause", "yes" },
		{ "config", "no" }, { "terminal", "no" }, { "input-default-bindings", "no" },
		{ "osc", "no" }, { "ytdl", "no" }, { "load-scripts", "no" }, { "idle", "yes" },
	};
	for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
		mpv_set_option_string(mpv, options[i][0], options[i][1]);
	}
	mpv_set_option_string(mpv, "mute", muet ? "yes" : "no");
	/* au banc et dans les essais : pas de carte son */
	if (getenv("GALERIE_SANS_SON")) mpv_set_option_string(mpv, "ao", "null");
	if (mpv_initialize(mpv) < 0) {
		video_fermer();
		return false;
	}
	mpv_observe_property(mpv, 0, "time-pos", MPV_FORMAT_DOUBLE);
	mpv_observe_property(mpv, 0, "duration", MPV_FORMAT_DOUBLE);
	mpv_observe_property(mpv, 0, "pause", MPV_FORMAT_FLAG);
	mpv_observe_property(mpv, 0, "eof-reached", MPV_FORMAT_FLAG);
	mpv_observe_property(mpv, 0, "dwidth", MPV_FORMAT_INT64);
	mpv_observe_property(mpv, 0, "dheight", MPV_FORMAT_INT64);
	mpv_render_param params[] = {
		{ MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_SW },
		{ MPV_RENDER_PARAM_INVALID, NULL },
	};
#if GALERIE_VIDEO_GL
	gl = contexte_gl();
#endif
	if (!gl && mpv_render_context_create(&rc, mpv, params) < 0) {
		rc = NULL;
		video_fermer();
		return false;
	}
	if (pipe2(tube, O_NONBLOCK | O_CLOEXEC) == 0) {
		atomic_store(&tube_ecriture, tube[1]);
		zmc_watch_fd(tube[0], nouvelles, NULL);
	}
	mpv_set_wakeup_callback(mpv, reveil, NULL);
	mpv_render_context_set_update_callback(rc, reveil, NULL);
	const char *cmd[] = { "loadfile", chemin, NULL };
	if (mpv_command(mpv, cmd) < 0) {
		video_fermer();
		return false;
	}
	return true;
}

bool video_ouverte(void) {
	return mpv != NULL;
}

const struct video_etat *video_etat(void) {
	return &etat;
}

void video_lecture(bool lire) {
	if (!mpv) return;
	if (lire && etat.fin) {	/* au bout : on repart du début */
		const char *cmd[] = { "seek", "0", "absolute", NULL };
		mpv_command(mpv, cmd);
	}
	int pause = !lire;
	mpv_set_property(mpv, "pause", MPV_FORMAT_FLAG, &pause);
}

bool video_image(cairo_surface_t **s, int lpx, int hpx) {
	if (!rc || gl || lpx <= 0 || hpx <= 0) return false;	/* (la voie OpenGL a sa texture) */
	bool neuve = !*s || cairo_image_surface_get_width(*s) != lpx || cairo_image_surface_get_height(*s) != hpx;
	if (!prete && !neuve) return false;
	if (neuve) {
		if (*s) cairo_surface_destroy(*s);
		*s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, lpx, hpx);
	}
	int taille[2] = { lpx, hpx };
	size_t pas = (size_t)cairo_image_surface_get_stride(*s);
	char format[] = "bgr0";	/* l'ordre en mémoire de CAIRO_FORMAT_RGB24, petit-boutiste */
	cairo_surface_flush(*s);
	mpv_render_param params[] = {
		{ MPV_RENDER_PARAM_SW_SIZE, taille },
		{ MPV_RENDER_PARAM_SW_FORMAT, format },
		{ MPV_RENDER_PARAM_SW_STRIDE, &pas },
		{ MPV_RENDER_PARAM_SW_POINTER, cairo_image_surface_get_data(*s) },
		{ MPV_RENDER_PARAM_INVALID, NULL },
	};
	bool bon = mpv_render_context_render(rc, params) >= 0;
	cairo_surface_mark_dirty(*s);
	prete = false;
	return bon;
}

/* ---- une image pour la vignette d'une vidéo ----
 * Un lecteur à part, sur le fil des vignettes : en pause à 10 % de la durée
 * (passé le noir du début), une image rendue à `cote` pixels sur son petit
 * côté (jamais agrandie), puis le lecteur est détruit. Ni son ni sous-titres.
 * NULL si rien n'est venu en 4 s. */
cairo_surface_t *video_vignette(const char *chemin, int cote) {
	mpv_handle *m = mpv_create();
	mpv_render_context *r = NULL;
	cairo_surface_t *s = NULL;
	if (!m) return NULL;
	static const char *const options[][2] = {
		{ "vo", "libmpv" }, { "ao", "null" }, { "aid", "no" }, { "sid", "no" }, { "hwdec", "no" },
		{ "pause", "yes" }, { "start", "10%" }, { "hr-seek", "yes" }, { "keep-open", "yes" },
		{ "config", "no" }, { "terminal", "no" }, { "load-scripts", "no" }, { "ytdl", "no" },
		{ "osc", "no" }, { "input-default-bindings", "no" },
	};
	for (size_t i = 0; i < sizeof(options) / sizeof(options[0]); i++) {
		mpv_set_option_string(m, options[i][0], options[i][1]);
	}
	mpv_render_param params[] = {
		{ MPV_RENDER_PARAM_API_TYPE, (void *)MPV_RENDER_API_TYPE_SW },
		{ MPV_RENDER_PARAM_INVALID, NULL },
	};
	if (mpv_initialize(m) < 0 || mpv_render_context_create(&r, m, params) < 0) goto fin;
	const char *cmd[] = { "loadfile", chemin, NULL };
	if (mpv_command(m, cmd) < 0) goto fin;
	for (int tour = 0; tour < 80 && !s; tour++) {
		mpv_event *e = mpv_wait_event(m, 0.05);
		if (e->event_id == MPV_EVENT_END_FILE) {
			mpv_event_end_file *f = e->data;
			if (f && f->reason == MPV_END_FILE_REASON_ERROR) break;
		}
		if (!(mpv_render_context_update(r) & MPV_RENDER_UPDATE_FRAME)) continue;
		int64_t w = 0, h = 0;
		mpv_get_property(m, "dwidth", MPV_FORMAT_INT64, &w);
		mpv_get_property(m, "dheight", MPV_FORMAT_INT64, &h);
		if (w <= 0 || h <= 0) continue;
		double k = (double)cote / (w < h ? w : h);
		if (k > 1) k = 1;
		int lw = (int)(w * k + 0.5), lh = (int)(h * k + 0.5);
		s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, lw > 0 ? lw : 1, lh > 0 ? lh : 1);
		int taille[2] = { cairo_image_surface_get_width(s), cairo_image_surface_get_height(s) };
		size_t pas = (size_t)cairo_image_surface_get_stride(s);
		char format[] = "bgr0";
		cairo_surface_flush(s);
		mpv_render_param rp[] = {
			{ MPV_RENDER_PARAM_SW_SIZE, taille },
			{ MPV_RENDER_PARAM_SW_FORMAT, format },
			{ MPV_RENDER_PARAM_SW_STRIDE, &pas },
			{ MPV_RENDER_PARAM_SW_POINTER, cairo_image_surface_get_data(s) },
			{ MPV_RENDER_PARAM_INVALID, NULL },
		};
		if (mpv_render_context_render(r, rp) < 0) {
			cairo_surface_destroy(s);
			s = NULL;
			break;
		}
		cairo_surface_mark_dirty(s);
	}
fin:
	if (r) mpv_render_context_free(r);
	mpv_terminate_destroy(m);
	return s;
}
