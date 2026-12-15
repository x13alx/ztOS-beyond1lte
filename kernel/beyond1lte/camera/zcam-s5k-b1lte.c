// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Rear ultra-wide camera of the Galaxy S10 (beyond1lte), S5K3P9: a V4L2
 * sensor sub-device for ztOS 0.6, line 12 (branch 06-camera,
 * docs/versions/06-camera.md). Written for ztOS beyond1lte, 2026-12-12.
 *
 * Written after reading, in full, Samsung Electronics' GPL
 * fimc-is-device-module-3p9.c and fimc-is-cis-3p9.c (kernel a412cfa), the
 * S10's s5k-cis.c (omnipha/linux-exynos9820-upstream b00e3fe21) and the
 * S10e's s5k3p9.c (pulpoff/linux-beyond0lte afb7f3a2a); our own code, no
 * file taken over. Values:
 *   - power order and delays: Samsung's NORMAL scenario (module-3p9.c
 *     l.216-255): VDD_EXT (BUCK2), reset low, analog 2.8 V, digital 1.05 V,
 *     I/O 1.8 V, I2C pins on (10 ms), reset high, MCLK pin function 2, MCLK
 *     (1.1 ms). Our device tree has no power_seq_id for this module, so
 *     VDDIO_1.8V_VT is not used (Samsung l.228-230; OM adds it, B0 does not);
 *   - identity: model 0x3109 (OM, l.172), revision 0xa101 at 0x0002 (DT
 *     rev_reg of fimc-is-3p9@2D);
 *   - mode: 2304x1728 RAW10, 4 lanes, link frequency 1 027 MHz (2 054 Mbit/s a lane,
 *     double data rate), pixel clock 26 MHz / 6 x 0xe2 / 7 x 4, line length 0x13e0,
 *     frame length 0x0728 (Samsung pllinfo 2304x1728_60fps; the same numbers
 *     at B0 and OM); Bayer order GRBG (B0 and OM, checked on their phones);
 *   - stream on: global table, mode table, dual-sync master table (Samsung
 *     mode_change, live focus off), page 0x4000, then 0x0100 = 0x0100;
 *     started when the frame counter 0x0005 leaves 0xff (OM l.555-570).
 * The register tables are not in this file nor in Git: they are made at
 * build time from Samsung's fimc-is-cis-3p9-setA.h by scripts/mk-s5k-tables.py
 * and loaded with request_firmware() ("ztos/s5k3p9-b1lte.bin"; format in
 * zcam_tables_check()). The sensor is powered only while it streams (B0),
 * and once at probe to read its identity.
 *
 * Nothing new runs by default: with dry=1 (the default) the probe and both
 * sequences only log what they would do (no supply, pin, clock nor I2C
 * transfer). Without the device-tree node (CAM06=1 of build-boot-b1lte.sh)
 * nothing binds.
 *
 * Second model, 2026-12-14 (0.6, shell 12, docs/versions/06-journal-s12-camera.md,
 * lot 3): the rear wide-angle S5K2L4, after reading Samsung's
 * fimc-is-device-module-2l4.c (power: l.173-395), fimc-is-cis-2l4.c (set
 * choice l.383-457, init, global setting l.776-802, mode change l.927-1086,
 * low-noise LN2 l.1087-1248, wait l.1531-1615, stream on/off l.1616-1821)
 * and the S10e's s5k3p9.c, which drives the same sensor (B0 e4852ec,
 * s5k2l4_data). Model-driven differences:
 *   - power: reset held low first; VDDD_RET 1.025 V, VDDA 2.8 V, VDDA 2.4 V,
 *     VDDD 1.0 V, VDDAF 3.3 V, VDDIO 1.8 V, VDDQ 1.1 V (1 ms); I2C pins on;
 *     MCLK pin; MCLK (1.5 ms); reset released last (3 ms). The OIS rails
 *     and the OIS reset are left alone (no OIS in 0.6; B0 runs without
 *     them). Off: AF, VDDQ, VDDD, both VDDA, MCLK, pin at rest, reset low,
 *     I2C pins at rest, VDDD_RET, VDDIO (Samsung l.328-362);
 *   - identity 0x20c4; Samsung's set A (the only one built for the S10,
 *     USE_FLIP_WIDE_SENSOR undefined) is for revisions 0xa002 and 0xa102
 *     only: anything else is refused;
 *   - one mode, 4032x3024 RAW10 at 30 fps, 2 054 Mbit/s a lane (Samsung
 *     pllinfo_A_4032x3024_30fps: the same lane rate as the ultra-wide, so
 *     the same receiver settings): pixel clock 1 080.444 MHz, line length
 *     0x0b20, frame length 0x3160; counted in quarter pixel clocks as B0
 *     does (pixel rate x4, line length x4), so that HBLANK stays positive;
 *   - third table: the LN2 low-noise switch Samsung makes after this mode
 *     on sensors from 0xa002 on, with the S10's CAMERA_REAR2 lines
 *     (vendor config bss_v01) that B0 (S10e) leaves out;
 *   - stream on: 0x0100 = 0x0103 (stream, mirrored in both directions, as
 *     Samsung without USE_FLIP_WIDE_SENSOR, and B0); Bayer order GRBG as
 *     streamed (B0, on its phone); started when the frame counter leaves
 *     0xff AND 0x3000 reads 0 (Samsung l.1531-1615); stop: 0x0100 = 0x00
 *     (8 bits, Samsung l.1753-1821).
 */
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/firmware.h>
#include <linux/gpio/consumer.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/pinctrl/consumer.h>
#include <linux/regulator/consumer.h>
#include <linux/unaligned.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-device.h>
#include <media/v4l2-fwnode.h>
#include <media/v4l2-subdev.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the power sequence and the sensor writes instead of making them (default 1)");

