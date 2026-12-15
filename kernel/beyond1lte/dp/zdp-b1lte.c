// SPDX-License-Identifier: GPL-2.0-only
/*
 * zdp-b1lte: the DisplayPort link controller of the Galaxy S10 (beyond1lte,
 * Exynos 9820, 0x130b0000), for the USB-C DisplayPort alternate mode. It is
 * a DRM bridge behind bx-decon's DECON2 output (one DRM device, two outputs).
 *
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6
 * (line 13; docs/versions/06-gpu-video.md, section 10). Our own code. Read
 * in full before writing it, and its model:
 *  - pulpoff/linux-beyond0lte e4852ec, drivers/gpu/drm/tiny/exynos9820-dp.c
 *    (the same SoC, Galaxy S10e: the register map, the AUX transfer, the
 *    training loop, the transfer-unit arithmetic, the LH channel), itself
 *    after Samsung's dpu20/cal_9820/displayport_reg.c;
 *  - the same tree's max77705.c (DP alt mode) and phy-exynos5-usbdrd.c (the
 *    DP instance of the USB/DP combo PHY), for the two interfaces below.
 * Values cross-checked with our own read of the phone (releves/06-live.dts
 * l.8541-8556): reg 0x130b0000, SPI 248, dp,aux_sw_oe gpg1-6,
 * dp,sbu_sw_sel gpg4-0, dp,usb_con_sel gpg0-4.
 *
 * What is ours and not B0's:
 *  - NOTHING is read or written at probe, in any mode: no "version" read
 *    (B0 reads register 0 with nothing guaranteeing the clock), no GPIO set
 *    (all three taken as they are), no pinctrl state applied (the node has
 *    no "default" state; "actif" is selected at power on only);
 *  - module parameter dry (0444), 1 by default:
 *      1  no access at all, ever: power on is refused, the connector stays
 *         disconnected, bx-decon refuses the mode set;
 *      2  "lire" in debugfs only: the gtc clock on, three reads (version,
 *         PLL lock, SST1 function), the clock off; no GPIO, no PHY;
 *      0  real (marche D3 onwards, x13alx's agreement);
 *  - no DPCD write from debugfs, no CEC yet (B0's CEC-over-AUX polling
 *    comes after the link itself works);
 *  - modes capped at 1920x1080 for the first pass (bx-decon's max_width);
 *  - the alt-mode state comes from the port driver of line 3 through
 *    zdp-port-b1lte.h, taken with symbol_get(): this module loads without
 *    it and then stays disconnected.
 */
#include <linux/bitfield.h>
#include <linux/clk.h>
#include <linux/debugfs.h>
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/iopoll.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/phy/phy.h>
#include <linux/pinctrl/consumer.h>
#include <linux/platform_device.h>
#include <linux/workqueue.h>

#include <drm/display/drm_dp_helper.h>
#include <drm/drm_bridge.h>
#include <drm/drm_edid.h>
#include <drm/drm_modes.h>
#include <drm/drm_print.h>

#include "zdp-b1lte.h"
#include "zdp-port-b1lte.h"

#define ZDP_DRY_NONE		0
#define ZDP_DRY_NO_ACCESS	1
#define ZDP_DRY_READ		2

static int zdp_dry = ZDP_DRY_NO_ACCESS;
module_param_named(dry, zdp_dry, int, 0444);
MODULE_PARM_DESC(dry, "0 real, 1 no hardware access (default), 2 three reads from debugfs lire");

/* ---------------------------------------------------------------- registers
 * Offsets in the link controller (displayport_reg.c, as B0 e4852ec names
 * them). Global, AUX (0x1000), PCS (0x3000), SST1 (0x5000), SST2 (0x6000).
 */
#define ZDP_VERSION			0x0000
#define ZDP_SW_RESET			0x0004
#define  ZDP_SW_RESET_EN		BIT(0)
#define ZDP_LANE_COUNT			0x0010
#define ZDP_SW_FUNCTION_EN		0x0014
#define  ZDP_SW_FUNC_EN			BIT(0)
#define ZDP_COMMON_FUNCTION_EN		0x0018
#define  ZDP_PCS_FUNC_EN		BIT(1)
#define  ZDP_AUX_FUNC_EN		BIT(0)
#define ZDP_SST1_FUNCTION_EN		0x001c
#define  ZDP_SST1_LH_PWR_ON_STATUS	BIT(5)
#define  ZDP_SST1_LH_PWR_ON		BIT(4)
#define  ZDP_SST1_VIDEO_FUNC_EN		BIT(0)
#define ZDP_PLL_LOCK_CONTROL		0x002c
#define  ZDP_PLL_LOCK_STATUS		BIT(4)
#define ZDP_IRQ_COMMON_STATUS		0x0108
#define ZDP_IRQ_COMMON_MASK		0x010c

#define ZDP_AUX_CONTROL			0x1000
#define  ZDP_AUX_REPLY_TIMER_MODE	GENMASK(13, 12)
#define ZDP_AUX_TRANSACTION_START	0x1004
#define  ZDP_AUX_TRAN_START		BIT(0)
#define ZDP_AUX_BUFFER_CLEAR		0x1008
#define ZDP_AUX_ADDR_ONLY		0x100c
#define ZDP_AUX_REQUEST_CONTROL		0x1010
#define  ZDP_AUX_REQ_COMM		GENMASK(31, 28)
#define  ZDP_AUX_REQ_ADDR		GENMASK(27, 8)
#define  ZDP_AUX_REQ_LENGTH		GENMASK(5, 0)
#define ZDP_AUX_COMMAND_CONTROL		0x1014
#define  ZDP_AUX_DEFER_CTRL_EN		BIT(8)
#define ZDP_AUX_MONITOR_1		0x1018
#define  ZDP_AUX_CMD_STATUS		GENMASK(11, 8)
#define ZDP_AUX_MONITOR_2		0x101c
#define ZDP_AUX_TX_DATA(n)		(0x1030 + 4 * (n))
#define ZDP_AUX_RX_DATA(n)		(0x1040 + 4 * (n))

#define ZDP_PCS_CONTROL			0x3000
#define  ZDP_PCS_TRAINING_PATTERN	GENMASK(5, 4)
#define  ZDP_PCS_SCRAMBLE_BYPASS	BIT(0)
#define ZDP_PCS_LANE_CONTROL		0x3004
#define ZDP_PCS_TEST_PATTERN_CONTROL	0x3008
#define  ZDP_PCS_QUALITY_PATTERN	GENMASK(2, 0)

