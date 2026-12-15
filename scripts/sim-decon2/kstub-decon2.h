/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kstub-decon2.h : le faux noyau du banc de DECON2 (scripts/sim-decon2/),
 * 0.6, lot M5. Écrit pour ztOS beyond1lte par x13alx, avec Claude
 * (Anthropic), 2026-12-14.
 *
 * Juste ce que le bloc DisplayPort de kernel/beyond1lte/decon/bx-decon.c
 * (entre « DisplayPort: DECON2 » et « #else ») appelle : registres factices
 * (quatre plages : DECON0, DPU_DMA, DECON2, DPP de VGRFS), DRM réduit à ses
 * champs lus, symbol_get du lien DP. Les valeurs des registres et des champs
 * viennent du vrai fichier (defs.h, tiré par scripts/test-sim-decon2.sh).
 */
#pragma once
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef int16_t s16;
typedef int32_t s32;
typedef uint64_t u64;
typedef u64 dma_addr_t;
#define __iomem

#define BIT(n)			(1u << (n))
#define GENMASK(h, l)		(((~0u) << (l)) & (~0u >> (31 - (h))))
#define ARRAY_SIZE(a)		(sizeof(a) / sizeof((a)[0]))
#define READ_ONCE(x)		(x)
#define max(a, b)		((a) > (b) ? (a) : (b))
#define container_of(p, t, m)	((t *)((char *)(p) - offsetof(t, m)))
#define IS_ERR(p)		((unsigned long)(p) >= (unsigned long)-4095)
#define PTR_ERR(p)		((long)(p))

/* ---- registres factices ---- */
u32 sim_readl(const volatile void *a);
void sim_writel(u32 v, volatile void *a);
#define readl(a)		sim_readl(a)
#define writel(v, a)		sim_writel((v), (a))
#define readl_poll_timeout(a, val, cond, sl, to) ({			\
	int __r = -ETIMEDOUT;						\
	for (int __i = 0; __i < 200; __i++) {				\
		(val) = readl(a);					\
		if (cond) { __r = 0; break; }				\
	}								\
	__r; })

/* ---- verrou, journal ---- */
struct mutex { int n; };
#define mutex_lock(m)		((m)->n++)
#define mutex_unlock(m)		((m)->n--)
extern int sim_bruit;
#define drm_info(d, ...)	do { if (sim_bruit) printf("    info: " __VA_ARGS__); } while (0)
#define drm_warn(d, ...)	do { if (sim_bruit) printf("    warn: " __VA_ARGS__); } while (0)
#define drm_err(d, ...)		do { if (sim_bruit) printf("    err: " __VA_ARGS__); } while (0)
#define drm_err_ratelimited	drm_err
#define drm_dbg_kms(d, ...)	do { } while (0)

/* ---- DRM, réduit aux champs lus par le bloc ---- */
struct device { int x; };
struct device_node { const char *compat; bool dispo; };
struct drm_device {
	struct device *dev;
	struct { int min_width, min_height, max_width; } mode_config;
};
struct drm_display_mode { u16 hdisplay, vdisplay; char name[32]; };	/* u16, comme drm_modes.h */
struct drm_gem_object { int x; };
struct drm_gem_dma_object { struct drm_gem_object base; dma_addr_t dma_addr; };
#define to_drm_gem_dma_obj(o)	container_of(o, struct drm_gem_dma_object, base)
struct drm_framebuffer {
	unsigned int width, height, pitches[4], offsets[4];
	struct drm_gem_object *obj[4];
};
struct drm_plane_state { struct drm_framebuffer *fb; };
struct drm_plane { struct drm_plane_state *state; };
struct drm_crtc { int x; };
struct drm_crtc_state { bool active; struct drm_display_mode mode, adjusted_mode; };
struct drm_encoder { int x; };
struct drm_connector { int x; };
struct drm_bridge { int x; };
struct drm_simple_display_pipe {
	struct drm_crtc crtc;
	struct drm_plane plane;
	struct drm_encoder encoder;
};
struct drm_simple_display_pipe_funcs {
	int (*check)(struct drm_simple_display_pipe *, struct drm_plane_state *, struct drm_crtc_state *);
	void (*enable)(struct drm_simple_display_pipe *, struct drm_crtc_state *, struct drm_plane_state *);
	void (*disable)(struct drm_simple_display_pipe *);
	void (*update)(struct drm_simple_display_pipe *, struct drm_plane_state *);
};
#define DRM_FORMAT_XRGB8888	0x34325258
#define DRM_BRIDGE_ATTACH_NO_CONNECTOR	1
static inline int drm_mode_vrefresh(const struct drm_display_mode *m) { (void)m; return 60; }

struct device_node *of_find_compatible_node(struct device_node *from, const char *type, const char *compat);
static inline bool of_device_is_available(const struct device_node *n) { return n && n->dispo; }
static inline void of_node_put(struct device_node *n) { (void)n; }
struct drm_bridge *of_drm_find_and_get_bridge(struct device_node *n);
void drm_bridge_put(struct drm_bridge *b);
void __iomem *devm_ioremap(struct device *d, u64 phys, size_t n);
int drmm_mutex_init(struct drm_device *d, struct mutex *m);
int drm_simple_display_pipe_init(struct drm_device *d, struct drm_simple_display_pipe *p,
				 const struct drm_simple_display_pipe_funcs *f, const u32 *formats,
				 unsigned int n, const u64 *mods, struct drm_connector *c);
int drm_bridge_attach(struct drm_encoder *e, struct drm_bridge *b, struct drm_bridge *prev, int flags);
struct drm_connector *drm_bridge_connector_init(struct drm_device *d, struct drm_encoder *e);
int drm_connector_attach_encoder(struct drm_connector *c, struct drm_encoder *e);

/* ---- le lien DP (zdp-b1lte), pris par symbol_get : fourni par le banc ---- */
extern int (*sim_zdp_b1lte_stream_on)(struct drm_bridge *b, const struct drm_display_mode *m);
extern void (*sim_zdp_b1lte_stream_off)(struct drm_bridge *b);
extern int (*sim_zdp_b1lte_dry)(struct drm_bridge *b);
#define symbol_get(x)		(sim_##x)
#define symbol_put(x)		((void)0)
