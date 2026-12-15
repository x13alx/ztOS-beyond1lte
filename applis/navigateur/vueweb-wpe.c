// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * ztOS, applis/navigateur : la couche vueweb sur WPE WebKit 2.54 (API
 * WPEPlatform), avec une plate-forme WPE à nous, liée au programme.
 * Écrit pour ztOS (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Deuxième forme (suite de 21 h 05, retours de x13alx sur l'image b) :
 *  - les images : notre écran (ZtEcran, un WPEDisplay qui s'appuie sur l'écran
 *    sans tête de WPE pour le GPU, le périphérique DRM et les formats) donne
 *    à WebKit nos vues (ZtVue) ; WebKit leur remet chaque image rendue
 *    (render_buffer). Un tampon DMA-BUF est importé une fois dans le GPU de
 *    ZrnMetroCore (zmc_gpu_dmabuf_import) et dessiné depuis .overlay
 *    (vueweb_presenter) : aucune copie. Repli, quand le tampon n'est pas
 *    DMA-BUF ou que l'import échoue (banc sous qemu) : ses pixels copiés,
 *    collés par cairo. La première forme capturait la page entière à chaque
 *    image (WebKit la redessinait pour cela) : défilement saccadé (point 3) ;
 *  - l'image est acquittée dès son arrivée (WebKit prépare la suivante
 *    pendant que celle-ci attend l'écran) et rendue quand une plus récente
 *    l'a remplacée à l'écran ;
 *  - l'échelle de rendu est celle du panneau (zmc.scale) : texte net ;
 *  - la saisie (point 1) : un contexte de saisie à nous (ZtSaisie) dit quand
 *    un champ prend ou rend le focus, où est son curseur et ce qu'il attend ;
 *    l'appli ouvre le clavier de ztMETRO ; le texte tapé revient par le
 *    signal « committed », retour arrière et entrée en touches ;
 *  - la boucle (point 2) : GLib servie par la boucle du cœur, le contexte
 *    pris (g_main_context_acquire) avant de lui demander ses descripteurs :
 *    sans cela GLib pouvait taire un réveil, et un toucher n'était traité
 *    qu'au toucher suivant ; après chaque entrée, quelques tours rapprochés ;
 *  - polices (point 4) : Noto, taille par défaut 16, minimale 9 ;
 *  - une page qui ne répond pas en NAV_DELAI_S secondes est arrêtée, et
 *    l'appli montre sa propre page d'erreur (point 5).
 * Idées de l'amont (Zerone-Laboratories/ztOS 39d6a59, browser/webview.c :
 * plate-forme liée, import une fois par tampon, acquittement à l'arrivée,
 * contexte de saisie, pompe GLib), lues en entier et réécrites.
 */
#include <errno.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <glib.h>
#include <wpe/webkit.h>
#include <wpe/wpe-platform.h>
#include <wpe/headless/wpe-headless.h>

#include "vueweb.h"
#include "zc-util.h"
#include "zrnmetrocore.h"

#define DOIGTS		10
#define TOURS_APRES	25	/* tours de boucle rapprochés après une entrée (4 ms chacun au plus) */

/* agents : celui d'un téléphone, et celui d'un ordinateur (version ordinateur) */
#define AGENT_MOBILE	"Mozilla/5.0 (Linux; Android 14; ztOS) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile Safari/605.1.15"
#define AGENT_BUREAU	"Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

struct vueweb {
	WebKitWebView *wv;
	WPEView *vue;			/* la nôtre (ZtVue) */
	WebKitSettings *reglages;	/* à elle : la version ordinateur est par vue */
	GObject *saisie;		/* son contexte de saisie (ZtSaisie) */
	bool privee, visible, ordinateur;
	const struct vueweb_rappels *r;
	void *donnee;
	double x, y, l, h;
	int echelle;
	/* les images de WebKit */
	WPEBuffer *attente;		/* rendue, pas encore à l'écran */
	WPEBuffer *montree;		/* à l'écran (par le GPU) */
	void *gpu;			/* l'image GPU de la plus récente */
	bool par_gpu;			/* la dernière image est passée par le GPU */
	cairo_surface_t *copie;		/* repli : pixels copiés ; et vignettes */
	bool capture;			/* une capture pour la vignette en cours */
	GCancellable *annule;
	/* l'état de la page */
	enum vueweb_erreur erreur;
	guint minuterie;		/* le délai de NAV_DELAI_S secondes */
	bool champ;			/* un champ a le focus */
	double champ_bas;
	int champ_genre;
	struct { int id; double x, y; bool pris; } doigts[DOIGTS];
	int trouves;
	struct vueweb *suivante;	/* toutes les vues, pour les réglages communs */
};

static WPEDisplay *ecran;
static WPEScreen *ecran_unique;
static WebKitNetworkSession *session, *session_privee;
static int vues_privees;
static struct vueweb *vues;
static struct nav_reglages reglages = { .javascript = true, .mobile = true, .texte = 100, .pisteurs = true };
int vueweb_images_gpu, vueweb_images_copiees;	/* lus par les essais */

/* mesures sur le téléphone (ZT_NAV_MESURES=1, marche du shell 1) : images
 * par seconde et voie prise, toutes les 2 s ; délai d'un toucher au clavier */
static int mesures = -1;
static gint64 dernier_toucher;

static bool mesurer(void)
{
	if (mesures < 0) {
		const char *e = getenv("ZT_NAV_MESURES");
		mesures = e && *e == '1';
	}
	return mesures;
}

static void mesure_image(void)
{
	static gint64 debut, precedente;
	static int g0, c0;
	if (!mesurer())
		return;
	gint64 t = g_get_monotonic_time();
	bool repos = t - precedente > 500000;	/* une pause : la mesure repart (seul le mouvement compte) */
	precedente = t;
	if (!debut || repos) {
		debut = t;
		g0 = vueweb_images_gpu;
		c0 = vueweb_images_copiees;
		return;
	}
	if (t - debut >= 2000000) {
		double s = (t - debut) / 1e6;
		int g = vueweb_images_gpu - g0, c = vueweb_images_copiees - c0;
		fprintf(stderr, "ztnavigateur : mesure : %.1f images/s (GPU %d, copiées %d, en %.1f s)\n", (g + c) / s, g, c, s);
		debut = t;
		g0 = vueweb_images_gpu;
		c0 = vueweb_images_copiees;
	}
}

/* ---------------- la boucle GLib dans celle du cœur ---------------- */

#define FDS_MAX	64
static int surveilles[FDS_MAX], n_surveilles;
static int tours_rapproches;
static void pomper(void);

static void pret(int fd, void *donnee)
{
	(void)fd;
	(void)donnee;
	pomper();
}

static void tic(void)
{
	pomper();
}

/* GLib fait ce qui est prêt, puis dit ce qu'elle attend : ses descripteurs
 * (lecture : le cœur ne surveille que cela) et son prochain délai. Le
 * contexte est pris pendant qu'on l'interroge (g_main_context_acquire) :
 * prepare et query sur un contexte non pris ne disent pas tout. */
static void pomper(void)
{
	GMainContext *ctx = g_main_context_default();
	for (int i = 0; i < 64 && g_main_context_iteration(ctx, FALSE); i++)
		;
	if (!g_main_context_acquire(ctx))
		return;	/* (un autre fil le tient : il reviendra) */
	gint prio = 0, delai = -1;
	GPollFD fds[FDS_MAX];
	g_main_context_prepare(ctx, &prio);
	int n = g_main_context_query(ctx, prio, &delai, fds, FDS_MAX);
	if (n > FDS_MAX)
		n = FDS_MAX;
	g_main_context_check(ctx, prio, fds, n);
	g_main_context_release(ctx);
	for (int i = 0; i < n_surveilles; i++) {
		bool garde = false;
		for (int j = 0; j < n && !garde; j++)
			garde = fds[j].fd == surveilles[i];
		if (!garde)
			zmc_watch_fd(surveilles[i], NULL, NULL);
	}
	int avant = n_surveilles;
	int anciens[FDS_MAX];
	memcpy(anciens, surveilles, sizeof(anciens));
	n_surveilles = 0;
	for (int j = 0; j < n; j++) {
		if (fds[j].fd < 0)
			continue;
		bool deja = false;
		for (int i = 0; i < n_surveilles && !deja; i++)
			deja = surveilles[i] == fds[j].fd;
		if (deja)
			continue;
		bool connu = false;
		for (int i = 0; i < avant && !connu; i++)
			connu = anciens[i] == fds[j].fd;
		if (!connu)
			zmc_watch_fd(fds[j].fd, pret, NULL);
		surveilles[n_surveilles++] = fds[j].fd;
	}
	/* après une entrée (toucher, touche), quelques tours rapprochés : le
	 * travail qu'elle a lancé passe tout de suite, sans attendre un réveil */
	if (tours_rapproches > 0) {
		tours_rapproches--;
		if (delai < 0 || delai > 4)
			delai = 4;
	}
	zmc_every(delai < 0 ? 0 : delai == 0 ? 1 : delai, delai < 0 ? NULL : tic);
}

static void entree(void)
{
	tours_rapproches = TOURS_APRES;
	pomper();
}

void vueweb_attendre(int ms)
{
	gint64 fin = g_get_monotonic_time() + (gint64)ms * 1000;
	while (g_get_monotonic_time() < fin) {
		while (g_main_context_iteration(NULL, FALSE))
			;
		g_usleep(5000);
	}
}

/* ---------------- notre plate-forme WPE ---------------- */

typedef struct { WPEDisplay parent; WPEDisplay *dedans; bool relie; } ZtEcran;
typedef struct { WPEDisplayClass parent; } ZtEcranClass;
typedef struct { WPEView parent; struct vueweb *v; } ZtVue;
typedef struct { WPEViewClass parent; } ZtVueClass;
typedef struct { WPEToplevel parent; } ZtFenetre;
typedef struct { WPEToplevelClass parent; } ZtFenetreClass;
typedef struct { WPEScreen parent; } ZtMoniteur;
typedef struct { WPEScreenClass parent; } ZtMoniteurClass;

G_DEFINE_TYPE(ZtMoniteur, zt_moniteur, WPE_TYPE_SCREEN)
G_DEFINE_TYPE(ZtFenetre, zt_fenetre, WPE_TYPE_TOPLEVEL)
G_DEFINE_TYPE(ZtVue, zt_vue, WPE_TYPE_VIEW)
G_DEFINE_TYPE(ZtEcran, zt_ecran, WPE_TYPE_DISPLAY)

static void zt_moniteur_class_init(ZtMoniteurClass *k) { (void)k; }
static void zt_moniteur_init(ZtMoniteur *m) { (void)m; }

static WPEScreen *fenetre_moniteur(WPEToplevel *t) { (void)t; return ecran_unique; }
static gboolean fenetre_taille(WPEToplevel *t, int l, int h)
{
	wpe_toplevel_resized(t, l, h);
	return TRUE;
}
static void zt_fenetre_class_init(ZtFenetreClass *k)
{
	WPEToplevelClass *c = WPE_TOPLEVEL_CLASS(k);
	c->get_screen = fenetre_moniteur;
	c->resize = fenetre_taille;
}
static void zt_fenetre_init(ZtFenetre *f) { (void)f; }

/* une image importée vit autant que le tampon de WebKit */
struct importee {
	void *image;
	struct vueweb *v;
};

static void importee_libre(gpointer p)
{
	struct importee *im = p;
	if (im->v && im->v->gpu == im->image)
		im->v->gpu = NULL;
	zmc_gpu_dmabuf_free(im->image);
	free(im);
}

/* l'image est prête sur le GPU : sa barrière de rendu, 50 ms au plus */
static void attendre_rendu(WPEBuffer *b)
{
	int fd = wpe_buffer_take_rendering_fence(b);
	if (fd >= 0) {
		struct pollfd p = { .fd = fd, .events = POLLIN };
		poll(&p, 1, 50);
		close(fd);
	}
}

static void *importer(struct vueweb *v, WPEBuffer *b)
{
	struct importee *im = wpe_buffer_get_user_data(b);
	if (im)
		return im->image;
	WPEBufferDMABuf *d = WPE_BUFFER_DMA_BUF(b);
	int n = (int)wpe_buffer_dma_buf_get_n_planes(d), fds[4];
	uint32_t decalages[4], pas[4];
	if (n < 1 || n > 4)
		return NULL;
	for (int i = 0; i < n; i++) {
		fds[i] = wpe_buffer_dma_buf_get_fd(d, i);
		decalages[i] = wpe_buffer_dma_buf_get_offset(d, i);
		pas[i] = wpe_buffer_dma_buf_get_stride(d, i);
	}
	void *image = zmc_gpu_dmabuf_import(wpe_buffer_get_width(b), wpe_buffer_get_height(b),
					    wpe_buffer_dma_buf_get_format(d), wpe_buffer_dma_buf_get_modifier(d),
					    n, fds, decalages, pas);
	if (!image || !(im = calloc(1, sizeof(*im)))) {
		if (image)
			zmc_gpu_dmabuf_free(image);
		return NULL;
	}
	im->image = image;
	im->v = v;
	wpe_buffer_set_user_data(b, im, importee_libre);
	return image;
}

/* le repli : les pixels du tampon, copiés */
static bool copier(struct vueweb *v, WPEBuffer *b)
{
	GError *e = NULL;
	GBytes *px = wpe_buffer_import_to_pixels(b, &e);	/* empruntés : le tampon les garde */
	if (!px) {
		g_clear_error(&e);
		return false;
	}
	int l = wpe_buffer_get_width(b), h = wpe_buffer_get_height(b);
	gsize n = 0;
	const unsigned char *src = g_bytes_get_data(px, &n);
	if (l <= 0 || h <= 0 || n < (gsize)l * (gsize)h * 4)
		return false;
	if (!v->copie || cairo_image_surface_get_width(v->copie) != l || cairo_image_surface_get_height(v->copie) != h) {
		if (v->copie)
			cairo_surface_destroy(v->copie);
		v->copie = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, l, h);
	}
	cairo_surface_flush(v->copie);
	unsigned char *dst = cairo_image_surface_get_data(v->copie);
	int dpas = cairo_image_surface_get_stride(v->copie);
	for (int y = 0; y < h; y++)
		memcpy(dst + (size_t)y * dpas, src + (size_t)y * l * 4, (size_t)l * 4);
	cairo_surface_mark_dirty(v->copie);
	return true;
}

