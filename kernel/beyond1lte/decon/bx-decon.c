// SPDX-License-Identifier: GPL-2.0
// Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/decon/bx-decon.c
/*
 * DECON scanout for the Galaxy S10 5G (beyondx, Exynos 9820) under mainline.
 *
 * Added for OmonullOS, October 2026, from the S9+ port's s9p-decon.c
 * (third_party/s9plus/src/gpu/drm/s9p), the same idea on the next DPU:
 * S-Boot leaves DECON_F (0x19030000) scanning out its framebuffer at
 * 0xca000000 through DSIM0, panel configured and running (MIPI command mode,
 * hardware TE trigger: stock DT psr_mode 2, trig_mode 0). This driver adopts
 * that pipeline unchanged and owns only the IDMA scanout base address of the
 * live window and the shadow-update request that makes a new one visible at
 * the next TE edge. Window geometry, format, sizes, channel map, DSIM, panel,
 * clocks and power stay S-Boot's and are never written.
 *
 * What is different from the 9810 (docs/s10-5g/log.md, 2026-10-17):
 *  - the IDMA channels are 0x19071000 (GF0, dpp0), 72000 (GF1, dpp2),
 *    73000 (VG, dpp4), 74000 (VGS, dpp5), 75000 (VGF, dpp3), 76000 (VGRFS,
 *    dpp1): in the stock dpp nodes the first reg is the IDMA, the second the
 *    DPP (dpp_drv.c resource 0 = dma_regs);
 *  - there is no +0x800 shadow bank: the normal registers read back, and
 *    S-Boot's window 5 sits on channel 0 (CHMAP 0) with IN_BASE_ADDR_Y
 *    0xca000000, SRC/IMG_SIZE 1440x3040, IN_CON 0x02000000 (ARGB8888);
 *  - writing that base and requesting the window's shadow update moved the
 *    picture on the panel (the owner watched, zdecon-test.sh).
 *
 * A flip completes when DECON clears the window's shadow request at the TE
 * edge that latches it: that is when the new buffer is the one being read,
 * so the event goes out then and the old buffer is only handed back after.
 * No interrupt is used yet. Display off sends one black frame and then the
 * panel DCS display off (tried with the owner watching, 2026-10-17: the
 * panel goes dark and comes back clean). Sleep in / out is there but off:
 * S-Boot's panel setup (DSC, PPS and the rest of Samsung's S6E3HA9
 * init-seq) is not resent after sleep out, and without it the bottom of
 * the panel showed broken dashes until the next boot.
 *
 * The driver name is "exynos" so Mesa pairs it with Panfrost (kmsro).
 *
 * ztOS, 2026-12-04 (docs/etudes/etude-luminosite.md, voie A): a backlight device,
 * "bx-panel", that sets the brightness by the panel's AOR alone (B1, latched
 * by F7 03, behind the level 2 key), on the model of the S9 port's
 * kernel/s9p-decon-backlight.patch (beyondx b05e159). Never gamma (CA),
 * ELVSS (B5), offset writes (B0), HBM or a DSI read. The AOR stays within
 * Samsung's own range for this S10 (bx-bl-table.h). bl_dry=1 (the default)
 * only logs the packets: nothing goes to the panel.
 *
 * ztOS, 2026-12-04 (branch luminosite-2, docs/etudes/etude-luminosite.md section 7):
 * the AOR goes out only once the frame on its way to the panel has gone
 * (DECON idle, DSIM command mode idle: two reads), never in the middle of
 * one, where the panel drops it. Without that, a level set while the screen
 * redraws every frame (a slider under a finger) got the lock right at a
 * flip's latch, i.e. at the start of a frame transfer, every time: the
 * brightness only followed once the finger was lifted. A level that finds a
 * frame still going out is sent again 20 ms later.
 * 0.5.1: DSIM idle is read as the data lanes' stop state (DPHY_STATUS, as
 * the S9 did), a busy level is tried 3 times, and a wait that never ends is
 * given up after two levels (bx_bl_try): no more second-long lag.
 *
 * ztOS, 2026-12-04 (branche affichage-pitch): each buffer's line pitch,
 * fb->pitches[0], goes to the IDMA's IDMA_SRC_SIZE (bx-pitch.h, Samsung's
 * registers cited there) with its base address, latched by the same window
 * shadow update; a pitch DECON cannot read is refused at atomic check.
 * pitch_dry=1 (the default, rule 11 of the project) only logs the value
 * that would be written: S-Boot's 1440x3040 stays, as before.
 *
 * ztOS 0.6, 2026-12-12 (line 13, docs/versions/06-gpu-video.md section 10;
 * x13alx's decision: one DRM device, two outputs): a second pipe, DECON2
 * (0x19050000) on the VGRFS channel into the DisplayPort link (zdp-b1lte),
 * built only when a "samsung,exynos9820-dp" node is available and its
 * bridge bound. Model read in full: pulpoff/linux-beyond0lte e4852ec,
 * drivers/gpu/drm/tiny/exynos9820-decon-kms.c (DECON2 part, after
 * Samsung's dpu20/cal_9820 decon_reg_init/start/stop for DECON_OUT_DP and
 * dpp_reg_init). Different from it: nothing of DECON2, VGRFS or the DP
 * link is read or written at probe (B0 reads DECON2's GLOBAL_CONTROL
 * there); no interrupt (the flip ends when DECON2 takes the shadow
 * registers, polled like DECON0's); no IOMMU (VGRFS reads our CMA buffers
 * by physical address, as GF0 does); dp_dry=1 (the default) refuses every
 * mode set on that output before any access.
 */
#include <linux/aperture.h>
#include <linux/backlight.h>
#include <linux/delay.h>
#include <linux/dma-buf.h>
#include <linux/dma-mapping.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/mutex.h>
#include <linux/platform_device.h>
#include <linux/workqueue.h>

#include <drm/clients/drm_client_setup.h>
#include <drm/drm_atomic_helper.h>
#include <drm/drm_bridge.h>
#include <drm/drm_bridge_connector.h>
#include <drm/drm_drv.h>
#include <drm/drm_fbdev_dma.h>
#include <drm/drm_file.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_framebuffer.h>
#include <drm/drm_gem.h>
#include <drm/drm_gem_dma_helper.h>
#include <drm/drm_gem_framebuffer_helper.h>
#include <drm/drm_managed.h>
#include <drm/drm_modes.h>
#include <drm/drm_prime.h>
#include <drm/drm_print.h>
#include <drm/drm_probe_helper.h>
#include <drm/drm_simple_kms_helper.h>
#include <drm/drm_vblank.h>

/*
 * ztOS 0.6, 2026-12-14 (lot M5, shell 13): the DisplayPort output is built
 * only with BX_DECON_DP (make ... BX_DECON_DP=y, Kbuild), which build-boot
 * passes with the DP pieces (zdp-b1lte, drm_display_helper). Without it,
 * bx-decon is the screen driver of before, with no link to
 * drm_display_helper: a BOOT built without the DP wiring keeps its screen.
 */
#ifdef BX_DECON_DP
#include "../dp/zdp-b1lte.h"
#endif

#define DRIVER_NAME "exynos"

/* S-Boot's framebuffer (s3cfb.bootloaderfb=0xca000000 on its command line) */
#define BX_SBOOT_FB_BASE		0xca000000
#define PANEL_W				1440
#define PANEL_H				3040

/* DECON_F, 0x19030000 (cal_9820 regs-decon.h) */
/* read only (ztOS, 2026-12-04): GLOBAL_CONTROL_IDLE_STATUS, regs-decon.h
 * l.89 and l.99, as decon_reg_get_idle_status() reads it (decon_reg.c l.82) */
#define DECON_GLOBAL_CONTROL		0x0000
#define  DECON_GLOBAL_IDLE_STATUS	BIT(5)
#define DECON_SHADOW_REG_UPDATE_REQ	0x0060
#define  DECON_SHADOW_REQ_WIN(win)	BIT(win)
#define DECON_HW_SW_TRIG_CONTROL	0x0070
#define  DECON_HW_TRIG_EN		BIT(0)
#define  DECON_HW_TRIG_MASK_DECON	BIT(4)
#define DECON_DATA_PATH_CONTROL_0	0x0214
#define  DECON_WIN_EN(win)		BIT(4 * (win) + 0)
#define DECON_DATA_PATH_CONTROL_1	0x0218
#define  DECON_WIN_CHMAP(v, win)	(((v) >> (4 * (win))) & 0x7)
#define DECON_MAX_WIN			6
#define WIN_START_POSITION(win)		(0x1008 + (win) * 0x30)
#define WIN_END_POSITION(win)		(0x100c + (win) * 0x30)

/* DPU_DMA, 0x19070000: one IDMA page per channel, by DPP id */
static const u32 bx_idma_offset[DECON_MAX_WIN] = {
	0x1000, 0x6000, 0x2000, 0x5000, 0x3000, 0x4000,
};
#define IDMA_IN_CON			0x0008
#define IDMA_IMG_SIZE			0x0018	/* IDMA_SRC_SIZE: bx-pitch.h */
#define IDMA_IN_BASE_ADDR_Y		0x0040

/* DSIM0, 0x19080000 (cal_9820 regs-dsim.h, the same as the 9810's) */
#define DSIM_PHYS			0x19080000
/* read only (ztOS 0.5.1, docs/etudes/etude-luminosite.md 7.2): the D-PHY's stop
 * state of the four data lanes (LP-11, nothing in flight), regs-dsim.h l.48
 * and l.54 (cal_9820), as the S9 port waited for it
 * (patch-decon-panel-io.py b05e159 l.58-59 and l.337-338). The S10's panel
 * uses four lanes: s6e3ha9_beyond1, data_lane = <4>
 * (exynos9820-display-lcd.dtsi l.482 and l.504). Not LINK_STATUS1 bit 26
 * any more (0.4.5, 0.5): Samsung reads that bit only once the HS clock is
 * off (dsim_reg_stop, dsim_reg.c l.2264 and l.2330), which ours never is. */
#define DSIM_DPHY_STATUS		0x001c
#define  DSIM_DPHY_STOP_STATE_DAT	0xf
#define DSIM_INTSRC			0x0050
#define  DSIM_INTSRC_PH_FIFO_EMPTY	BIT(28)
#define DSIM_PKTHDR			0x0058
#define  DSIM_PKTHDR_ID(x)		((x) << 0)
#define  DSIM_PKTHDR_DATA0(x)		((x) << 8)
#define  DSIM_PKTHDR_DATA1(x)		((x) << 16)
#define DSIM_PAYLOAD			0x005c
#define MIPI_DCS_SHORT_WRITE		0x05
#define MIPI_DCS_SHORT_WRITE_PARAM	0x15
#define MIPI_DSI_DSC_PRA		0x07	/* compression mode */
#define MIPI_DSI_DSC_PPS		0x0a
#define MIPI_DCS_LONG_WRITE		0x39
#define MIPI_DCS_ENTER_SLEEP_MODE	0x10
#define MIPI_DCS_EXIT_SLEEP_MODE	0x11
#define MIPI_DCS_SET_DISPLAY_OFF	0x28
#define MIPI_DCS_SET_DISPLAY_ON		0x29
#define PANEL_SLEEP_DELAY_MS		120
#define PANEL_FRAME_DELAY_MS		20

