// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Camera receiver of the Galaxy S10 (beyond1lte): one MIPI CSI-2 link (CSIS
 * v5.2 behind its D-PHY) and its write DMA (CSISX4_PDP_DMA), which writes
 * virtual channel 0 to memory as raw Bayer, 16 bits a pixel (10 used), for
 * libcamera's software ISP. ztOS 0.6, line 12 (branch 06-camera,
 * docs/versions/06-camera.md). Written for ztOS beyond1lte, 2026-12-12.
 *
 * Written after reading, in full, the S10's exynos9820-csis.c and
 * exynos9820-csis-settle.h (omnipha/linux-exynos9820-upstream b00e3fe21),
 * the S10e's exynos9820-csis.c (pulpoff/linux-beyond0lte afb7f3a2a) and the
 * S9's zrn-cam-csis.h (beyondx b05e159); our own code, no file taken over.
 * Both S10 receivers run on their phones; every value below is one they
 * agree on, at the one lane rate used here:
 *   - D-PHY (Samsung __set_phy_cfg_0502_0002_dphy, 1 500 to 2 999 Mbit/s):
 *     common block, then per lane, settle_clk_sel 0, skew calibration on,
 *     skew_delay_sel 2 (2 000 to 2 999), clock divider 0. T_HS_SETTLE is a
 *     parameter (device tree "ztos,hs-settle", or the settle= module
 *     parameter), never computed here: at 2 054 Mbit/s (link frequency
 *     1 027 MHz, double data rate) both give 10 (OM: Samsung's table, index
 *     (6500 - 2060) / 10; B0: up to 2 060). Elsewhere they disagree, so the
 *     driver refuses any other rate than "ztos,lane-mbps";
 *   - PHY power: PMU isolation (pmu_system_controller + 0x730, bit 0) bypassed,
 *     reset released in SYSREG_ISPPRE 0x17020500 (bit 2 for CSIS1); the write
 *     DMA's input is its own CSIS (SYSREG_ISPPRE 0x40c + 4 x 1 = 0, B0);
 *   - link: software reset, 4 lanes, channels by virtual channel; channel 0
 *     takes RAW10 on VC0 in dual-pixel mode, channels 1 to 3 wait for VC3,
 *     which nothing sends (B0); pixel align; error interrupts of VC0 only;
 *   - DMA: three address slots in a ring and a scratch buffer, so that the
 *     DMA never stops (OM); 16 bits a pixel, lines back to back; DMA top:
 *     priority 6, IP processing, SRAM split 0x480/0x480, matrix 0.
 * The ISPPRE power domain, the Q-channels of CSIS1, of the DMA and of the
 * SysMMU, and the PMU come from the socle (06-camera.md section 3): this
 * driver never writes a CMU register. pd_isppre is never cut while S7 does
 * not exist (contract, step A): runtime PM here only drops clocks.
 *
 * Second instance, CSIS0 (rear wide S5K2L4), 2026-12-14 (0.6, shell 12,
 * docs/versions/06-journal-s12-camera.md, lot 3), from the device tree read
 * on the phone (dphy_m4s4_csis0: 0x19160b00, isolation 0x70c, reset bit 0)
 * and the S10e's receiver, which runs CSIS0 with the same sensor (B0
 * e4852ec, exynos9820-csis.c l.208-236, 253-256, csis0 node of
 * exynos9820.dtsi l.1873-1895):
 *   - its D-PHY is the D/C combo one: lanes 0 to 2 also take SD_ANA_CON7
 *     (+0x24) = 0x40 ("ztos,dc-combo-phy");
 *   - its isolation bit (PMU 0x70c) is shared with the display: set at
 *     stream on, never cleared ("ztos,iso-shared");
 *   - same lane rate as CSIS1 (2 054 Mbit/s), hence the same settle (10).
 *
 * Nothing new runs by default: with dry=1 (the default) the probe touches
 * no register, and a stream start logs the writes it would make (device
 * order, values) and stops with -EPERM; nothing is powered, no interrupt is
 * enabled. Without CAM06_CSIS at build time the node stays disabled.
 */
#include <linux/bitfield.h>
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/interrupt.h>
#include <linux/io.h>
#include <linux/mfd/syscon.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm_runtime.h>
#include <linux/regmap.h>
#include <media/media-device.h>
#include <media/v4l2-async.h>
#include <media/v4l2-common.h>
#include <media/v4l2-device.h>
#include <media/v4l2-fwnode.h>
#include <media/v4l2-ioctl.h>
#include <media/v4l2-mc.h>
#include <media/v4l2-subdev.h>
#include <media/videobuf2-dma-contig.h>
#include <media/videobuf2-v4l2.h>

/*
 * The name libcamera sees (MEDIA_IOC_DEVICE_INFO, "driver") and picks its
 * pipeline by (simple.cpp, supportedDevices[]): set here, so that renaming
 * the platform driver never changes it. Our libcamera patch carries the same
 * string. 0.6, shell 12 (docs/versions/06-journal-s12-camera.md).
 */
#define ZCS_NOM_LIBCAMERA	"zcam-csis-b1lte"

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the receiver's register writes instead of making them (default 1)");
static unsigned int settle;
module_param(settle, uint, 0444);
MODULE_PARM_DESC(settle, "D-PHY T_HS_SETTLE (0: the device tree's ztos,hs-settle)");

/* CSIS v5.2 link */
#define ZC_CMN_CTRL		0x004
#define  ZC_CSI_EN		BIT(0)
#define  ZC_SW_RESET		BIT(1)
#define  ZC_LANES		GENMASK(9, 8)
#define  ZC_INTERLEAVE		GENMASK(11, 10)
#define  ZC_INTERLEAVE_VC	(2 << 10)
#define  ZC_UPDATE_SHADOW	GENMASK(19, 16)
#define  ZC_QCHANNEL_EN		BIT(20)
#define  ZC_PHY_SEL		BIT(21)
#define ZC_INT_MSK0		0x010
#define ZC_INT_SRC0		0x014
#define ZC_INT_MSK1		0x018
#define ZC_INT_SRC1		0x01c
#define ZC_ISP_CONFIG(n)	(0x040 + 0x10 * (n))
#define  ZC_DUAL_PIXEL		(1 << 12)
#define ZC_ISP_RESOL(n)		(0x044 + 0x10 * (n))
#define ZC_DEBUG_OPT		0x500
#define ZC_PHY_CMN_CTRL		0x704
/* VC0 errors: SOT_HS, lost FS, lost FE of lane/VC 0, overflow, config, ECC, CRC, ID */
#define ZC_ERR0			(BIT(16) | BIT(12) | BIT(8) | GENMASK(4, 0))
#define ZC_ERR1			(BIT(12) | BIT(8))
#define ZC_DT_RAW10		0x2b