#define ZS_REG_MODEL		0x0000
#define ZS_REG_REVISION		0x0002
#define ZS_REG_FRAME_COUNT	0x0005
#define ZS_REG_MODE_SELECT	0x0100
#define ZS_REG_COARSE_INTEG	0x0202
#define ZS_REG_ANALOG_GAIN	0x0204
#define ZS_REG_FRAME_LENGTH	0x0340
#define ZS_REG_TEST_PATTERN	0x0600
#define ZS_REG_PAGE		0xfcfc
#define ZS_REG_2L4_BUSY		0x3000	/* S5K2L4: 0 once streaming (cis-2l4.c l.1560) */
#define ZS_PAGE_SENSOR		0x4000

#define ZS_MCLK_HZ		26000000
#define ZS_GAIN_MIN		0x20	/* x1 (code = gain x 32) */
#define ZS_GAIN_MAX		0x200
#define ZS_FLL_MAX		0xffff

/* Table container, little-endian, made by scripts/mk-s5k-tables.py */
#define ZCT_MAGIC		"ZTS5K\0\0\1"
#define ZCT_HEADER		16	/* magic 8, model 2, revision 2, tables 2, reserved 2 */
#define ZCT_DELAY		0xffff	/* value: microseconds */
#define ZCT_MAX_SIZE		(256 * 1024)
#define ZCT_GLOBAL		0
#define ZCT_MODE			1
#define ZCT_MASTER		2
#define ZCT_TABLES		3

struct zcam_reg {
	u16 reg, val;
	u8 len;		/* 1 or 2 bytes; 0 for a delay */
};

struct zcam_table {
	const struct zcam_reg *regs;
	unsigned int n;
};

#define ZS_MAX_SUPPLIES		7
#define ZS_FIN			0xff	/* end of an index list */

struct zcam_model {
	const char *name, *tables, *mclk_name;
	u16 model_id;
	u16 revision;			/* in the table container: the set it was made for */
	u16 revs_ok[2];			/* sensor revisions that set fits (0: unused) */
	const char * const *supplies;	/* in Samsung's power-on order */
	unsigned int n_supplies;
	u32 set_uV[ZS_MAX_SUPPLIES];	/* voltage set before enabling (0: as is) */
	u32 on_us[ZS_MAX_SUPPLIES];	/* wait after enabling each supply */
	bool reset_first;		/* reset held low before the first supply */
	bool reset_after_mclk;		/* reset released after MCLK, not before */
	u32 mclk_us, reset_us;
	/* power off: supplies before MCLK, then MCLK, pin, (reset, I2C), the rest */
	u8 off_early[ZS_MAX_SUPPLIES + 1], off_late[ZS_MAX_SUPPLIES + 1];
	u32 width, height, llp, fll, code, native_w, native_h;
	u64 pixel_rate;
	const s64 *link_freq;		/* one entry */
	u32 exp_min, exp_margin;
	u16 stream_on;			/* 0x0100, 16 bits */
	u8 stop_len;			/* 0x0100 = 0 on 1 or 2 bytes */
	bool wait_3000;			/* streaming also needs 0x3000 == 0 */
};

static const char * const s5k3p9_supplies[] = { "vddext", "avdd", "dvdd", "dovdd" };
static const s64 s5k3p9_link_freq[] = { 1027000000 };

static const struct zcam_model s5k3p9 = {
	.name = "s5k3p9",
	.tables = "ztos/s5k3p9-b1lte.bin",
	.mclk_name = "CIS_CLK3",
	.model_id = 0x3109,
	.revision = 0xa101,
	.revs_ok = { 0xa101 },
	.supplies = s5k3p9_supplies,
	.n_supplies = ARRAY_SIZE(s5k3p9_supplies),
	/* Samsung module-3p9.c l.216-255: reset low after VDD_EXT, then the rest */
	.reset_first = false,
	.reset_after_mclk = false,
	.mclk_us = 1100,
	.reset_us = 0,
	.off_early = { 3, 2, 1, ZS_FIN },
	.off_late = { 0, ZS_FIN },
	.width = 2304,
	.height = 1728,
	.native_w = 4608,	/* the 2x2 binned mode reads the whole array (OM l.133) */
	.native_h = 3456,
	.llp = 0x13e0,
	.fll = 0x0728,
	.code = MEDIA_BUS_FMT_SGRBG10_1X10,
	.pixel_rate = 559619047ULL,	/* 26 MHz / 6 x 0xe2 / 7 x 4 */
	.link_freq = s5k3p9_link_freq,
	.exp_min = 7,
	.exp_margin = 8,
	.stream_on = 0x0100,
	.stop_len = 2,
	.wait_3000 = false,
};