#define ZDP_SST1_MAIN_CONTROL		0x5000
#define  ZDP_SST1_MVID_MODE		BIT(11)
#define  ZDP_SST1_VIDEO_MODE		BIT(6)
#define  ZDP_SST1_ENHANCED_MODE		BIT(5)
#define ZDP_SST1_INT_STATUS0		0x5024
#define ZDP_SST1_INT_STATUS1		0x5028
#define ZDP_SST1_INT_MASK0		0x502c
#define ZDP_SST1_MVID_MASTER		0x5044
#define ZDP_SST1_NVID_MASTER		0x5048
#define ZDP_SST1_MVID_SFR		0x504c
#define ZDP_SST1_NVID_SFR		0x5050
#define ZDP_SST1_AS_INT_FEC_OFF		0x5080
#define ZDP_SST1_AS_FRAC_FEC_OFF	0x5084
#define ZDP_SST1_AS_THR_FEC_OFF		0x5088
#define ZDP_SST1_AS_THR_SEL_FEC_OFF	0x508c
#define ZDP_SST1_AS_INT_FEC_ON		0x5090
#define ZDP_SST1_AS_FRAC_FEC_ON		0x5094
#define ZDP_SST1_AS_THR_FEC_ON		0x5098
#define ZDP_SST1_AS_THR_SEL_FEC_ON	0x509c
#define ZDP_SST1_AS_MODE_CONTROL	0x5104
#define ZDP_SST1_VIDEO_CONTROL		0x5400
#define  ZDP_VIDEO_STRM_VALID		GENMASK(9, 8)
#define  ZDP_VIDEO_CEA_RANGE		BIT(7)
#define  ZDP_VIDEO_BPC			GENMASK(6, 4)
#define  ZDP_VIDEO_VSYNC_POS		BIT(1)
#define  ZDP_VIDEO_HSYNC_POS		BIT(0)
#define ZDP_SST1_VIDEO_ENABLE		0x5404
#define ZDP_SST1_VIDEO_TIMING_GEN	0x5408
#define ZDP_SST1_HTOTAL			0x5414
#define ZDP_SST1_VTOTAL			0x5418
#define ZDP_SST1_HFP			0x541c
#define ZDP_SST1_HBP			0x5420
#define ZDP_SST1_HACTIVE		0x5424
#define ZDP_SST1_VFP			0x5428
#define ZDP_SST1_VBP			0x542c
#define ZDP_SST1_VACTIVE		0x5430
#define ZDP_SST1_BIST_CONTROL		0x5450
#define  ZDP_BIST_EN			BIT(3)
#define  ZDP_BIST_TYPE			GENMASK(1, 0)
#define ZDP_SST2_INT_STATUS0		0x6024
#define ZDP_SST2_INT_STATUS1		0x6028

#define ZDP_MAX_LANES			4
/* first pass: 1080p at most (bx-decon max_width 1920), HBR2 at most */
#define ZDP_MAX_W			1920
#define ZDP_MAX_H			1080
#define ZDP_MAX_RATE			540000

struct zdp {
	struct drm_bridge bridge;
	struct device *dev;
	void __iomem *regs;
	struct clk *gtc;
	struct phy *phy;
	struct pinctrl *pinctrl;
	struct pinctrl_state *pins_on;
	struct gpio_desc *aux_en;	/* SBU switch enable (dp,aux_sw_oe) */
	struct gpio_desc *sbu_sel;	/* SBU switch polarity (dp,sbu_sw_sel) */
	struct gpio_desc *port;		/* plug orientation, shared with the PHY */
	struct drm_dp_aux aux;
	struct mutex lock;		/* everything below but the port state */
	struct dentry *debugfs;
	bool powered, trained, bist, video, lh;
	int port_val;
	unsigned int lanes;
	int link_rate;			/* symbol clock in kHz, as drm_dp_helper */
	u8 dpcd[DP_RECEIVER_CAP_SIZE];
	bool dpcd_valid;
	struct drm_display_mode mode;	/* of the running stream */
	bool dry_said;

	/* the port (line 3) */
	struct notifier_block nb;
	int (*port_register)(struct notifier_block *nb);
	void (*port_unregister)(struct notifier_block *nb);
	unsigned long port_state;	/* ZDP_PORT_* without HPD_IRQ */
	bool hpd_enabled;
	struct work_struct hpd_work;
	struct delayed_work link_work;	/* a link lost under a running stream */
	unsigned int link_tries;
};

static inline struct zdp *to_zdp(struct drm_bridge *b)
{
	return container_of(b, struct zdp, bridge);
}

/* CEA VIC 16, for the colour bars of marche D3 */
static const struct drm_display_mode zdp_bist_mode = {
	DRM_MODE("1920x1080", DRM_MODE_TYPE_DRIVER, 148500,
		 1920, 2008, 2052, 2200, 0, 1080, 1084, 1089, 1125, 0,
		 DRM_MODE_FLAG_PHSYNC | DRM_MODE_FLAG_PVSYNC)
};

static inline u32 zdp_rd(struct zdp *dp, u32 reg)
{
	return readl(dp->regs + reg);
}

static inline void zdp_wr(struct zdp *dp, u32 reg, u32 val)
{
	writel(val, dp->regs + reg);
}

static void zdp_rmw(struct zdp *dp, u32 reg, u32 mask, u32 val)
{
	zdp_wr(dp, reg, (zdp_rd(dp, reg) & ~mask) | (val & mask));
}

/* the gate in front of every hardware access: only dry=0 passes */
static int zdp_allowed(struct zdp *dp)
{
	if (READ_ONCE(zdp_dry) == ZDP_DRY_NONE)
		return 0;
	if (!dp->dry_said) {
		dev_info(dp->dev, "dry=%d: no hardware access, link refused\n", READ_ONCE(zdp_dry));
		dp->dry_said = true;
	}
	return -EPERM;
}

/* ---------------------------------------------------------------- AUX */