static void rendre(WPEView *vue, WPEBuffer *b)
{
	if (b)
		wpe_view_buffer_released(vue, b);
}

static gboolean vue_image(WPEView *vue, WPEBuffer *b, const WPERectangle *abimes, guint n_abimes, GError **erreur)
{
	(void)abimes;
	(void)n_abimes;
	(void)erreur;
	struct vueweb *v = ((ZtVue *)vue)->v;
	if (!v || !v->visible) {
		/* personne à qui la montrer : rendue tout de suite */
		wpe_view_buffer_rendered(vue, b);
		wpe_view_buffer_released(vue, b);
		return TRUE;
	}
	void *image = WPE_IS_BUFFER_DMA_BUF(b) ? importer(v, b) : NULL;
	if (image) {
		attendre_rendu(b);
		/* une image arrivée et dépassée avant d'être montrée : rendue */
		if (v->attente && v->attente != b && v->attente != v->montree)
			rendre(vue, v->attente);
		v->attente = b;
		v->gpu = image;
		bool bascule = !v->par_gpu;
		v->par_gpu = true;
		vueweb_images_gpu++;
		mesure_image();
		/* acquittée à l'arrivée : WebKit prépare la suivante pendant que
		 * celle-ci attend l'écran */
		wpe_view_buffer_rendered(vue, b);
		if (bascule && v->r && v->r->image)
			v->r->image(v, v->donnee);	/* (la page passe du dessin cairo au GPU) */
		zmc_present();
		return TRUE;
	}
	bool copiee = copier(v, b);
	wpe_view_buffer_rendered(vue, b);
	wpe_view_buffer_released(vue, b);
	if (copiee) {
		/* une image GPU encore à l'écran n'a plus lieu d'être */
		if (v->attente && v->attente != v->montree)
			rendre(vue, v->attente);
		rendre(vue, v->montree);
		v->attente = v->montree = NULL;
		v->gpu = NULL;
		v->par_gpu = false;
		vueweb_images_copiees++;
		mesure_image();
		if (v->r && v->r->image)
			v->r->image(v, v->donnee);
	}
	return TRUE;
}