/* Samsung module-2l4.c l.272-301, without the OIS (as B0) */
static const char * const s5k2l4_supplies[] = {
	"vddret", "avdd", "avdd2", "dvdd", "afvdd", "dovdd", "vddq",
};
static const s64 s5k2l4_link_freq[] = { 1027000000 };	/* 2 054 Mbit/s a lane */

static const struct zcam_model s5k2l4 = {
	.name = "s5k2l4",
	.tables = "ztos/s5k2l4-b1lte.bin",
	.mclk_name = "CIS_CLK0",
	.model_id = 0x20c4,
	.revision = 0xa002,
	.revs_ok = { 0xa002, 0xa102 },	/* cis-2l4.c l.405-407: set A */
	.supplies = s5k2l4_supplies,
	.n_supplies = ARRAY_SIZE(s5k2l4_supplies),
	.set_uV = { 1025000 },		/* VDDD_RET_1.0V_CAM: SET_PIN_VOLTAGE, 1 025 000 */
	.on_us = { 1, 0, 1, 1, 1, 1, 1000 },
	.reset_first = true,
	.reset_after_mclk = true,
	.mclk_us = 1500,
	.reset_us = 3000,
	/* l.328-362: AF, VDDQ, VDDD, VDDA 2.8, VDDA 2.4; ...; VDDD_RET, VDDIO */
	.off_early = { 4, 6, 3, 1, 2, ZS_FIN },
	.off_late = { 0, 5, ZS_FIN },
	.width = 4032,
	.height = 3024,
	.native_w = 4032,
	.native_h = 3024,
	.llp = 0x0b20 * 4,		/* quarter pixel clocks (B0) */
	.fll = 0x3160,
	.code = MEDIA_BUS_FMT_SGRBG10_1X10,
	.pixel_rate = 1080444000ULL * 4,
	.link_freq = s5k2l4_link_freq,
	.exp_min = 0x10,		/* B0 cit_min */
	.exp_margin = 0x30,		/* LN2: max_margin_coarse_integration_time 48 */
	.stream_on = 0x0103,
	.stop_len = 1,
	.wait_3000 = true,
};

static const char * const zcam_test_patterns[] = {
	"Disabled", "Solid Colour", "Colour Bars", "Fade To Grey Colour Bars", "PN9",
};

struct zcam {
	struct i2c_client *client;
	const struct zcam_model *m;
	struct v4l2_subdev sd;
	struct media_pad pad;
	struct v4l2_ctrl_handler ctrls;
	struct v4l2_ctrl *vblank, *exposure;
	struct regulator_bulk_data supplies[ZS_MAX_SUPPLIES];
	struct gpio_desc *reset;
	struct clk *mclk;
	struct pinctrl *pins, *bus_pins;
	struct pinctrl_state *repos, *actif, *i2c_on, *i2c_off;
	const struct firmware *fw;
	struct zcam_table t[ZCT_TABLES];
	unsigned int on;	/* supplies switched on by us (bit n: supply n) */
	unsigned int fait;	/* FAIT_*: pins and clock switched by us */
	bool powered, streaming;
};

static inline struct zcam *to_zcam(struct v4l2_subdev *sd)
{
	return container_of(sd, struct zcam, sd);
}

/* ------------------------------------------------------------ I2C (only path) */

static int zcam_read(struct zcam *c, u16 reg, u8 *buf, int len)
{
	u8 a[2] = { reg >> 8, reg & 0xff };
	struct i2c_msg msgs[] = {
		{ .addr = c->client->addr, .len = 2, .buf = a },
		{ .addr = c->client->addr, .flags = I2C_M_RD, .len = len, .buf = buf },
	};
	int ret;

	if (dry || !c->powered)
		return -EPERM;
	ret = i2c_transfer(c->client->adapter, msgs, ARRAY_SIZE(msgs));
	return ret == ARRAY_SIZE(msgs) ? 0 : ret < 0 ? ret : -EIO;
}

static int zcam_read16(struct zcam *c, u16 reg, u16 *v)
{
	u8 b[2];
	int ret = zcam_read(c, reg, b, 2);

	if (!ret)
		*v = get_unaligned_be16(b);
	return ret;
}

static int zcam_write(struct zcam *c, u16 reg, u16 val, unsigned int len)
{
	u8 b[4] = { reg >> 8, reg & 0xff, val >> 8, val & 0xff };
	int ret;

	if (len == 1)
		b[2] = val & 0xff;
	if (dry) {
		dev_dbg(&c->client->dev, "dry: would write 0x%04x = 0x%04x (%u)\n", reg, val, len);
		return 0;
	}
	if (!c->powered)
		return -EPERM;
	ret = i2c_master_send(c->client, b, 2 + len);
	return ret == 2 + len ? 0 : ret < 0 ? ret : -EIO;
}

