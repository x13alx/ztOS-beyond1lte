// SPDX-License-Identifier: GPL-2.0
/*
 * banc-decon2.c : le banc de DECON2, la sortie DisplayPort de bx-decon
 * (0.6, lot M5 ; étude de la 0.6, partie 4.3 : « DECON2 pas simulé »).
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Le VRAI bloc DisplayPort de kernel/beyond1lte/decon/bx-decon.c (bloc-dp.c,
 * tiré par scripts/test-sim-decon2.sh), avec les vraies définitions de
 * l'écran (defs.h, tirées du même fichier et de bx-pitch.h), contre des
 * registres factices. Ce qu'il vérifie :
 *  - dp_dry=1, ou le lien pas à dry=0 : aucun accès, mode refusé ;
 *  - en réel : le lien (stream_on) d'abord, DECON2 ensuite ; seulement les
 *    registres de la liste de la règle 11 (06-gpu-video.md 10.3 ; étude 4.3,
 *    section 6, marche D4) ; les valeurs clés ;
 *  - à l'arrêt : DECON2 arrêté, puis le lien ; 0x270 de DECON0 rendu ;
 *  - l'échange d'image, un DECON2 qui ne démarre pas, une mise à jour
 *    bloquée, les refus du contrôle, les conflits de fenêtre à la sonde.
 * Pas fait : la comparaison avec les écritures de B0 (decon-kms), comme
 * test-sim-dp-d3 le fait pour le lien.
 */
#include "kstub-decon2.h"

int sim_bruit;

/* ---- l'appareil, tel que le bloc le voit ---- */
struct bx_decon {
	struct drm_device drm;
	void __iomem *decon;		/* DECON0 */
	void __iomem *dma;		/* DPU_DMA */
	struct drm_simple_display_pipe dp_pipe;
	struct drm_bridge *dp_bridge;
	int (*dp_stream_on)(struct drm_bridge *b, const struct drm_display_mode *m);
	void (*dp_stream_off)(struct drm_bridge *b);
	int (*dp_link_dry)(struct drm_bridge *b);
	void __iomem *decon2;
	void __iomem *vgrfs_dpp;
	struct mutex dp_lock;
	bool dp_running;
	u32 dp_saved_270;
};

static int bx_dp_dry = 1;
static int sim_evenements;
static void bx_send_event(struct drm_crtc *crtc) { (void)crtc; sim_evenements++; }

#include "defs.h"
#include "bloc-dp.c"

/* ---- registres factices ---- */
static u32 r_d0[0x2000 / 4], r_dma[0x8000 / 4], r_d2[0x1000 / 4], r_dpp[0x1000 / 4];
static struct { char z; u32 off, val; } journal[1024];
static int nj, nlect;
static bool d2_mort, latch_bloque;

static u32 *zone(const volatile void *a, char *z, u32 *off)
{
	const char *p = (const char *)a;
	static const struct { u32 *base; size_t n; char z; } t[] = {
		{ r_d0, sizeof(r_d0), '0' }, { r_dma, sizeof(r_dma), 'M' },
		{ r_d2, sizeof(r_d2), '2' }, { r_dpp, sizeof(r_dpp), 'P' },
	};

	for (unsigned int i = 0; i < ARRAY_SIZE(t); i++)
		if (p >= (const char *)t[i].base && p < (const char *)t[i].base + t[i].n) {
			*z = t[i].z;
			*off = p - (const char *)t[i].base;
			return &t[i].base[*off / 4];
		}
	fprintf(stderr, "accès hors des plages factices\n");
	return NULL;
}

u32 sim_readl(const volatile void *a)
{
	char z;
	u32 off, *r = zone(a, &z, &off);

	nlect++;
	return r ? *r : 0;
}

void sim_writel(u32 v, volatile void *a)
{
	char z;
	u32 off, *r = zone(a, &z, &off);

	if (!r)
		return;
	if (nj < 1024) {
		journal[nj].z = z;
		journal[nj].off = off;
		journal[nj].val = v;
	}
	nj++;
	if (z == '2' && off == 0x0060 && !latch_bloque)
		v = 0;				/* DECON2 prend les registres d'ombre */
	if (z == '2' && off == 0x0000) {	/* RUN_STATUS suit EN_F */
		if ((v & 1) && !d2_mort)
			v |= BIT(4);
		else
			v &= ~BIT(4);
	}
	*r = v;
}