/* WebKit a changé son jeu de tampons (une nouvelle taille) : oublier ceux
 * qui sont partis (il ne les reprendra plus) */
static void vue_tampons(WPEView *vue, WPEBuffer **tampons, guint n)
{
	struct vueweb *v = ((ZtVue *)vue)->v;
	if (!v)
		return;
	bool a = false, m = false;
	for (guint i = 0; i < n; i++) {
		a |= tampons[i] == v->attente;
		m |= tampons[i] == v->montree;
	}
	if (!a)
		v->attente = NULL;
	if (!m)
		v->montree = NULL;
}

static void zt_vue_class_init(ZtVueClass *k)
{
	WPEViewClass *c = WPE_VIEW_CLASS(k);
	c->render_buffer = vue_image;
	c->buffers_changed = vue_tampons;
}
static void zt_vue_init(ZtVue *v) { v->v = NULL; }

static gboolean ecran_relier(WPEDisplay *d, GError **e)
{
	ZtEcran *z = (ZtEcran *)d;
	if (!z->relie)
		z->relie = wpe_display_connect(z->dedans, e);
	return z->relie;
}
static WPEToplevel *ecran_fenetre(WPEDisplay *d, guint max)
{
	return g_object_new(zt_fenetre_get_type(), "display", d, "max-views", max, NULL);
}
static WPEView *ecran_vue(WPEDisplay *d)
{
	WPEView *vue = g_object_new(zt_vue_get_type(), "display", d, NULL);
	if (!wpe_view_get_toplevel(vue)) {
		WPEToplevel *f = ecran_fenetre(d, 1);
		wpe_view_set_toplevel(vue, f);
		g_object_unref(f);
	}
	return vue;
}
static gpointer ecran_egl(WPEDisplay *d, GError **e) { return wpe_display_get_egl_display(((ZtEcran *)d)->dedans, e); }
static WPEKeymap *ecran_clavier(WPEDisplay *d) { return wpe_display_get_keymap(((ZtEcran *)d)->dedans); }
static WPEBufferFormats *ecran_formats(WPEDisplay *d) { return wpe_display_get_preferred_buffer_formats(((ZtEcran *)d)->dedans); }
static WPEDRMDevice *ecran_drm(WPEDisplay *d) { return wpe_display_get_drm_device(((ZtEcran *)d)->dedans); }
static guint ecran_n(WPEDisplay *d) { (void)d; return 1; }
static WPEScreen *ecran_moniteur(WPEDisplay *d, guint i) { (void)d; return i == 0 ? ecran_unique : NULL; }

static void ecran_fin(GObject *o)
{
	g_clear_object(&((ZtEcran *)o)->dedans);
	G_OBJECT_CLASS(zt_ecran_parent_class)->finalize(o);
}
static void zt_ecran_class_init(ZtEcranClass *k)
{
	WPEDisplayClass *c = WPE_DISPLAY_CLASS(k);
	G_OBJECT_CLASS(k)->finalize = ecran_fin;
	c->connect = ecran_relier;
	c->create_view = ecran_vue;
	c->create_toplevel = ecran_fenetre;
	c->get_egl_display = ecran_egl;
	c->get_keymap = ecran_clavier;
	c->get_preferred_buffer_formats = ecran_formats;
	c->get_drm_device = ecran_drm;
	c->get_n_screens = ecran_n;
	c->get_screen = ecran_moniteur;
}
static void zt_ecran_init(ZtEcran *z) { z->dedans = wpe_display_headless_new(); }

/* ---------------- le contexte de saisie ---------------- */

typedef struct { WebKitInputMethodContext parent; struct vueweb *v; } ZtSaisie;
typedef struct { WebKitInputMethodContextClass parent; } ZtSaisieClass;
G_DEFINE_TYPE(ZtSaisie, zt_saisie, WEBKIT_TYPE_INPUT_METHOD_CONTEXT)

static int genre_de(WebKitInputMethodContext *c)
{
	switch (webkit_input_method_context_get_input_purpose(c)) {
	case WEBKIT_INPUT_PURPOSE_DIGITS:
	case WEBKIT_INPUT_PURPOSE_NUMBER:
		return VW_SAISIE_CHIFFRES;
	case WEBKIT_INPUT_PURPOSE_PHONE:
		return VW_SAISIE_TELEPHONE;
	default:
		return VW_SAISIE_TEXTE;
	}
}

static void saisie_dire(ZtSaisie *s)
{
	struct vueweb *v = s->v;
	if (v && v->r && v->r->saisie)
		v->r->saisie(v, v->champ, v->champ_bas, v->champ_genre, v->donnee);
}

static void saisie_entre(WebKitInputMethodContext *c)
{
	ZtSaisie *s = (ZtSaisie *)c;
	if (!s->v)
		return;
	s->v->champ = true;
	s->v->champ_genre = genre_de(c);
	if (mesurer() && dernier_toucher)
		fprintf(stderr, "ztnavigateur : mesure : champ pris %lld ms après le toucher (genre %d)\n",
			(long long)(g_get_monotonic_time() - dernier_toucher) / 1000, s->v->champ_genre);
	saisie_dire(s);
}

static void saisie_sort(WebKitInputMethodContext *c)
{
	ZtSaisie *s = (ZtSaisie *)c;
	if (!s->v)
		return;
	s->v->champ = false;
	saisie_dire(s);
}

static void saisie_curseur(WebKitInputMethodContext *c, int x, int y, int l, int h)
{
	ZtSaisie *s = (ZtSaisie *)c;
	(void)x;
	(void)l;
	if (!s->v)
		return;
	double bas = y + h;
	bool change = bas != s->v->champ_bas;
	s->v->champ_bas = bas;
	if (s->v->champ && change)
		saisie_dire(s);	/* le champ a bougé, ou le curseur a changé de ligne */
}