static int zcam_write_table(struct zcam *c, const struct zcam_table *t)
{
	unsigned int i;
	int ret;

	/* Samsung, B0 and OM wait 3 ms before each table */
	usleep_range(3000, 3500);
	for (i = 0; i < t->n; i++) {
		if (t->regs[i].reg == ZCT_DELAY) {
			usleep_range(t->regs[i].val, t->regs[i].val + 100);
			continue;
		}
		ret = zcam_write(c, t->regs[i].reg, t->regs[i].val, t->regs[i].len);
		if (ret) {
			dev_err(&c->client->dev, "table[%u] 0x%04x: %d\n", i, t->regs[i].reg, ret);
			return ret;
		}
	}
	return 0;
}

/* ------------------------------------------------------------------- power */

static void zcam_step(struct zcam *c, const char *what)
{
	dev_info(&c->client->dev, "%s%s\n", dry ? "dry: would " : "", what);
}

static int zcam_pins(struct zcam *c, struct pinctrl *p, struct pinctrl_state *s, const char *what)
{
	zcam_step(c, what);
	return dry ? 0 : pinctrl_select_state(p, s);
}

/*
 * Samsung's OFF order, per model. S5K3P9 (l.237-258): reset low, I2C pins at
 * rest, I/O, digital, analog, MCLK, MCLK pin at rest, VDD_EXT last. S5K2L4
 * (l.328-362): see the model. Only what was done is undone (c->on, c->fait),
 * so a failed power-on comes back here.
 */
#define FAIT_I2C	BIT(0)
#define FAIT_PIN	BIT(1)
#define FAIT_MCLK	BIT(2)

static void zcam_supplies_off(struct zcam *c, const u8 *list)
{
	unsigned int k;

	for (k = 0; list[k] != ZS_FIN; k++) {
		unsigned int i = list[k];

		if (!(c->on & BIT(i)))
			continue;
		zcam_step(c, c->m->supplies[i]);
		if (!dry)
			regulator_disable(c->supplies[i].consumer);
		c->on &= ~BIT(i);
	}
}

static void zcam_reset_and_bus_off(struct zcam *c)
{
	zcam_step(c, "hold reset");
	if (!dry)
		gpiod_direction_output(c->reset, 1);
	if (c->fait & FAIT_I2C)
		zcam_pins(c, c->bus_pins, c->i2c_off, "put the I2C pins at rest");
	c->fait &= ~FAIT_I2C;
}

static void zcam_power_off(struct zcam *c)
{
	if (!c->m->reset_after_mclk)
		zcam_reset_and_bus_off(c);
	zcam_supplies_off(c, c->m->off_early);
	if (c->fait & FAIT_MCLK) {
		zcam_step(c, "stop MCLK");
		if (!dry)
			clk_disable_unprepare(c->mclk);
	}
	if (c->fait & FAIT_PIN)
		zcam_pins(c, c->pins, c->repos, "put the MCLK pin at rest");
	if (c->m->reset_after_mclk)
		zcam_reset_and_bus_off(c);
	zcam_supplies_off(c, c->m->off_late);
	WARN_ON(c->on);		/* every supply is in exactly one list */
	c->on = 0;
	c->fait = 0;
	c->powered = false;
}

static int zcam_release_reset(struct zcam *c)
{
	zcam_step(c, "release reset");
	if (!dry)
		gpiod_set_value_cansleep(c->reset, 0);
	if (c->m->reset_us)
		usleep_range(c->m->reset_us, c->m->reset_us + 200);
	return 0;
}

static int zcam_power_on(struct zcam *c)
{
	const struct zcam_model *m = c->m;
	unsigned int i;
	int ret = 0;

	for (i = 0; i < m->n_supplies; i++) {
		/* S5K3P9: after VDD_EXT; S5K2L4: before anything */
		if (i == (m->reset_first ? 0 : 1)) {
			zcam_step(c, "hold reset");
			if (!dry)
				ret = gpiod_direction_output(c->reset, 1);
			if (ret)
				goto err;
		}
		if (m->set_uV[i]) {
			dev_info(&c->client->dev, "%sset %s to %u uV\n", dry ? "dry: would " : "",
				 m->supplies[i], m->set_uV[i]);
			if (!dry) {
				ret = regulator_set_voltage(c->supplies[i].consumer, m->set_uV[i],
							    m->set_uV[i]);
				if (ret)
					goto err;
			}
		}
		zcam_step(c, m->supplies[i]);
		if (!dry) {
			ret = regulator_enable(c->supplies[i].consumer);
			if (ret)
				goto err;
		}
		c->on |= BIT(i);
		if (m->on_us[i])
			usleep_range(m->on_us[i], m->on_us[i] + 10);
	}
	ret = zcam_pins(c, c->bus_pins, c->i2c_on, "put the I2C pins on");
	if (ret)
		goto err;
	c->fait |= FAIT_I2C;
	if (!m->reset_after_mclk) {
		usleep_range(10000, 11000);
		zcam_release_reset(c);
	}
	dev_info(&c->client->dev, "%sgive the MCLK pin to %s\n", dry ? "dry: would " : "",
		 m->mclk_name);
	ret = dry ? 0 : pinctrl_select_state(c->pins, c->actif);
	if (ret)
		goto err;
	c->fait |= FAIT_PIN;
	zcam_step(c, "start MCLK");
	if (!dry) {
		ret = clk_prepare_enable(c->mclk);
		if (ret)
			goto err;
	}
	c->fait |= FAIT_MCLK;
	usleep_range(m->mclk_us, m->mclk_us + 200);
	if (m->reset_after_mclk)
		zcam_release_reset(c);
	c->powered = true;
	return 0;
err:
	dev_err(&c->client->dev, "power on: %d\n", ret);
	zcam_power_off(c);
	return ret;
}