static bool bx_panel_dcs = true;
module_param_named(panel_dcs, bx_panel_dcs, bool, 0644);
MODULE_PARM_DESC(panel_dcs, "send the panel DCS display off/on when blanking");

static bool bx_panel_sleep;
module_param_named(panel_sleep, bx_panel_sleep, bool, 0644);
MODULE_PARM_DESC(panel_sleep, "also sleep in/out, with the panel's init sequence on the way out");

/*
 * ztOS, 2026-12-03 (docs/etudes/etude-cadence.md): how long a page flip takes.
 * Clock reads only (ktime_get), no register is read or written for it.
 */
/*
 * ztOS 0.6 (line 13, rule 11): the DisplayPort output in simulation by
 * default. 1: the DECON2 pipe exists (when the DP bridge is there) but every
 * mode set on it is refused at atomic check, before any access; 0: DECON2,
 * VGRFS and the link are driven (marche D4, x13alx's agreement). Fixed at load.
 */
#ifdef BX_DECON_DP
static int bx_dp_dry = 1;
module_param_named(dp_dry, bx_dp_dry, int, 0444);
MODULE_PARM_DESC(dp_dry, "1 (default): DisplayPort mode sets refused, DECON2 never touched; 0: real");
#endif

static int bx_timing;
module_param_named(timing, bx_timing, int, 0644);
MODULE_PARM_DESC(timing, "1: every 2 s, a summary of the page flips in the kernel log");

/*
 * ztOS, 2026-12-04 (docs/etudes/etude-luminosite.md, rule 11 of the project): the
 * brightness in simulation by default. 1: each AOR packet is only logged
 * ("bl: would send B1 hh ll"), nothing goes out on the DSI; 0: sent.
 */
static bool bx_bl_dry = true;
module_param_named(bl_dry, bx_bl_dry, bool, 0644);
MODULE_PARM_DESC(bl_dry, "1 (default): brightness packets logged only, never sent to the panel");

/*
 * ztOS, 2026-12-04 (branche affichage-pitch, rule 11 of the project): the
 * line pitch in simulation by default. 1: IDMA_SRC_SIZE is never written, a
 * pitch other than S-Boot's is only logged ("pitch: would write ..."), once
 * per value; 0: written with the base address of the buffer that needs it.
 */
static bool bx_pitch_dry = true;
module_param_named(pitch_dry, bx_pitch_dry, bool, 0644);
MODULE_PARM_DESC(pitch_dry, "1 (default): the IDMA line pitch is logged only, never written");

/*
 * ztOS 0.5.1 (branche ecran-eteint-051, docs/etudes/etude-ecran-eteint.md, E1 and
 * E2; rule 11 of the project): the TE trigger, unmasked by every flip, was
 * never masked again, so DECON sent a whole frame at every TE, 60 a second,
 * screen on or off. Samsung masks it once each update is done
 * (decon_core.c l.2790, decon_reg_wait_update_done_and_mask, decon_reg.c
 * l.1987). Both in simulation by default: "te: would mask ..." only.
 * te_off_dry=0 (E1): masked once the screen is off (black frame, display off).
 * te_idle_dry=0 (E2): masked after each latch: a frame only for a new picture.
 * The write is the one the brightness already makes (bx_hw_trigger_mask).
 */
static bool bx_te_off_dry = true;
module_param_named(te_off_dry, bx_te_off_dry, bool, 0644);
MODULE_PARM_DESC(te_off_dry, "1 (default): the TE trigger is not masked when the screen is off, only logged");

static bool bx_te_idle_dry = true;
module_param_named(te_idle_dry, bx_te_idle_dry, bool, 0644);
MODULE_PARM_DESC(te_idle_dry, "1 (default): the TE trigger is not masked after each frame, only logged once");

#define BX_TIMING_PERIOD_MS	2000
#define BX_TIMING_PAUSE_US	250000	/* a longer interval is a pause, not a frame */

struct bx_flip_times {
	ktime_t start;		/* bx_flip entered */
	ktime_t programmed;	/* previous shadow update seen done, address written */
	ktime_t end;		/* latched, or given up */
};

struct bx_timing_stats {
	bool active;
	ktime_t window;		/* start of the current summary */
	ktime_t last_end;	/* latch of the previous good flip, 0 if none */
	u32 flips, failed, intervals, pauses;
	u64 w1_sum, w1_max, w2_sum, w2_max;
	u64 iv_sum, iv_min, iv_max, out_sum, out_max;
};

struct bx_decon {
	struct drm_device drm;
	struct drm_simple_display_pipe pipe;
	struct drm_connector connector;
	void __iomem *decon;
	void __iomem *dma;		/* DPU_DMA, 0x19070000 */
	void __iomem *dsim;
	unsigned int win;		/* the window S-Boot left scanning */
	unsigned int chan;		/* the IDMA channel behind it */
	bool enabled;
	bool asleep;		/* sleep in sent: the way out re-inits the panel */
	void *black_cpu;		/* one all-black frame, for display off */
	dma_addr_t black_dma;
	struct bx_timing_stats ts;	/* timing=1; flips are serialised by DRM */
	/*
	 * ztOS, 2026-12-04: the page flips (DRM commits) and the brightness
	 * (sysfs) both drive DECON's trigger and DSIM's FIFOs; this lock keeps
	 * them apart (the S9 needed the same, patch-decon-panel-lock.py).
	 * It also covers "enabled".
	 */
	struct mutex lock;
	struct backlight_device *bl;	/* "bx-panel", NULL if not registered */
	/* a level that found a frame going out, sent again (under lock) */
	struct delayed_work bl_retry;
	unsigned int bl_tries;
	/* 0.5: what the last bx_bl_wait_frame_out read, for the log (read only) */
	const char *bl_busy;	/* "DECON" or "DSIM": the wait that timed out */
	u32 bl_gc;		/* DECON GLOBAL_CONTROL */
	u32 bl_dphy;		/* DSIM DPHY_STATUS (0.5.1) */
	/* 0.5.1: levels sent anyway in a row; past BX_BL_FORCED, no more wait */
	unsigned int bl_forced;
	bool bl_nowait;
	bool te_idle_said;	/* te_idle_dry=1: "would mask" logged once */
	u32 src_size;		/* IDMA_SRC_SIZE as programmed (S-Boot's at probe) */
	u32 src_size_dry;	/* last value logged by pitch_dry=1, 0 if none */

	/* ztOS 0.6: DECON2 into the DisplayPort link (bx_dp_*), dp_lock */
	struct drm_simple_display_pipe dp_pipe;
	struct drm_bridge *dp_bridge;	/* NULL: no DisplayPort output */
	int (*dp_stream_on)(struct drm_bridge *b, const struct drm_display_mode *m);
	void (*dp_stream_off)(struct drm_bridge *b);
	int (*dp_link_dry)(struct drm_bridge *b);
	void __iomem *decon2;		/* 0x19050000 */
	void __iomem *vgrfs_dpp;	/* 0x19026000; its IDMA is dma + 0x6000 */
	struct mutex dp_lock;
	bool dp_running;
	u32 dp_saved_270;		/* DECON0 DP_CONNECTION_CONTROL before us */
};

#include "bx-bl-table.h"
#include "bx-pitch.h"

/* what S-Boot leaves, the pitch of every buffer of the panel's width */
#define BX_SRC_SIZE_PANEL	(IDMA_SRC_HEIGHT(PANEL_H) | IDMA_SRC_WIDTH(PANEL_W))

/* IDMA_SRC_SIZE for this framebuffer (accepted by bx_pipe_check) */
static u32 bx_fb_src_size(const struct drm_framebuffer *fb)
{
	u32 v = bx_src_size(fb->pitches[0], fb->format->cpp[0], PANEL_W, PANEL_H);

	return v ? v : BX_SRC_SIZE_PANEL;
}

static void __iomem *bx_chan(const struct bx_decon *priv)
{
	return priv->dma + bx_idma_offset[priv->chan];
}

static const u32 bx_formats[] = {
	DRM_FORMAT_XRGB8888,
};

/* --------------------------------------------------------------- scanout */

/* See s9p-decon.c: a quarter-millisecond poll keeps the wait for the next TE
 * (up to 16.7 ms) at 64 wake-ups a frame instead of 1600. */
#define SHADOW_POLL_US		250
#define SHADOW_TIMEOUT_US	50000

static int bx_wait_shadow_idle(struct bx_decon *priv)
{
	u32 v;

	return readl_poll_timeout(priv->decon + DECON_SHADOW_REG_UPDATE_REQ,
				  v, (v & DECON_SHADOW_REQ_WIN(priv->win)) == 0,
				  SHADOW_POLL_US, SHADOW_TIMEOUT_US);
}

static void bx_hw_trigger_unmask(struct bx_decon *priv)
{
	u32 v;

	/* read-modify-write: uniLoader's 0x1281 and S-Boot's bits stay */
	v = readl_relaxed(priv->decon + DECON_HW_SW_TRIG_CONTROL);
	v |= DECON_HW_TRIG_EN;
	v &= ~DECON_HW_TRIG_MASK_DECON;
	writel_relaxed(v, priv->decon + DECON_HW_SW_TRIG_CONTROL);
}

/*
 * ztOS, 2026-12-04: the other half (s9p_hw_trigger_mask in the S9's
 * s9p-decon-backlight.patch): hold the TE trigger off. A frame transfer
 * shares DSIM's FIFOs, and a panel command sent during one is dropped (about
 * one write in thirty landed on the S9 without it). Samsung's driver masks
 * the trigger around its panel sequences too. Read-modify-write, like unmask.
 */
static void bx_hw_trigger_mask(struct bx_decon *priv)
{
	u32 v;

	v = readl_relaxed(priv->decon + DECON_HW_SW_TRIG_CONTROL);
	v |= DECON_HW_TRIG_EN | DECON_HW_TRIG_MASK_DECON;
	writel_relaxed(v, priv->decon + DECON_HW_SW_TRIG_CONTROL);
}

/* 0.5.1: whether the TE trigger is masked now (a read) */
static bool bx_hw_trigger_is_masked(struct bx_decon *priv)
{
	return readl_relaxed(priv->decon + DECON_HW_SW_TRIG_CONTROL) & DECON_HW_TRIG_MASK_DECON;
}

/*
 * 0.5.1, E1: the screen is off (black frame latched, display off sent): no
 * more frames until the next flip, which unmasks (bx_program_address).
 * te_off_dry=1: logged only.
 */
static void bx_te_screen_off(struct bx_decon *priv)
{
	if (READ_ONCE(bx_te_off_dry)) {
		dev_info(priv->drm.dev, "te: would mask the TE trigger now the screen is off (te_off_dry=1)\n");
		return;
	}
	bx_hw_trigger_mask(priv);
	dev_dbg(priv->drm.dev, "te: TE trigger masked, screen off\n");
}

/*
 * 0.5.1, E2: a flip has latched (the frame is on its way): no further frame
 * until the next flip, as Samsung does after each update. A command mode
 * panel keeps showing the last frame it got. te_idle_dry=1: logged once.
 */
static void bx_te_idle(struct bx_decon *priv)
{
	if (READ_ONCE(bx_te_idle_dry)) {
		if (!priv->te_idle_said)
			dev_info(priv->drm.dev, "te: would mask the TE trigger after each frame (te_idle_dry=1): a frame only for a new picture\n");
		priv->te_idle_said = true;
		return;
	}
	bx_hw_trigger_mask(priv);
}