/* write DMA, VC0 and the common block in the same page */
#define ZD_CTRL			0x000
#define  ZD_ENABLE		BIT(0)
#define  ZD_UPDT_PTR_EN		BIT(1)
#define  ZD_UPDT_FRAMEPTR	GENMASK(6, 2)
#define ZD_FMT			0x004
#define ZD_ADDR(n)		(0x010 + 4 * (n))
#define ZD_ACT_CTRL		0x090
#define  ZD_ACT_FRAMEPTR	GENMASK(6, 2)
#define ZD_RESOL		0x0a4
#define ZD_FCNTSEQ		0x0b0
#define ZD_DATA_CTRL		0x400
#define ZD_INT_MASK		0x404
#define ZD_INT_SRC		0x408
#define  ZD_FRM_START		BIT(4)
#define  ZD_FRM_END		BIT(8)
#define  ZD_ERROR		BIT(12)
#define  ZD_ABORT_DONE		BIT(16)
#define  ZD_OVERLAP		GENMASK(23, 20)
#define  ZD_FRAME_DROP		BIT(24)
#define ZD_CMN_CTRL		0x414
#define ZD_OTF_FORMAT		0x41c
#define ZD_IRQS			(ZD_FRM_START | ZD_FRM_END | ZD_ERROR | ZD_OVERLAP | ZD_FRAME_DROP)

/* DMA top, shared by the four write DMAs */
#define ZT_ARB_PRI		0x00
#define ZT_CTRL			0x08
#define  ZT_IP_PROCESSING	BIT(1)
#define ZT_SRAM_SPLIT		0x0c
#define ZT_MATRIX		0x10
#define ZT_TEST_PATTERN		0x20

/* SYSREG_ISPPRE (page 0x17020000) */
#define ZS_SC_CON2(id)		(0x40c + 4 * (id))
#define ZS_PHY_RESET		0x500

#define ZCS_SLOTS		3
#define ZCS_MIN			64
#define ZCS_MAX_W		4608
#define ZCS_MAX_H		3456

enum { ZR_CSIS, ZR_DMA, ZR_PHY, ZR_TOP, ZR_SYSREG, ZR_N };
static const char * const zr_names[ZR_N] = { "csis", "dma", "phy", "dma-top", "sysreg" };
static const char * const zclk_names[] = { "csis", "dma", "mmu" };

struct zcs_format {
	u32 fourcc, code;
};

static const struct zcs_format zcs_formats[] = {
	{ V4L2_PIX_FMT_SGRBG10, MEDIA_BUS_FMT_SGRBG10_1X10 },
	{ V4L2_PIX_FMT_SRGGB10, MEDIA_BUS_FMT_SRGGB10_1X10 },
	{ V4L2_PIX_FMT_SBGGR10, MEDIA_BUS_FMT_SBGGR10_1X10 },
	{ V4L2_PIX_FMT_SGBRG10, MEDIA_BUS_FMT_SGBRG10_1X10 },
};

struct zcs_buf {
	struct vb2_v4l2_buffer vb;
	struct list_head list;
	dma_addr_t dma;
};

struct zcs {
	struct device *dev;
	void __iomem *r[ZR_N];
	phys_addr_t pa[ZR_N];
	struct regmap *pmu;
	bool dc_combo, iso_shared;	/* CSIS0: D/C combo PHY, isolation shared */
	u32 iso, id, reset_bit, hs_settle, lane_mbps, lanes;
	struct clk_bulk_data clks[ARRAY_SIZE(zclk_names)];
	int irq_csis, irq_dma;

	struct media_device mdev;
	struct v4l2_device v4l2_dev;
	struct v4l2_async_notifier notifier;
	struct v4l2_subdev *sensor;
	u32 sensor_pad;
	struct video_device vdev;
	struct media_pad vdev_pad;
	struct media_pipeline pipe;
	struct vb2_queue queue;
	struct mutex lock;	/* video node and queue */
	struct v4l2_pix_format fmt;

	spinlock_t slock;	/* below, against the interrupts */
	struct list_head queued;
	struct zcs_buf *slot[ZCS_SLOTS];	/* NULL: the scratch buffer */
	void *scratch;
	dma_addr_t scratch_dma;
	size_t scratch_size;
	unsigned int cur;
	u64 ts;
	u32 sequence;
	bool frame_err, running;
	unsigned long n_done, n_dropped, n_err_dma, n_err_csis;
};

/* ------------------------------------------------------- registers (only path) */

static void zw(struct zcs *c, int b, u32 off, u32 val)
{
	if (dry) {
		dev_info(c->dev, "dry: would write %pa + 0x%03x = 0x%08x\n", &c->pa[b], off, val);
		return;
	}
	writel(val, c->r[b] + off);
}

static u32 zr(struct zcs *c, int b, u32 off)
{
	return dry ? 0 : readl(c->r[b] + off);
}

/* in dry mode the old value is unknown: the log gives the bits and their value */
static void zm(struct zcs *c, int b, u32 off, u32 mask, u32 val)
{
	if (dry) {
		dev_info(c->dev, "dry: would set %pa + 0x%03x bits 0x%08x to 0x%08x\n",
			 &c->pa[b], off, mask, val & mask);
		return;
	}
	writel((readl(c->r[b] + off) & ~mask) | (val & mask), c->r[b] + off);
}