static int zcam_check_id(struct zcam *c)
{
	u16 model, rev;
	int ret;

	if (dry) {
		zcam_step(c, "read the identity (0x0000, 0x0002)");
		return 0;
	}
	ret = zcam_read16(c, ZS_REG_MODEL, &model);
	if (!ret)
		ret = zcam_read16(c, ZS_REG_REVISION, &rev);
	if (ret)
		return ret;
	dev_info(&c->client->dev, "%s: model 0x%04x revision 0x%04x\n", c->m->name, model, rev);
	if (model != c->m->model_id || !rev ||
	    (rev != c->m->revs_ok[0] && rev != c->m->revs_ok[1]))
		return -ENODEV;	/* another revision needs another set of tables */
	return 0;
}

/* ---------------------------------------------------------------- controls */

static int zcam_set_ctrl(struct v4l2_ctrl *ctrl)
{
	struct zcam *c = container_of(ctrl->handler, struct zcam, ctrls);

	if (ctrl->id == V4L2_CID_VBLANK) {
		u32 max = c->m->height + ctrl->val - c->m->exp_margin;

		__v4l2_ctrl_modify_range(c->exposure, c->m->exp_min, max, 1,
					 min_t(u32, c->exposure->val, max));
	}
	if (!c->streaming)
		return 0;	/* applied at stream on */
	switch (ctrl->id) {
	case V4L2_CID_EXPOSURE:
		return zcam_write(c, ZS_REG_COARSE_INTEG, ctrl->val, 2);
	case V4L2_CID_ANALOGUE_GAIN:
		return zcam_write(c, ZS_REG_ANALOG_GAIN, ctrl->val, 2);
	case V4L2_CID_VBLANK:
		return zcam_write(c, ZS_REG_FRAME_LENGTH, c->m->height + ctrl->val, 2);
	case V4L2_CID_TEST_PATTERN:
		return zcam_write(c, ZS_REG_TEST_PATTERN, ctrl->val, 2);
	}
	return 0;
}

static const struct v4l2_ctrl_ops zcam_ctrl_ops = {
	.s_ctrl = zcam_set_ctrl,
};

static int zcam_init_ctrls(struct zcam *c)
{
	const struct zcam_model *m = c->m;
	struct v4l2_ctrl_handler *h = &c->ctrls;
	struct v4l2_fwnode_device_properties props;
	struct v4l2_ctrl *ctrl;
	u32 vblank = m->fll - m->height, hblank = m->llp - m->width;
	int ret;

	v4l2_ctrl_handler_init(h, 10);
	v4l2_ctrl_new_std(h, NULL, V4L2_CID_PIXEL_RATE, m->pixel_rate, m->pixel_rate, 1, m->pixel_rate);
	ctrl = v4l2_ctrl_new_int_menu(h, NULL, V4L2_CID_LINK_FREQ, 0, 0, m->link_freq);
	if (ctrl)
		ctrl->flags |= V4L2_CTRL_FLAG_READ_ONLY;
	ctrl = v4l2_ctrl_new_std(h, NULL, V4L2_CID_HBLANK, hblank, hblank, 1, hblank);
	if (ctrl)
		ctrl->flags |= V4L2_CTRL_FLAG_READ_ONLY;
	c->vblank = v4l2_ctrl_new_std(h, &zcam_ctrl_ops, V4L2_CID_VBLANK, vblank,
				      ZS_FLL_MAX - m->height, 1, vblank);
	c->exposure = v4l2_ctrl_new_std(h, &zcam_ctrl_ops, V4L2_CID_EXPOSURE, m->exp_min,
					m->fll - m->exp_margin, 1, m->fll - m->exp_margin);
	v4l2_ctrl_new_std(h, &zcam_ctrl_ops, V4L2_CID_ANALOGUE_GAIN, ZS_GAIN_MIN, ZS_GAIN_MAX, 1,
			  ZS_GAIN_MIN);
	v4l2_ctrl_new_std_menu_items(h, &zcam_ctrl_ops, V4L2_CID_TEST_PATTERN,
				     ARRAY_SIZE(zcam_test_patterns) - 1, 0, 0, zcam_test_patterns);
	ret = v4l2_fwnode_device_parse(&c->client->dev, &props);
	if (!ret)
		v4l2_ctrl_new_fwnode_properties(h, &zcam_ctrl_ops, &props);
	if (h->error) {
		ret = h->error;
		v4l2_ctrl_handler_free(h);
		return ret;
	}
	c->sd.ctrl_handler = h;
	return 0;
}

/* ----------------------------------------------------------------- streams */