/*
 * ztOS, 2026-12-04: the buffer's line pitch, before its base address and in
 * the same shadow update, as Samsung's decon_set_dpp_config does
 * (decon_core.c l.1892: DPP_WIN_CONFIG at l.1962 runs
 * dpp_reg_configure_params, dpp_reg.c l.1085, which writes the coordinates,
 * IDMA_SRC_SIZE included, l.1102, then the base address, l.1108; the shadow
 * update request follows, decon_core.c l.2240). Written only when it
 * changes; pitch_dry=1: logged, never written.
 */
static void bx_program_pitch(struct bx_decon *priv, u32 src_size)
{
	if (src_size == priv->src_size)
		return;
	if (READ_ONCE(bx_pitch_dry)) {
		if (src_size != priv->src_size_dry)
			dev_info(priv->drm.dev,
				 "pitch: would write IDMA_SRC_SIZE %08x (%u pixels a line, now %08x; pitch_dry=1)\n",
				 src_size, src_size & 0xffff, priv->src_size);
		priv->src_size_dry = src_size;
		return;
	}
	writel_relaxed(src_size, bx_chan(priv) + IDMA_SRC_SIZE);
	dev_dbg(priv->drm.dev, "pitch: IDMA_SRC_SIZE %08x -> %08x\n",
		priv->src_size, src_size);
	priv->src_size = src_size;
}

static void bx_program_address(struct bx_decon *priv, dma_addr_t addr,
			       u32 src_size)
{
	bx_program_pitch(priv, src_size);
	writel_relaxed((u32)addr, bx_chan(priv) + IDMA_IN_BASE_ADDR_Y);
	wmb();
	writel_relaxed(readl_relaxed(priv->decon + DECON_SHADOW_REG_UPDATE_REQ) |
		       DECON_SHADOW_REQ_WIN(priv->win),
		       priv->decon + DECON_SHADOW_REG_UPDATE_REQ);
	bx_hw_trigger_unmask(priv);
}

/* program a buffer and wait until DECON reads it: 0 once latched;
 * t, when given, gets the time of each step */
static int bx_flip_timed(struct bx_decon *priv, dma_addr_t addr, u32 src_size,
			 struct bx_flip_times *t)
{
	int ret = 0;

	if (t)
		t->start = ktime_get();
	if (bx_wait_shadow_idle(priv)) {
		drm_err_ratelimited(&priv->drm, "previous shadow update stuck, flip skipped\n");
		ret = -ETIMEDOUT;
		goto out;
	}
	if (t)
		t->programmed = ktime_get();
	bx_program_address(priv, addr, src_size);
	if (bx_wait_shadow_idle(priv)) {
		drm_err_ratelimited(&priv->drm, "flip did not latch within 50 ms\n");
		ret = -ETIMEDOUT;
	} else {
		bx_te_idle(priv);	/* 0.5.1, E2: one frame for this picture */
	}
out:
	if (t) {
		t->end = ktime_get();
		if (ret == -ETIMEDOUT && !t->programmed)
			t->programmed = t->end;
	}
	return ret;
}

static int bx_flip(struct bx_decon *priv, dma_addr_t addr, u32 src_size)
{
	return bx_flip_timed(priv, addr, src_size, NULL);
}

/* ------------------------------------------------------------- timing=1 */

static u64 bx_us(ktime_t from, ktime_t to)
{
	s64 us = ktime_us_delta(to, from);

	return us > 0 ? us : 0;
}

static void bx_timing_report(struct bx_decon *priv, ktime_t now)
{
	struct bx_timing_stats *s = &priv->ts;
	u32 n = s->flips - s->failed;

	dev_info_ratelimited(priv->drm.dev,
		"timing: %u flips in %llu ms, %u failed; wait 1 (previous update) avg %llu max %llu us; "
		"wait 2 (latch) avg %llu max %llu us; interval avg %llu min %llu max %llu us over %u, %u pauses; "
		"outside the driver avg %llu max %llu us\n",
		s->flips, div_u64(bx_us(s->window, now), 1000), s->failed,
		n ? div_u64(s->w1_sum, n) : 0, s->w1_max,
		n ? div_u64(s->w2_sum, n) : 0, s->w2_max,
		s->intervals ? div_u64(s->iv_sum, s->intervals) : 0,
		s->intervals ? s->iv_min : 0, s->iv_max, s->intervals, s->pauses,
		s->intervals ? div_u64(s->out_sum, s->intervals) : 0, s->out_max);
}

/*
 * One flip into the summary. Interval: from one latch to the next, the
 * cadence the panel shows. Outside the driver: from the previous latch to
 * this flip's start, i.e. the event going out, the client drawing and
 * committing, DRM's commit work. Over BX_TIMING_PAUSE_US it is a pause
 * (nothing was moving) and is only counted.
 */
static void bx_timing_add(struct bx_decon *priv, const struct bx_flip_times *t,
			  int ret)
{
	struct bx_timing_stats *s = &priv->ts;
	u64 w1, w2, iv, out;
	ktime_t last;

	if (!s->active) {
		memset(s, 0, sizeof(*s));
		s->active = true;
		s->window = t->start;
	}
	s->flips++;
	if (ret) {
		s->failed++;
		s->last_end = 0;
	} else {
		w1 = bx_us(t->start, t->programmed);
		w2 = bx_us(t->programmed, t->end);
		s->w1_sum += w1;
		s->w1_max = max(s->w1_max, w1);
		s->w2_sum += w2;
		s->w2_max = max(s->w2_max, w2);
		if (s->last_end) {
			iv = bx_us(s->last_end, t->end);
			out = bx_us(s->last_end, t->start);
			if (iv > BX_TIMING_PAUSE_US) {
				s->pauses++;
			} else {
				s->intervals++;
				s->iv_sum += iv;
				s->iv_max = max(s->iv_max, iv);
				s->iv_min = s->intervals == 1 ? iv : min(s->iv_min, iv);
				s->out_sum += out;
				s->out_max = max(s->out_max, out);
			}
		}
		s->last_end = t->end;
	}
	if (ktime_ms_delta(t->end, s->window) >= BX_TIMING_PERIOD_MS) {
		bx_timing_report(priv, t->end);
		/* the next window goes on from this latch */
		last = s->last_end;
		memset(s, 0, sizeof(*s));
		s->active = true;
		s->window = t->end;
		s->last_end = last;
	}
}

/*
 * One DSI packet through DSIM's FIFOs (s9p-decon.c; dsim_write_data in
 * Samsung's dpu20): a long one goes into the payload FIFO four bytes a word,
 * then its header carries the length.
 */
static void bx_dsi_pkt(struct bx_decon *priv, u8 id, const u8 *buf, size_t len)
{
	u32 v, d0 = buf[0], d1 = len > 1 ? buf[1] : 0;
	size_t i;

	if (!priv->dsim || !bx_panel_dcs)
		return;
	writel_relaxed(DSIM_INTSRC_PH_FIFO_EMPTY, priv->dsim + DSIM_INTSRC);
	if (id == MIPI_DSI_DSC_PPS || id == MIPI_DCS_LONG_WRITE) {
		for (i = 0; i < len; i += 4) {
			v = buf[i];
			if (i + 1 < len)
				v |= buf[i + 1] << 8;
			if (i + 2 < len)
				v |= buf[i + 2] << 16;
			if (i + 3 < len)
				v |= buf[i + 3] << 24;
			writel_relaxed(v, priv->dsim + DSIM_PAYLOAD);
		}
		d0 = len & 0xff;
		d1 = len >> 8;
	}
	writel_relaxed(DSIM_PKTHDR_ID(id) | DSIM_PKTHDR_DATA0(d0) |
		       DSIM_PKTHDR_DATA1(d1), priv->dsim + DSIM_PKTHDR);
	if (readl_poll_timeout(priv->dsim + DSIM_INTSRC, v,
			       v & DSIM_INTSRC_PH_FIFO_EMPTY, 10, 20000))
		dev_warn_once(priv->drm.dev, "panel did not take packet %02x %02x (INTSRC=%08x)\n",
			      id, buf[0], v);
}

/* a DCS write, short or long by its length, as Samsung's panel driver picks */
static void bx_dcs_write(struct bx_decon *priv, const u8 *buf, size_t len)
{
	bx_dsi_pkt(priv, len == 1 ? MIPI_DCS_SHORT_WRITE :
		   len == 2 ? MIPI_DCS_SHORT_WRITE_PARAM : MIPI_DCS_LONG_WRITE, buf, len);
}

#define bx_seq(priv, ...) do { \
	static const u8 b_[] = { __VA_ARGS__ }; \
	bx_dcs_write(priv, b_, sizeof(b_)); \
} while (0)

static void bx_dcs(struct bx_decon *priv, u8 command)
{
	bx_dcs_write(priv, &command, 1);
}

/*
 * S6E3HA9 on beyondx at 1440x3040, from Samsung's
 * panel/s6e3ha9/s6e3ha9_beyondx_a3_s0_panel.h (init_cmdtbl, the 1440x3040
 * rows of its dsc/pps/scaler/caset/paset maps). Sleep in loses the DSC and
 * the window, which is what left the dashes at the bottom before.
 */
static const u8 bx_pps[128] = {
	0x11, 0x00, 0x00, 0x89, 0x30, 0x80, 0x0B, 0xE0,
	0x05, 0xA0, 0x00, 0x28, 0x02, 0xD0, 0x02, 0xD0,
	0x02, 0x00, 0x02, 0x68, 0x00, 0x20, 0x04, 0x6C,
	0x00, 0x0A, 0x00, 0x0C, 0x02, 0x77, 0x01, 0xE9,
	0x18, 0x00, 0x10, 0xF0, 0x03, 0x0C, 0x20, 0x00,
	0x06, 0x0B, 0x0B, 0x33, 0x0E, 0x1C, 0x2A, 0x38,
	0x46, 0x54, 0x62, 0x69, 0x70, 0x77, 0x79, 0x7B,
	0x7D, 0x7E, 0x01, 0x02, 0x01, 0x00, 0x09, 0x40,
	0x09, 0xBE, 0x19, 0xFC, 0x19, 0xFA, 0x19, 0xF8,
	0x1A, 0x38, 0x1A, 0x78, 0x1A, 0xB6, 0x2A, 0xF6,
	0x2B, 0x34, 0x2B, 0x74, 0x3B, 0x74, 0x6B, 0xF4,
};

#define KEY1_ON(p)	bx_seq(p, 0x9F, 0xA5, 0xA5)
#define KEY1_OFF(p)	bx_seq(p, 0x9F, 0x5A, 0x5A)
#define KEY2_ON(p)	bx_seq(p, 0xF0, 0x5A, 0x5A)
#define KEY2_OFF(p)	bx_seq(p, 0xF0, 0xA5, 0xA5)
#define KEY3_ON(p)	bx_seq(p, 0xFC, 0x5A, 0x5A)
#define KEY3_OFF(p)	bx_seq(p, 0xFC, 0xA5, 0xA5)