static int zpmu_iso(struct zcs *c, bool bypass)
{
	if (dry) {
		dev_info(c->dev, "dry: would set PMU + 0x%03x bit 0 to %d\n", c->iso, bypass);
		return 0;
	}
	return regmap_update_bits(c->pmu, c->iso, BIT(0), bypass);
}

/* ------------------------------------------------------------------ hardware */

static void zcs_phy_config(struct zcs *c)
{
	u32 hs = settle ?: c->hs_settle;
	unsigned int i;

	zw(c, ZR_PHY, 0x000, 0x00000001);	/* SC_GNR_CON0 */
	zw(c, ZR_PHY, 0x004, 0x00001450);	/* SC_GNR_CON1 */
	zw(c, ZR_PHY, 0x008, 0x00000004);	/* SC_ANA_CON0 */
	zw(c, ZR_PHY, 0x00c, 0x00009000);	/* SC_ANA_CON1 */
	zw(c, ZR_PHY, 0x010, 0x00000005);	/* SC_ANA_CON2, clock divider 0 */
	zw(c, ZR_PHY, 0x014, 0x00000600);	/* SC_ANA_CON3 */
	zw(c, ZR_PHY, 0x030, 0x00000301);	/* SC_TIME_CON0 */
	for (i = 0; i < c->lanes; i++) {
		u32 l = 0x100 * (i + 1);

		zw(c, ZR_PHY, l + 0x00, 0x00000001);		/* SD_GNR_CON0 */
		zw(c, ZR_PHY, l + 0x04, 0x00001450);		/* SD_GNR_CON1 */
		zw(c, ZR_PHY, l + 0x08, 0x00000004);		/* SD_ANA_CON0 */
		zw(c, ZR_PHY, l + 0x0c, 0x00009000);		/* SD_ANA_CON1 */
		zw(c, ZR_PHY, l + 0x10, 0x00000005 | (2 << 8));	/* SD_ANA_CON2, skew_delay_sel 2 */
		zw(c, ZR_PHY, l + 0x14, 0x00000600);		/* SD_ANA_CON3 */
		if (c->dc_combo && i < 3)
			zw(c, ZR_PHY, l + 0x24, 0x00000040);	/* SD_ANA_CON7, D/C combo (B0) */
		zm(c, ZR_PHY, l + 0x30, GENMASK(8, 0), hs);	/* SD_TIME_CON0: settle, clk_sel 0 */
		zw(c, ZR_PHY, l + 0x34, 0x00000003);		/* SD_TIME_CON1 */
		zm(c, ZR_PHY, l + 0x40, BIT(0), 1);		/* SD_DESKEW_CON0: skew_cal_en */
		zw(c, ZR_PHY, l + 0x50, 0x0000081a);		/* SD_DESKEW_CON4 */
	}
}

static int zcs_phy_on(struct zcs *c)
{
	int ret = zpmu_iso(c, true);

	if (ret)
		return ret;
	zm(c, ZR_SYSREG, ZS_PHY_RESET, BIT(c->reset_bit), 0);
	udelay(10);
	zm(c, ZR_SYSREG, ZS_PHY_RESET, BIT(c->reset_bit), BIT(c->reset_bit));
	udelay(10);
	zw(c, ZR_SYSREG, ZS_SC_CON2(c->id), 0);	/* the write DMA takes its own CSIS */
	zcs_phy_config(c);
	return 0;
}

static void zcs_phy_off(struct zcs *c)
{
	zm(c, ZR_SYSREG, ZS_PHY_RESET, BIT(c->reset_bit), 0);
	if (c->iso_shared)	/* CSIS0: the display uses this bit too (B0 l.253) */
		dev_dbg(c->dev, "PMU + 0x%03x left set (shared)\n", c->iso);
	else
		zpmu_iso(c, false);
}

static void zcs_link_on(struct zcs *c)
{
	u32 w = c->fmt.width, h = c->fmt.height;
	int n;

	zm(c, ZR_CSIS, ZC_CMN_CTRL, ZC_SW_RESET, ZC_SW_RESET);
	for (n = 0; !dry && n < 20 && (zr(c, ZR_CSIS, ZC_CMN_CTRL) & ZC_SW_RESET); n++)
		udelay(10);
	zm(c, ZR_CSIS, ZC_CMN_CTRL, ZC_LANES | ZC_INTERLEAVE,
	   ((c->lanes - 1) << 8) | ZC_INTERLEAVE_VC);
	zm(c, ZR_CSIS, ZC_PHY_CMN_CTRL, GENMASK(4, 1), GENMASK(c->lanes, 1));
	zw(c, ZR_CSIS, ZC_DEBUG_OPT, 1);	/* pixel align */
	zw(c, ZR_CSIS, ZC_ISP_CONFIG(0), (ZC_DT_RAW10 << 2) | ZC_DUAL_PIXEL);
	zw(c, ZR_CSIS, ZC_ISP_RESOL(0), (h << 16) | w);
	for (n = 1; n < 4; n++)		/* wait for VC3: nothing goes there */
		zw(c, ZR_CSIS, ZC_ISP_CONFIG(n), 3 | (ZC_DT_RAW10 << 2) | ZC_DUAL_PIXEL);
	zw(c, ZR_CSIS, ZC_INT_SRC0, ~0U);
	zw(c, ZR_CSIS, ZC_INT_SRC1, ~0U);
	zw(c, ZR_CSIS, ZC_INT_MSK0, ZC_ERR0);
	zw(c, ZR_CSIS, ZC_INT_MSK1, ZC_ERR1);
	zm(c, ZR_CSIS, ZC_CMN_CTRL, ZC_UPDATE_SHADOW, ZC_UPDATE_SHADOW);
	zm(c, ZR_CSIS, ZC_CMN_CTRL, ZC_PHY_SEL | ZC_QCHANNEL_EN, 0);	/* D-PHY */
	zm(c, ZR_CSIS, ZC_PHY_CMN_CTRL, BIT(0), BIT(0));		/* clock lane */
	zm(c, ZR_CSIS, ZC_CMN_CTRL, ZC_CSI_EN, ZC_CSI_EN);
}