static int zcam_wait_frames(struct zcam *c, bool on)
{
	u8 count, busy = 0;
	int i, ret;

	if (dry)
		return 0;
	for (i = 0; i < 25; i++) {
		usleep_range(10000, 11000);
		ret = zcam_read(c, ZS_REG_FRAME_COUNT, &count, 1);
		if (!ret && on && c->m->wait_3000)
			ret = zcam_read(c, ZS_REG_2L4_BUSY, &busy, 1);
		if (ret)
			return ret;
		if (on ? count != 0xff && !busy : count == 0xff)	/* 0xff: not streaming */
			return 0;
	}
	return -ETIMEDOUT;
}

static int zcam_enable_streams(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
			       u32 pad, u64 mask)
{
	struct zcam *c = to_zcam(sd);
	int ret;

	ret = zcam_power_on(c);
	if (ret)
		return ret;
	ret = zcam_check_id(c);
	if (!ret)
		ret = zcam_write_table(c, &c->t[ZCT_GLOBAL]);
	if (!ret)
		ret = zcam_write_table(c, &c->t[ZCT_MODE]);
	if (!ret)
		ret = zcam_write_table(c, &c->t[ZCT_MASTER]);
	if (!ret)
		ret = zcam_write(c, ZS_REG_PAGE, ZS_PAGE_SENSOR, 2);
	if (ret)
		goto err;
	c->streaming = true;
	ret = __v4l2_ctrl_handler_setup(&c->ctrls);
	if (!ret)
		ret = zcam_write(c, ZS_REG_PAGE, ZS_PAGE_SENSOR, 2);
	if (!ret)
		ret = zcam_write(c, ZS_REG_MODE_SELECT, c->m->stream_on, 2);
	if (!ret)
		ret = zcam_wait_frames(c, true);
	if (ret)
		goto err;
	zcam_step(c, "stream");
	return 0;
err:
	dev_err(&c->client->dev, "stream on: %d\n", ret);
	c->streaming = false;
	zcam_power_off(c);
	return ret;
}

static int zcam_disable_streams(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
				u32 pad, u64 mask)
{
	struct zcam *c = to_zcam(sd);

	zcam_write(c, ZS_REG_PAGE, ZS_PAGE_SENSOR, 2);
	zcam_write(c, ZS_REG_MODE_SELECT, 0x0000, c->m->stop_len);
	if (zcam_wait_frames(c, false))
		dev_warn(&c->client->dev, "stop not confirmed\n");
	c->streaming = false;
	zcam_power_off(c);
	return 0;
}

static void zcam_fill_fmt(const struct zcam *c, struct v4l2_mbus_framefmt *f)
{
	f->width = c->m->width;
	f->height = c->m->height;
	f->code = c->m->code;
	f->field = V4L2_FIELD_NONE;
	f->colorspace = V4L2_COLORSPACE_RAW;
	f->ycbcr_enc = V4L2_YCBCR_ENC_601;
	f->quantization = V4L2_QUANTIZATION_FULL_RANGE;
	f->xfer_func = V4L2_XFER_FUNC_NONE;
}

static int zcam_enum_mbus_code(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
			       struct v4l2_subdev_mbus_code_enum *code)
{
	if (code->index)
		return -EINVAL;
	code->code = to_zcam(sd)->m->code;
	return 0;
}

static int zcam_enum_frame_size(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
				struct v4l2_subdev_frame_size_enum *fse)
{
	struct zcam *c = to_zcam(sd);

	if (fse->index || fse->code != c->m->code)
		return -EINVAL;
	fse->min_width = fse->max_width = c->m->width;
	fse->min_height = fse->max_height = c->m->height;
	return 0;
}

static int zcam_set_fmt(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
			struct v4l2_subdev_format *fmt)
{
	/* one mode a model: whatever is asked, the answer is that mode, RAW10 */
	zcam_fill_fmt(to_zcam(sd), &fmt->format);
	*v4l2_subdev_state_get_format(state, 0) = fmt->format;
	return 0;
}

static int zcam_get_selection(struct v4l2_subdev *sd, struct v4l2_subdev_state *state,
			      struct v4l2_subdev_selection *sel)
{
	switch (sel->target) {
	case V4L2_SEL_TGT_CROP:
	case V4L2_SEL_TGT_CROP_DEFAULT:
	case V4L2_SEL_TGT_CROP_BOUNDS:
	case V4L2_SEL_TGT_NATIVE_SIZE:
		sel->r.left = 0;
		sel->r.top = 0;
		sel->r.width = to_zcam(sd)->m->native_w;
		sel->r.height = to_zcam(sd)->m->native_h;
		return 0;
	}
	return -EINVAL;
}

static int zcam_init_state(struct v4l2_subdev *sd, struct v4l2_subdev_state *state)
{
	zcam_fill_fmt(to_zcam(sd), v4l2_subdev_state_get_format(state, 0));
	return 0;
}

static const struct v4l2_subdev_video_ops zcam_video_ops = {
	.s_stream = v4l2_subdev_s_stream_helper,
};

static const struct v4l2_subdev_pad_ops zcam_pad_ops = {
	.enum_mbus_code = zcam_enum_mbus_code,
	.enum_frame_size = zcam_enum_frame_size,
	.get_fmt = v4l2_subdev_get_fmt,
	.set_fmt = zcam_set_fmt,
	.get_selection = zcam_get_selection,
	.enable_streams = zcam_enable_streams,
	.disable_streams = zcam_disable_streams,
};