static void bx_panel_init(struct bx_decon *priv)
{
	static const u8 dsc_on = 0x01;

	KEY1_ON(priv);
	bx_dsi_pkt(priv, MIPI_DSI_DSC_PRA, &dsc_on, 1);
	bx_dsi_pkt(priv, MIPI_DSI_DSC_PPS, bx_pps, sizeof(bx_pps));
	KEY1_OFF(priv);
	bx_dcs(priv, MIPI_DCS_EXIT_SLEEP_MODE);
	msleep(PANEL_SLEEP_DELAY_MS);
	KEY2_ON(priv);
	bx_seq(priv, 0xBA, 0x01, 0x26, 0x08, 0x08, 0xF3);	/* scaler off */
	KEY2_OFF(priv);
	bx_seq(priv, 0x2A, 0x00, 0x00, 0x05, 0x9F);		/* columns 0..1439 */
	bx_seq(priv, 0x2B, 0x00, 0x00, 0x0B, 0xDF);		/* rows 0..3039 */
	KEY1_ON(priv);
	bx_seq(priv, 0x1A, 0x1F, 0x00, 0x00, 0x00, 0x00);	/* set area */
	bx_seq(priv, 0x35, 0x00);				/* TE on */
	KEY1_OFF(priv);
	KEY2_ON(priv);
	bx_seq(priv, 0xED, 0x04, 0x4C);				/* err_fg */
	KEY3_ON(priv);
	bx_seq(priv, 0xC5, 0x0D, 0x10, 0xB4, 0x3E, 0x01);	/* ffc */
	KEY3_OFF(priv);
	bx_seq(priv, 0xB9, 0x01, 0xB0, 0xE1, 0x09, 0x00, 0x00, 0x00, 0x11, 0x03);
	bx_seq(priv, 0xF6, 0x43);				/* isc */
	bx_seq(priv, 0x86, 0x01, 0x08, 0x10, 0x21, 0x11, 0x42, 0x01, 0x00,
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00);	/* stm */
	KEY2_OFF(priv);
	/* not Samsung's gamma mode 1 (B1 00 01 00 01 00 00): without the
	 * brightness sequence after it the panel came up red and dim */
}

/*
 * Sleep out reloads the panel's registers from its own memory (upstream's
 * s9p-decon, the same on the S9's S6E3HA8), brightness included.
 * One AOR (B1 hh ll), latched by gamma update (F7 03). Samsung's default is
 * B1 00 14, the brightest normal level. ztOS, 2026-12-04: the value is the
 * caller's, and one outside Samsung's range for this S10
 * ([BX_AOR_BRIGHTEST, BX_AOR_DARKEST], bx-bl-table.h) is never sent.
 */
static int bx_panel_brightness(struct bx_decon *priv, u16 aor)
{
	u8 b1[3] = { 0xB1, aor >> 8, aor & 0xff };

	if (aor < BX_AOR_BRIGHTEST || aor > BX_AOR_DARKEST) {
		dev_err(priv->drm.dev, "bl: AOR %#06x outside [%#06x, %#06x], not sent\n",
			aor, BX_AOR_BRIGHTEST, BX_AOR_DARKEST);
		return -ERANGE;
	}
	KEY2_ON(priv);
	bx_dcs_write(priv, b1, sizeof(b1));
	bx_seq(priv, 0xF7, 0x03);
	KEY2_OFF(priv);
	return 0;
}

/* the AOR of the backlight's current level; Samsung's default without one */
static u16 bx_bl_aor(struct bx_decon *priv)
{
	int level = priv->bl ? priv->bl->props.brightness : BX_BL_LEVELS - 1;

	if (level < 0 || level >= BX_BL_LEVELS)
		return BX_AOR_DARKEST + 1;	/* refused by bx_panel_brightness */
	return bx_aor[level];
}

/*
 * ztOS, 2026-12-04: the current level to the panel, screen on, priv->lock
 * held. The TE trigger is masked around the packets, once the last shadow
 * update is done, then unmasked (docs/etudes/etude-luminosite.md, section 3, 2).
 * bl_dry=1: only the log line, no register touched at all.
 *
 * 2026-12-04 (luminosite-2): the shadow update done only means DECON has
 * latched the last flip, which is when a frame starts going out; the lock is
 * handed over at exactly that moment by a flip. So the frame itself must have
 * gone too: DECON idle, then DSIM's command mode idle (both read only). The
 * S9 port's patch-decon-panel-io.py (b05e159 l.317-341) read the same DECON
 * bit, but for DSIM the data lanes' stop state (DSIM_DPHY_STATUS 0x1c, bits
 * 3:0), not LINK_STATUS1; Samsung reads LINK_STATUS1 bit 26 only after the
 * HS clock is off (dsim_reg.c l.2264, l.2330, cal_9820). The trigger is
 * masked, so no new frame starts meanwhile; a transfer is well under one
 * frame (16.7 ms). Still busy after 17 ms: nothing is sent, -EBUSY, and the
 * caller sends the level again later (bx_bl_retry_work).
 *
 * ztOS 0.5 (branche systeme-05): on the phone (0.4.5) every level ended in
 * "a frame was going out 25 times running": one of the two waits never
 * succeeds there. The values both registers held are kept (bl_gc, bl_ls1;
 * LINK_STATUS1 is also read once when DECON timed out) for the log of the
 * 25th try, and that try sends anyway (force), as 0.4.4 did (L1 to L4
 * passed then). Read only, as before: no new register written (rule 11).
 *
 * ztOS 0.5.1 (branche luminosite-051, docs/etudes/etude-luminosite.md 7.2): the
 * slider still lagged by about a second. Each busy try held the lock with
 * the trigger masked for up to 22 ms (no frame went out), and every new
 * level (one every 16 ms under a finger) started the count of 25 again, so
 * nothing went until the finger was lifted, then 25 x 25 ms later. Now:
 * DSIM's wait is the data lanes' stop state (above); a level that comes
 * while one is waiting rides on that retry (bx_bl_try); 3 tries, then the
 * level goes anyway; and after BX_BL_FORCED levels sent anyway in a row the
 * wait is given up for good (bl_nowait, logged once with the registers):
 * levels then go at once, as in 0.4.4. Still read only.
 */
#define BX_BL_RETRY_MS	20
#define BX_BL_TRIES	3
#define BX_BL_FORCED	2

static int bx_bl_wait_frame_out(struct bx_decon *priv)
{
	u32 v;
	int ret;

	priv->bl_busy = NULL;
	priv->bl_dphy = 0;
	ret = readl_poll_timeout(priv->decon + DECON_GLOBAL_CONTROL, v,
				 v & DECON_GLOBAL_IDLE_STATUS, 20, 17000);
	priv->bl_gc = v;
	if (ret) {
		priv->bl_busy = "DECON";
		if (priv->dsim)
			priv->bl_dphy = readl_relaxed(priv->dsim + DSIM_DPHY_STATUS);
		return -EBUSY;
	}
	if (!priv->dsim)
		return 0;
	ret = readl_poll_timeout(priv->dsim + DSIM_DPHY_STATUS, v,
				 (v & DSIM_DPHY_STOP_STATE_DAT) == DSIM_DPHY_STOP_STATE_DAT,
				 10, 5000);
	priv->bl_dphy = v;
	if (ret) {
		priv->bl_busy = "DSIM";
		return -EBUSY;
	}
	return 0;
}

/* force (0.5): sent without waiting for the frame, as 0.4.4: the last try,
 * or every level once the wait is given up (0.5.1, bl_nowait) */
static int bx_bl_send(struct bx_decon *priv, bool force)
{
	u16 aor = bx_bl_aor(priv);
	bool was_masked;
	int ret;

	lockdep_assert_held(&priv->lock);
	if (READ_ONCE(bx_bl_dry)) {
		dev_info_ratelimited(priv->drm.dev,
				     "bl: would send B1 %02x %02x, F7 03 (level %d, bl_dry=1)\n",
				     aor >> 8, aor & 0xff,
				     priv->bl ? priv->bl->props.brightness : -1);
		return 0;
	}
	if (aor < BX_AOR_BRIGHTEST || aor > BX_AOR_DARKEST)
		return bx_panel_brightness(priv, aor);	/* refuses and logs */
	/* 0.5.1: left as found (masked by E1 or E2 stays masked) */
	was_masked = bx_hw_trigger_is_masked(priv);
	bx_hw_trigger_mask(priv);
	if (bx_wait_shadow_idle(priv)) {
		dev_err_ratelimited(priv->drm.dev, "bl: shadow update stuck, AOR not sent\n");
		ret = -ETIMEDOUT;
	} else if (!force && bx_bl_wait_frame_out(priv)) {
		ret = -EBUSY;	/* a frame still going out: nothing sent */
	} else {
		if (!force)
			priv->bl_forced = 0;	/* the wait works: count again */
		ret = bx_panel_brightness(priv, aor);
		dev_dbg(priv->drm.dev, "bl: sent B1 %02x %02x\n", aor >> 8, aor & 0xff);
	}
	if (!was_masked)
		bx_hw_trigger_unmask(priv);
	return ret;
}

static void bx_panel_down(struct bx_decon *priv)
{
	bx_dcs(priv, MIPI_DCS_SET_DISPLAY_OFF);
	if (!bx_panel_dcs || !bx_panel_sleep)
		return;
	msleep(PANEL_FRAME_DELAY_MS);
	KEY1_ON(priv);
	bx_dcs(priv, MIPI_DCS_ENTER_SLEEP_MODE);
	KEY1_OFF(priv);
	priv->asleep = true;
	msleep(PANEL_SLEEP_DELAY_MS);
}

/*
 * After a sleep the panel's frame memory holds noise (the white flash), so
 * as upstream does: sleep out, let a frame of the client's buffer go out,
 * brightness, and only then display on. Without the sleep too the frame
 * goes out first: display on before it showed white stripes for a moment
 * when the screen came back on (2026-10-19, at the lock screen).
 *
 * ztOS, 2026-12-04: the level set while the screen was off goes out after
 * display on (docs/etudes/etude-luminosite.md, section 3, 4); after a sleep, the
 * brightness right after init already carries it (Samsung's default instead
 * while bl_dry=1, as before).
 */
static void bx_panel_up(struct bx_decon *priv, dma_addr_t addr, u32 src_size)
{
	if (bx_panel_dcs && bx_panel_sleep && priv->asleep) {
		bx_panel_init(priv);
		bx_flip(priv, addr, src_size);
		msleep(PANEL_FRAME_DELAY_MS);
		bx_panel_brightness(priv, READ_ONCE(bx_bl_dry) ? BX_AOR_BRIGHTEST : bx_bl_aor(priv));
		priv->asleep = false;
		bx_dcs(priv, MIPI_DCS_SET_DISPLAY_ON);
		return;
	}
	if (!bx_flip(priv, addr, src_size) && bx_panel_dcs)
		msleep(2 * PANEL_FRAME_DELAY_MS);	/* into the panel's memory */
	bx_dcs(priv, MIPI_DCS_SET_DISPLAY_ON);
	/* a frame going out (luminosite-2): sent again once "enabled" is set */
	if (priv->bl && bx_panel_dcs && !backlight_is_blank(priv->bl) &&
	    bx_bl_send(priv, priv->bl_nowait) == -EBUSY)
		mod_delayed_work(system_wq, &priv->bl_retry, msecs_to_jiffies(BX_BL_RETRY_MS));
}

/* ----------------------------------------------------------------- pipe */