static void zcs_link_off(struct zcs *c)
{
	zm(c, ZR_CSIS, ZC_PHY_CMN_CTRL, GENMASK(4, 0), 0);
	zm(c, ZR_CSIS, ZC_CMN_CTRL, ZC_CSI_EN, 0);
	zw(c, ZR_CSIS, ZC_INT_MSK0, 0);
	zw(c, ZR_CSIS, ZC_INT_MSK1, 0);
}

/* abort request, also clears a stale abort (OM) */
static void zcs_dma_abort(struct zcs *c)
{
	u32 src = 0;
	int i;

	zw(c, ZR_DMA, ZD_CMN_CTRL, 1);
	for (i = 0; !dry && i < 100; i++) {
		src = zr(c, ZR_DMA, ZD_INT_SRC);
		if (src & ZD_ABORT_DONE)
			break;
		udelay(10);
	}
	zw(c, ZR_DMA, ZD_INT_SRC, src);
	zw(c, ZR_DMA, ZD_CMN_CTRL, 0);
}

static void zcs_dma_on(struct zcs *c)
{
	unsigned int i;

	zcs_dma_abort(c);
	zw(c, ZR_TOP, ZT_ARB_PRI, 6);
	zm(c, ZR_TOP, ZT_CTRL, ZT_IP_PROCESSING, ZT_IP_PROCESSING);
	zw(c, ZR_TOP, ZT_SRAM_SPLIT, (0x480 << 16) | 0x480);
	zw(c, ZR_TOP, ZT_MATRIX, 0);
	zm(c, ZR_TOP, ZT_TEST_PATTERN, BIT(31), 0);

	zw(c, ZR_DMA, ZD_OTF_FORMAT, 0);
	zw(c, ZR_DMA, ZD_DATA_CTRL, 0);
	zw(c, ZR_DMA, ZD_INT_SRC, ~0U);
	zw(c, ZR_DMA, ZD_INT_MASK, ZD_IRQS);
	zw(c, ZR_DMA, ZD_FMT, 0);		/* 16 bits a pixel, 2D, RAW10 */
	zw(c, ZR_DMA, ZD_RESOL, c->fmt.width);
	zw(c, ZR_DMA, ZD_FCNTSEQ, 0);
	zm(c, ZR_DMA, ZD_CTRL, ZD_UPDT_FRAMEPTR, 0);
	for (i = 0; i < ZCS_SLOTS; i++)
		zw(c, ZR_DMA, ZD_ADDR(i), lower_32_bits(c->slot[i] ? c->slot[i]->dma : c->scratch_dma));
	zw(c, ZR_DMA, ZD_FCNTSEQ, GENMASK(ZCS_SLOTS - 1, 0));
	zm(c, ZR_DMA, ZD_CTRL, ZD_ENABLE | ZD_UPDT_PTR_EN, ZD_ENABLE | ZD_UPDT_PTR_EN);
}

static void zcs_dma_off(struct zcs *c)
{
	zm(c, ZR_DMA, ZD_CTRL, ZD_ENABLE | ZD_UPDT_PTR_EN, 0);
	zw(c, ZR_DMA, ZD_INT_MASK, 0);
	zcs_dma_abort(c);
}

/* ---------------------------------------------------------------- interrupts */

static irqreturn_t zcs_dma_irq(int irq, void *data)
{
	struct zcs *c = data;
	u32 src = readl(c->r[ZR_DMA] + ZD_INT_SRC);
	struct zcs_buf *done, *next;
	bool err;

	if (!(src & ZD_IRQS))
		return IRQ_NONE;
	writel(src, c->r[ZR_DMA] + ZD_INT_SRC);
	spin_lock(&c->slock);
	if (!c->running)
		goto out;
	if (src & (ZD_ERROR | ZD_OVERLAP | ZD_FRAME_DROP)) {
		c->frame_err = true;
		c->n_err_dma++;
	}
	/* both pending: the end belongs to the frame before the start */
	if (src & ZD_FRM_END) {
		done = c->slot[c->cur];
		next = list_first_entry_or_null(&c->queued, struct zcs_buf, list);
		if (next)
			list_del(&next->list);
		c->slot[c->cur] = next;
		writel(lower_32_bits(next ? next->dma : c->scratch_dma), c->r[ZR_DMA] + ZD_ADDR(c->cur));
		err = c->frame_err;
		c->frame_err = false;
		if (done) {
			done->vb.vb2_buf.timestamp = c->ts;
			done->vb.sequence = c->sequence;
			done->vb.field = V4L2_FIELD_NONE;
			vb2_buffer_done(&done->vb.vb2_buf, err ? VB2_BUF_STATE_ERROR : VB2_BUF_STATE_DONE);
			c->n_done++;
		} else {
			c->n_dropped++;
		}
		c->sequence++;
	}
	if (src & ZD_FRM_START) {
		c->cur = FIELD_GET(ZD_ACT_FRAMEPTR, readl(c->r[ZR_DMA] + ZD_ACT_CTRL));
		if (c->cur >= ZCS_SLOTS)
			c->cur = 0;
		c->ts = ktime_get_ns();
	}
out:
	spin_unlock(&c->slock);
	return IRQ_HANDLED;
}

static irqreturn_t zcs_csis_irq(int irq, void *data)
{
	struct zcs *c = data;
	u32 s0 = readl(c->r[ZR_CSIS] + ZC_INT_SRC0), s1 = readl(c->r[ZR_CSIS] + ZC_INT_SRC1);

	if (!s0 && !s1)
		return IRQ_NONE;
	writel(s0, c->r[ZR_CSIS] + ZC_INT_SRC0);
	writel(s1, c->r[ZR_CSIS] + ZC_INT_SRC1);
	spin_lock(&c->slock);
	c->frame_err = true;
	if (!(c->n_err_csis++ % 256))
		dev_warn_ratelimited(c->dev, "link error 0x%08x 0x%08x (%lu)\n", s0, s1, c->n_err_csis);
	if (c->n_err_csis > 100000) {	/* a storm: mask, the stream goes on without them */
		writel(0, c->r[ZR_CSIS] + ZC_INT_MSK0);
		writel(0, c->r[ZR_CSIS] + ZC_INT_MSK1);
	}
	spin_unlock(&c->slock);
	return IRQ_HANDLED;
}