static const struct v4l2_subdev_ops zcam_ops = {
	.video = &zcam_video_ops,
	.pad = &zcam_pad_ops,
};

static const struct v4l2_subdev_internal_ops zcam_internal_ops = {
	.init_state = zcam_init_state,
};

/* ------------------------------------------------------------------- tables */

/*
 * The container: header (magic "ZTS5K\0\0\1", model, revision, number of
 * tables = 3, 0), then for each table a u32 count and count entries of
 * 5 bytes (register, value, length), nothing after the last one. Length is
 * 1 or 2, or 0 with register 0xffff (a delay of value microseconds, at most
 * 65 ms). Everything is checked before anything is used.
 */
static int zcam_tables_check(struct zcam *c, const u8 *p, size_t size)
{
	struct device *dev = &c->client->dev;
	size_t at = ZCT_HEADER;
	unsigned int i, j;

	if (size < ZCT_HEADER || size > ZCT_MAX_SIZE || memcmp(p, ZCT_MAGIC, 8) ||
	    get_unaligned_le16(p + 8) != c->m->model_id ||
	    get_unaligned_le16(p + 10) != c->m->revision ||
	    get_unaligned_le16(p + 12) != ZCT_TABLES || get_unaligned_le16(p + 14))
		return dev_err_probe(dev, -EINVAL, "%s: bad header\n", c->m->tables);
	for (i = 0; i < ZCT_TABLES; i++) {
		struct zcam_reg *r;
		u32 n;

		if (size - at < 4)
			return -EINVAL;
		n = get_unaligned_le32(p + at);
		at += 4;
		if (!n || n > (size - at) / 5)
			return dev_err_probe(dev, -EINVAL, "table %u: bad count\n", i);
		r = devm_kcalloc(dev, n, sizeof(*r), GFP_KERNEL);
		if (!r)
			return -ENOMEM;
		for (j = 0; j < n; j++, at += 5) {
			r[j].reg = get_unaligned_le16(p + at);
			r[j].val = get_unaligned_le16(p + at + 2);
			r[j].len = p[at + 4];
			if (r[j].reg == ZCT_DELAY ? r[j].len || r[j].val > 65000 :
			    (r[j].len != 1 && r[j].len != 2) || (r[j].len == 1 && r[j].val > 0xff))
				return dev_err_probe(dev, -EINVAL, "table %u entry %u\n", i, j);
		}
		c->t[i].regs = r;
		c->t[i].n = n;
	}
	if (at != size)
		return dev_err_probe(dev, -EINVAL, "%s: trailing data\n", c->m->tables);
	return 0;
}

/* ------------------------------------------------------------------- probe */

static int zcam_check_endpoint(struct zcam *c)
{
	struct device *dev = &c->client->dev;
	struct v4l2_fwnode_endpoint ep = { .bus_type = V4L2_MBUS_CSI2_DPHY };
	struct fwnode_handle *e;
	int ret;

	e = fwnode_graph_get_next_endpoint(dev_fwnode(dev), NULL);
	if (!e)
		return dev_err_probe(dev, -EINVAL, "no endpoint\n");
	ret = v4l2_fwnode_endpoint_alloc_parse(e, &ep);
	fwnode_handle_put(e);
	if (ret)
		return dev_err_probe(dev, ret, "endpoint\n");
	if (ep.bus.mipi_csi2.num_data_lanes != 4 || ep.nr_of_link_frequencies != 1 ||
	    ep.link_frequencies[0] != c->m->link_freq[0])
		ret = dev_err_probe(dev, -EINVAL, "endpoint: 4 lanes at %lld Hz needed\n",
				    c->m->link_freq[0]);
	v4l2_fwnode_endpoint_free(&ep);
	return ret;
}

static void zcam_release_fw(void *fw)
{
	release_firmware(fw);
}