static ssize_t zdp_aux_transfer(struct drm_dp_aux *aux, struct drm_dp_aux_msg *msg)
{
	struct zdp *dp = container_of(aux, struct zdp, aux);
	bool rd = msg->request & DP_AUX_I2C_READ;
	u8 *buf = msg->buffer;
	u32 v, m1, m2;
	size_t i;
	int ret;

	if (msg->size > DP_AUX_MAX_PAYLOAD_BYTES)
		return -E2BIG;
	/* powered implies dry=0 (zdp_power_on) */
	if (!READ_ONCE(dp->powered))
		return -ENODEV;

	zdp_wr(dp, ZDP_AUX_BUFFER_CLEAR, 1);
	zdp_rmw(dp, ZDP_AUX_COMMAND_CONTROL, ZDP_AUX_DEFER_CTRL_EN, ZDP_AUX_DEFER_CTRL_EN);
	zdp_rmw(dp, ZDP_AUX_CONTROL, ZDP_AUX_REPLY_TIMER_MODE,
		FIELD_PREP(ZDP_AUX_REPLY_TIMER_MODE, 3));
	zdp_wr(dp, ZDP_AUX_REQUEST_CONTROL,
	       FIELD_PREP(ZDP_AUX_REQ_COMM, msg->request & 0xf) |
	       FIELD_PREP(ZDP_AUX_REQ_ADDR, msg->address) |
	       FIELD_PREP(ZDP_AUX_REQ_LENGTH, msg->size ? msg->size - 1 : 0));
	zdp_wr(dp, ZDP_AUX_ADDR_ONLY, msg->size ? 0 : 1);

	/* the payload, four bytes to a register, little end first */
	for (i = 0, v = 0; !rd && i < msg->size; i++) {
		v |= (u32)buf[i] << (8 * (i % 4));
		if (i % 4 == 3 || i == msg->size - 1) {
			zdp_wr(dp, ZDP_AUX_TX_DATA(i / 4), v);
			v = 0;
		}
	}

	zdp_wr(dp, ZDP_AUX_TRANSACTION_START, ZDP_AUX_TRAN_START);
	ret = readl_poll_timeout(dp->regs + ZDP_AUX_TRANSACTION_START, v,
				 !(v & ZDP_AUX_TRAN_START), 10, 50000);
	m1 = zdp_rd(dp, ZDP_AUX_MONITOR_1);
	m2 = zdp_rd(dp, ZDP_AUX_MONITOR_2);
	zdp_wr(dp, ZDP_AUX_ADDR_ONLY, 0);
	if (ret)
		return -ETIMEDOUT;
	if (FIELD_GET(ZDP_AUX_CMD_STATUS, m1) || m2) {
		dev_dbg(dp->dev, "AUX %x@%05x: mon1 %08x mon2 %08x\n",
			msg->request, msg->address, m1, m2);
		udelay(400);
		return -EIO;
	}

	for (i = 0; rd && i < msg->size; i++) {
		if (i % 4 == 0)
			v = zdp_rd(dp, ZDP_AUX_RX_DATA(i / 4));
		buf[i] = v >> (8 * (i % 4));
	}
	msg->reply = DP_AUX_NATIVE_REPLY_ACK | DP_AUX_I2C_REPLY_ACK;
	return msg->size;
}

/* ---------------------------------------------------------------- power */

static int zdp_wait_pll(struct zdp *dp)
{
	u32 v;
	int ret;

	ret = readl_poll_timeout(dp->regs + ZDP_PLL_LOCK_CONTROL, v,
				 v & ZDP_PLL_LOCK_STATUS, 1, 3000);
	if (ret)
		dev_err(dp->dev, "PHY PLL did not lock (%08x)\n", v);
	return ret;
}

/* SST1_LH_PWR_ON: the stream interface from DECON2 (Samsung's decon_reg_start/stop order) */
static int zdp_lh(struct zdp *dp, bool on)
{
	u32 v;
	int ret;

	zdp_rmw(dp, ZDP_SST1_FUNCTION_EN, ZDP_SST1_LH_PWR_ON, on ? ZDP_SST1_LH_PWR_ON : 0);
	ret = readl_poll_timeout(dp->regs + ZDP_SST1_FUNCTION_EN, v,
				 !!(v & ZDP_SST1_LH_PWR_ON_STATUS) == on, 1, 20000);
	if (ret)
		dev_err(dp->dev, "LH channel %s timed out (%08x)\n", on ? "on" : "off", v);
	else
		dp->lh = on;
	return ret;
}

static void zdp_power_off(struct zdp *dp)
{
	if (!dp->powered)
		return;
	zdp_wr(dp, ZDP_SST1_VIDEO_ENABLE, 0);
	zdp_wr(dp, ZDP_SST1_BIST_CONTROL, 0);
	if (dp->lh)
		zdp_lh(dp, false);
	zdp_rmw(dp, ZDP_SW_FUNCTION_EN, ZDP_SW_FUNC_EN, 0);
	mutex_lock(&dp->aux.hw_mutex);	/* an AUX transfer in flight ends first */
	WRITE_ONCE(dp->powered, false);
	mutex_unlock(&dp->aux.hw_mutex);
	dp->trained = dp->bist = dp->video = false;
	phy_power_off(dp->phy);
	phy_exit(dp->phy);
	gpiod_set_value_cansleep(dp->aux_en, 0);
	clk_disable_unprepare(dp->gtc);
	dev_info(dp->dev, "off\n");
}

/* up to the first AUX access (Samsung's displayport_hpd_changed(1)) */
static int zdp_power_on(struct zdp *dp)
{
	u32 v;
	int ret;

	if (dp->powered)
		return 0;
	ret = zdp_allowed(dp);
	if (ret)
		return ret;

	ret = clk_prepare_enable(dp->gtc);
	if (ret)
		return ret;
	if (dp->pins_on) {
		ret = pinctrl_select_state(dp->pinctrl, dp->pins_on);
		if (ret)
			goto err_clk;
	}
	/* the SBU switch: polarity from the plug orientation, then on */
	dp->port_val = gpiod_get_value_cansleep(dp->port);
	if (dp->port_val < 0)
		dp->port_val = 1;
	gpiod_direction_output(dp->sbu_sel, dp->port_val);
	gpiod_direction_output(dp->aux_en, 1);
	msleep(100);

	zdp_wr(dp, ZDP_SW_RESET, ZDP_SW_RESET_EN);
	if (readl_poll_timeout(dp->regs + ZDP_SW_RESET, v, !(v & ZDP_SW_RESET_EN), 1, 100))
		dev_warn(dp->dev, "software reset did not clear\n");

	ret = phy_init(dp->phy);
	if (ret)
		goto err_gpio;
	ret = phy_power_on(dp->phy);
	if (ret)
		goto err_phy;
	ret = zdp_wait_pll(dp);
	if (ret)
		goto err_power;

	zdp_rmw(dp, ZDP_COMMON_FUNCTION_EN, ZDP_PCS_FUNC_EN | ZDP_AUX_FUNC_EN,
		ZDP_PCS_FUNC_EN | ZDP_AUX_FUNC_EN);
	zdp_rmw(dp, ZDP_SST1_FUNCTION_EN, ZDP_SST1_VIDEO_FUNC_EN, ZDP_SST1_VIDEO_FUNC_EN);
	zdp_rmw(dp, ZDP_SW_FUNCTION_EN, ZDP_SW_FUNC_EN, ZDP_SW_FUNC_EN);

	/* no interrupt handler: everything masked, everything cleared */
	zdp_wr(dp, ZDP_IRQ_COMMON_MASK, 0);
	zdp_wr(dp, ZDP_SST1_INT_MASK0, 0);
	zdp_wr(dp, ZDP_IRQ_COMMON_STATUS, ~0u);
	zdp_wr(dp, ZDP_SST1_INT_STATUS0, ~0u);
	zdp_wr(dp, ZDP_SST1_INT_STATUS1, ~0u);
	zdp_wr(dp, ZDP_SST2_INT_STATUS0, ~0u);
	zdp_wr(dp, ZDP_SST2_INT_STATUS1, ~0u);

	/* the PCS lane map follows the plug: DP on the pair USB does not use */
	zdp_wr(dp, ZDP_PCS_LANE_CONTROL, dp->port_val ?
	       (0 << 0) | (1 << 4) | (3 << 8) | (2 << 12) :
	       (3 << 0) | (2 << 4) | (0 << 8) | (1 << 12));

	WRITE_ONCE(dp->powered, true);
	usleep_range(10000, 11000);
	dev_info(dp->dev, "on, version %08x, plug %d\n", zdp_rd(dp, ZDP_VERSION), dp->port_val);
	return 0;

err_power:
	phy_power_off(dp->phy);
err_phy:
	phy_exit(dp->phy);
err_gpio:
	gpiod_set_value_cansleep(dp->aux_en, 0);
err_clk:
	clk_disable_unprepare(dp->gtc);
	return ret;
}