/* WebKit pose le genre du champ (input-purpose) après le focus : suivi ici */
static void saisie_genre(GObject *o, GParamSpec *p, gpointer d)
{
	ZtSaisie *s = (ZtSaisie *)o;
	(void)p;
	(void)d;
	if (!s->v)
		return;
	int g = genre_de(WEBKIT_INPUT_METHOD_CONTEXT(o));
	if (g == s->v->champ_genre)
		return;
	s->v->champ_genre = g;
	if (s->v->champ)
		saisie_dire(s);
}

static void saisie_preedition(WebKitInputMethodContext *c, gchar **t, GList **soulignes, guint *curseur)
{
	(void)c;
	if (t)
		*t = g_strdup("");
	if (soulignes)
		*soulignes = NULL;
	if (curseur)
		*curseur = 0;
}
static gboolean saisie_filtre(WebKitInputMethodContext *c, gpointer ev) { (void)c; (void)ev; return FALSE; }
static void saisie_rien(WebKitInputMethodContext *c) { (void)c; }
static void saisie_preedition_oui(WebKitInputMethodContext *c, gboolean oui) { (void)c; (void)oui; }

static void zt_saisie_class_init(ZtSaisieClass *k)
{
	WebKitInputMethodContextClass *c = WEBKIT_INPUT_METHOD_CONTEXT_CLASS(k);
	c->notify_focus_in = saisie_entre;
	c->notify_focus_out = saisie_sort;
	c->notify_cursor_area = saisie_curseur;
	c->get_preedit = saisie_preedition;
	c->filter_key_event = saisie_filtre;
	c->reset = saisie_rien;
	c->set_enable_preedit = saisie_preedition_oui;
}
static void zt_saisie_init(ZtSaisie *s) { s->v = NULL; }

/* ---------------- les téléchargements ---------------- */

#define TELECH_MAX	16
static struct telech {
	WebKitDownload *d;
	int id;
	bool prive, echoue, annule;
	char adresse[NAV_ADRESSE_MAX];
	char chemin[1024];
} telechs[TELECH_MAX];
static int prochain_telech = 1;
static void (*suivi_telech)(const struct vueweb_telech *t);

void vueweb_suivre_telechargements(void (*suivi)(const struct vueweb_telech *t))
{
	suivi_telech = suivi;
}

static struct telech *telech_de(WebKitDownload *d)
{
	for (int i = 0; i < TELECH_MAX; i++)
		if (telechs[i].d == d)
			return &telechs[i];
	return NULL;
}

static void telech_dire(struct telech *t, int etat)
{
	if (!suivi_telech)
		return;
	WebKitURIResponse *r = webkit_download_get_response(t->d);
	struct vueweb_telech e = {
		.id = t->id, .prive = t->prive, .adresse = t->adresse, .chemin = t->chemin,
		.recu = webkit_download_get_received_data_length(t->d),
		.total = r ? webkit_uri_response_get_content_length(r) : 0, .etat = etat,
	};
	suivi_telech(&e);
}

/* le dossier de l'utilisateur (« Personnel › Téléchargements »), créé au besoin */
static void dossier_telech(char *s, size_t n)
{
	const char *d = g_get_user_special_dir(G_USER_DIRECTORY_DOWNLOAD);
	if (d && strcmp(d, g_get_home_dir()))
		snprintf(s, n, "%s", d);
	else
		snprintf(s, n, "%s/Downloads", g_get_home_dir());
	g_mkdir_with_parents(s, 0700);
}

static gboolean telech_destination(WebKitDownload *d, char *propose, gpointer x)
{
	struct telech *t = telech_de(d);
	char dossier[900];
	(void)x;
	if (!t)
		return FALSE;
	dossier_telech(dossier, sizeof(dossier));
	/* un chemin local, pas une adresse file:// (amont, BROWSER-FIX.md) ;
	 * jamais d'écrasement : WebKit le refuse aussi (allow-overwrite faux) */
	if (!nav_chemin_telechargement(dossier, propose, t->chemin, sizeof(t->chemin))) {
		webkit_download_cancel(d);
		return TRUE;
	}
	webkit_download_set_allow_overwrite(d, FALSE);
	webkit_download_set_destination(d, t->chemin);
	telech_dire(t, VW_TELECH_EN_COURS);
	return TRUE;
}

static void telech_avance(WebKitDownload *d, guint64 n, gpointer x)
{
	struct telech *t = telech_de(d);
	static gint64 dernier;
	(void)n;
	(void)x;
	gint64 m = g_get_monotonic_time();
	if (t && m - dernier > 500000) {	/* deux fois par seconde au plus */
		dernier = m;
		telech_dire(t, VW_TELECH_EN_COURS);
	}
}

static void telech_echec(WebKitDownload *d, GError *e, gpointer x)
{
	struct telech *t = telech_de(d);
	(void)x;
	if (!t)
		return;
	t->echoue = true;
	t->annule = g_error_matches(e, WEBKIT_DOWNLOAD_ERROR, WEBKIT_DOWNLOAD_ERROR_CANCELLED_BY_USER);
}

static void telech_fini(WebKitDownload *d, gpointer x)
{
	struct telech *t = telech_de(d);
	(void)x;
	if (!t)
		return;
	telech_dire(t, t->annule ? VW_TELECH_ANNULE : t->echoue ? VW_TELECH_ECHEC : VW_TELECH_FINI);
	g_object_unref(t->d);
	memset(t, 0, sizeof(*t));
}

static void telech_debut(WebKitNetworkSession *s, WebKitDownload *d, gpointer x)
{
	(void)x;
	struct telech *t = telech_de(NULL);
	if (!t) {
		webkit_download_cancel(d);	/* trop à la fois */
		return;
	}
	memset(t, 0, sizeof(*t));
	t->d = g_object_ref(d);
	t->id = prochain_telech++;
	t->prive = webkit_network_session_is_ephemeral(s);
	WebKitURIRequest *r = webkit_download_get_request(d);
	nav_nettoyer(t->adresse, sizeof(t->adresse), r ? webkit_uri_request_get_uri(r) : "");
	g_signal_connect(d, "decide-destination", G_CALLBACK(telech_destination), NULL);
	g_signal_connect(d, "received-data", G_CALLBACK(telech_avance), NULL);
	g_signal_connect(d, "failed", G_CALLBACK(telech_echec), NULL);
	g_signal_connect(d, "finished", G_CALLBACK(telech_fini), NULL);
}

void vueweb_annuler_telechargement(int id)
{
	for (int i = 0; i < TELECH_MAX; i++)
		if (telechs[i].d && telechs[i].id == id)
			webkit_download_cancel(telechs[i].d);
	pomper();
}

/* ---------------- le moteur, une fois ---------------- */