/* ---- le lien DP, la sonde, le DRM ---- */
static int lien_dry, lien_refus, ordre, ordre_on, ordre_off, ordre_d2_stop;
static int faux_on(struct drm_bridge *b, const struct drm_display_mode *m)
{
	(void)b; (void)m;
	ordre_on = ++ordre;
	return lien_refus;
}
static void faux_off(struct drm_bridge *b) { (void)b; ordre_off = ++ordre; }
static int faux_dry(struct drm_bridge *b) { (void)b; return lien_dry; }
int (*sim_zdp_b1lte_stream_on)(struct drm_bridge *b, const struct drm_display_mode *m) = faux_on;
void (*sim_zdp_b1lte_stream_off)(struct drm_bridge *b) = faux_off;
int (*sim_zdp_b1lte_dry)(struct drm_bridge *b) = faux_dry;

static struct device_node noeud_dp = { "samsung,exynos9820-dp", true };
static struct drm_bridge pont;
static int ponts_pris, ponts_rendus, tuyaux, ioremaps;
struct device_node *of_find_compatible_node(struct device_node *f, const char *t, const char *c)
{
	(void)f; (void)t;
	return !strcmp(c, noeud_dp.compat) ? &noeud_dp : NULL;
}
struct drm_bridge *of_drm_find_and_get_bridge(struct device_node *n) { (void)n; ponts_pris++; return &pont; }
void drm_bridge_put(struct drm_bridge *b) { (void)b; ponts_rendus++; }
void __iomem *devm_ioremap(struct device *d, u64 phys, size_t n)
{
	(void)d; (void)n;
	ioremaps++;
	return phys == 0x19050000 ? (void *)r_d2 : phys == 0x19026000 ? (void *)r_dpp : NULL;
}
int drmm_mutex_init(struct drm_device *d, struct mutex *m) { (void)d; m->n = 0; return 0; }
int drm_simple_display_pipe_init(struct drm_device *d, struct drm_simple_display_pipe *p,
				 const struct drm_simple_display_pipe_funcs *f, const u32 *formats,
				 unsigned int n, const u64 *mods, struct drm_connector *c)
{
	(void)d; (void)p; (void)f; (void)formats; (void)n; (void)mods; (void)c;
	tuyaux++;
	return 0;
}
int drm_bridge_attach(struct drm_encoder *e, struct drm_bridge *b, struct drm_bridge *prev, int fl)
{
	(void)e; (void)b; (void)prev; (void)fl;
	return 0;
}
static struct drm_connector connecteur;
struct drm_connector *drm_bridge_connector_init(struct drm_device *d, struct drm_encoder *e)
{
	(void)d; (void)e;
	return &connecteur;
}
int drm_connector_attach_encoder(struct drm_connector *c, struct drm_encoder *e) { (void)c; (void)e; return 0; }

/* ---- le banc ---- */
static int nok, nko;
#define VERIF(c, ...) do { if (c) { nok++; printf("  ok  "); } else { nko++; printf("  KO  "); } \
	printf(__VA_ARGS__); printf("\n"); } while (0)

static struct bx_decon dev;
static struct device dev_dev;
static struct drm_gem_dma_object tampon1 = { .dma_addr = 0xd0000000 }, tampon2 = { .dma_addr = 0xd1000000 };
static struct drm_framebuffer fb1, fb2;
static struct drm_plane_state ps, ps_vieux;
static struct drm_crtc_state cs;