/* dry=2 only: the clock, three reads, the clock off (marche D2) */
static int zdp_read_only(struct zdp *dp, char *out, size_t len)
{
	u32 ver, pll, sst1;
	int ret;

	if (READ_ONCE(zdp_dry) != ZDP_DRY_READ)
		return -EPERM;
	ret = clk_prepare_enable(dp->gtc);
	if (ret)
		return ret;
	ver = zdp_rd(dp, ZDP_VERSION);
	pll = zdp_rd(dp, ZDP_PLL_LOCK_CONTROL);
	sst1 = zdp_rd(dp, ZDP_SST1_FUNCTION_EN);
	clk_disable_unprepare(dp->gtc);
	dev_info(dp->dev, "dry=2: VERSION %#010x PLL_LOCK %#010x SST1_FUNCTION %#010x\n",
		 ver, pll, sst1);
	scnprintf(out, len, "VERSION %#010x PLL_LOCK %#010x SST1_FUNCTION %#010x\n",
		  ver, pll, sst1);
	return 0;
}

/* ---------------------------------------------------------------- training */

static void zdp_pattern(struct zdp *dp, int tps)
{
	zdp_rmw(dp, ZDP_PCS_TEST_PATTERN_CONTROL, ZDP_PCS_QUALITY_PATTERN, 0);
	zdp_rmw(dp, ZDP_PCS_CONTROL, ZDP_PCS_TRAINING_PATTERN | ZDP_PCS_SCRAMBLE_BYPASS,
		FIELD_PREP(ZDP_PCS_TRAINING_PATTERN, tps) | (tps ? ZDP_PCS_SCRAMBLE_BYPASS : 0));
}

static void zdp_pattern_off(struct zdp *dp)
{
	zdp_pattern(dp, 0);
	drm_dp_dpcd_write_byte(&dp->aux, DP_TRAINING_PATTERN_SET, DP_TRAINING_PATTERN_DISABLE);
}

/* the drive levels to the PHY, then the same to the sink (TRAINING_LANEx_SET) */
static int zdp_drive(struct zdp *dp, const u8 *vs, const u8 *pe)
{
	union phy_configure_opts o = { };
	u8 set[ZDP_MAX_LANES];
	unsigned int i;
	int ret;

	for (i = 0; i < dp->lanes; i++) {
		o.dp.voltage[i] = vs[i];
		o.dp.pre[i] = pe[i];
		set[i] = (vs[i] << DP_TRAIN_VOLTAGE_SWING_SHIFT) |
			 (pe[i] << DP_TRAIN_PRE_EMPHASIS_SHIFT) |
			 (vs[i] == 3 ? DP_TRAIN_MAX_SWING_REACHED : 0) |
			 (vs[i] + pe[i] >= 3 ? DP_TRAIN_MAX_PRE_EMPHASIS_REACHED : 0);
	}
	o.dp.set_voltages = 1;
	ret = phy_configure(dp->phy, &o);
	if (ret)
		return ret;
	return drm_dp_dpcd_write_data(&dp->aux, DP_TRAINING_LANE0_SET, set, dp->lanes);
}

/* what the sink asks for; swing + pre-emphasis kept within level 3 */
static void zdp_requested(const u8 *st, unsigned int lanes, u8 *vs, u8 *pe)
{
	unsigned int i;

	for (i = 0; i < lanes; i++) {
		vs[i] = drm_dp_get_adjust_request_voltage(st, i) >> DP_TRAIN_VOLTAGE_SWING_SHIFT;
		pe[i] = drm_dp_get_adjust_request_pre_emphasis(st, i) >> DP_TRAIN_PRE_EMPHASIS_SHIFT;
		pe[i] = min_t(u8, pe[i], 3 - vs[i]);
	}
}

static int zdp_train_at(struct zdp *dp, int rate)
{
	union phy_configure_opts o = { };
	bool enh = drm_dp_enhanced_frame_cap(dp->dpcd);
	u8 st[DP_LINK_STATUS_SIZE], vs[ZDP_MAX_LANES] = { }, pe[ZDP_MAX_LANES] = { };
	u8 link[2], last;
	int tps, n, same, ret;

	o.dp.link_rate = rate / 100;
	o.dp.lanes = dp->lanes;
	o.dp.set_rate = 1;
	o.dp.set_lanes = 1;
	ret = phy_configure(dp->phy, &o);
	if (ret)
		return ret;
	zdp_wr(dp, ZDP_LANE_COUNT, dp->lanes);
	zdp_rmw(dp, ZDP_SST1_MAIN_CONTROL, ZDP_SST1_ENHANCED_MODE, enh ? ZDP_SST1_ENHANCED_MODE : 0);
	ret = zdp_wait_pll(dp);
	if (ret)
		return ret;

	link[0] = drm_dp_link_rate_to_bw_code(rate);
	link[1] = dp->lanes | (enh ? DP_LANE_COUNT_ENHANCED_FRAME_EN : 0);
	ret = drm_dp_dpcd_write_data(&dp->aux, DP_LINK_BW_SET, link, 2);
	if (ret)
		return ret;

	/* clock recovery: TPS1, at most 16 tries, 5 at the same swing */
	zdp_pattern(dp, 1);
	ret = drm_dp_dpcd_write_byte(&dp->aux, DP_TRAINING_PATTERN_SET,
				     DP_TRAINING_PATTERN_1 | DP_LINK_SCRAMBLING_DISABLE);
	if (ret)
		return ret;
	for (n = 0, same = 0; ; n++) {
		ret = zdp_drive(dp, vs, pe);
		if (ret)
			return ret;
		drm_dp_link_train_clock_recovery_delay(&dp->aux, dp->dpcd);
		ret = drm_dp_dpcd_read_link_status(&dp->aux, st);
		if (ret)
			return ret;
		if (drm_dp_clock_recovery_ok(st, dp->lanes))
			break;
		last = vs[0];
		zdp_requested(st, dp->lanes, vs, pe);
		same = vs[0] == last ? same + 1 : 0;
		if (n >= 15 || same >= 4) {
			dev_info(dp->dev, "clock recovery failed at %d: %*ph\n",
				 rate, DP_LINK_STATUS_SIZE, st);
			return -EAGAIN;
		}
	}

	/* channel equalisation: TPS3 if the sink has it, else TPS2, 6 tries */
	tps = drm_dp_tps3_supported(dp->dpcd) ? 3 : 2;
	zdp_pattern(dp, tps);
	ret = drm_dp_dpcd_write_byte(&dp->aux, DP_TRAINING_PATTERN_SET,
				     (tps == 3 ? DP_TRAINING_PATTERN_3 : DP_TRAINING_PATTERN_2) |
				     DP_LINK_SCRAMBLING_DISABLE);
	if (ret)
		return ret;
	for (n = 0; n < 6; n++) {
		drm_dp_link_train_channel_eq_delay(&dp->aux, dp->dpcd);
		ret = drm_dp_dpcd_read_link_status(&dp->aux, st);
		if (ret)
			return ret;
		if (!drm_dp_clock_recovery_ok(st, dp->lanes))
			break;
		if (drm_dp_channel_eq_ok(st, dp->lanes)) {
			zdp_pattern_off(dp);
			dev_info(dp->dev, "link trained: %d kHz x%u, TPS%d, swing %u pre %u\n",
				 rate, dp->lanes, tps, vs[0], pe[0]);
			return 0;
		}
		zdp_requested(st, dp->lanes, vs, pe);
		ret = zdp_drive(dp, vs, pe);
		if (ret)
			return ret;
	}
	dev_info(dp->dev, "equalisation failed at %d: %*ph\n", rate, DP_LINK_STATUS_SIZE, st);
	return -EAGAIN;
}