/* ---------------------------------------------------------------------- vb2 */

static int zcs_queue_setup(struct vb2_queue *q, unsigned int *nb, unsigned int *np,
			   unsigned int sizes[], struct device *alloc[])
{
	struct zcs *c = vb2_get_drv_priv(q);

	if (*np)
		return sizes[0] < c->fmt.sizeimage ? -EINVAL : 0;
	*np = 1;
	sizes[0] = c->fmt.sizeimage;
	return 0;
}

static int zcs_buf_prepare(struct vb2_buffer *vb)
{
	struct zcs *c = vb2_get_drv_priv(vb->vb2_queue);
	dma_addr_t a = vb2_dma_contig_plane_dma_addr(vb, 0);

	if (vb2_plane_size(vb, 0) < c->fmt.sizeimage || upper_32_bits(a))
		return -EINVAL;	/* the DMA takes 32-bit addresses */
	vb2_set_plane_payload(vb, 0, c->fmt.sizeimage);
	container_of(to_vb2_v4l2_buffer(vb), struct zcs_buf, vb)->dma = a;
	return 0;
}

static void zcs_buf_queue(struct vb2_buffer *vb)
{
	struct zcs *c = vb2_get_drv_priv(vb->vb2_queue);
	struct zcs_buf *b = container_of(to_vb2_v4l2_buffer(vb), struct zcs_buf, vb);
	unsigned long flags;

	spin_lock_irqsave(&c->slock, flags);
	list_add_tail(&b->list, &c->queued);
	spin_unlock_irqrestore(&c->slock, flags);
}

static void zcs_return_all(struct zcs *c, enum vb2_buffer_state state)
{
	struct zcs_buf *b, *t;
	unsigned long flags;
	unsigned int i;

	spin_lock_irqsave(&c->slock, flags);
	for (i = 0; i < ZCS_SLOTS; i++) {
		if (c->slot[i])
			vb2_buffer_done(&c->slot[i]->vb.vb2_buf, state);
		c->slot[i] = NULL;
	}
	list_for_each_entry_safe(b, t, &c->queued, list) {
		list_del(&b->list);
		vb2_buffer_done(&b->vb.vb2_buf, state);
	}
	spin_unlock_irqrestore(&c->slock, flags);
}

static int zcs_check(struct zcs *c)
{
	struct v4l2_subdev_format f = { .which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = c->sensor_pad };
	const struct zcs_format *zf = NULL;
	s64 lf;
	int ret, i;

	ret = v4l2_subdev_call_state_active(c->sensor, pad, get_fmt, &f);
	if (ret)
		return ret;
	for (i = 0; i < ARRAY_SIZE(zcs_formats); i++)
		if (zcs_formats[i].fourcc == c->fmt.pixelformat)
			zf = &zcs_formats[i];
	if (!zf || f.format.width != c->fmt.width || f.format.height != c->fmt.height ||
	    f.format.code != zf->code)
		return -EPIPE;
	lf = v4l2_get_link_freq(&c->sensor->entity.pads[c->sensor_pad], 10, c->lanes * 2);
	if (lf <= 0)
		return lf ?: -EINVAL;
	if (div_u64(lf * 2, 1000000) != c->lane_mbps) {
		dev_err(c->dev, "%lld Mbit/s a lane, settle %u given for %u only\n",
			div_s64(lf * 2, 1000000), settle ?: c->hs_settle, c->lane_mbps);
		return -EINVAL;
	}
	return 0;
}

static int zcs_start_streaming(struct vb2_queue *q, unsigned int count)
{
	struct zcs *c = vb2_get_drv_priv(q);
	unsigned long flags;
	unsigned int i;
	int ret;

	ret = zcs_check(c);
	if (ret)
		goto err_return;
	ret = video_device_pipeline_start(&c->vdev, &c->pipe);
	if (ret)
		goto err_return;
	if (!dry) {
		ret = pm_runtime_resume_and_get(c->dev);
		if (ret)
			goto err_pipe;
	}
	c->scratch_size = c->fmt.sizeimage;
	c->scratch = dma_alloc_coherent(c->dev, c->scratch_size, &c->scratch_dma, GFP_KERNEL);
	if (!c->scratch || upper_32_bits(c->scratch_dma)) {
		ret = -ENOMEM;
		goto err_pm;
	}
	spin_lock_irqsave(&c->slock, flags);
	for (i = 0; i < ZCS_SLOTS; i++) {
		c->slot[i] = list_first_entry_or_null(&c->queued, struct zcs_buf, list);
		if (c->slot[i])
			list_del(&c->slot[i]->list);
	}
	c->cur = 0;
	c->sequence = 0;
	c->frame_err = false;
	c->n_done = c->n_dropped = c->n_err_dma = c->n_err_csis = 0;
	spin_unlock_irqrestore(&c->slock, flags);

	ret = zcs_phy_on(c);
	if (ret)
		goto err_slots;
	zcs_dma_on(c);
	zcs_link_on(c);
	if (dry) {
		dev_info(c->dev, "dry: %ux%u, %u lanes at %u Mbit/s, settle %u: nothing streamed\n",
			 c->fmt.width, c->fmt.height, c->lanes, c->lane_mbps, settle ?: c->hs_settle);
		ret = -EPERM;
		goto err_slots;
	}
	spin_lock_irqsave(&c->slock, flags);
	c->running = true;
	spin_unlock_irqrestore(&c->slock, flags);
	enable_irq(c->irq_dma);
	enable_irq(c->irq_csis);
	ret = v4l2_subdev_enable_streams(c->sensor, c->sensor_pad, BIT(0));
	if (ret)
		goto err_hw;
	return 0;

err_hw:
	disable_irq(c->irq_csis);
	disable_irq(c->irq_dma);
	spin_lock_irqsave(&c->slock, flags);
	c->running = false;
	spin_unlock_irqrestore(&c->slock, flags);
	zcs_link_off(c);
	zcs_dma_off(c);
	zcs_phy_off(c);
err_slots:
	spin_lock_irqsave(&c->slock, flags);
	for (i = ZCS_SLOTS; i-- > 0;) {
		if (c->slot[i])
			list_add(&c->slot[i]->list, &c->queued);
		c->slot[i] = NULL;
	}
	spin_unlock_irqrestore(&c->slock, flags);
	if (c->scratch)
		dma_free_coherent(c->dev, c->scratch_size, c->scratch, c->scratch_dma);
	c->scratch = NULL;
err_pm:
	if (!dry)
		pm_runtime_put(c->dev);
err_pipe:
	video_device_pipeline_stop(&c->vdev);
err_return:
	zcs_return_all(c, VB2_BUF_STATE_QUEUED);
	return ret;
}