static bool demarrer(void)
{
	if (ecran)
		return true;
	if (!ecran_unique) {
		GObjectClass *k = g_type_class_ref(zt_moniteur_get_type());
		ecran_unique = g_object_class_find_property(k, "id") ? g_object_new(zt_moniteur_get_type(), "id", 1, NULL)
								     : g_object_new(zt_moniteur_get_type(), NULL);
		g_type_class_unref(k);
		wpe_screen_set_refresh_rate(ecran_unique, 60000);	/* (en millihertz) */
	}
	GError *e = NULL;
	ZtEcran *z = g_object_new(zt_ecran_get_type(), NULL);
	if (!z->dedans || !wpe_display_connect(WPE_DISPLAY(z), &e)) {
		fprintf(stderr, "ztnavigateur : écran WPE refusé : %s\n", e ? e->message : "?");
		g_clear_error(&e);
		g_object_unref(z);
		return false;
	}
	ecran = WPE_DISPLAY(z);
	wpe_display_set_primary(ecran);	/* WebKit cherche l'écran (et son moniteur) sur l'écran principal */
	char donnees[1024], cache[1024];
	if (!zc_chemin_donnees(donnees, sizeof(donnees), NAV_APPLI, "webkit") ||
	    !zc_chemin_cache(cache, sizeof(cache), NAV_APPLI, "webkit")) {
		/* sans dossier à nous, rien ne s'écrit ailleurs : session sans disque */
		session = webkit_network_session_new_ephemeral();
	} else {
		mkdir(donnees, 0700);
		mkdir(cache, 0700);
		session = webkit_network_session_new(donnees, cache);
	}
	webkit_network_session_set_itp_enabled(session, reglages.pisteurs);
	webkit_network_session_set_tls_errors_policy(session, WEBKIT_TLS_ERRORS_POLICY_FAIL);
	g_signal_connect(session, "download-started", G_CALLBACK(telech_debut), NULL);	/* une fois par session */
	return true;
}

static WebKitNetworkSession *session_de(bool privee)
{
	if (!privee)
		return session;
	if (!session_privee) {
		session_privee = webkit_network_session_new_ephemeral();
		webkit_network_session_set_itp_enabled(session_privee, true);
		webkit_network_session_set_tls_errors_policy(session_privee, WEBKIT_TLS_ERRORS_POLICY_FAIL);
		g_signal_connect(session_privee, "download-started", G_CALLBACK(telech_debut), NULL);
	}
	return session_privee;
}

static void regler(struct vueweb *v)
{
	WebKitSettings *s = v->reglages;
	webkit_settings_set_enable_javascript(s, reglages.javascript);
	webkit_settings_set_user_agent(s, v->ordinateur ? AGENT_BUREAU : reglages.mobile ? AGENT_MOBILE : AGENT_BUREAU);
	webkit_settings_set_enable_page_cache(s, false);	/* mémoire du GPU : étude, 2.11 */
	webkit_settings_set_javascript_can_open_windows_automatically(s, false);
	webkit_settings_set_enable_developer_extras(s, false);
	/* les polices de l'image (Noto), à la taille d'un navigateur de
	 * téléphone ; une taille minimale pour les pages qui écrivent trop petit
	 * (suite de 21 h 05, point 4) */
	webkit_settings_set_default_font_family(s, "Noto Sans");
	webkit_settings_set_sans_serif_font_family(s, "Noto Sans");
	webkit_settings_set_serif_font_family(s, "Noto Serif");
	webkit_settings_set_monospace_font_family(s, "Noto Sans Mono");
	webkit_settings_set_default_font_size(s, 16);
	webkit_settings_set_default_monospace_font_size(s, 13);
	webkit_settings_set_minimum_font_size(s, 9);
	webkit_web_view_set_zoom_level(v->wv, (reglages.texte > 0 ? reglages.texte : 100) / 100.0);
}

/* ---------------- les signaux de WebKit ---------------- */

static void prevenir(struct vueweb *v)
{
	if (v->r && v->r->change)
		v->r->change(v, v->donnee);
}

static void finir(struct vueweb *v, bool reussi)
{
	if (v->r && v->r->fini)
		v->r->fini(v, reussi, v->donnee);
}

static void minuterie_arreter(struct vueweb *v)
{
	if (v->minuterie)
		g_source_remove(v->minuterie);
	v->minuterie = 0;
}

/* rien reçu en NAV_DELAI_S secondes (la 4G muette, un serveur qui ne
 * répond pas) : la page est arrêtée, l'appli montre sa page d'erreur au lieu
 * d'une barre qui tourne sans fin (suite de 21 h 05, point 5) */
static gboolean delai_passe(gpointer d)
{
	struct vueweb *v = d;
	v->minuterie = 0;
	v->erreur = VW_ERREUR_DELAI;
	webkit_web_view_stop_loading(v->wv);
	prevenir(v);
	finir(v, false);
	return G_SOURCE_REMOVE;
}

static int delai_s(void)
{
	const char *e = getenv("ZT_NAV_DELAI_S");	/* (essais : un délai plus court) */
	int s = e ? atoi(e) : 0;
	return s > 0 && s <= 600 ? s : NAV_DELAI_S;
}

/* le délai compte depuis le geste (adresse, recharger), pas depuis le début
 * du chargement que WebKit annonce plus tard ; une navigation venue de la
 * page (lien) le démarre à LOAD_STARTED */
static void minuterie_partir(struct vueweb *v)
{
	minuterie_arreter(v);
	v->minuterie = g_timeout_add((guint)delai_s() * 1000, delai_passe, v);
}

static void sur_notif(GObject *o, GParamSpec *p, gpointer d)
{
	(void)o;
	(void)p;
	prevenir(d);
}

static void sur_chargement(WebKitWebView *wv, WebKitLoadEvent ev, gpointer d)
{
	struct vueweb *v = d;
	(void)wv;
	if (ev == WEBKIT_LOAD_STARTED) {
		v->erreur = VW_ERREUR_AUCUNE;
		if (!v->minuterie)
			minuterie_partir(v);
	} else if (ev == WEBKIT_LOAD_COMMITTED || ev == WEBKIT_LOAD_FINISHED) {
		minuterie_arreter(v);	/* la page répond : la suite se charge à son pas */
	}
	prevenir(v);
	if (ev == WEBKIT_LOAD_FINISHED && v->erreur == VW_ERREUR_AUCUNE)
		finir(v, true);
}

static gboolean sur_echec(WebKitWebView *wv, WebKitLoadEvent ev, char *uri, GError *e, gpointer d)
{
	struct vueweb *v = d;
	(void)wv;
	(void)ev;
	(void)uri;
	/* une navigation devenue téléchargement, ou arrêtée (par la personne, ou
	 * par le délai, qui a déjà tout dit) : rien à montrer de plus */
	if (g_error_matches(e, WEBKIT_POLICY_ERROR, WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE) ||
	    g_error_matches(e, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED)) {
		minuterie_arreter(v);	/* (un téléchargement n'a pas de « commit » : pas d'erreur de délai) */
		return TRUE;
	}
	minuterie_arreter(v);
	if (v->erreur == VW_ERREUR_AUCUNE)
		v->erreur = VW_ERREUR_RESEAU;
	prevenir(v);
	finir(v, false);
	return TRUE;	/* notre page d'erreur, pas celle de WebKit */
}

static gboolean sur_certificat(WebKitWebView *wv, char *uri, GTlsCertificate *c, GTlsCertificateFlags f, gpointer d)
{
	struct vueweb *v = d;
	(void)wv;
	(void)uri;
	(void)c;
	(void)f;
	v->erreur = VW_ERREUR_CERTIFICAT;	/* la page n'est pas montrée ; aucune exception n'est posée */
	minuterie_arreter(v);
	prevenir(v);
	return FALSE;	/* (load-failed suit : la fin y est dite) */
}

/* toute demande d'autorisation est refusée (étude, 3.3 : refus par défaut ;
 * la question par site viendra avec sa page) */