static void depart(const char *titre, int dp_dry, int ldry)
{
	printf("\n== %s\n", titre);
	memset(r_d0, 0, sizeof(r_d0));
	memset(r_dma, 0, sizeof(r_dma));
	memset(r_d2, 0, sizeof(r_d2));
	memset(r_dpp, 0, sizeof(r_dpp));
	r_d0[0x270 / 4] = 0x5;			/* ce que S-Boot laisse (factice) */
	memset(&dev, 0, sizeof(dev));
	dev.drm.dev = &dev_dev;
	dev.decon = r_d0;
	dev.dma = r_dma;
	dev.decon2 = r_d2;
	dev.vgrfs_dpp = r_dpp;
	dev.dp_bridge = &pont;
	dev.dp_stream_on = faux_on;
	dev.dp_stream_off = faux_off;
	dev.dp_link_dry = faux_dry;
	bx_dp_dry = dp_dry;
	lien_dry = ldry;
	lien_refus = 0;
	d2_mort = latch_bloque = false;
	nj = nlect = ordre = ordre_on = ordre_off = ordre_d2_stop = 0;
	sim_evenements = 0;
	fb1 = (struct drm_framebuffer){ .width = 1920, .height = 1080, .pitches = { 7680 }, .obj = { &tampon1.base } };
	fb2 = fb1;
	fb2.obj[0] = &tampon2.base;
	ps.fb = &fb1;
	ps_vieux.fb = NULL;
	dev.dp_pipe.plane.state = &ps;
	cs = (struct drm_crtc_state){ .active = true };
	cs.mode.hdisplay = cs.adjusted_mode.hdisplay = 1920;
	cs.mode.vdisplay = cs.adjusted_mode.vdisplay = 1080;
	strcpy(cs.adjusted_mode.name, "1920x1080");
}

static int ecrits(char z, u32 off)
{
	int n = 0;

	for (int i = 0; i < nj && i < 1024; i++)
		n += journal[i].z == z && journal[i].off == off;
	return n;
}

/* La liste de la règle 11 (06-gpu-video.md 10.3 ; étude 4.3, section 6, D4) */
static bool permis(char z, u32 off)
{
	static const u32 d2[] = { 0xf0, 0x30, 0x00, 0x200, 0xa0, 0x70, 0x130, 0x230, 0x120, 0x12c,
				  0x4c, 0x50, 0x40, 0x214, 0x218, 0x60 };
	static const u32 d0[] = { 0x270, 0x10c0, 0x10c4, 0x10c8, 0x10cc, 0x10d8 };
	static const u32 dma[] = { 0x0, 0x4, 0x8, 0xc, 0x10, 0x14, 0x18, 0x40, 0x58 };
	static const u32 dpp[] = { 0x0, 0x4, 0x8, 0x18, 0x2c, 0x44, 0x48, 0x600, 0xa54, 0xd00 };
	unsigned int i;

	switch (z) {
	case '2':
		for (i = 0; i < ARRAY_SIZE(d2); i++)
			if (off == d2[i])
				return true;
		return false;
	case '0':
		for (i = 0; i < ARRAY_SIZE(d0); i++)
			if (off == d0[i])
				return true;
		return false;
	case 'M':	/* le canal 1 (VGRFS) seulement : la page 0x6000 */
		for (i = 0; i < ARRAY_SIZE(dma); i++)
			if (off == 0x6000 + dma[i])
				return true;
		return false;
	case 'P':	/* les coefficients du redimensionneur : 0x200 à 0x5ff */
		if (off >= 0x200 && off < 0x600)
			return true;
		for (i = 0; i < ARRAY_SIZE(dpp); i++)
			if (off == dpp[i])
				return true;
		return false;
	}
	return false;
}

static bool tout_permis(void)
{
	bool ok = true;

	for (int i = 0; i < nj && i < 1024; i++)
		if (!permis(journal[i].z, journal[i].off)) {
			printf("    écriture hors liste : %c+0x%04x <- 0x%08x\n", journal[i].z, journal[i].off, journal[i].val);
			ok = false;
		}
	return ok;
}

static void sc_dry(void)
{
	depart("dry : dp_dry=1 (défaut), lien en dry=0", 1, 0);
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == -EINVAL, "contrôle : mode refusé");
	bx_dp_enable(&dev.dp_pipe, &cs, &ps);
	bx_dp_update(&dev.dp_pipe, &ps_vieux);
	bx_dp_disable(&dev.dp_pipe);
	VERIF(nj == 0 && nlect == 0 && ordre == 0, "aucun accès (écritures %d, lectures %d), lien jamais appelé", nj, nlect);
	VERIF(sim_evenements == 3, "les évènements DRM sont rendus quand même (%d)", sim_evenements);

	depart("lien en dry=1, dp_dry=0", 0, 1);
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == -EINVAL, "contrôle : mode refusé");
	bx_dp_enable(&dev.dp_pipe, &cs, &ps);
	VERIF(nj == 0 && nlect == 0 && ordre == 0, "aucun accès, lien jamais appelé");
}