static void bx_send_event(struct drm_crtc *crtc)
{
	unsigned long flags;

	if (!crtc->state->event)
		return;
	spin_lock_irqsave(&crtc->dev->event_lock, flags);
	drm_crtc_send_vblank_event(crtc, crtc->state->event);
	crtc->state->event = NULL;
	spin_unlock_irqrestore(&crtc->dev->event_lock, flags);
}

static void bx_pipe_enable(struct drm_simple_display_pipe *pipe,
			   struct drm_crtc_state *crtc_state,
			   struct drm_plane_state *plane_state)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, pipe);
	dma_addr_t addr = to_drm_gem_dma_obj(plane_state->fb->obj[0])->dma_addr;

	mutex_lock(&priv->lock);
	/* flips the buffer, then display on */
	bx_panel_up(priv, addr, bx_fb_src_size(plane_state->fb));
	priv->enabled = true;
	mutex_unlock(&priv->lock);
	bx_send_event(&pipe->crtc);
}

/*
 * A command-mode panel keeps showing the last frame it got, so display off
 * first sends an all-black one (on AMOLED black pixels do not emit), then,
 * when switched on, the DCS display off and sleep. The black frame stays
 * programmed: the client's old buffer goes back to it once the output is
 * off and is drawn into on the way back on (enable flips its own buffer).
 */
static void bx_pipe_disable(struct drm_simple_display_pipe *pipe)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, pipe);

	mutex_lock(&priv->lock);
	priv->enabled = false;
	if (priv->black_cpu && !bx_flip(priv, priv->black_dma, BX_SRC_SIZE_PANEL)) {
		msleep(PANEL_FRAME_DELAY_MS + 30);	/* one frame leaves */
		bx_panel_down(priv);
		bx_te_screen_off(priv);	/* 0.5.1, E1: no more frames */
	}
	mutex_unlock(&priv->lock);
	bx_send_event(&pipe->crtc);
}

static void bx_pipe_update(struct drm_simple_display_pipe *pipe,
			   struct drm_plane_state *old_state)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, pipe);
	struct drm_framebuffer *fb = pipe->plane.state->fb;

	/* the event goes out once DECON reads the new buffer, not before:
	 * otherwise the old one is handed back and drawn into while scanned */
	mutex_lock(&priv->lock);
	if (fb && priv->enabled && fb != old_state->fb) {
		dma_addr_t addr = to_drm_gem_dma_obj(fb->obj[0])->dma_addr;
		u32 src_size = bx_fb_src_size(fb);

		if (READ_ONCE(bx_timing) == 1) {
			struct bx_flip_times t = { 0 };
			int ret = bx_flip_timed(priv, addr, src_size, &t);

			bx_timing_add(priv, &t, ret);
		} else {
			priv->ts.active = false;
			bx_flip(priv, addr, src_size);
		}
	}
	mutex_unlock(&priv->lock);
	bx_send_event(&pipe->crtc);
}

/*
 * ztOS, 2026-12-04 (branche affichage-pitch): only what DECON can scan out
 * as programmed. The base address is the buffer's own (offset 0), and its
 * pitch must fit IDMA_SRC_SIZE (bx_src_size, bx-pitch.h). The width is
 * already 1440 (mode_config.min_width/max_width) and the format XRGB8888.
 * Nothing is read or written here. With pitch_dry=1 a pitch other than 5760
 * is still accepted, and shown as before (sheared): only logged at the flip.
 */
static int bx_pipe_check(struct drm_simple_display_pipe *pipe,
			 struct drm_plane_state *plane_state,
			 struct drm_crtc_state *crtc_state)
{
	const struct drm_framebuffer *fb = plane_state->fb;

	if (!fb)
		return 0;
	/* ztOS 0.6: what mode_config forced alone before the DisplayPort output */
	if (fb->width != PANEL_W || fb->height != PANEL_H)
		return -EINVAL;
	if (fb->offsets[0]) {
		drm_dbg_kms(pipe->crtc.dev, "fb offset %u refused: DECON reads from the buffer's start\n",
			    fb->offsets[0]);
		return -EINVAL;
	}
	if (!bx_src_size(fb->pitches[0], fb->format->cpp[0], PANEL_W, PANEL_H)) {
		drm_dbg_kms(pipe->crtc.dev, "fb pitch %u refused: not %u to %u pixels of %u bytes\n",
			    fb->pitches[0], PANEL_W, BX_SRC_F_W_MAX, fb->format->cpp[0]);
		return -EINVAL;
	}
	return 0;
}

static const struct drm_simple_display_pipe_funcs bx_pipe_funcs = {
	.check = bx_pipe_check,
	.enable = bx_pipe_enable,
	.disable = bx_pipe_disable,
	.update = bx_pipe_update,
};

/* ------------------------------------------------------------- connector */

static int bx_get_modes(struct drm_connector *connector)
{
	struct drm_display_mode *mode;

	mode = drm_cvt_mode(connector->dev, PANEL_W, PANEL_H, 60, false, false, false);
	if (!mode)
		return 0;
	mode->type |= DRM_MODE_TYPE_DRIVER | DRM_MODE_TYPE_PREFERRED;
	drm_mode_set_name(mode);
	drm_mode_probed_add(connector, mode);

	/*
	 * ztOS, 2026-12-04: the S10's own panel, 66 x 140 mm (6.1 inch,
	 * 1440x3040 at about 554 ppi), not the S10 5G's 72 x 153 of beyondx.
	 * Samsung: s6e3ha9_beyond1, size = <66 140>
	 * (exynos9820-display-lcd.dtsi l.482-485, lcd_info of
	 * exynos9820-beyond1lte_common.dtsi l.1164); the live DT on this phone
	 * says the same (releves/06-live.dts: s6e3ha9_beyond1,
	 * size = <0x42 0x8c>, phandle 0x324 = dsim's lcd_info).
	 */
	connector->display_info.width_mm = 66;
	connector->display_info.height_mm = 140;
	return 1;
}

/* ------------------------------------------------------------- backlight */

/*
 * ztOS, 2026-12-04 (docs/etudes/etude-luminosite.md, section 3): "bx-panel", levels
 * 0 (dimmest, AOR 0x0BC9) to BX_BL_LEVELS - 1 (Samsung's default, 0x0014).
 * A level outside is refused by the backlight core (-EINVAL), and here too.
 * Screen off or blanked: nothing is sent, the level goes out at display on.
 *
 * 2026-12-04 (luminosite-2): a level that found a frame going out (-EBUSY)
 * is sent again 20 ms later, always the newest one (props.brightness), up to
 * BX_BL_TRIES times in a row; a newer level starts the count again. The
 * writer is not made to wait for it, nor told: the level is taken.
 *
 * 0.5: the BX_BL_TRIES-th busy try logs what the two registers held and
 * sends the level anyway (bx_bl_send force), as 0.4.4 always did.
 *
 * 0.5.1: a level set while a retry is already waiting changes nothing here:
 * that retry sends the newest level (props.brightness) and the count goes
 * on (a slider gave one level every 16 ms, each restarting 25 tries that
 * held the frames back). After BX_BL_FORCED levels sent anyway in a row,
 * bl_nowait: no more waiting, every level at once (0.4.4).
 */
static void bx_bl_try(struct bx_decon *priv, bool again)
{
	int ret = 0;

	lockdep_assert_held(&priv->lock);
	if (!again) {
		if (delayed_work_pending(&priv->bl_retry))
			return;		/* the waiting retry sends this level */
		priv->bl_tries = 0;
	}
	if (priv->enabled && !backlight_is_blank(priv->bl))
		ret = bx_bl_send(priv, priv->bl_nowait);
	if (ret != -EBUSY) {
		priv->bl_tries = 0;
		return;
	}
	if (++priv->bl_tries < BX_BL_TRIES) {
		mod_delayed_work(system_wq, &priv->bl_retry, msecs_to_jiffies(BX_BL_RETRY_MS));
		return;
	}
	if (++priv->bl_forced >= BX_BL_FORCED && !priv->bl_nowait) {
		priv->bl_nowait = true;
		dev_warn(priv->drm.dev,
			 "bl: the end of a frame was not seen for %u levels running (%s busy; GLOBAL_CONTROL %08x, DPHY_STATUS %08x): levels go out without waiting from now on, as in 0.4.4\n",
			 priv->bl_forced, priv->bl_busy ? priv->bl_busy : "?",
			 priv->bl_gc, priv->bl_dphy);
	} else {
		dev_warn_ratelimited(priv->drm.dev,
				     "bl: a frame was going out %u times running (%s busy; GLOBAL_CONTROL %08x, DPHY_STATUS %08x), level %d sent anyway\n",
				     priv->bl_tries, priv->bl_busy ? priv->bl_busy : "?",
				     priv->bl_gc, priv->bl_dphy, priv->bl->props.brightness);
	}
	priv->bl_tries = 0;
	bx_bl_send(priv, true);
}

static void bx_bl_retry_work(struct work_struct *work)
{
	struct bx_decon *priv = container_of(to_delayed_work(work), struct bx_decon, bl_retry);

	mutex_lock(&priv->lock);
	bx_bl_try(priv, true);
	mutex_unlock(&priv->lock);
}

static int bx_bl_update(struct backlight_device *bl)
{
	struct bx_decon *priv = bl_get_data(bl);

	if (bl->props.brightness < 0 || bl->props.brightness >= BX_BL_LEVELS)
		return -EINVAL;
	mutex_lock(&priv->lock);
	bx_bl_try(priv, false);
	mutex_unlock(&priv->lock);
	return 0;
}

static const struct backlight_ops bx_bl_ops = {
	.options = BL_CORE_SUSPENDRESUME,
	.update_status = bx_bl_update,
};

static void bx_bl_retry_cancel(void *data)
{
	struct bx_decon *priv = data;

	cancel_delayed_work_sync(&priv->bl_retry);
}

/* no write at registration: S-Boot's brightness is taken as the top level */
static void bx_backlight_init(struct bx_decon *priv, struct device *dev)
{
	struct backlight_properties props = {
		.type = BACKLIGHT_RAW,
		.max_brightness = BX_BL_LEVELS - 1,
		.brightness = BX_BL_LEVELS - 1,
		.scale = BACKLIGHT_SCALE_NON_LINEAR,
	};
	struct backlight_device *bl;

	INIT_DELAYED_WORK(&priv->bl_retry, bx_bl_retry_work);
	bl = devm_backlight_device_register(dev, "bx-panel", dev, priv,
					    &bx_bl_ops, &props);
	if (IS_ERR(bl)) {
		dev_warn(dev, "no backlight device: %pe\n", bl);
		return;
	}
	priv->bl = bl;
	/* added after bx-panel, so undone before it: no retry runs once it is
	 * gone (there is no unbind here anyway: suppress_bind_attrs) */
	if (devm_add_action_or_reset(dev, bx_bl_retry_cancel, priv))
		dev_warn(dev, "bl: the retry is not cancelled at removal\n");
	dev_info(dev, "backlight bx-panel: %d levels by AOR alone, bl_dry=%d\n",
		 BX_BL_LEVELS, READ_ONCE(bx_bl_dry));
}

static enum drm_connector_status bx_detect(struct drm_connector *connector, bool force)
{
	return connector_status_connected;
}

static const struct drm_connector_helper_funcs bx_conn_help = {
	.get_modes = bx_get_modes,
};

