/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * zdp-b1lte: the Galaxy S10's DisplayPort link (0x130b0000), as bx-decon's
 * DECON2 output sees it. Written for ztOS by x13alx, with Claude
 * (Anthropic), 2026-12-12, ztOS 0.6 (line 13; docs/versions/06-gpu-video.md).
 *
 * bx-decon takes these two with symbol_get() once it has found the bridge,
 * so that it never needs zdp-b1lte to load: the panel does not depend on
 * the DisplayPort module.
 */
#ifndef ZDP_B1LTE_H
#define ZDP_B1LTE_H

struct drm_bridge;
struct drm_display_mode;

/*
 * Link powered, trained, @mode's timing in the DP timing generator and the
 * LH channel from DECON2 on. -EPERM while the module's dry is not 0.
 */
int zdp_b1lte_stream_on(struct drm_bridge *bridge, const struct drm_display_mode *mode);
/* everything off again; called once DECON2 is idle */
void zdp_b1lte_stream_off(struct drm_bridge *bridge);
/* the module's dry (0 real, 1 no access, 2 reads only) */
int zdp_b1lte_dry(struct drm_bridge *bridge);

#endif