static void sc_reel(void)
{
	int coef = 0;

	depart("reel : 1920x1080, dp_dry=0, lien dry=0", 0, 0);
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == 0, "contrôle : accepté");
	bx_dp_enable(&dev.dp_pipe, &cs, &ps);
	VERIF(ordre_on == 1 && dev.dp_running, "le lien d'abord (stream_on), DECON2 démarré");
	VERIF(tout_permis(), "%d écritures, toutes dans la liste de la règle 11", nj);
	for (int i = 0; i < nj && i < 1024; i++)
		coef += journal[i].z == 'P' && journal[i].off >= 0x200 && journal[i].off < 0x600;
	VERIF(coef == 216, "redimensionneur : 9 phases x 2 x (8 + 4) coefficients (%d)", coef);
	VERIF((r_d0[0x270 / 4] & 7) == 2 && dev.dp_saved_270 == 0x5, "DECON0 0x270 : DP0 vers DECON2 (2), l'ancien gardé (0x%x)", dev.dp_saved_270);
	VERIF(r_d0[0x10cc / 4] == ((1079u << 16) | 1919) && r_d0[0x10c0 / 4] == 0x102, "fenêtre 4 : plein écran 1920x1080, mélange « copie »");
	VERIF(r_d2[0x200 / 4] == ((1080u << 16) | 1920) && r_d2[0x120 / 4] == ((1080u << 16) | 1920), "DECON2 : taille du fond et de la FIFO");
	VERIF((r_d2[0x214 / 4] & BIT(16)) && ((r_d2[0x218 / 4] >> 16) & 7) == 1, "DECON2 : fenêtre 4 allumée, sur le canal 1 (VGRFS)");
	VERIF((r_d2[0] & 3) == 3 && r_d2[0x40 / 4] == 0, "DECON2 : EN et EN_F, aucune interruption allumée");
	VERIF(r_dma[(0x6000 + 0x40) / 4] == 0xd0000000 && r_dma[(0x6000 + 0x10) / 4] == ((1080u << 16) | 1920),
	      "IDMA du canal 1 : adresse du tampon, taille (pas de 7680 octets = 1920 pixels)");
	VERIF(ecrits('M', 0x1040) == 0 && ecrits('M', 0x2040) == 0, "les autres canaux de l'IDMA jamais écrits");

	/* échange d'image */
	nj = 0;
	ps_vieux.fb = &fb1;
	dev.dp_pipe.plane.state->fb = &fb2;
	bx_dp_update(&dev.dp_pipe, &ps_vieux);
	VERIF(r_dma[(0x6000 + 0x40) / 4] == 0xd1000000 && ecrits('2', 0x60) == 1 && tout_permis(),
	      "échange : nouvelle adresse, une demande de mise à jour");
	nj = 0;
	ps_vieux.fb = &fb2;
	bx_dp_update(&dev.dp_pipe, &ps_vieux);
	VERIF(nj == 0, "même tampon : rien");
	nj = 0;
	latch_bloque = true;
	r_d2[0x60 / 4] = BIT(31);
	ps_vieux.fb = &fb1;
	bx_dp_update(&dev.dp_pipe, &ps_vieux);
	VERIF(ecrits('M', 0x6040) == 0, "mise à jour précédente bloquée : échange sauté, IDMA pas touchée");
	latch_bloque = false;
	r_d2[0x60 / 4] = 0;

	/* arrêt */
	nj = 0;
	ordre = 0;
	bx_dp_disable(&dev.dp_pipe);
	VERIF(!dev.dp_running && ordre_off == 1 && !(r_d2[0x214 / 4] & BIT(16)) && !(r_d2[0] & 1),
	      "arrêt : fenêtre 4 éteinte, DECON2 arrêté, puis le lien (stream_off)");
	VERIF((r_d0[0x270 / 4] & 7) == 5, "arrêt : DECON0 0x270 rendu (0x%x)", r_d0[0x270 / 4]);
	VERIF(tout_permis(), "arrêt : écritures dans la liste");
	nj = 0;
	bx_dp_disable(&dev.dp_pipe);
	VERIF(nj == 0, "second arrêt : rien");
}