static unsigned int zdp_port_lanes(struct zdp *dp)
{
	return READ_ONCE(dp->port_state) & ZDP_PORT_FOUR_LANES ? 4 : 2;
}

/* HBR2, then HBR; RBR is not tried (1080p60 needs HBR on two lanes) */
static int zdp_train(struct zdp *dp)
{
	int rate, ret;

	ret = drm_dp_read_dpcd_caps(&dp->aux, dp->dpcd);
	if (ret)
		return ret;
	dp->dpcd_valid = true;
	dp->lanes = min_t(unsigned int, zdp_port_lanes(dp), drm_dp_max_lane_count(dp->dpcd));
	if (dp->lanes != 2 && dp->lanes != 4)
		dp->lanes = 2;

	ret = -EAGAIN;
	for (rate = min(drm_dp_max_link_rate(dp->dpcd), ZDP_MAX_RATE); rate >= 270000;
	     rate = rate == 540000 ? 270000 : 0) {
		ret = zdp_train_at(dp, rate);
		if (!ret) {
			dp->link_rate = rate;
			dp->trained = true;
			return 0;
		}
		zdp_pattern_off(dp);
	}
	return ret;
}

/* ---------------------------------------------------------------- video */

/* Samsung's set_video_configuration(): 24 bpp RGB, timing, M/N, transfer unit */
static int zdp_video(struct zdp *dp, bool on, bool bist, const struct drm_display_mode *m)
{
	const u64 unit = 10000000000ULL;	/* the CAL's 1e-10 fixed point */
	u32 pclk = m->clock, ls = dp->link_rate, i_off, f_off, i_on, f_on;
	u64 tu, tu_on;

	if (!on) {
		zdp_wr(dp, ZDP_SST1_VIDEO_ENABLE, 0);
		zdp_rmw(dp, ZDP_SST1_VIDEO_CONTROL, ZDP_VIDEO_STRM_VALID, 0);
		zdp_wr(dp, ZDP_SST1_BIST_CONTROL, 0);
		dp->bist = dp->video = false;
		return 0;
	}
	if (!dp->trained)
		return -ENOLINK;
	if ((u64)pclk * 24 > (u64)dp->lanes * ls * 8)
		return -ENOSPC;

	zdp_rmw(dp, ZDP_SST1_VIDEO_CONTROL,
		ZDP_VIDEO_CEA_RANGE | ZDP_VIDEO_BPC | ZDP_VIDEO_VSYNC_POS | ZDP_VIDEO_HSYNC_POS,
		(drm_match_cea_mode(m) ? ZDP_VIDEO_CEA_RANGE : 0) |
		FIELD_PREP(ZDP_VIDEO_BPC, 1) |
		(m->flags & DRM_MODE_FLAG_PVSYNC ? ZDP_VIDEO_VSYNC_POS : 0) |
		(m->flags & DRM_MODE_FLAG_PHSYNC ? ZDP_VIDEO_HSYNC_POS : 0));
	zdp_wr(dp, ZDP_SST1_VTOTAL, m->vtotal);
	zdp_wr(dp, ZDP_SST1_HTOTAL, m->htotal);
	zdp_wr(dp, ZDP_SST1_VACTIVE, m->vdisplay);
	zdp_wr(dp, ZDP_SST1_VFP, m->vsync_start - m->vdisplay);
	zdp_wr(dp, ZDP_SST1_VBP, m->vtotal - m->vsync_end);
	zdp_wr(dp, ZDP_SST1_HACTIVE, m->hdisplay);
	zdp_wr(dp, ZDP_SST1_HFP, m->hsync_start - m->hdisplay);
	zdp_wr(dp, ZDP_SST1_HBP, m->htotal - m->hsync_end);

	zdp_wr(dp, ZDP_SST1_MVID_MASTER, pclk >> 1);
	zdp_wr(dp, ZDP_SST1_NVID_MASTER, ls);
	zdp_rmw(dp, ZDP_SST1_MAIN_CONTROL, ZDP_SST1_MVID_MODE, ZDP_SST1_MVID_MODE);
	zdp_wr(dp, ZDP_SST1_MVID_SFR, pclk);
	zdp_wr(dp, ZDP_SST1_NVID_SFR, ls);

	/* transfer-unit fill: 32 x stream bandwidth / link bandwidth, FEC on = /0.976 */
	tu = div64_u64((u64)pclk * 24 * 32 * unit, (u64)dp->lanes * ls * 8);
	tu_on = div64_u64(tu * 1000, 976);
	i_off = div64_u64(tu, unit);
	f_off = div64_u64(tu - (u64)i_off * unit, 10);
	i_on = div64_u64(tu_on, unit);
	f_on = div64_u64(tu_on - (u64)i_on * unit, 10);
	zdp_wr(dp, ZDP_SST1_AS_MODE_CONTROL, 1);
	zdp_wr(dp, ZDP_SST1_AS_THR_SEL_FEC_OFF, 1);
	zdp_wr(dp, ZDP_SST1_AS_THR_SEL_FEC_ON, 1);
	zdp_wr(dp, ZDP_SST1_AS_INT_FEC_OFF, i_off);
	zdp_wr(dp, ZDP_SST1_AS_FRAC_FEC_OFF, f_off);
	zdp_wr(dp, ZDP_SST1_AS_THR_FEC_OFF, i_off <= 2 ? 7 : i_off <= 5 ? 8 : 9);
	zdp_wr(dp, ZDP_SST1_AS_INT_FEC_ON, i_on);
	zdp_wr(dp, ZDP_SST1_AS_FRAC_FEC_ON, f_on);
	zdp_wr(dp, ZDP_SST1_AS_THR_FEC_ON, i_on <= 2 ? 7 : i_on <= 5 ? 8 : 9);

	zdp_wr(dp, ZDP_SST1_VIDEO_TIMING_GEN, 1);
	zdp_rmw(dp, ZDP_SST1_MAIN_CONTROL, ZDP_SST1_VIDEO_MODE, 0);
	if (bist) {
		zdp_wr(dp, ZDP_SST1_BIST_CONTROL, FIELD_PREP(ZDP_BIST_TYPE, 0));
		zdp_rmw(dp, ZDP_SST1_VIDEO_CONTROL, ZDP_VIDEO_STRM_VALID, ZDP_VIDEO_STRM_VALID);
		zdp_rmw(dp, ZDP_SST1_BIST_CONTROL, ZDP_BIST_EN, ZDP_BIST_EN);
	} else {
		zdp_wr(dp, ZDP_SST1_BIST_CONTROL, 0);
		zdp_rmw(dp, ZDP_SST1_VIDEO_CONTROL, ZDP_VIDEO_STRM_VALID, 0);
	}
	zdp_wr(dp, ZDP_SST1_VIDEO_ENABLE, 1);
	dp->bist = bist;
	dp->video = !bist;
	dev_info(dp->dev, "%s %ux%u (%u kHz), link %u kHz x%u, TU %u.%09u\n",
		 bist ? "colour bars" : "stream", m->hdisplay, m->vdisplay, pclk,
		 ls, dp->lanes, i_off, f_off);
	return 0;
}