static gboolean sur_autorisation(WebKitWebView *wv, WebKitPermissionRequest *req, gpointer d)
{
	(void)wv;
	(void)d;
	webkit_permission_request_deny(req);
	return TRUE;
}

static gboolean sur_politique(WebKitWebView *wv, WebKitPolicyDecision *dec, WebKitPolicyDecisionType type, gpointer d)
{
	struct vueweb *v = d;
	if (type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
		/* ce que le moteur ne sait pas montrer est téléchargé (amont,
		 * BROWSER-FIX.md : sans decide-policy, rien n'aboutissait) */
		WebKitResponsePolicyDecision *rd = WEBKIT_RESPONSE_POLICY_DECISION(dec);
		if (webkit_response_policy_decision_is_main_frame_main_resource(rd) &&
		    !webkit_response_policy_decision_is_mime_type_supported(rd)) {
			webkit_policy_decision_download(dec);
			return TRUE;
		}
		return FALSE;
	}
	if (type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION) {
		/* tel:, sms: : à Téléphone ou à Messages, et seulement sur un geste
		 * de la personne ; une page qui s'y envoie seule est arrêtée là */
		WebKitNavigationAction *a = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(dec));
		const char *uri = webkit_uri_request_get_uri(webkit_navigation_action_get_request(a));
		char num[48];
		if (!uri || nav_lien_externe(uri, num, sizeof(num)) == NAV_LIEN_AUCUN)
			return FALSE;
		bool geste = webkit_navigation_action_is_user_gesture(a);
		webkit_policy_decision_ignore(dec);
		if (geste && v->r && v->r->externe)
			v->r->externe(v, uri, v->donnee);
		return TRUE;
	}
	if (type != WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION)
		return FALSE;
	/* une page qui demande une fenêtre : ouverte dans la même vue si c'est
	 * un geste de la personne, rien sinon (amont, webview.c l.1314-1324) */
	WebKitNavigationAction *a = webkit_navigation_policy_decision_get_navigation_action(WEBKIT_NAVIGATION_POLICY_DECISION(dec));
	if (webkit_navigation_action_is_user_gesture(a)) {
		WebKitURIRequest *rq = webkit_navigation_action_get_request(a);
		webkit_web_view_load_uri(wv, webkit_uri_request_get_uri(rq));
	}
	webkit_policy_decision_ignore(dec);
	return TRUE;
}

static void sur_processus_mort(WebKitWebView *wv, WebKitWebProcessTerminationReason r, gpointer d)
{
	struct vueweb *v = d;
	(void)wv;
	fprintf(stderr, "ztnavigateur : processus web arrêté (%d)\n", (int)r);
	minuterie_arreter(v);
	v->erreur = VW_ERREUR_PROCESSUS;
	prevenir(v);
	finir(v, false);
}

/* ---------------- vignettes : une capture, seulement à la demande ---------------- */

static void capture_finie(GObject *o, GAsyncResult *res, gpointer d)
{
	GError *e = NULL;
	WebKitImage *im = webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(o), res, &e);
	if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
		/* la vue est détruite : `d` ne vaut plus rien, n'y rien lire */
		g_clear_error(&e);
		if (im)
			g_object_unref(im);
		return;
	}
	struct vueweb *v = d;
	v->capture = false;
	g_clear_error(&e);
	if (!im)
		return;
	int l = webkit_image_get_width(im), h = webkit_image_get_height(im), pas = (int)webkit_image_get_stride(im);
	GBytes *octets = webkit_image_as_bytes(im);	/* empruntés : pas de g_bytes_unref (amont, SWARM.md) */
	gsize n = 0;
	const guint8 *p = octets ? g_bytes_get_data(octets, &n) : NULL;
	if (p && l > 0 && h > 0 && pas >= l * 4 && n >= (gsize)pas * (gsize)h) {
		if (v->copie)
			cairo_surface_destroy(v->copie);
		v->copie = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, l, h);
		unsigned char *dst = cairo_image_surface_get_data(v->copie);
		int dpas = cairo_image_surface_get_stride(v->copie);
		for (int y = 0; y < h; y++)
			memcpy(dst + (size_t)y * dpas, p + (size_t)y * pas, (size_t)l * 4);
		cairo_surface_mark_dirty(v->copie);
		if (v->r && v->r->image)
			v->r->image(v, v->donnee);	/* (la page des onglets se redessine) */
	}
	g_object_unref(im);
}

/* ---------------- l'interface vueweb.h ---------------- */

struct vueweb *vueweb_creer(bool privee, const struct vueweb_rappels *r, void *donnee)
{
	if (!demarrer())
		return NULL;
	struct vueweb *v = calloc(1, sizeof(*v));
	if (!v)
		return NULL;
	v->privee = privee;
	v->r = r;
	v->donnee = donnee;
	v->visible = true;
	v->champ_bas = -1;
	v->reglages = webkit_settings_new();
	v->annule = g_cancellable_new();
	v->wv = WEBKIT_WEB_VIEW(g_object_new(WEBKIT_TYPE_WEB_VIEW, "display", ecran, "network-session", session_de(privee),
					     "settings", v->reglages, NULL));
	regler(v);
	g_signal_connect(v->wv, "notify::uri", G_CALLBACK(sur_notif), v);
	g_signal_connect(v->wv, "notify::title", G_CALLBACK(sur_notif), v);
	g_signal_connect(v->wv, "notify::estimated-load-progress", G_CALLBACK(sur_notif), v);
	g_signal_connect(v->wv, "load-changed", G_CALLBACK(sur_chargement), v);
	g_signal_connect(v->wv, "load-failed", G_CALLBACK(sur_echec), v);
	g_signal_connect(v->wv, "load-failed-with-tls-errors", G_CALLBACK(sur_certificat), v);
	g_signal_connect(v->wv, "permission-request", G_CALLBACK(sur_autorisation), v);
	g_signal_connect(v->wv, "decide-policy", G_CALLBACK(sur_politique), v);
	g_signal_connect(v->wv, "web-process-terminated", G_CALLBACK(sur_processus_mort), v);
	v->vue = webkit_web_view_get_wpe_view(v->wv);
	if (G_TYPE_CHECK_INSTANCE_TYPE(v->vue, zt_vue_get_type()))
		((ZtVue *)v->vue)->v = v;
	ZtSaisie *s = g_object_new(zt_saisie_get_type(), NULL);
	s->v = v;
	v->saisie = G_OBJECT(s);
	g_signal_connect(s, "notify::input-purpose", G_CALLBACK(saisie_genre), NULL);
	webkit_web_view_set_input_method_context(v->wv, WEBKIT_INPUT_METHOD_CONTEXT(s));
	wpe_view_map(v->vue);
	wpe_view_set_visible(v->vue, TRUE);
	wpe_view_focus_in(v->vue);	/* sans le focus, ni toucher ni touche n'arrivent (amont, l.1624-1626) */
	if (privee)
		vues_privees++;
	v->suivante = vues;
	vues = v;
	pomper();
	return v;
}