static const struct drm_connector_funcs bx_conn_funcs = {
	.reset = drm_atomic_helper_connector_reset,
	.detect = bx_detect,
	.fill_modes = drm_helper_probe_single_connector_modes,
	.destroy = drm_connector_cleanup,
	.atomic_duplicate_state = drm_atomic_helper_connector_duplicate_state,
	.atomic_destroy_state = drm_atomic_helper_connector_destroy_state,
};

/* ------------------------------------------------------------- drm device */

static const struct drm_mode_config_funcs bx_mode_funcs = {
	.fb_create = drm_gem_fb_create,
	.atomic_check = drm_atomic_helper_check,
	.atomic_commit = drm_atomic_helper_commit,
};

/* DEFINE_DRM_GEM_FOPS, plus fdinfo (as panfrost_drv.c does) */
static const struct file_operations bx_fops = {
	.owner = THIS_MODULE,
	DRM_GEM_FOPS,
	.show_fdinfo = drm_show_fdinfo,
};

/*
 * ztOS, 2026-12-03 (docs/etudes/etude-cadence.md, 8): only this device's own
 * buffers are imported. DECON has no IOMMU here and takes a 32-bit address
 * (IDMA_IN_BASE_ADDR_Y): it scans out one physically contiguous piece of
 * memory below 4 GiB, which is what its dumb buffers are (CMA). Mesa's
 * Panfrost, under kmsro, offers every DMA-BUF it imports to this device
 * (pan_resource.c, "failure is expected"); those are Panfrost's shmem pages,
 * in 2 MiB folios mostly above 4 GiB, so mapping them for this device fell
 * to swiotlb, which bounces at most 256 KiB at a time ("swiotlb buffer is
 * full (sz: 2097152 ...)"), and the import failed anyway. Now they are
 * turned away before any attachment or mapping.
 */
static unsigned int bx_foreign;
module_param_named(foreign, bx_foreign, uint, 0444);
MODULE_PARM_DESC(foreign, "other drivers' buffers turned away (read only)");

static struct drm_gem_object *bx_gem_prime_import(struct drm_device *drm,
						  struct dma_buf *dma_buf)
{
	if (drm_gem_is_prime_exported_dma_buf(drm, dma_buf))
		return drm_gem_prime_import(drm, dma_buf);	/* our own: a reference */
	WRITE_ONCE(bx_foreign, READ_ONCE(bx_foreign) + 1);
	drm_dbg_prime(drm, "DMA-BUF of %zu bytes from %s not imported: DECON scans out its own memory only\n",
		      dma_buf->size, dma_buf->exp_name);
	return ERR_PTR(-EINVAL);
}

static const struct drm_driver bx_drm_driver = {
	.driver_features = DRIVER_GEM | DRIVER_MODESET | DRIVER_ATOMIC,
	DRM_GEM_DMA_DRIVER_OPS,
	.gem_prime_import = bx_gem_prime_import,
	/* drm-total-memory and the rest in /proc/<pid>/fdinfo: who holds the CMA */
	.show_fdinfo = drm_show_memory_stats,
	.fbdev_probe = drm_fbdev_dma_driver_fbdev_probe,
	.fops = &bx_fops,
	.name = DRIVER_NAME,
	.desc = "Galaxy S10 5G DECON scanout",
	.major = 1,
	.minor = 0,
};

#ifdef BX_DECON_DP
/* ------------------------------------------------------- DisplayPort: DECON2
 * ztOS 0.6 (line 13). DECON2 ("decon_t", 0x19050000, out_type 2 = DP in
 * the stock tree, releves/06-live.dts l.8602-8626) scans one buffer out
 * through window 4 on channel 1, VGRFS (dpp1: IDMA 0x19076000, DPP
 * 0x19026000, l.8364-8367), into the DP link, which makes the timing.
 * S-Boot never starts it. Window 4's position registers sit in DECON0's
 * space (shared window bank), as does DP_CONNECTION_CONTROL: bx_dp_init()
 * only builds this pipe when DECON0 neither uses window 4 nor channel 1
 * (from what the probe already read). Every register below is in the
 * write list of docs/versions/06-gpu-video.md 10.3 (rule 11); none is
 * touched while dp_dry is 1 or the link module's dry is not 0.
 */
#define DECON2_PHYS			0x19050000
#define VGRFS_DPP_PHYS			0x19026000
#define BX_DP_CHAN			1	/* VGRFS, bx_idma_offset[1] = 0x6000 */
#define BX_DP_WIN			4
#define BX_DP_MAX_W			1920
#define BX_DP_MAX_H			1080

/* DECON2 (regs-decon.h), the registers B0 e4852ec drives too */
#define D2_GLOBAL_CONTROL		0x0000
#define  D2_GC_TEN_BPC			BIT(20)
#define  D2_GC_CMD_MODE			BIT(8)
#define  D2_GC_RUN_STATUS		BIT(4)
#define  D2_GC_EN			BIT(1)
#define  D2_GC_EN_F			BIT(0)
#define D2_SRAM_SHARE_ENABLE		0x0030
#define  D2_SRAM1_3_SHARE		(BIT(16) | BIT(20) | BIT(24))
#define D2_INTERRUPT_ENABLE		0x0040
#define D2_INTERRUPT_PENDING		0x004c
#define  D2_INT_FRAME_DONE		BIT(13)
#define  D2_INT_FRAME_START		BIT(12)
#define D2_EXTRA_INT_PENDING		0x0050
#define D2_SHADOW_REG_UPDATE_REQ	0x0060
#define  D2_SHADOW_GLOBAL		BIT(31)
#define D2_HW_SW_TRIG_CONTROL		0x0070
#define D2_SCALED_SIZE_CONTROL_0	0x00a0
#define D2_CLOCK_CONTROL_0		0x00f0
#define  D2_CC_CG_QACTIVE_MASK		(0x11111 | BIT(24) | BIT(28))
#define D2_OUTFIFO_SIZE_CONTROL_0	0x0120
#define D2_OUTFIFO_TH_CONTROL_0		0x012c
#define D2_OUTFIFO_DATA_ORDER		0x0130
#define  D2_OUTFIFO_SWAP_MASK		GENMASK(6, 4)
#define D2_BLENDER_BG_IMAGE_SIZE_0	0x0200
#define D2_DATA_PATH_CONTROL_0		0x0214
#define  D2_WIN_EN(w)			BIT(4 * (w))
#define  D2_WIN_MAPCOLOR_EN(w)		BIT(4 * (w) + 1)
#define D2_DATA_PATH_CONTROL_1		0x0218
#define  D2_WIN_CHMAP(w, ch)		(((ch) & 7) << (4 * (w)))
#define  D2_WIN_CHMAP_MASK(w)		(7 << (4 * (w)))
#define D2_DATA_PATH_CONTROL_2		0x0230
#define  D2_NOCOMP_DPIF			0x008
/* in DECON0's space */
#define D0_DP_CONNECTION_CONTROL	0x0270
#define  D0_SEL_DP0_MASK		GENMASK(2, 0)
#define D0_WIN_CONTROL_0(w)		(0x1000 + (w) * 0x30)
#define D0_WIN_CONTROL_1(w)		(0x1004 + (w) * 0x30)
#define D0_WIN_START_TIME(w)		(0x1018 + (w) * 0x30)

/* the VGRFS IDMA (DPU_DMA page 0x6000) and its DPP */
#define IDMA_ENABLE			0x0000
#define  IDMA_CLOCK_GATE_EN		BIT(9)
#define IDMA_IRQ			0x0004
#define  IDMA_ALL_IRQ_MASK		(0x3fb << 1)
#define  IDMA_IRQ_ENABLE		BIT(0)
#define IDMA_OUT_CON			0x000c
#define  IDMA_OUT_FRAME_ALPHA		GENMASK(31, 24)
#define IDMA_SRC_OFFSET			0x0014
#define IDMA_DYNAMIC_GATING_EN		0x0058
#define IDMA_IN_CON_XRGB8888		(0x02000000 | (4 << 11))	/* S-Boot's IN_CON, format 4 */
#define DPP_ENABLE			0x0000
#define  DPP_CLOCK_GATE_EN		(7 << 8)
#define DPP_IRQ				0x0004
#define  DPP_ALL_IRQ_MASK		(0x21 << 1)
#define  DPP_IRQ_ENABLE			BIT(0)
#define DPP_IN_CON			0x0008
#define DPP_IMG_SIZE			0x0018
#define DPP_SCALED_IMG_SIZE		0x002c
#define DPP_MAIN_H_RATIO		0x0044
#define DPP_MAIN_V_RATIO		0x0048
#define DPP_V_COEF(n, s, x)		(0x200 + (n) * 0x4 + (s) * 0x24 + (x) * 0x200)
#define DPP_H_COEF(n, s, x)		(0x290 + (n) * 0x4 + (s) * 0x24 + (x) * 0x200)
#define DPP_VGRF_HDR_CON		0x0600
#define DPP_DYNAMIC_GATING_EN		0x0a54
#define DPP_LINECNT_CON			0x0d00

/* Samsung's dpp_coef.h, ratio 1:1 (selection 0), phases 0..8: the scaler
 * passes pixels through unchanged, but its taps must hold these */
static const s16 bx_dp_h_coef[9][8] = {
	{   0,   0,   0, 512,   0,   0,   0,   0 },
	{  -2,   8, -25, 509,  30,  -9,   2,  -1 },
	{  -4,  14, -46, 499,  64, -19,   5,  -1 },
	{  -5,  20, -62, 482, 101, -30,   8,  -2 },
	{  -6,  23, -73, 458, 142, -41,  12,  -3 },
	{  -6,  25, -80, 429, 185, -53,  15,  -3 },
	{  -6,  26, -83, 395, 228, -63,  19,  -4 },
	{  -6,  25, -82, 357, 273, -71,  21,  -5 },
	{  -5,  23, -78, 316, 316, -78,  23,  -5 },
};

static const s16 bx_dp_v_coef[9][4] = {
	{   0, 512,   0,   0 },
	{ -15, 508,  20,  -1 },
	{ -25, 495,  45,  -3 },
	{ -31, 473,  75,  -5 },
	{ -33, 443, 110,  -8 },
	{ -33, 408, 148, -11 },
	{ -31, 367, 190, -14 },
	{ -27, 324, 234, -19 },
	{ -23, 279, 279, -23 },
};

static void bx_rmw(void __iomem *base, u32 reg, u32 mask, u32 val)
{
	writel((readl(base + reg) & ~mask) | (val & mask), base + reg);
}

static void __iomem *bx_dp_idma(struct bx_decon *priv)
{
	return priv->dma + bx_idma_offset[BX_DP_CHAN];
}