static void sc_echecs(void)
{
	depart("DECON2 ne démarre pas", 0, 0);
	d2_mort = true;
	bx_dp_enable(&dev.dp_pipe, &cs, &ps);
	VERIF(!dev.dp_running && ordre_on == 1 && ordre_off == 2 && (r_d0[0x270 / 4] & 7) == 5,
	      "échec : DECON2 arrêté, lien éteint, 0x270 rendu, sortie pas en marche");

	depart("le lien refuse (stream_on)", 0, 0);
	lien_refus = -EIO;
	bx_dp_enable(&dev.dp_pipe, &cs, &ps);
	VERIF(!dev.dp_running && nj == 0, "lien refusé : DECON2 jamais touché");

	depart("contrôles", 0, 0);
	cs.mode.hdisplay = 3840;
	cs.mode.vdisplay = 2160;
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == -EINVAL, "3840x2160 refusé (1920x1080 au plus)");
	cs.mode.hdisplay = 1920;
	cs.mode.vdisplay = 1080;
	fb1.pitches[0] = 7682;
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == -EINVAL, "pas d'un nombre entier de pixels : refusé");
	fb1.pitches[0] = 7680;
	fb1.width = 1280;
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == -EINVAL, "tampon d'une autre taille que le mode : refusé");
	fb1.width = 1920;
	cs.active = false;
	VERIF(bx_dp_check(&dev.dp_pipe, &ps, &cs) == 0, "sortie éteinte : rien à contrôler");
	VERIF(nj == 0 && nlect == 0, "les contrôles ne touchent aucun registre");
}

static void sc_sonde(void)
{
	/* path0 : DATA_PATH_CONTROL_0 de DECON0 (WIN_EN), path1 : CHMAP */
	depart("sonde : DECON0 sur la fenêtre 5, canal 0 (le relevé)", 1, 1);
	memset(&dev, 0, sizeof(dev));
	dev.drm.dev = &dev_dev;
	ponts_pris = ponts_rendus = tuyaux = ioremaps = 0;
	bx_dp_init(&dev, BIT(4 * 5), 0);
	VERIF(tuyaux == 1 && dev.dp_stream_on && dev.decon2 && dev.vgrfs_dpp && nj == 0 && nlect == 0,
	      "la sortie DP construite, projections seulement, aucun accès");
	VERIF(dev.drm.mode_config.max_width == 1920 && dev.drm.mode_config.min_width == 640,
	      "tailles du DRM : 640 à 1920 de large (l'écran garde son plan)");

	depart("sonde : DECON0 utilise la fenêtre 4", 1, 1);
	memset(&dev, 0, sizeof(dev));
	dev.drm.dev = &dev_dev;
	ponts_pris = ponts_rendus = tuyaux = ioremaps = 0;
	bx_dp_init(&dev, BIT(4 * 4), 0);
	VERIF(tuyaux == 0 && ioremaps == 0 && !dev.dp_bridge && ponts_rendus == 1, "fenêtre 4 prise : pas de sortie DP, pont rendu");

	depart("sonde : DECON0 lit le canal 1 par la fenêtre 2", 1, 1);
	memset(&dev, 0, sizeof(dev));
	dev.drm.dev = &dev_dev;
	ponts_pris = ponts_rendus = tuyaux = ioremaps = 0;
	bx_dp_init(&dev, BIT(4 * 2), 1u << (4 * 2));
	VERIF(tuyaux == 0 && !dev.dp_bridge, "canal 1 pris : pas de sortie DP");

	depart("sonde : nœud DP désactivé (le défaut du dtsi)", 1, 1);
	memset(&dev, 0, sizeof(dev));
	dev.drm.dev = &dev_dev;
	noeud_dp.dispo = false;
	ponts_pris = tuyaux = 0;
	bx_dp_init(&dev, BIT(4 * 5), 0);
	VERIF(ponts_pris == 0 && tuyaux == 0, "nœud disabled : rien, pas même le pont");
	noeud_dp.dispo = true;
}

int main(int argc, char **argv)
{
	sim_bruit = argc > 1 && !strcmp(argv[1], "-v");
	sc_dry();
	sc_reel();
	sc_echecs();
	sc_sonde();
	printf("\nbanc-decon2 : %d ok, %d KO\n", nok, nko);
	return nko ? 1 : 0;
}