void vueweb_detruire(struct vueweb *v)
{
	if (!v)
		return;
	for (struct vueweb **p = &vues; *p; p = &(*p)->suivante)
		if (*p == v) {
			*p = v->suivante;
			break;
		}
	/* plus rien de WebKit ne doit revenir vers `v` une fois libérée : vue,
	 * saisie, capture, minuterie, signaux */
	minuterie_arreter(v);
	g_cancellable_cancel(v->annule);
	if (G_TYPE_CHECK_INSTANCE_TYPE(v->vue, zt_vue_get_type()))
		((ZtVue *)v->vue)->v = NULL;
	((ZtSaisie *)v->saisie)->v = NULL;
	if (v->attente && v->attente != v->montree)
		rendre(v->vue, v->attente);
	rendre(v->vue, v->montree);
	v->attente = v->montree = NULL;
	g_signal_handlers_disconnect_by_data(v->wv, v);
	g_signal_handlers_disconnect_by_data(webkit_web_view_get_find_controller(v->wv), v);
	webkit_web_view_try_close(v->wv);
	g_object_unref(v->wv);
	g_object_unref(v->reglages);
	g_object_unref(v->annule);
	if (v->copie)
		cairo_surface_destroy(v->copie);
	if (v->privee && --vues_privees == 0)
		g_clear_object(&session_privee);	/* la dernière vue privée : la session et ses cookies s'en vont */
	free(v);
	pomper();
}

void vueweb_charger(struct vueweb *v, const char *adresse)
{
	char num[48];
	if (!adresse || !adresse[0])
		return;
	if (nav_lien_externe(adresse, num, sizeof(num)) != NAV_LIEN_AUCUN) {
		/* tapé ou choisi par la personne : à l'appli, jamais chargé */
		if (v->r && v->r->externe)
			v->r->externe(v, adresse, v->donnee);
		return;
	}
	v->erreur = VW_ERREUR_AUCUNE;
	minuterie_partir(v);
	webkit_web_view_load_uri(v->wv, adresse);
	entree();
}

void vueweb_recharger(struct vueweb *v)
{
	v->erreur = VW_ERREUR_AUCUNE;
	minuterie_partir(v);
	webkit_web_view_reload(v->wv);
	entree();
}

void vueweb_arreter(struct vueweb *v) { minuterie_arreter(v); webkit_web_view_stop_loading(v->wv); entree(); }
void vueweb_precedent(struct vueweb *v) { webkit_web_view_go_back(v->wv); entree(); }
void vueweb_suivant(struct vueweb *v) { webkit_web_view_go_forward(v->wv); entree(); }
bool vueweb_peut_reculer(const struct vueweb *v) { return webkit_web_view_can_go_back(v->wv); }
bool vueweb_peut_avancer(const struct vueweb *v) { return webkit_web_view_can_go_forward(v->wv); }
enum vueweb_erreur vueweb_erreur(const struct vueweb *v) { return v->erreur; }

const char *vueweb_adresse(const struct vueweb *v)
{
	const char *u = webkit_web_view_get_uri(v->wv);
	return u ? u : "";
}

const char *vueweb_titre(const struct vueweb *v)
{
	const char *t = webkit_web_view_get_title(v->wv);
	return t ? t : "";
}

double vueweb_avancement(const struct vueweb *v)
{
	if (v->erreur != VW_ERREUR_AUCUNE)
		return 1.0;	/* plus rien ne charge : pas de barre qui tourne */
	return webkit_web_view_is_loading(v->wv) ? webkit_web_view_get_estimated_load_progress(v->wv) : 1.0;
}

enum vueweb_surete vueweb_surete(const struct vueweb *v)
{
	if (v->erreur == VW_ERREUR_CERTIFICAT)
		return VW_CERTIFICAT_REFUSE;
	GTlsCertificate *c = NULL;
	GTlsCertificateFlags f = 0;
	if (!webkit_web_view_get_tls_info(v->wv, &c, &f))
		return VW_SANS_CHIFFRE;
	return f ? VW_CERTIFICAT_REFUSE : VW_CHIFFRE;
}

/* la taille en points (CSS) et l'échelle du panneau : la page se met en page
 * à la largeur d'un téléphone et se rend nette à la densité réelle (amont,
 * webview_place : l'échelle posée sur l'écran, la fenêtre et la vue) */
void vueweb_placer(struct vueweb *v, double x, double y, double l, double h)
{
	int e = zmc.scale > 0 ? zmc.scale : 1;
	v->x = x;
	v->y = y;
	if ((int)l == (int)v->l && (int)h == (int)v->h && e == v->echelle)
		return;
	v->l = l;
	v->h = h;
	v->echelle = e;
	if (ecran_unique) {
		wpe_screen_set_scale(ecran_unique, e);
		wpe_screen_set_size(ecran_unique, (int)l, (int)h);
	}
	WPEToplevel *t = wpe_view_get_toplevel(v->vue);
	if (t) {
		wpe_toplevel_resized(t, (int)l, (int)h);
		wpe_toplevel_scale_changed(t, e);
	}
	wpe_view_resized(v->vue, (int)l, (int)h);
	pomper();
}

void vueweb_visible(struct vueweb *v, bool visible)
{
	if (v->visible == visible)
		return;
	v->visible = visible;
	wpe_view_set_visible(v->vue, visible);
	if (visible) {
		wpe_view_map(v->vue);
		wpe_view_focus_in(v->vue);
		zmc_present();
	} else {
		/* plus rien d'elle à l'écran : ses tampons rendus à WebKit */
		wpe_view_unmap(v->vue);
		if (v->attente && v->attente != v->montree)
			rendre(v->vue, v->attente);
		rendre(v->vue, v->montree);
		v->attente = v->montree = NULL;
		v->gpu = NULL;
		v->par_gpu = false;
	}
	pomper();
}

bool vueweb_dessiner(struct vueweb *v, cairo_t *cr)
{
	if (v->par_gpu && v->gpu)
		return false;	/* la page vient du GPU (vueweb_presenter, depuis .overlay) */
	cairo_save(cr);
	cairo_rectangle(cr, v->x, v->y, v->l, v->h);
	cairo_clip(cr);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_paint(cr);
	if (v->copie) {
		double e = v->l / cairo_image_surface_get_width(v->copie);
		cairo_translate(cr, v->x, v->y);
		cairo_scale(cr, e, e);
		cairo_set_source_surface(cr, v->copie, 0, 0);
		cairo_paint(cr);
	}
	cairo_restore(cr);
	return true;
}

/* depuis .overlay : l'image de WebKit, telle qu'elle est dans son tampon,
 * à la place de la page ; la précédente est rendue à WebKit */
void vueweb_presenter(struct vueweb *v)
{
	if (!v->par_gpu || !v->gpu || !v->visible)
		return;
	double coins[4][3] = {
		{ v->x, v->y, 0 }, { v->x + v->l, v->y, 0 }, { v->x, v->y + v->h, 0 }, { v->x + v->l, v->y + v->h, 0 },
	};
	zmc_gpu_dmabuf(v->gpu, coins, 1.0);
	if (v->attente) {
		if (v->montree && v->montree != v->attente)
			rendre(v->vue, v->montree);
		v->montree = v->attente;
		v->attente = NULL;
		/* rendre un tampon est du travail GLib (un message à WebKit) que
		 * rien ne réveillerait : un tour tout de suite après cette image */
		zmc_every(1, tic);
	}
}

/* une image réduite pour la page des onglets : la copie si elle existe, sinon
 * une capture demandée (rendue plus tard par le rappel image) */