/* dpp_reg_init() and the size-independent part of dpp_reg_configure_params() */
static void bx_dp_vgrfs_init(struct bx_decon *priv)
{
	void __iomem *dma = bx_dp_idma(priv), *dpp = priv->vgrfs_dpp;
	int i, j, k;

	bx_rmw(dma, IDMA_IRQ, IDMA_ALL_IRQ_MASK | IDMA_IRQ_ENABLE, IDMA_IRQ_ENABLE);
	bx_rmw(dma, IDMA_ENABLE, IDMA_CLOCK_GATE_EN, 0);
	writel(0, dma + IDMA_DYNAMIC_GATING_EN);
	bx_rmw(dma, IDMA_OUT_CON, IDMA_OUT_FRAME_ALPHA, IDMA_OUT_FRAME_ALPHA);
	bx_rmw(dpp, DPP_IRQ, DPP_ALL_IRQ_MASK | DPP_IRQ_ENABLE, DPP_IRQ_ENABLE);
	bx_rmw(dpp, DPP_ENABLE, DPP_CLOCK_GATE_EN, 0);
	writel(0, dpp + DPP_DYNAMIC_GATING_EN);
	bx_rmw(dpp, DPP_LINECNT_CON, 0x3, 0x1);
	writel(1 << 20, dpp + DPP_MAIN_H_RATIO);
	writel(1 << 20, dpp + DPP_MAIN_V_RATIO);
	for (i = 0; i < 9; i++)
		for (k = 0; k < 2; k++) {
			for (j = 0; j < 8; j++)
				writel((u32)(s32)bx_dp_h_coef[i][j], dpp + DPP_H_COEF(i, j, k));
			for (j = 0; j < 4; j++)
				writel((u32)(s32)bx_dp_v_coef[i][j], dpp + DPP_V_COEF(i, j, k));
		}
	writel(0, dpp + DPP_VGRF_HDR_CON);
	writel(0, dpp + DPP_IN_CON);
}

/* the buffer; DECON2 takes it with its next shadow update */
static void bx_dp_set_fb(struct bx_decon *priv, const struct drm_framebuffer *fb)
{
	void __iomem *dma = bx_dp_idma(priv);
	u32 size = (fb->height << 16) | fb->width;

	writel(0, dma + IDMA_SRC_OFFSET);
	writel(IDMA_SRC_HEIGHT(fb->height) | IDMA_SRC_WIDTH(fb->pitches[0] / 4),
	       dma + IDMA_SRC_SIZE);
	writel(size, dma + IDMA_IMG_SIZE);
	writel(size, priv->vgrfs_dpp + DPP_IMG_SIZE);
	writel(size, priv->vgrfs_dpp + DPP_SCALED_IMG_SIZE);
	writel((u32)to_drm_gem_dma_obj(fb->obj[0])->dma_addr, dma + IDMA_IN_BASE_ADDR_Y);
	writel(IDMA_IN_CON_XRGB8888, dma + IDMA_IN_CON);
}

static int bx_dp_wait_latch(struct bx_decon *priv)
{
	u32 v;

	return readl_poll_timeout(priv->decon2 + D2_SHADOW_REG_UPDATE_REQ, v,
				  !(v & (D2_SHADOW_GLOBAL | BIT(BX_DP_WIN))),
				  SHADOW_POLL_US, SHADOW_TIMEOUT_US);
}

/* decon_reg_init(2) for DECON_OUT_DP, window 4 on VGRFS, decon_reg_start() */
static int bx_dp_decon2_start(struct bx_decon *priv, const struct drm_display_mode *m,
			      const struct drm_framebuffer *fb)
{
	void __iomem *d2 = priv->decon2, *d0 = priv->decon;
	u32 size = (m->vdisplay << 16) | m->hdisplay, v;
	int ret;

	bx_dp_vgrfs_init(priv);
	bx_dp_set_fb(priv, fb);

	bx_rmw(d2, D2_CLOCK_CONTROL_0, D2_CC_CG_QACTIVE_MASK, 0);
	writel(D2_SRAM1_3_SHARE, d2 + D2_SRAM_SHARE_ENABLE);
	bx_rmw(d2, D2_GLOBAL_CONTROL, D2_GC_CMD_MODE, 0);		/* video mode */
	writel(size, d2 + D2_BLENDER_BG_IMAGE_SIZE_0);
	writel(size, d2 + D2_SCALED_SIZE_CONTROL_0);
	bx_rmw(d2, D2_HW_SW_TRIG_CONTROL, DECON_HW_TRIG_EN, DECON_HW_TRIG_EN);
	bx_rmw(d2, D2_OUTFIFO_DATA_ORDER, D2_OUTFIFO_SWAP_MASK, 0);	/* RGB for DP */
	bx_rmw(d2, D2_DATA_PATH_CONTROL_2, GENMASK(25, 24) | GENMASK(7, 0), D2_NOCOMP_DPIF);
	writel(size, d2 + D2_OUTFIFO_SIZE_CONTROL_0);
	bx_rmw(d2, D2_OUTFIFO_TH_CONTROL_0, 0x7, 0x5);
	bx_rmw(d2, D2_GLOBAL_CONTROL, D2_GC_TEN_BPC | D2_GC_EN_F, 0);
	/* no interrupt used: pending cleared, none enabled */
	writel(D2_INT_FRAME_DONE | D2_INT_FRAME_START, d2 + D2_INTERRUPT_PENDING);
	writel(BIT(8) | BIT(4), d2 + D2_EXTRA_INT_PENDING);
	writel(0, d2 + D2_INTERRUPT_ENABLE);
	priv->dp_saved_270 = readl(d0 + D0_DP_CONNECTION_CONTROL);
	bx_rmw(d0, D0_DP_CONNECTION_CONTROL, D0_SEL_DP0_MASK, 2);

	/* window 4, full screen, blend "copy" (DECON0's window 5 has the same) */
	writel(0x102, d0 + D0_WIN_CONTROL_0(BX_DP_WIN));
	writel(0, d0 + D0_WIN_CONTROL_1(BX_DP_WIN));
	writel(0, d0 + WIN_START_POSITION(BX_DP_WIN));
	writel(((m->vdisplay - 1) << 16) | (m->hdisplay - 1), d0 + WIN_END_POSITION(BX_DP_WIN));
	writel(0, d0 + D0_WIN_START_TIME(BX_DP_WIN));
	bx_rmw(d2, D2_DATA_PATH_CONTROL_1, D2_WIN_CHMAP_MASK(BX_DP_WIN),
	       D2_WIN_CHMAP(BX_DP_WIN, BX_DP_CHAN));
	bx_rmw(d2, D2_DATA_PATH_CONTROL_0, D2_WIN_EN(BX_DP_WIN) | D2_WIN_MAPCOLOR_EN(BX_DP_WIN),
	       D2_WIN_EN(BX_DP_WIN));

	/* decon_reg_start(): the link already has its LH channel on */
	bx_rmw(d2, D2_GLOBAL_CONTROL, D2_GC_EN | D2_GC_EN_F, D2_GC_EN | D2_GC_EN_F);
	writel(D2_SHADOW_GLOBAL | BIT(BX_DP_WIN), d2 + D2_SHADOW_REG_UPDATE_REQ);
	ret = readl_poll_timeout(d2 + D2_GLOBAL_CONTROL, v, v & D2_GC_RUN_STATUS, 10, 20000);
	if (ret)
		drm_err(&priv->drm, "DECON2 did not start (%08x)\n", v);
	return ret;
}

/* decon_reg_stop(): window off, per-frame off, idle, DECON0's DP select back */
static void bx_dp_decon2_stop(struct bx_decon *priv)
{
	void __iomem *d2 = priv->decon2;
	u32 v;

	bx_rmw(d2, D2_DATA_PATH_CONTROL_0, D2_WIN_EN(BX_DP_WIN), 0);
	writel(D2_SHADOW_GLOBAL | BIT(BX_DP_WIN), d2 + D2_SHADOW_REG_UPDATE_REQ);
	bx_rmw(d2, D2_GLOBAL_CONTROL, D2_GC_EN_F, 0);
	if (readl_poll_timeout(d2 + D2_GLOBAL_CONTROL, v, !(v & D2_GC_RUN_STATUS), 100, 100000))
		drm_err(&priv->drm, "DECON2 did not stop (%08x)\n", v);
	bx_rmw(priv->decon, D0_DP_CONNECTION_CONTROL, D0_SEL_DP0_MASK, priv->dp_saved_270);
}

/* both dry switches at 0, or nothing at all */
static bool bx_dp_real(struct bx_decon *priv)
{
	return priv->dp_stream_on && READ_ONCE(bx_dp_dry) == 0 &&
	       priv->dp_link_dry(priv->dp_bridge) == 0;
}

static int bx_dp_check(struct drm_simple_display_pipe *pipe, struct drm_plane_state *ps,
		       struct drm_crtc_state *cs)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, dp_pipe);
	const struct drm_framebuffer *fb = ps->fb;

	if (!cs->active)
		return 0;
	if (!bx_dp_real(priv)) {
		drm_dbg_kms(&priv->drm, "DisplayPort: dp_dry=%d, link dry=%d: mode set refused\n",
			    READ_ONCE(bx_dp_dry), priv->dp_link_dry(priv->dp_bridge));
		return -EINVAL;
	}
	if (cs->mode.hdisplay > BX_DP_MAX_W || cs->mode.vdisplay > BX_DP_MAX_H)
		return -EINVAL;
	/* one full-screen buffer of our own, read from its start, whole pixels */
	if (fb && (fb->width != cs->mode.hdisplay || fb->height != cs->mode.vdisplay ||
		   fb->offsets[0] || fb->pitches[0] % 4 || fb->pitches[0] / 4 > BX_SRC_F_W_MAX))
		return -EINVAL;
	return 0;
}

static void bx_dp_enable(struct drm_simple_display_pipe *pipe, struct drm_crtc_state *cs,
			 struct drm_plane_state *ps)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, dp_pipe);
	const struct drm_display_mode *m = &cs->adjusted_mode;

	mutex_lock(&priv->dp_lock);
	/* Samsung's order: the link and its LH channel first, then DECON2 */
	if (bx_dp_real(priv) && ps->fb && !priv->dp_stream_on(priv->dp_bridge, m)) {
		if (bx_dp_decon2_start(priv, m, ps->fb)) {
			bx_dp_decon2_stop(priv);
			priv->dp_stream_off(priv->dp_bridge);
		} else {
			priv->dp_running = true;
			drm_info(&priv->drm, "DisplayPort: %s@%d\n", m->name, drm_mode_vrefresh(m));
		}
	}
	mutex_unlock(&priv->dp_lock);
	bx_send_event(&pipe->crtc);
}

static void bx_dp_disable(struct drm_simple_display_pipe *pipe)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, dp_pipe);

	mutex_lock(&priv->dp_lock);
	if (priv->dp_running) {
		bx_dp_decon2_stop(priv);
		priv->dp_stream_off(priv->dp_bridge);
		priv->dp_running = false;
	}
	mutex_unlock(&priv->dp_lock);
	bx_send_event(&pipe->crtc);
}

/* the event once DECON2 has taken the buffer, as for the panel */
static void bx_dp_update(struct drm_simple_display_pipe *pipe, struct drm_plane_state *old)
{
	struct bx_decon *priv = container_of(pipe, struct bx_decon, dp_pipe);
	struct drm_framebuffer *fb = pipe->plane.state->fb;

	mutex_lock(&priv->dp_lock);
	if (priv->dp_running && fb && fb != old->fb) {
		if (bx_dp_wait_latch(priv)) {
			drm_err_ratelimited(&priv->drm, "DECON2: previous update stuck, flip skipped\n");
		} else {
			bx_dp_set_fb(priv, fb);
			writel(D2_SHADOW_GLOBAL | BIT(BX_DP_WIN),
			       priv->decon2 + D2_SHADOW_REG_UPDATE_REQ);
			if (bx_dp_wait_latch(priv))
				drm_err_ratelimited(&priv->drm, "DECON2: flip did not latch in 50 ms\n");
		}
	}
	mutex_unlock(&priv->dp_lock);
	bx_send_event(&pipe->crtc);
}