static void zcs_stop_streaming(struct vb2_queue *q)
{
	struct zcs *c = vb2_get_drv_priv(q);
	unsigned long flags;

	v4l2_subdev_disable_streams(c->sensor, c->sensor_pad, BIT(0));
	msleep(40);	/* the frame in flight */
	disable_irq(c->irq_csis);
	disable_irq(c->irq_dma);
	spin_lock_irqsave(&c->slock, flags);
	c->running = false;
	spin_unlock_irqrestore(&c->slock, flags);
	zcs_link_off(c);
	zcs_dma_off(c);
	zcs_phy_off(c);
	if (c->n_err_dma || c->n_err_csis || c->n_dropped)
		dev_info(c->dev, "%lu frames, %lu dropped, %lu DMA and %lu link errors\n",
			 c->n_done, c->n_dropped, c->n_err_dma, c->n_err_csis);
	dma_free_coherent(c->dev, c->scratch_size, c->scratch, c->scratch_dma);
	c->scratch = NULL;
	pm_runtime_put(c->dev);
	video_device_pipeline_stop(&c->vdev);
	zcs_return_all(c, VB2_BUF_STATE_ERROR);
}

static const struct vb2_ops zcs_vb2_ops = {
	.queue_setup = zcs_queue_setup,
	.buf_prepare = zcs_buf_prepare,
	.buf_queue = zcs_buf_queue,
	.start_streaming = zcs_start_streaming,
	.stop_streaming = zcs_stop_streaming,
};

/* --------------------------------------------------------------- video node */

static void zcs_try(struct v4l2_pix_format *p)
{
	unsigned int i;

	for (i = 0; i < ARRAY_SIZE(zcs_formats); i++)
		if (zcs_formats[i].fourcc == p->pixelformat)
			break;
	p->pixelformat = zcs_formats[i < ARRAY_SIZE(zcs_formats) ? i : 0].fourcc;
	p->width = clamp_t(u32, ALIGN(p->width, 8), ZCS_MIN, ZCS_MAX_W);
	p->height = clamp_t(u32, p->height, ZCS_MIN, ZCS_MAX_H);
	p->bytesperline = p->width * 2;	/* lines back to back, 16 bits a pixel */
	p->sizeimage = p->bytesperline * p->height;
	p->field = V4L2_FIELD_NONE;
	p->colorspace = V4L2_COLORSPACE_RAW;
	p->ycbcr_enc = V4L2_YCBCR_ENC_601;
	p->quantization = V4L2_QUANTIZATION_FULL_RANGE;
	p->xfer_func = V4L2_XFER_FUNC_NONE;
}

static int zcs_querycap(struct file *f, void *fh, struct v4l2_capability *cap)
{
	strscpy(cap->driver, "zcam-csis-b1lte", sizeof(cap->driver));
	strscpy(cap->card, "Galaxy S10 camera receiver", sizeof(cap->card));
	return 0;
}

static int zcs_enum_fmt(struct file *f, void *fh, struct v4l2_fmtdesc *d)
{
	unsigned int i, n = 0;

	for (i = 0; i < ARRAY_SIZE(zcs_formats); i++) {
		if (d->mbus_code && d->mbus_code != zcs_formats[i].code)
			continue;
		if (n++ == d->index) {
			d->pixelformat = zcs_formats[i].fourcc;
			return 0;
		}
	}
	return -EINVAL;
}

static int zcs_g_fmt(struct file *f, void *fh, struct v4l2_format *v)
{
	v->fmt.pix = ((struct zcs *)video_drvdata(f))->fmt;
	return 0;
}

static int zcs_try_fmt(struct file *f, void *fh, struct v4l2_format *v)
{
	zcs_try(&v->fmt.pix);
	return 0;
}

static int zcs_s_fmt(struct file *f, void *fh, struct v4l2_format *v)
{
	struct zcs *c = video_drvdata(f);

	if (vb2_is_busy(&c->queue))
		return -EBUSY;
	zcs_try(&v->fmt.pix);
	c->fmt = v->fmt.pix;
	return 0;
}

static const struct v4l2_ioctl_ops zcs_ioctl_ops = {
	.vidioc_querycap = zcs_querycap,
	.vidioc_enum_fmt_vid_cap = zcs_enum_fmt,
	.vidioc_g_fmt_vid_cap = zcs_g_fmt,
	.vidioc_s_fmt_vid_cap = zcs_s_fmt,
	.vidioc_try_fmt_vid_cap = zcs_try_fmt,
	.vidioc_reqbufs = vb2_ioctl_reqbufs,
	.vidioc_create_bufs = vb2_ioctl_create_bufs,
	.vidioc_prepare_buf = vb2_ioctl_prepare_buf,
	.vidioc_querybuf = vb2_ioctl_querybuf,
	.vidioc_qbuf = vb2_ioctl_qbuf,
	.vidioc_dqbuf = vb2_ioctl_dqbuf,
	.vidioc_expbuf = vb2_ioctl_expbuf,
	.vidioc_streamon = vb2_ioctl_streamon,
	.vidioc_streamoff = vb2_ioctl_streamoff,
};

static const struct v4l2_file_operations zcs_fops = {
	.owner = THIS_MODULE,
	.open = v4l2_fh_open,
	.release = vb2_fop_release,
	.poll = vb2_fop_poll,
	.unlocked_ioctl = video_ioctl2,
	.mmap = vb2_fop_mmap,
};