cairo_surface_t *vueweb_vignette(struct vueweb *v, int l, int h)
{
	if (l <= 0 || h <= 0)
		return NULL;
	if (!v->copie || v->par_gpu) {
		if (!v->capture && webkit_web_view_get_uri(v->wv)) {
			v->capture = true;
			webkit_web_view_get_snapshot(v->wv, WEBKIT_SNAPSHOT_REGION_VISIBLE, WEBKIT_SNAPSHOT_OPTIONS_NONE,
						     v->annule, capture_finie, v);
			pomper();
		}
		if (!v->copie)
			return NULL;
	}
	cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_RGB24, l, h);
	cairo_t *cr = cairo_create(s);
	cairo_set_source_rgb(cr, 1, 1, 1);
	cairo_paint(cr);
	double e = (double)l / cairo_image_surface_get_width(v->copie);
	cairo_scale(cr, e, e);
	cairo_set_source_surface(cr, v->copie, 0, 0);
	cairo_paint(cr);
	cairo_destroy(cr);
	return s;
}

/* le doigt : en événements tactiles seulement (amont, l.1721-1727 : un clic en
 * plus faisait compter deux fois chaque toucher) ; coordonnées en points de
 * la vue ; le lever n'a pas de position : celle du dernier mouvement */
bool vueweb_toucher(struct vueweb *v, int phase, int id, double x, double y, uint32_t temps)
{
	static const WPEEventType types[4] = {
		WPE_EVENT_TOUCH_DOWN, WPE_EVENT_TOUCH_MOVE, WPE_EVENT_TOUCH_UP, WPE_EVENT_TOUCH_CANCEL };
	if (phase < 0 || phase > 3)
		return false;
	int k = -1;
	for (int i = 0; i < DOIGTS && k < 0; i++)
		if (v->doigts[i].pris && v->doigts[i].id == id)
			k = i;
	if (k < 0 && phase == 0)
		for (int i = 0; i < DOIGTS && k < 0; i++)
			if (!v->doigts[i].pris)
				k = i;
	if (k < 0)
		return phase == 0 ? false : true;
	if (phase == 0)
		dernier_toucher = g_get_monotonic_time();
	if (phase <= 1) {
		v->doigts[k].id = id;
		v->doigts[k].pris = true;
		v->doigts[k].x = x - v->x;
		v->doigts[k].y = y - v->y;
	}
	WPEEvent *ev = wpe_event_touch_new(types[phase], v->vue, WPE_INPUT_SOURCE_TOUCHSCREEN, temps, 0, (guint32)id,
					   v->doigts[k].x, v->doigts[k].y);
	wpe_view_event(v->vue, ev);
	wpe_event_unref(ev);
	if (phase >= 2)
		v->doigts[k].pris = false;
	entree();
	return true;
}

/* une touche frappée et relâchée ; codes evdev + 8, comme XKB les compte */
static void touche(struct vueweb *v, guint code, guint keyval)
{
	guint32 t = (guint32)(g_get_monotonic_time() / 1000);
	for (int bas = 1; bas >= 0; bas--) {
		WPEEvent *ev = wpe_event_keyboard_new(bas ? WPE_EVENT_KEYBOARD_KEY_DOWN : WPE_EVENT_KEYBOARD_KEY_UP, v->vue,
						      WPE_INPUT_SOURCE_KEYBOARD, t, 0, code, keyval);
		wpe_view_event(v->vue, ev);
		wpe_event_unref(ev);
	}
}

void vueweb_taper(struct vueweb *v, const char *texte)
{
	if (!strcmp(texte, "\b"))
		touche(v, 14 + 8, WPE_KEY_BackSpace);
	else if (!strcmp(texte, "\n"))
		touche(v, 28 + 8, WPE_KEY_Return);	/* (une recherche part) */
	else if (g_utf8_validate(texte, -1, NULL))
		g_signal_emit_by_name(v->saisie, "committed", texte);	/* au champ qui a le focus */
	entree();
}

bool vueweb_saisie_active(const struct vueweb *v, double *bas)
{
	if (bas)
		*bas = v->champ_bas;
	return v->champ;
}

static void compte(WebKitFindController *fc, guint n, gpointer d)
{
	struct vueweb *v = d;
	(void)fc;
	v->trouves = (int)n;
	prevenir(v);
}

int vueweb_chercher(struct vueweb *v, const char *mots, bool en_arriere)
{
	WebKitFindController *fc = webkit_web_view_get_find_controller(v->wv);
	g_signal_handlers_disconnect_by_func(fc, G_CALLBACK(compte), v);
	g_signal_connect(fc, "counted-matches", G_CALLBACK(compte), v);
	guint32 o = WEBKIT_FIND_OPTIONS_CASE_INSENSITIVE | WEBKIT_FIND_OPTIONS_WRAP_AROUND |
		    (en_arriere ? WEBKIT_FIND_OPTIONS_BACKWARDS : 0);
	if (!mots[0]) {
		webkit_find_controller_search_finish(fc);
		return 0;
	}
	const char *avant = webkit_find_controller_get_search_text(fc);
	if (avant && !strcmp(avant, mots))
		en_arriere ? webkit_find_controller_search_previous(fc) : webkit_find_controller_search_next(fc);
	else
		webkit_find_controller_search(fc, mots, o, 1000);
	webkit_find_controller_count_matches(fc, mots, o, 1000);
	pomper();
	return v->trouves;
}

void vueweb_chercher_fin(struct vueweb *v)
{
	webkit_find_controller_search_finish(webkit_web_view_get_find_controller(v->wv));
	v->trouves = 0;
}

void vueweb_version_ordinateur(struct vueweb *v, bool oui)
{
	v->ordinateur = oui;
	regler(v);
}

bool vueweb_etat(const struct vueweb *v, void **octets, size_t *n)
{
	WebKitWebViewSessionState *s = webkit_web_view_get_session_state(v->wv);
	if (!s)
		return false;
	GBytes *b = webkit_web_view_session_state_serialize(s);
	webkit_web_view_session_state_unref(s);
	gsize t = 0;
	const void *p = b ? g_bytes_get_data(b, &t) : NULL;
	bool bon = p && t > 0 && (*octets = malloc(t));
	if (bon) {
		memcpy(*octets, p, t);
		*n = t;
	}
	if (b)
		g_bytes_unref(b);
	return bon;
}

bool vueweb_restaurer(struct vueweb *v, const void *octets, size_t n)
{
	if (!octets || !n)
		return false;
	GBytes *b = g_bytes_new(octets, n);
	WebKitWebViewSessionState *s = webkit_web_view_session_state_new(b);
	g_bytes_unref(b);
	if (!s)
		return false;	/* état abîmé : l'appelant rechargera l'adresse */
	webkit_web_view_restore_session_state(v->wv, s);
	webkit_web_view_session_state_unref(s);
	WebKitBackForwardListItem *it = webkit_back_forward_list_get_current_item(webkit_web_view_get_back_forward_list(v->wv));
	if (!it)
		return false;
	webkit_web_view_go_to_back_forward_list_item(v->wv, it);
	pomper();
	return true;
}

void vueweb_appliquer(const struct nav_reglages *r)
{
	reglages = *r;
	if (session)
		webkit_network_session_set_itp_enabled(session, r->pisteurs);
	for (struct vueweb *v = vues; v; v = v->suivante)
		regler(v);
}

void vueweb_effacer_donnees(void)
{
	if (!session)
		return;
	webkit_website_data_manager_clear(webkit_network_session_get_website_data_manager(session),
					  WEBKIT_WEBSITE_DATA_ALL, 0, NULL, NULL, NULL);
	pomper();
}