/* ---------------------------------------------------------------- for bx-decon */

int zdp_b1lte_dry(struct drm_bridge *bridge)
{
	return READ_ONCE(zdp_dry);
}
EXPORT_SYMBOL_GPL(zdp_b1lte_dry);

int zdp_b1lte_stream_on(struct drm_bridge *bridge, const struct drm_display_mode *mode)
{
	struct zdp *dp = to_zdp(bridge);
	int ret;

	guard(mutex)(&dp->lock);
	ret = zdp_power_on(dp);
	if (ret)
		return ret;
	if (!dp->trained) {
		ret = zdp_train(dp);
		if (ret)
			goto err;
	}
	drm_mode_copy(&dp->mode, mode);
	dp->link_tries = 0;
	ret = zdp_video(dp, true, false, mode);
	if (ret)
		goto err;
	/* Samsung's order: the LH channel before DECON2 starts */
	ret = zdp_lh(dp, true);
	if (ret)
		goto err;
	return 0;
err:
	dev_err(dp->dev, "stream %s: %d\n", mode->name, ret);
	zdp_power_off(dp);
	return ret;
}
EXPORT_SYMBOL_GPL(zdp_b1lte_stream_on);

void zdp_b1lte_stream_off(struct drm_bridge *bridge)
{
	struct zdp *dp = to_zdp(bridge);

	guard(mutex)(&dp->lock);
	zdp_power_off(dp);
}
EXPORT_SYMBOL_GPL(zdp_b1lte_stream_off);

/* ---------------------------------------------------------------- bridge */

static int zdp_attach(struct drm_bridge *bridge, struct drm_encoder *encoder,
		      enum drm_bridge_attach_flags flags)
{
	return flags & DRM_BRIDGE_ATTACH_NO_CONNECTOR ? 0 : -EINVAL;
}

/*
 * Connected while the alt mode is configured, whatever HPD says: a dock
 * drops HPD when its AUX is idle and raises it again at the next access
 * (B0's finding). Under dry, never connected.
 */
static enum drm_connector_status zdp_detect(struct drm_bridge *bridge,
					    struct drm_connector *connector)
{
	struct zdp *dp = to_zdp(bridge);

	if (READ_ONCE(zdp_dry) != ZDP_DRY_NONE)
		return connector_status_disconnected;
	return READ_ONCE(dp->port_state) & ZDP_PORT_CONFIGURED ?
	       connector_status_connected : connector_status_disconnected;
}

static const struct drm_edid *zdp_edid_read(struct drm_bridge *bridge,
					    struct drm_connector *connector)
{
	struct zdp *dp = to_zdp(bridge);
	const struct drm_edid *edid;
	bool was_on;

	guard(mutex)(&dp->lock);
	was_on = dp->powered;
	if (!was_on && zdp_power_on(dp))
		return NULL;
	if (!drm_dp_read_dpcd_caps(&dp->aux, dp->dpcd))
		dp->dpcd_valid = true;
	edid = drm_edid_read_ddc(connector, &dp->aux.ddc);
	if (!was_on)
		zdp_power_off(dp);
	return edid;
}

static enum drm_mode_status zdp_mode_valid(struct drm_bridge *bridge,
					   const struct drm_display_info *info,
					   const struct drm_display_mode *mode)
{
	struct zdp *dp = to_zdp(bridge);
	unsigned int lanes = zdp_port_lanes(dp);
	int rate = ZDP_MAX_RATE;

	if (dp->dpcd_valid) {
		rate = min(drm_dp_max_link_rate(dp->dpcd), rate);
		lanes = min_t(unsigned int, lanes, drm_dp_max_lane_count(dp->dpcd));
	}
	if (mode->flags & DRM_MODE_FLAG_INTERLACE)
		return MODE_NO_INTERLACE;
	if (mode->hdisplay > ZDP_MAX_W || mode->vdisplay > ZDP_MAX_H)
		return MODE_BAD;
	if ((u64)mode->clock * 24 > (u64)lanes * rate * 8)
		return MODE_CLOCK_HIGH;
	return MODE_OK;
}

static void zdp_hpd_enable(struct drm_bridge *bridge)
{
	struct zdp *dp = to_zdp(bridge);

	WRITE_ONCE(dp->hpd_enabled, true);
	schedule_work(&dp->hpd_work);
}

static void zdp_hpd_disable(struct drm_bridge *bridge)
{
	WRITE_ONCE(to_zdp(bridge)->hpd_enabled, false);
}

static const struct drm_bridge_funcs zdp_bridge_funcs = {
	.attach = zdp_attach,
	.detect = zdp_detect,
	.edid_read = zdp_edid_read,
	.mode_valid = zdp_mode_valid,
	.hpd_enable = zdp_hpd_enable,
	.hpd_disable = zdp_hpd_disable,
};