static int zcs_link_validate(struct media_link *link)
{
	return 0;	/* checked against the sensor at stream on (zcs_check) */
}

static const struct media_entity_operations zcs_vdev_ops = {
	.link_validate = zcs_link_validate,
};

static int zcs_register_video(struct zcs *c)
{
	struct vb2_queue *q = &c->queue;
	struct video_device *v = &c->vdev;
	int ret;

	memset(v, 0, sizeof(*v));
	memset(q, 0, sizeof(*q));
	c->fmt = (struct v4l2_pix_format){ .width = 2304, .height = 1728,
					   .pixelformat = V4L2_PIX_FMT_SGRBG10 };
	zcs_try(&c->fmt);
	q->type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
	q->io_modes = VB2_MMAP | VB2_DMABUF;
	q->drv_priv = c;
	q->buf_struct_size = sizeof(struct zcs_buf);
	q->ops = &zcs_vb2_ops;
	q->mem_ops = &vb2_dma_contig_memops;
	q->timestamp_flags = V4L2_BUF_FLAG_TIMESTAMP_MONOTONIC | V4L2_BUF_FLAG_TSTAMP_SRC_SOE;
	q->lock = &c->lock;
	q->dev = c->dev;
	q->min_queued_buffers = 1;
	ret = vb2_queue_init(q);
	if (ret)
		return ret;
	strscpy(v->name, "zcam-csis capture", sizeof(v->name));
	v->fops = &zcs_fops;
	v->ioctl_ops = &zcs_ioctl_ops;
	v->release = video_device_release_empty;
	v->v4l2_dev = &c->v4l2_dev;
	v->queue = q;
	v->lock = &c->lock;
	v->vfl_dir = VFL_DIR_RX;
	v->device_caps = V4L2_CAP_VIDEO_CAPTURE | V4L2_CAP_STREAMING | V4L2_CAP_IO_MC;
	v->entity.ops = &zcs_vdev_ops;
	video_set_drvdata(v, c);
	c->vdev_pad.flags = MEDIA_PAD_FL_SINK | MEDIA_PAD_FL_MUST_CONNECT;
	ret = media_entity_pads_init(&v->entity, 1, &c->vdev_pad);
	if (ret)
		return ret;
	return video_register_device(v, VFL_TYPE_VIDEO, -1);
}

/* ------------------------------------------------------------ the sensor */

static int zcs_bound(struct v4l2_async_notifier *n, struct v4l2_subdev *sd,
		     struct v4l2_async_connection *asd)
{
	struct zcs *c = container_of(n, struct zcs, notifier);
	int pad = media_entity_get_fwnode_pad(&sd->entity, asd->match.fwnode, MEDIA_PAD_FL_SOURCE);

	if (pad < 0)
		return pad;
	c->sensor = sd;
	c->sensor_pad = pad;
	return 0;
}

static int zcs_complete(struct v4l2_async_notifier *n)
{
	struct zcs *c = container_of(n, struct zcs, notifier);
	int ret;

	ret = zcs_register_video(c);
	if (ret)
		return ret;
	ret = media_create_pad_link(&c->sensor->entity, c->sensor_pad, &c->vdev.entity, 0,
				    MEDIA_LNK_FL_ENABLED | MEDIA_LNK_FL_IMMUTABLE);
	if (!ret)
		ret = v4l2_device_register_subdev_nodes(&c->v4l2_dev);
	if (!ret && !media_devnode_is_registered(c->mdev.devnode))
		ret = media_device_register(&c->mdev);
	if (ret) {
		video_unregister_device(&c->vdev);
		return ret;
	}
	dev_info(c->dev, "%s on %u lanes, %s\n", c->sensor->name, c->lanes,
		 dry ? "dry: nothing will stream" : "ready");
	return 0;
}

static void zcs_unbind(struct v4l2_async_notifier *n, struct v4l2_subdev *sd,
		       struct v4l2_async_connection *asd)
{
	struct zcs *c = container_of(n, struct zcs, notifier);

	if (video_is_registered(&c->vdev))
		vb2_video_unregister_device(&c->vdev);
	c->sensor = NULL;
}

static const struct v4l2_async_notifier_operations zcs_notify_ops = {
	.bound = zcs_bound,
	.complete = zcs_complete,
	.unbind = zcs_unbind,
};

static int zcs_parse_endpoint(struct zcs *c)
{
	struct v4l2_fwnode_endpoint ep = { .bus_type = V4L2_MBUS_CSI2_DPHY };
	struct v4l2_async_connection *asd;
	struct fwnode_handle *e;
	int ret;

	v4l2_async_nf_init(&c->notifier, &c->v4l2_dev);
	e = fwnode_graph_get_endpoint_by_id(dev_fwnode(c->dev), 0, 0, FWNODE_GRAPH_ENDPOINT_NEXT);
	if (!e)
		return dev_err_probe(c->dev, -ENODEV, "no endpoint\n");
	ret = v4l2_fwnode_endpoint_parse(e, &ep);
	c->lanes = ep.bus.mipi_csi2.num_data_lanes;
	if (!ret && (c->lanes < 1 || c->lanes > 4))
		ret = -EINVAL;
	if (ret) {
		fwnode_handle_put(e);
		return dev_err_probe(c->dev, ret, "endpoint\n");
	}
	asd = v4l2_async_nf_add_fwnode_remote(&c->notifier, e, struct v4l2_async_connection);
	fwnode_handle_put(e);
	if (IS_ERR(asd))
		return PTR_ERR(asd);
	c->notifier.ops = &zcs_notify_ops;
	return 0;
}

/* ------------------------------------------------------------------- probe */