static int zcam_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct zcam *c;
	unsigned long rate;
	unsigned int i;
	int ret;

	if (!of_machine_is_compatible("samsung,beyond1lte"))
		return -ENODEV;
	c = devm_kzalloc(dev, sizeof(*c), GFP_KERNEL);
	if (!c)
		return -ENOMEM;
	c->client = client;
	c->m = of_device_get_match_data(dev);
	if (WARN_ON(c->m->n_supplies > ZS_MAX_SUPPLIES))
		return -EINVAL;

	ret = zcam_check_endpoint(c);
	if (ret)
		return ret;
	ret = request_firmware(&c->fw, c->m->tables, dev);
	if (ret)
		return dev_err_probe(dev, ret, "%s (made at build time from Samsung's setA)\n",
				     c->m->tables);
	ret = devm_add_action_or_reset(dev, zcam_release_fw, (void *)c->fw);
	if (ret)
		return ret;
	ret = zcam_tables_check(c, c->fw->data, c->fw->size);
	if (ret)
		return ret;

	c->mclk = devm_clk_get(dev, "mclk");
	if (IS_ERR(c->mclk))
		return dev_err_probe(dev, PTR_ERR(c->mclk), "mclk (%s, from the socle)\n",
				     c->m->mclk_name);
	rate = clk_get_rate(c->mclk);
	if (rate != ZS_MCLK_HZ)
		return dev_err_probe(dev, -EINVAL, "mclk at %lu Hz, %u needed\n", rate, ZS_MCLK_HZ);
	for (i = 0; i < c->m->n_supplies; i++)
		c->supplies[i].supply = c->m->supplies[i];
	ret = devm_regulator_bulk_get(dev, c->m->n_supplies, c->supplies);
	if (ret)
		return dev_err_probe(dev, ret, "supplies\n");
	/* asserted = held in reset; GPIOD_ASIS: nothing driven before power-on */
	c->reset = devm_gpiod_get(dev, "reset", GPIOD_ASIS);
	if (IS_ERR(c->reset))
		return dev_err_probe(dev, PTR_ERR(c->reset), "reset\n");
	c->pins = devm_pinctrl_get(dev);
	if (IS_ERR(c->pins))
		return dev_err_probe(dev, PTR_ERR(c->pins), "pins\n");
	c->repos = pinctrl_lookup_state(c->pins, "repos");
	c->actif = pinctrl_lookup_state(c->pins, "mclk");
	c->bus_pins = devm_pinctrl_get(client->adapter->dev.parent);
	if (IS_ERR(c->repos) || IS_ERR(c->actif) || IS_ERR(c->bus_pins))
		return dev_err_probe(dev, -EINVAL, "pin states \"repos\", \"mclk\", bus pins\n");
	c->i2c_on = pinctrl_lookup_state(c->bus_pins, "on_i2c");
	c->i2c_off = pinctrl_lookup_state(c->bus_pins, "off_i2c");
	if (IS_ERR(c->i2c_on) || IS_ERR(c->i2c_off))
		return dev_err_probe(dev, -EINVAL, "bus pin states \"on_i2c\", \"off_i2c\"\n");

	/* identity, as Samsung's probe does; nothing on the wire with dry=1 */
	ret = zcam_power_on(c);
	if (ret)
		return ret;
	ret = zcam_check_id(c);
	zcam_power_off(c);
	if (ret)
		return dev_err_probe(dev, ret, "identity\n");

	v4l2_i2c_subdev_init(&c->sd, client, &zcam_ops);
	v4l2_i2c_subdev_set_name(&c->sd, client, c->m->name, NULL);
	c->sd.internal_ops = &zcam_internal_ops;
	c->sd.flags |= V4L2_SUBDEV_FL_HAS_DEVNODE;
	c->sd.entity.function = MEDIA_ENT_F_CAM_SENSOR;
	ret = zcam_init_ctrls(c);
	if (ret)
		return ret;
	c->pad.flags = MEDIA_PAD_FL_SOURCE;
	ret = media_entity_pads_init(&c->sd.entity, 1, &c->pad);
	if (ret)
		goto err_ctrls;
	c->sd.state_lock = c->ctrls.lock;
	ret = v4l2_subdev_init_finalize(&c->sd);
	if (ret)
		goto err_entity;
	ret = v4l2_async_register_subdev_sensor(&c->sd);
	if (ret)
		goto err_state;
	dev_info(dev, "%s ready, %s\n", c->m->name, dry ? "dry: nothing powered" : "powered while streaming");
	return 0;
err_state:
	v4l2_subdev_cleanup(&c->sd);
err_entity:
	media_entity_cleanup(&c->sd.entity);
err_ctrls:
	v4l2_ctrl_handler_free(&c->ctrls);
	return ret;
}

static void zcam_remove(struct i2c_client *client)
{
	struct v4l2_subdev *sd = i2c_get_clientdata(client);
	struct zcam *c = to_zcam(sd);

	v4l2_async_unregister_subdev(sd);
	v4l2_subdev_cleanup(sd);
	media_entity_cleanup(&sd->entity);
	v4l2_ctrl_handler_free(&c->ctrls);
	if (c->powered || c->on)
		zcam_power_off(c);
}

static void zcam_shutdown(struct i2c_client *client)
{
	struct v4l2_subdev *sd = i2c_get_clientdata(client);

	if (sd && (to_zcam(sd)->powered || to_zcam(sd)->on))
		zcam_power_off(to_zcam(sd));
}

static const struct of_device_id zcam_match[] = {
	{ .compatible = "samsung,s5k3p9", .data = &s5k3p9 },
	{ .compatible = "samsung,s5k2l4", .data = &s5k2l4 },
	{ }
};
MODULE_DEVICE_TABLE(of, zcam_match);

static struct i2c_driver zcam_driver = {
	.driver = {
		.name = "zcam-s5k-b1lte",
		.of_match_table = zcam_match,
	},
	.probe = zcam_probe,
	.remove = zcam_remove,
	.shutdown = zcam_shutdown,
};
module_i2c_driver(zcam_driver);

MODULE_DESCRIPTION("Galaxy S10 rear cameras (ultra-wide S5K3P9, wide S5K2L4), V4L2 sensors");
MODULE_LICENSE("GPL");
MODULE_FIRMWARE("ztos/s5k3p9-b1lte.bin");
MODULE_FIRMWARE("ztos/s5k2l4-b1lte.bin");