static void zdp_hpd_work(struct work_struct *work)
{
	struct zdp *dp = container_of(work, struct zdp, hpd_work);
	bool connected = READ_ONCE(dp->port_state) & ZDP_PORT_CONFIGURED;

	if (!connected)
		dp->dpcd_valid = false;
	if (READ_ONCE(dp->hpd_enabled) && READ_ONCE(zdp_dry) == ZDP_DRY_NONE)
		drm_bridge_hpd_notify(&dp->bridge, connected ? connector_status_connected :
							    connector_status_disconnected);
}

/*
 * After an IRQ_HPD or HPD back: a link that lost its lock under a running
 * stream is trained again where it is, the stream left running (B0,
 * 2026-11-20: a dock resets its DP-to-HDMI converter after the first
 * training). A few tries, further apart each time.
 */
static void zdp_link_work(struct work_struct *work)
{
	struct zdp *dp = container_of(to_delayed_work(work), struct zdp, link_work);
	u8 st[DP_LINK_STATUS_SIZE];
	int rate, ret;

	guard(mutex)(&dp->lock);
	if (!dp->powered || !dp->video)
		return;
	ret = drm_dp_dpcd_read_link_status(&dp->aux, st);
	if (!ret && dp->trained && drm_dp_channel_eq_ok(st, dp->lanes)) {
		dp->link_tries = 0;
		return;
	}
	if (!ret) {
		dev_info(dp->dev, "link lost (%*ph): training again\n", DP_LINK_STATUS_SIZE, st);
		rate = dp->link_rate;
		dp->trained = false;
		ret = zdp_train(dp);
		if (!ret && dp->link_rate != rate)
			ret = zdp_video(dp, true, false, &dp->mode);
		if (!ret) {
			dp->link_tries = 0;
			return;
		}
	}
	if (++dp->link_tries <= 5)
		mod_delayed_work(system_wq, &dp->link_work, msecs_to_jiffies(250 << dp->link_tries));
	else
		dev_warn(dp->dev, "link not trained again: %d\n", ret);
}

static int zdp_port_event(struct notifier_block *nb, unsigned long state, void *data)
{
	struct zdp *dp = container_of(nb, struct zdp, nb);
	unsigned long old = READ_ONCE(dp->port_state);

	WRITE_ONCE(dp->port_state, state & ~ZDP_PORT_HPD_IRQ);
	schedule_work(&dp->hpd_work);
	if (READ_ONCE(zdp_dry) == ZDP_DRY_NONE &&
	    (state & ZDP_PORT_HPD_IRQ || state & ~old & ZDP_PORT_HPD))
		mod_delayed_work(system_wq, &dp->link_work, msecs_to_jiffies(100));
	return NOTIFY_OK;
}

/* the port driver of line 3, if it is there (no link-time dependency) */
static void zdp_port_get(struct zdp *dp)
{
	dp->port_register = symbol_get(zb1lte_dp_port_register_notifier);
	dp->port_unregister = symbol_get(zb1lte_dp_port_unregister_notifier);
	if (!dp->port_register || !dp->port_unregister) {
		if (dp->port_register)
			symbol_put(zb1lte_dp_port_register_notifier);
		if (dp->port_unregister)
			symbol_put(zb1lte_dp_port_unregister_notifier);
		dp->port_register = NULL;
		dp->port_unregister = NULL;
		dev_info(dp->dev, "no USB-C port driver: DisplayPort stays disconnected\n");
		return;
	}
	dp->nb.notifier_call = zdp_port_event;
	if (dp->port_register(&dp->nb)) {
		symbol_put(zb1lte_dp_port_register_notifier);
		symbol_put(zb1lte_dp_port_unregister_notifier);
		dp->port_register = NULL;
		dp->port_unregister = NULL;
	}
}

static void zdp_port_put(struct zdp *dp)
{
	if (!dp->port_unregister)
		return;
	dp->port_unregister(&dp->nb);
	symbol_put(zb1lte_dp_port_register_notifier);
	symbol_put(zb1lte_dp_port_unregister_notifier);
}

/* ---------------------------------------------------------------- debugfs
 * lire   (read, dry=2)  the three reads of marche D2
 * power  (write, dry=0) 1/0: controller, PHY and AUX on / off
 * train  (write, dry=0) link training
 * bist   (write, dry=0) 1/0: 1920x1080p60 colour bars, no DECON2 (marche D3)
 * edid   (read, dry=0)  the sink's EDID, link powered
 * state  (read)         flags and, powered, a few registers
 */
static int lire_show(struct seq_file *s, void *unused)
{
	struct zdp *dp = s->private;
	char buf[96];
	int ret;

	guard(mutex)(&dp->lock);
	ret = zdp_read_only(dp, buf, sizeof(buf));
	if (ret)
		return ret;
	seq_puts(s, buf);
	return 0;
}
DEFINE_SHOW_ATTRIBUTE(lire);

static ssize_t power_write(struct file *f, const char __user *ub, size_t len, loff_t *pos)
{
	struct zdp *dp = file_inode(f)->i_private;
	bool on;
	int ret = kstrtobool_from_user(ub, len, &on);

	if (ret)
		return ret;
	guard(mutex)(&dp->lock);
	if (on)
		ret = zdp_power_on(dp);
	else
		zdp_power_off(dp);
	return ret ?: len;
}

static ssize_t train_write(struct file *f, const char __user *ub, size_t len, loff_t *pos)
{
	struct zdp *dp = file_inode(f)->i_private;
	int ret;

	guard(mutex)(&dp->lock);
	if (!dp->powered)
		return -ENODEV;
	dp->trained = false;
	ret = zdp_train(dp);
	return ret ?: len;
}

static ssize_t bist_write(struct file *f, const char __user *ub, size_t len, loff_t *pos)
{
	struct zdp *dp = file_inode(f)->i_private;
	bool on;
	int ret = kstrtobool_from_user(ub, len, &on);

	if (ret)
		return ret;
	guard(mutex)(&dp->lock);
	if (!dp->powered)
		return -ENODEV;
	ret = zdp_video(dp, on, true, &zdp_bist_mode);
	return ret ?: len;
}

static int edid_show(struct seq_file *s, void *unused)
{
	struct zdp *dp = s->private;
	u8 edid[EDID_LENGTH], off = 0;
	struct i2c_msg msgs[] = {
		{ .addr = DDC_ADDR, .flags = 0, .len = 1, .buf = &off },
		{ .addr = DDC_ADDR, .flags = I2C_M_RD, .len = EDID_LENGTH, .buf = edid },
	};
	int ret;

	guard(mutex)(&dp->lock);
	if (!dp->powered)
		return -ENODEV;
	ret = i2c_transfer(&dp->aux.ddc, msgs, 2);
	if (ret != 2)
		return ret < 0 ? ret : -EIO;
	seq_write(s, edid, sizeof(edid));
	return 0;
}
DEFINE_SHOW_ATTRIBUTE(edid);