static int zcs_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node;
	struct zcs *c;
	unsigned int i;
	int ret;

	if (!of_machine_is_compatible("samsung,beyond1lte"))
		return -ENODEV;
	c = devm_kzalloc(dev, sizeof(*c), GFP_KERNEL);
	if (!c)
		return -ENOMEM;
	c->dev = dev;
	mutex_init(&c->lock);
	spin_lock_init(&c->slock);
	INIT_LIST_HEAD(&c->queued);

	if (of_property_read_u32(np, "ztos,csis-id", &c->id) || c->id > 3 ||
	    of_property_read_u32(np, "ztos,phy-reset-bit", &c->reset_bit) || c->reset_bit > 31 ||
	    of_property_read_u32(np, "ztos,hs-settle", &c->hs_settle) || !c->hs_settle ||
	    c->hs_settle > 0xff || of_property_read_u32(np, "ztos,lane-mbps", &c->lane_mbps) ||
	    c->lane_mbps < 2000 || c->lane_mbps > 2999)
		return dev_err_probe(dev, -EINVAL,
				     "ztos,csis-id, phy-reset-bit, hs-settle, lane-mbps (2000-2999)\n");
	if (settle > 0xff)
		return dev_err_probe(dev, -EINVAL, "settle=%u\n", settle);
	c->dc_combo = of_property_read_bool(np, "ztos,dc-combo-phy");
	c->iso_shared = of_property_read_bool(np, "ztos,iso-shared");
	c->pmu = syscon_regmap_lookup_by_phandle_args(np, "samsung,pmu-syscon", 1, &c->iso);
	if (IS_ERR(c->pmu))
		return dev_err_probe(dev, PTR_ERR(c->pmu), "PMU (socle)\n");
	for (i = 0; i < ZR_N; i++) {
		struct resource *r = platform_get_resource_byname(pdev, IORESOURCE_MEM, zr_names[i]);

		if (!r)
			return dev_err_probe(dev, -ENODEV, "reg \"%s\"\n", zr_names[i]);
		c->pa[i] = r->start;
		/* not requested: the DMA top and SYSREG_ISPPRE are shared by the four links */
		c->r[i] = devm_ioremap(dev, r->start, resource_size(r));
		if (!c->r[i])
			return -ENOMEM;
	}
	for (i = 0; i < ARRAY_SIZE(zclk_names); i++)
		c->clks[i].id = zclk_names[i];
	ret = devm_clk_bulk_get(dev, ARRAY_SIZE(zclk_names), c->clks);
	if (ret)
		return dev_err_probe(dev, ret, "clocks (socle)\n");
	ret = dma_set_mask_and_coherent(dev, DMA_BIT_MASK(32));
	if (ret)
		return ret;
	c->irq_csis = platform_get_irq_byname(pdev, "csis");
	c->irq_dma = platform_get_irq_byname(pdev, "dma");
	if (c->irq_csis < 0 || c->irq_dma < 0)
		return dev_err_probe(dev, -ENODEV, "interrupts\n");
	/* off until the hardware is set up, never on with dry=1 */
	ret = devm_request_irq(dev, c->irq_csis, zcs_csis_irq, IRQF_NO_AUTOEN, "zcam-csis", c);
	if (!ret)
		ret = devm_request_irq(dev, c->irq_dma, zcs_dma_irq, IRQF_NO_AUTOEN, "zcam-csis-dma", c);
	if (ret)
		return ret;
	ret = devm_pm_runtime_enable(dev);
	if (ret)
		return ret;

	c->mdev.dev = dev;
	strscpy(c->mdev.model, "Galaxy S10 camera", sizeof(c->mdev.model));
	strscpy(c->mdev.driver_name, ZCS_NOM_LIBCAMERA, sizeof(c->mdev.driver_name));
	snprintf(c->mdev.bus_info, sizeof(c->mdev.bus_info), "platform:%s", dev_name(dev));
	media_device_init(&c->mdev);
	c->v4l2_dev.mdev = &c->mdev;
	ret = v4l2_device_register(dev, &c->v4l2_dev);
	if (ret)
		goto err_mdev;
	platform_set_drvdata(pdev, c);
	ret = zcs_parse_endpoint(c);
	if (ret)
		goto err_v4l2;
	ret = v4l2_async_nf_register(&c->notifier);
	if (ret)
		goto err_nf;
	dev_info(dev, "CSIS%u, settle %u at %u Mbit/s, %s\n", c->id, settle ?: c->hs_settle,
		 c->lane_mbps, dry ? "dry: no register is touched" : "waiting for the sensor");
	return 0;
err_nf:
	v4l2_async_nf_cleanup(&c->notifier);
err_v4l2:
	v4l2_device_unregister(&c->v4l2_dev);
err_mdev:
	media_device_cleanup(&c->mdev);
	return ret;
}

static void zcs_remove(struct platform_device *pdev)
{
	struct zcs *c = platform_get_drvdata(pdev);

	v4l2_async_nf_unregister(&c->notifier);
	v4l2_async_nf_cleanup(&c->notifier);
	media_device_unregister(&c->mdev);
	if (video_is_registered(&c->vdev))
		vb2_video_unregister_device(&c->vdev);
	v4l2_device_unregister(&c->v4l2_dev);
	media_device_cleanup(&c->mdev);
}

static int zcs_runtime_suspend(struct device *dev)
{
	struct zcs *c = dev_get_drvdata(dev);

	clk_bulk_disable_unprepare(ARRAY_SIZE(zclk_names), c->clks);
	return 0;
}

static int zcs_runtime_resume(struct device *dev)
{
	struct zcs *c = dev_get_drvdata(dev);

	return clk_bulk_prepare_enable(ARRAY_SIZE(zclk_names), c->clks);
}

static const struct dev_pm_ops zcs_pm_ops = {
	RUNTIME_PM_OPS(zcs_runtime_suspend, zcs_runtime_resume, NULL)
};

static const struct of_device_id zcs_match[] = {
	{ .compatible = "ztos,exynos9820-csis" },
	{ }
};
MODULE_DEVICE_TABLE(of, zcs_match);

static struct platform_driver zcs_driver = {
	.probe = zcs_probe,
	.remove = zcs_remove,
	.driver = {
		.name = "zcam-csis-b1lte",
		.of_match_table = zcs_match,
		.pm = pm_ptr(&zcs_pm_ops),
	},
};
module_platform_driver(zcs_driver);

MODULE_DESCRIPTION("Galaxy S10 camera receiver: CSIS v5.2 link, D-PHY and write DMA");
MODULE_LICENSE("GPL");