static const struct drm_simple_display_pipe_funcs bx_dp_funcs = {
	.check = bx_dp_check,
	.enable = bx_dp_enable,
	.disable = bx_dp_disable,
	.update = bx_dp_update,
};

/*
 * The DisplayPort output, when everything for it is there; the panel never
 * waits for it nor fails with it. Mappings only, no access: the windows
 * DECON0 uses come from the probe's own reads (path0, path1).
 */
static void bx_dp_init(struct bx_decon *priv, u32 path0, u32 path1)
{
	struct drm_device *drm = &priv->drm;
	struct device *dev = drm->dev;
	struct drm_connector *conn;
	struct device_node *np;
	int i, ret;

	np = of_find_compatible_node(NULL, NULL, "samsung,exynos9820-dp");
	if (!np || !of_device_is_available(np)) {
		of_node_put(np);
		return;
	}
	priv->dp_bridge = of_drm_find_and_get_bridge(np);
	of_node_put(np);
	if (!priv->dp_bridge) {
		drm_info(drm, "DisplayPort: zdp-b1lte not bound, no external output\n");
		return;
	}
	for (i = 0; i < DECON_MAX_WIN; i++)
		if ((path0 & DECON_WIN_EN(i)) &&
		    (i == BX_DP_WIN || DECON_WIN_CHMAP(path1, i) == BX_DP_CHAN)) {
			drm_warn(drm, "DisplayPort: DECON0 uses window %d on channel %u, no external output\n",
				 i, DECON_WIN_CHMAP(path1, i));
			goto err_bridge;
		}
	priv->dp_stream_on = symbol_get(zdp_b1lte_stream_on);
	priv->dp_stream_off = symbol_get(zdp_b1lte_stream_off);
	priv->dp_link_dry = symbol_get(zdp_b1lte_dry);
	if (!priv->dp_stream_on || !priv->dp_stream_off || !priv->dp_link_dry)
		goto err_symbols;
	priv->decon2 = devm_ioremap(dev, DECON2_PHYS, 0x1000);
	priv->vgrfs_dpp = devm_ioremap(dev, VGRFS_DPP_PHYS, 0x1000);
	if (!priv->decon2 || !priv->vgrfs_dpp)
		goto err_symbols;
	if (drmm_mutex_init(drm, &priv->dp_lock))
		goto err_symbols;

	ret = drm_simple_display_pipe_init(drm, &priv->dp_pipe, &bx_dp_funcs, bx_formats,
					   ARRAY_SIZE(bx_formats), NULL, NULL);
	if (!ret)
		ret = drm_bridge_attach(&priv->dp_pipe.encoder, priv->dp_bridge, NULL,
					DRM_BRIDGE_ATTACH_NO_CONNECTOR);
	if (ret)
		goto err_pipe;
	conn = drm_bridge_connector_init(drm, &priv->dp_pipe.encoder);
	if (IS_ERR(conn)) {
		ret = PTR_ERR(conn);
		goto err_pipe;
	}
	ret = drm_connector_attach_encoder(conn, &priv->dp_pipe.encoder);
	if (ret)
		goto err_pipe;
	/* the second output's sizes; the panel's plane keeps its own (bx_pipe_check) */
	drm->mode_config.min_width = 640;
	drm->mode_config.min_height = 480;
	drm->mode_config.max_width = max(PANEL_W, BX_DP_MAX_W);
	drm_info(drm, "DisplayPort output on DECON2, dp_dry=%d, link dry=%d\n",
		 READ_ONCE(bx_dp_dry), priv->dp_link_dry(priv->dp_bridge));
	return;

err_pipe:
	/* the half-built pipe goes with the device (drmm); the output stays off */
	drm_warn(drm, "DisplayPort: pipe not built (%d), no external output\n", ret);
	priv->dp_stream_on = NULL;	/* the symbols stay held: the pipe may still call */
	return;
err_symbols:
	if (priv->dp_stream_on)
		symbol_put(zdp_b1lte_stream_on);
	if (priv->dp_stream_off)
		symbol_put(zdp_b1lte_stream_off);
	if (priv->dp_link_dry)
		symbol_put(zdp_b1lte_dry);
	drm_warn(drm, "DisplayPort: zdp-b1lte symbols or mappings missing, no external output\n");
err_bridge:
	drm_bridge_put(priv->dp_bridge);
	priv->dp_bridge = NULL;
}

#else
/* built without BX_DECON_DP: no DisplayPort output (lot M5) */
static void bx_dp_init(struct bx_decon *priv, u32 path0, u32 path1)
{
}
#endif /* BX_DECON_DP */

/* ---------------------------------------------------------------- probe */

static int bx_decon_probe(struct platform_device *pdev)
{
	struct bx_decon *priv;
	struct drm_device *drm;
	u32 path0, path1, end, base;
	int ret, i;

	priv = devm_drm_dev_alloc(&pdev->dev, &bx_drm_driver, struct bx_decon, drm);
	if (IS_ERR(priv))
		return PTR_ERR(priv);
	drm = &priv->drm;
	ret = drmm_mutex_init(drm, &priv->lock);
	if (ret)
		return ret;

	priv->decon = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(priv->decon))
		return PTR_ERR(priv->decon);
	priv->dma = devm_platform_ioremap_resource(pdev, 1);
	if (IS_ERR(priv->dma))
		return PTR_ERR(priv->dma);

	/*
	 * The live window: enabled and fullscreen. Only the DECON block is
	 * read here, and then the one IDMA channel that window is mapped to
	 * (the active fetch): reading an idle DPU block can wedge the SoC.
	 */
	path0 = readl_relaxed(priv->decon + DECON_DATA_PATH_CONTROL_0);
	path1 = readl_relaxed(priv->decon + DECON_DATA_PATH_CONTROL_1);
	priv->win = DECON_MAX_WIN;
	for (i = 0; i < DECON_MAX_WIN; i++) {
		if (!(path0 & DECON_WIN_EN(i)))
			continue;
		end = readl_relaxed(priv->decon + WIN_END_POSITION(i));
		dev_info(&pdev->dev, "window %d: enabled, chmap %u, start %08x end %08x\n",
			 i, DECON_WIN_CHMAP(path1, i),
			 readl_relaxed(priv->decon + WIN_START_POSITION(i)), end);
		if (!readl_relaxed(priv->decon + WIN_START_POSITION(i)) &&
		    end == ((PANEL_H - 1) << 16 | (PANEL_W - 1))) {
			priv->win = i;
			priv->chan = DECON_WIN_CHMAP(path1, i);
		}
	}
	if (priv->win == DECON_MAX_WIN || priv->chan >= DECON_MAX_WIN) {
		dev_err(&pdev->dev, "no fullscreen DECON window (path0 %08x path1 %08x)\n",
			path0, path1);
		return -ENODEV;
	}
	base = readl_relaxed(bx_chan(priv) + IDMA_IN_BASE_ADDR_Y);
	dev_info(&pdev->dev, "window %u on IDMA channel %u: base %08x src %08x img %08x con %08x trig %08x\n",
		 priv->win, priv->chan, base,
		 readl_relaxed(bx_chan(priv) + IDMA_SRC_SIZE),
		 readl_relaxed(bx_chan(priv) + IDMA_IMG_SIZE),
		 readl_relaxed(bx_chan(priv) + IDMA_IN_CON),
		 readl_relaxed(priv->decon + DECON_HW_SW_TRIG_CONTROL));
	if (base != BX_SBOOT_FB_BASE) {
		dev_err(&pdev->dev, "channel %u does not scan out S-Boot's framebuffer\n",
			priv->chan);
		return -ENODEV;
	}
	/* the pitch S-Boot left: a buffer of another pitch rewrites it */
	priv->src_size = readl_relaxed(bx_chan(priv) + IDMA_SRC_SIZE);
	dev_info(&pdev->dev, "pitch: IDMA_SRC_SIZE %08x (panel %08x), pitch_dry=%d\n",
		 priv->src_size, BX_SRC_SIZE_PANEL, READ_ONCE(bx_pitch_dry));

	priv->dsim = devm_ioremap(&pdev->dev, DSIM_PHYS, 0x100);
	priv->black_cpu = dma_alloc_wc(&pdev->dev, PANEL_W * PANEL_H * 4,
				       &priv->black_dma, GFP_KERNEL);
	if (priv->black_cpu)
		memset(priv->black_cpu, 0, PANEL_W * PANEL_H * 4);
	else
		dev_warn(&pdev->dev, "no black frame: display off keeps the last image\n");

	/* simpledrm gives the display up; fbcon moves to this driver's fbdev */
	aperture_remove_conflicting_devices(BX_SBOOT_FB_BASE, PANEL_W * PANEL_H * 4,
					    DRIVER_NAME);

	ret = drmm_mode_config_init(drm);
	if (ret)
		goto err_black;
	drm->mode_config.min_width = PANEL_W;
	drm->mode_config.max_width = PANEL_W;
	drm->mode_config.min_height = PANEL_H;
	drm->mode_config.max_height = PANEL_H;
	drm->mode_config.funcs = &bx_mode_funcs;

	ret = drm_connector_init(drm, &priv->connector, &bx_conn_funcs,
				 DRM_MODE_CONNECTOR_DSI);
	if (ret)
		goto err_black;
	drm_connector_helper_add(&priv->connector, &bx_conn_help);

	ret = drm_simple_display_pipe_init(drm, &priv->pipe, &bx_pipe_funcs,
					   bx_formats, ARRAY_SIZE(bx_formats), NULL,
					   &priv->connector);
	if (ret)
		goto err_black;
	/* ztOS 0.6: the DisplayPort output, if its node and bridge are there */
	bx_dp_init(priv, path0, path1);
	drm_mode_config_reset(drm);

	/* before the fbdev client switches the pipe on (ztOS, 2026-12-04) */
	bx_backlight_init(priv, &pdev->dev);

	platform_set_drvdata(pdev, priv);
	ret = drm_dev_register(drm, 0);
	if (ret)
		goto err_black;
	drm_client_setup_with_fourcc(drm, bx_formats[0]);
	drm_info(drm, "DECON scanout %ux%u, window %u, channel %u\n",
		 PANEL_W, PANEL_H, priv->win, priv->chan);
	return 0;

err_black:
	if (priv->black_cpu)
		dma_free_wc(&pdev->dev, PANEL_W * PANEL_H * 4, priv->black_cpu,
			    priv->black_dma);
	return ret;
}

static const struct of_device_id bx_decon_of_match[] = {
	{ .compatible = "samsung,exynos9820-decon" },
	{ },
};
MODULE_DEVICE_TABLE(of, bx_decon_of_match);

static struct platform_driver bx_decon_driver = {
	.probe = bx_decon_probe,
	.driver = {
		.name = "bx-decon",
		.of_match_table = bx_decon_of_match,
		.suppress_bind_attrs = true,	/* no unbind: rmmod is not done here */
	},
};
module_platform_driver(bx_decon_driver);

MODULE_DESCRIPTION("Galaxy S10 5G DECON scanout (bootloader display takeover)");
MODULE_LICENSE("GPL v2");