static int state_show(struct seq_file *s, void *unused)
{
	static const u32 regs[] = {
		ZDP_VERSION, ZDP_LANE_COUNT, ZDP_SW_FUNCTION_EN, ZDP_COMMON_FUNCTION_EN,
		ZDP_SST1_FUNCTION_EN, ZDP_PLL_LOCK_CONTROL, ZDP_PCS_CONTROL,
		ZDP_PCS_LANE_CONTROL, ZDP_SST1_MAIN_CONTROL, ZDP_SST1_VIDEO_CONTROL,
		ZDP_SST1_VIDEO_ENABLE, ZDP_SST1_BIST_CONTROL,
	};
	struct zdp *dp = s->private;
	unsigned int i;

	guard(mutex)(&dp->lock);
	seq_printf(s, "dry %d port %#lx powered %d trained %d (%d kHz x%u) bist %d video %d lh %d\n",
		   READ_ONCE(zdp_dry), READ_ONCE(dp->port_state), dp->powered, dp->trained,
		   dp->link_rate, dp->lanes, dp->bist, dp->video, dp->lh);
	for (i = 0; dp->powered && i < ARRAY_SIZE(regs); i++)
		seq_printf(s, "%04x: %08x\n", regs[i], zdp_rd(dp, regs[i]));
	return 0;
}
DEFINE_SHOW_ATTRIBUTE(state);

static const struct file_operations power_fops = { .owner = THIS_MODULE, .write = power_write };
static const struct file_operations train_fops = { .owner = THIS_MODULE, .write = train_write };
static const struct file_operations bist_fops = { .owner = THIS_MODULE, .write = bist_write };

/* ---------------------------------------------------------------- probe
 * No register, GPIO, pinctrl, clock or PHY access here, whatever dry is.
 */
static int zdp_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct zdp *dp;
	int ret;

	dp = devm_drm_bridge_alloc(dev, struct zdp, bridge, &zdp_bridge_funcs);
	if (IS_ERR(dp))
		return PTR_ERR(dp);
	dp->dev = dev;
	ret = devm_mutex_init(dev, &dp->lock);
	if (ret)
		return ret;

	dp->regs = devm_platform_ioremap_resource(pdev, 0);	/* a mapping, not an access */
	if (IS_ERR(dp->regs))
		return PTR_ERR(dp->regs);
	dp->gtc = devm_clk_get(dev, "gtc");
	if (IS_ERR(dp->gtc))
		return dev_err_probe(dev, PTR_ERR(dp->gtc), "gtc clock\n");
	dp->phy = devm_phy_get(dev, "dp");
	if (IS_ERR(dp->phy))
		return dev_err_probe(dev, PTR_ERR(dp->phy), "dp phy\n");
	dp->aux_en = devm_gpiod_get(dev, "aux-en", GPIOD_ASIS);
	if (IS_ERR(dp->aux_en))
		return dev_err_probe(dev, PTR_ERR(dp->aux_en), "aux-en gpio\n");
	dp->sbu_sel = devm_gpiod_get(dev, "sbu-sel", GPIOD_ASIS);
	if (IS_ERR(dp->sbu_sel))
		return dev_err_probe(dev, PTR_ERR(dp->sbu_sel), "sbu-sel gpio\n");
	dp->port = devm_gpiod_get(dev, "port", GPIOD_ASIS | GPIOD_FLAGS_BIT_NONEXCLUSIVE);
	if (IS_ERR(dp->port))
		return dev_err_probe(dev, PTR_ERR(dp->port), "port gpio\n");
	/* the pins' "actif" state, applied at power on only (no "default" in the node) */
	dp->pinctrl = devm_pinctrl_get(dev);
	if (!IS_ERR(dp->pinctrl)) {
		dp->pins_on = pinctrl_lookup_state(dp->pinctrl, "actif");
		if (IS_ERR(dp->pins_on))
			dp->pins_on = NULL;
	}

	dp->aux.name = "zdp-b1lte";
	dp->aux.dev = dev;
	dp->aux.transfer = zdp_aux_transfer;
	drm_dp_aux_init(&dp->aux);
	dp->lanes = 2;
	INIT_WORK(&dp->hpd_work, zdp_hpd_work);
	INIT_DELAYED_WORK(&dp->link_work, zdp_link_work);

	dp->debugfs = debugfs_create_dir("zdp-b1lte", NULL);
	debugfs_create_file("lire", 0400, dp->debugfs, dp, &lire_fops);
	debugfs_create_file("power", 0200, dp->debugfs, dp, &power_fops);
	debugfs_create_file("train", 0200, dp->debugfs, dp, &train_fops);
	debugfs_create_file("bist", 0200, dp->debugfs, dp, &bist_fops);
	debugfs_create_file("edid", 0400, dp->debugfs, dp, &edid_fops);
	debugfs_create_file("state", 0400, dp->debugfs, dp, &state_fops);
	platform_set_drvdata(pdev, dp);

	dp->bridge.of_node = dev->of_node;
	dp->bridge.type = DRM_MODE_CONNECTOR_DisplayPort;
	dp->bridge.ops = DRM_BRIDGE_OP_DETECT | DRM_BRIDGE_OP_EDID | DRM_BRIDGE_OP_HPD;
	ret = devm_drm_bridge_add(dev, &dp->bridge);
	if (ret) {
		debugfs_remove_recursive(dp->debugfs);
		return ret;
	}
	zdp_port_get(dp);
	dev_info(dev, "DisplayPort bridge, dry=%d (nothing read or written)\n", READ_ONCE(zdp_dry));
	return 0;
}

static void zdp_remove(struct platform_device *pdev)
{
	struct zdp *dp = platform_get_drvdata(pdev);

	zdp_port_put(dp);
	cancel_work_sync(&dp->hpd_work);
	cancel_delayed_work_sync(&dp->link_work);
	debugfs_remove_recursive(dp->debugfs);
	guard(mutex)(&dp->lock);
	zdp_power_off(dp);
}

static const struct of_device_id zdp_of_match[] = {
	{ .compatible = "samsung,exynos9820-dp" },
	{ }
};
MODULE_DEVICE_TABLE(of, zdp_of_match);

static struct platform_driver zdp_driver = {
	.probe = zdp_probe,
	.remove = zdp_remove,
	.driver = {
		.name = "zdp-b1lte",
		.of_match_table = zdp_of_match,
	},
};
module_platform_driver(zdp_driver);

MODULE_DESCRIPTION("Galaxy S10 DisplayPort link controller (ztOS)");
MODULE_LICENSE("GPL");
