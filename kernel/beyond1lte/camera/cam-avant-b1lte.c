// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Power sequence of the Galaxy S10 (beyond1lte) front camera, S5K3J1: step K4
 * of docs/etudes/etude-camera-plan.md (docs/procedures/procedure-camera.md, section 4).
 * Written for ztOS beyond1lte, 2026-12-06.
 *
 * Order, delays and supplies from Samsung Electronics' GPL
 * fimc-is-device-module-3j1.c (kernel a412cfa, l.266-323; beyond1lte is built
 * with CONFIG_CAMERA_BSS_V01, so with USE_BUCK2_REGULATOR_CONTROL); register
 * layout and voltage steps from s2mpb02-regulator.c / s2mpb02-regulator.h;
 * voltages from this phone's device tree.
 *
 * MCLK (ztOS 0.6, line 12, docs/versions/06-camera.md 3.1): CIS_CLK1 of the
 * socle's clock provider (CMU_CMU, one owner: the kernel's clock driver),
 * asked through the clock API only (cam_mclk). The
 * provider switches the output Q-channel (0x1a24300c); this module touches
 * no register of the CMU. MCLK starts with dry=0 only if clk_get_rate()
 * gives 26 MHz (EXT_CLK_Mhz of the S5K3J1); the rate is never set here.
 *
 * The S2MPB02 (I2C 0x59) belongs to ztOS's flash driver s2mpb02-flash-b1lte,
 * its only owner. Since ztOS 0.6 (line 12, branch 06-camera, 2026-12-12) the
 * five supplies are that driver's regulators (exynos9820-beyond1lte-cam-alims
 * and -cam-avant-alims.dtsi): this module is a plain regulator consumer. It
 * never sees a register of the chip; the voltages are the device tree's,
 * set by the regulator core; BUCK2 is shared with the ultra-wide camera and
 * counted by the core.
 *
 * Nothing new runs by default: with dry=1 (the default) the probe and both
 * sequences only read and log what they would write. A supply already on
 * when the sequence starts stops it before any write. Power is cut again on
 * "marche" = 0, after duree_max seconds, on unbind and on shutdown.
 *
 * Step K4, continued (branch camera-051): the pins of I2C_CAM2 (gpc0-4/5) are
 * switched with the "on_i2c" and "off_i2c" states of the bus node, as Samsung
 * does; with the camera on, "echo 1 > identite" reads the model and revision
 * of the S5K3J1 (I2C reads only, never with dry=1).
 */
#include <linux/clk.h>
#include <linux/delay.h>
#include <linux/device.h>
#include <linux/gpio/consumer.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/pinctrl/consumer.h>
#include <linux/platform_device.h>
#include <linux/regulator/consumer.h>
#include <linux/workqueue.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the planned writes instead of making them (default 1)");

static unsigned int duree_max = 30;
module_param(duree_max, uint, 0444);
MODULE_PARM_DESC(duree_max, "Seconds before the camera is powered off again (1-120, default 30)");

/*
 * MCLK must be 26 MHz (EXT_CLK_Mhz of SAM fimc-is-cis-3j1.h l.17; SAM
 * fimc-is-v7_0_0/setup-fimc-is-sensor.c l.160-162 sets CIS_CLK1 to 26 MHz).
 * The provider reads the rate from the mux and divider S-Boot left (OSCCLK /
 * 1, read at step K1) and writes neither (06-camera.md 3.1).
 */
#define MCLK_HZ			26000000

/*
 * The S5K3J1 on I2C_CAM2 (hsi2c@10880000): address 0x10, identity read the
 * way Samsung (fimc-is-cis-3j1.c l.320, model_id at 0x0000; revision at
 * rev_reg 0x0002, 2 bytes, 0xa101: DT l.9298, fimc-is-cis.c l.263-265) and
 * butztill/s10-linux d8135b2 (s5k-cis.c l.35-36, l.202: 0x30a1, 0xa101) do:
 * a 16-bit register address, then two bytes, big-endian. Only read.
 */
#define S5K3J1_ADDR		0x10
#define S5K3J1_REG_MODEL	0x0000
#define S5K3J1_REG_REV		0x0002
#define S5K3J1_MODEL		0x30a1
#define S5K3J1_REV		0xa101

struct supply {
	const char *id;		/* "<id>-supply" in the device tree */
	const char *name;	/* SAM fimc-is-device-module-3j1.c, and its rail */
	bool shared;		/* also used by another camera */
	unsigned int delay_us;	/* after enable */
};

/* Power-on order of SAM (l.266-292); voltages in the device tree */
static const struct supply supplies[] = {
	{ "vddext", "VDD_EXT_1P3_PB02 (BUCK2)", true, 0 },
	{ "vddaf", "VDDAF_2.8V_VT (LDO16)", false, 0 },
	{ "avdd", "VDDA_2.95V_VT (LDO13)", false, 0 },
	{ "dovdd", "VDDIO_1.8V_VT (LDO6)", false, 0 },
	{ "dvdd", "VDDD_1.05V_VT (LDO5)", false, 1000 },
};
/* Power-off order of SAM (l.312-320): LDO16, LDO5, LDO13, LDO6, BUCK2 */
static const u8 off_order[] = { 1, 4, 2, 3, 0 };

#define FAIT_SEL	BIT(8)
#define FAIT_RESET	BIT(9)
#define FAIT_MCLK	BIT(10)	/* CIS_CLK1 enabled by us */
#define FAIT_I2C	BIT(11)
#define FAIT_PINMCLK	BIT(12)	/* gpc1-5 put in function 2 */

struct cam {
	struct device *dev;
	struct regulator *reg[ARRAY_SIZE(supplies)];
	struct gpio_desc *reset, *sel;
	struct pinctrl *pins;
	struct pinctrl_state *repos, *mclk;
	/* I2C_CAM2: the adapter, and its own pin states, switched the way
	 * Samsung's fimc_is_i2c_pin_control() does (fimc-is-i2c-config.c
	 * l.59-90): "on_i2c" at power-on, "off_i2c" at power-off */
	struct i2c_adapter *bus;
	struct pinctrl *bus_pins;
	struct pinctrl_state *i2c_on, *i2c_off;
	int id_ret;		/* last identity read: 1 none, 2 dry, <0 error */
	u16 id_model, id_rev;
	struct clk *mclk_clk;	/* CIS_CLK1 of the socle */
	unsigned int fait;	/* bit n: supplies[n] switched on by us */
	bool on;
	struct mutex lock;
	struct delayed_work coupe;
};

/* The only way to the supplies: logged with dry=1, asked of the core otherwise. */
static int cam_alim(struct cam *c, int i, bool on)
{
	int ret;

	if (dry) {
		dev_info(c->dev, "dry: would %s %s\n", on ? "enable" : "disable", supplies[i].name);
		return 0;
	}
	if (on)
		ret = regulator_enable(c->reg[i]);
	else
		ret = regulator_disable(c->reg[i]);
	dev_info(c->dev, "%s %s (%d)\n", supplies[i].name, on ? "on" : "off", ret);
	return ret;
}

static void cam_gpio(struct cam *c, struct gpio_desc *g, const char *name, int val)
{
	if (dry) {
		dev_info(c->dev, "dry: would set %s to %d\n", name, val);
		return;
	}
	gpiod_direction_output_raw(g, val);
	dev_info(c->dev, "%s -> %d\n", name, val);
}

static int cam_pins(struct cam *c, struct pinctrl *p, struct pinctrl_state *s, const char *name)
{
	if (dry) {
		dev_info(c->dev, "dry: would select pin state %s\n", name);
		return 0;
	}
	return pinctrl_select_state(p, s);
}

/* One register of the S5K3J1: never with dry=1 (the sensor is not powered) */
static int cam_lit16(struct cam *c, u16 reg, u16 *val)
{
	u8 a[2] = { reg >> 8, reg & 0xff }, d[2];
	struct i2c_msg m[2] = {
		{ .addr = S5K3J1_ADDR, .flags = 0, .len = 2, .buf = a },
		{ .addr = S5K3J1_ADDR, .flags = I2C_M_RD, .len = 2, .buf = d },
	};
	int ret;

	if (dry) {
		dev_info(c->dev, "dry: would read 0x%04x of the S5K3J1 at 0x%02x\n", reg, S5K3J1_ADDR);
		return 0;
	}
	ret = i2c_transfer(c->bus, m, 2);
	if (ret != 2)
		return ret < 0 ? ret : -EIO;
	*val = d[0] << 8 | d[1];
	return 0;
}

/* The only way to MCLK: logged with dry=1, asked of the socle's provider otherwise. */
static int cam_mclk(struct cam *c, bool on)
{
	int ret = 0;

	if (dry) {
		dev_info(c->dev, "dry: would %s CIS_CLK1\n", on ? "enable" : "disable");
		return 0;
	}
	if (on)
		ret = clk_prepare_enable(c->mclk_clk);
	else
		clk_disable_unprepare(c->mclk_clk);
	dev_info(c->dev, "CIS_CLK1 %s (%d)\n", on ? "on" : "off", ret);
	return ret;
}

/* Undo what was done, in Samsung's power-off order (l.295-323). */
static void cam_off(struct cam *c)
{
	int i;

	if (c->fait & FAIT_SEL)		/* "gpio_subcam_sel low" */
		cam_gpio(c, c->sel, "subcam_sel gpg4-3", 0);
	if (c->fait & FAIT_MCLK)
		cam_mclk(c, false);
	if (c->fait & FAIT_PINMCLK)
		cam_pins(c, c->pins, c->repos, "repos (gpc1-5)");
	if (c->fait & FAIT_RESET)	/* "rst_low" */
		cam_gpio(c, c->reset, "reset gpg2-5", 0);
	if (c->fait & FAIT_I2C)		/* "off_i2c" */
		cam_pins(c, c->bus_pins, c->i2c_off, "off_i2c (gpc0-4/5, fonction 0)");
	for (i = 0; i < ARRAY_SIZE(off_order); i++) {
		if (c->fait & BIT(off_order[i]))
			cam_alim(c, off_order[i], false);
	}
	c->fait = 0;
	c->on = false;
}

static int cam_on(struct cam *c)
{
	unsigned long rate;
	int i, ret;

	/*
	 * K-R1: a supply of this camera alone already on stops everything,
	 * before any write. BUCK2 is shared: on for the ultra-wide is normal.
	 */
	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		if (supplies[i].shared)
			continue;
		ret = regulator_is_enabled(c->reg[i]);
		if (ret < 0)
			return ret;
		if (ret) {
			dev_err(c->dev, "ARRET: %s already on, nothing written\n", supplies[i].name);
			return -EBUSY;
		}
	}
	rate = clk_get_rate(c->mclk_clk);
	if (rate != MCLK_HZ) {
		dev_info(c->dev, "MCLK: CIS_CLK1 at %lu Hz, 26 MHz not established (K1)\n", rate);
		if (!dry) {
			dev_err(c->dev, "ARRET: MCLK not established, nothing written\n");
			return -EPERM;
		}
	}

	/* 1. BUCK2 (USE_BUCK2_REGULATOR_CONTROL) */
	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		if (i == 1) {
			/* 2. "gpio_subcam_sel high": value 0, then 2 ms */
			cam_gpio(c, c->sel, "subcam_sel gpg4-3", 0);
			c->fait |= FAIT_SEL;
			usleep_range(2000, 2100);
		}
		ret = cam_alim(c, i, true);
		if (ret)
			goto err;
		c->fait |= BIT(i);
		if (supplies[i].delay_us)
			usleep_range(supplies[i].delay_us, supplies[i].delay_us + 100);
	}
	/* "on_i2c", then 10 us: gpc0-4/5 in function 2 (SAM l.283) */
	c->fait |= FAIT_I2C;
	ret = cam_pins(c, c->bus_pins, c->i2c_on, "on_i2c (gpc0-4/5, fonction 2)");
	if (ret)
		goto err;
	udelay(10);
	/* "rst_high" */
	cam_gpio(c, c->reset, "reset gpg2-5", 1);
	c->fait |= FAIT_RESET;
	/* MCLK (rate checked above): pin function 2, then CIS_CLK1, then 9 ms */
	c->fait |= FAIT_PINMCLK;
	ret = cam_pins(c, c->pins, c->mclk, "mclk (gpc1-5, fonction 2)");
	if (ret)
		goto err;
	ret = cam_mclk(c, true);
	if (ret)
		goto err;
	c->fait |= FAIT_MCLK;
	usleep_range(9000, 9100);
	c->on = true;
	schedule_delayed_work(&c->coupe, secs_to_jiffies(duree_max));
	dev_info(c->dev, "front camera %s (cut in %u s)\n", dry ? "dry: would be on" : "on", duree_max);
	return 0;
err:
	dev_err(c->dev, "power-on failed (%d), undoing\n", ret);
	cam_off(c);
	return ret;
}

static void cam_coupe(struct work_struct *w)
{
	struct cam *c = container_of(to_delayed_work(w), struct cam, coupe);

	mutex_lock(&c->lock);
	if (c->on) {
		dev_info(c->dev, "duree_max reached, powering off\n");
		cam_off(c);
	}
	mutex_unlock(&c->lock);
}

static ssize_t marche_store(struct device *dev, struct device_attribute *attr,
			    const char *buf, size_t n)
{
	struct cam *c = dev_get_drvdata(dev);
	bool on;
	int ret = 0;

	if (kstrtobool(buf, &on))
		return -EINVAL;
	if (!on)
		cancel_delayed_work_sync(&c->coupe);
	mutex_lock(&c->lock);
	if (on && !c->on)
		ret = cam_on(c);
	else if (!on && c->on)
		cam_off(c);
	mutex_unlock(&c->lock);
	return ret ? ret : n;
}

static ssize_t marche_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct cam *c = dev_get_drvdata(dev);

	return sysfs_emit(buf, "%d\n", c->on);
}
static DEVICE_ATTR_RW(marche);

/* echo 1 > identite: reads model and revision of the S5K3J1, only while the
 * camera is on (marche = 1); cat identite: the last result */
static ssize_t identite_store(struct device *dev, struct device_attribute *attr,
			      const char *buf, size_t n)
{
	struct cam *c = dev_get_drvdata(dev);
	bool v;
	int ret = 0;

	if (kstrtobool(buf, &v) || !v)
		return -EINVAL;
	mutex_lock(&c->lock);
	if (!c->on) {
		dev_err(c->dev, "ARRET: identity read with the camera off\n");
		ret = -EPERM;
	} else {
		c->id_model = c->id_rev = 0;
		ret = cam_lit16(c, S5K3J1_REG_MODEL, &c->id_model);
		if (!ret)
			ret = cam_lit16(c, S5K3J1_REG_REV, &c->id_rev);
		c->id_ret = ret ? ret : dry ? 2 : 0;
		if (ret)
			dev_err(c->dev, "S5K3J1: read failed (%d)\n", ret);
		else if (!dry)
			dev_info(c->dev, "S5K3J1: model 0x%04x revision 0x%04x (expected 0x%04x 0x%04x)\n",
				 c->id_model, c->id_rev, S5K3J1_MODEL, S5K3J1_REV);
	}
	mutex_unlock(&c->lock);
	return ret ? ret : n;
}

static ssize_t identite_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct cam *c = dev_get_drvdata(dev);

	if (c->id_ret == 1)
		return sysfs_emit(buf, "aucune\n");
	if (c->id_ret == 2)
		return sysfs_emit(buf, "dry\n");
	if (c->id_ret < 0)
		return sysfs_emit(buf, "erreur %d\n", c->id_ret);
	return sysfs_emit(buf, "model 0x%04x revision 0x%04x %s\n", c->id_model, c->id_rev,
			  c->id_model == S5K3J1_MODEL && c->id_rev == S5K3J1_REV ? "CONFORME" : "ECART");
}
static DEVICE_ATTR_RW(identite);

static struct attribute *cam_attrs[] = { &dev_attr_marche.attr, &dev_attr_identite.attr, NULL };
ATTRIBUTE_GROUPS(cam);

static void cam_release(void *data)
{
	struct cam *c = data;

	cancel_delayed_work_sync(&c->coupe);
	mutex_lock(&c->lock);
	if (c->on)
		cam_off(c);
	mutex_unlock(&c->lock);
}

static void cam_put_bus(void *data)
{
	i2c_put_adapter(data);
}

static void cam_put_pins(void *data)
{
	pinctrl_put(data);
}

static int cam_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np;
	struct cam *c;
	char prop[24];
	int i, ret;

	if (!of_machine_is_compatible("samsung,beyond1lte"))
		return -ENODEV;
	if (duree_max < 1 || duree_max > 120)
		return dev_err_probe(dev, -EINVAL, "duree_max %u out of 1-120\n", duree_max);
	c = devm_kzalloc(dev, sizeof(*c), GFP_KERNEL);
	if (!c)
		return -ENOMEM;
	c->dev = dev;
	mutex_init(&c->lock);
	INIT_DELAYED_WORK(&c->coupe, cam_coupe);

	/*
	 * the five supplies, regulators of s2mpb02-flash-b1lte; each must be
	 * named in the device tree (never the core's dummy regulator). A rail
	 * S-Boot left on is not registered by that driver: the probe waits.
	 */
	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		snprintf(prop, sizeof(prop), "%s-supply", supplies[i].id);
		if (!of_property_present(dev->of_node, prop))
			return dev_err_probe(dev, -EINVAL, "no %s\n", prop);
		c->reg[i] = devm_regulator_get(dev, supplies[i].id);
		if (IS_ERR(c->reg[i]))
			return dev_err_probe(dev, PTR_ERR(c->reg[i]), "%s\n", supplies[i].name);
	}

	/* pins: requested as they are, nothing driven before "marche" */
	c->reset = devm_gpiod_get(dev, "reset", GPIOD_ASIS);
	if (IS_ERR(c->reset))
		return dev_err_probe(dev, PTR_ERR(c->reset), "reset gpg2-5\n");
	c->sel = devm_gpiod_get(dev, "subcam-sel", GPIOD_ASIS);
	if (IS_ERR(c->sel))
		return dev_err_probe(dev, PTR_ERR(c->sel), "subcam_sel gpg4-3\n");
	c->pins = devm_pinctrl_get(dev);
	if (IS_ERR(c->pins))
		return dev_err_probe(dev, PTR_ERR(c->pins), "pinctrl\n");
	c->repos = pinctrl_lookup_state(c->pins, "repos");
	c->mclk = pinctrl_lookup_state(c->pins, "mclk");
	if (IS_ERR(c->repos) || IS_ERR(c->mclk))
		return dev_err_probe(dev, -EINVAL, "pin states repos and mclk\n");

	/* I2C_CAM2: its adapter, and the pin states of its controller node */
	np = of_parse_phandle(dev->of_node, "ztos,i2c", 0);
	if (!np)
		return dev_err_probe(dev, -EINVAL, "no ztos,i2c\n");
	c->bus = of_get_i2c_adapter_by_node(np);
	of_node_put(np);
	if (!c->bus)
		return -EPROBE_DEFER;
	ret = devm_add_action_or_reset(dev, cam_put_bus, c->bus);
	if (ret)
		return ret;
	c->bus_pins = pinctrl_get(c->bus->dev.parent);
	if (IS_ERR(c->bus_pins))
		return dev_err_probe(dev, PTR_ERR(c->bus_pins), "pinctrl of I2C_CAM2\n");
	ret = devm_add_action_or_reset(dev, cam_put_pins, c->bus_pins);
	if (ret)
		return ret;
	c->i2c_on = pinctrl_lookup_state(c->bus_pins, "on_i2c");
	c->i2c_off = pinctrl_lookup_state(c->bus_pins, "off_i2c");
	if (IS_ERR(c->i2c_on) || IS_ERR(c->i2c_off))
		return dev_err_probe(dev, -EINVAL, "pin states on_i2c and off_i2c of I2C_CAM2\n");
	c->id_ret = 1;
	/* MCLK: CIS_CLK1 of the socle (clocks, clock-names "mclk"); got, never enabled here */
	c->mclk_clk = devm_clk_get(dev, "mclk");
	if (IS_ERR(c->mclk_clk))
		return dev_err_probe(dev, PTR_ERR(c->mclk_clk), "CIS_CLK1 (clocks, clock-names \"mclk\")\n");

	for (i = 0; i < ARRAY_SIZE(supplies); i++)
		dev_info(dev, "%s: %s, %d uV\n", supplies[i].name,
			 regulator_is_enabled(c->reg[i]) > 0 ? "on" : "off",
			 regulator_get_voltage(c->reg[i]));
	dev_info(dev, "CIS_CLK1 %lu Hz; reset %d sel %d; %s\n", clk_get_rate(c->mclk_clk),
		 gpiod_get_raw_value(c->reset), gpiod_get_raw_value(c->sel),
		 dry ? "dry: no write" : "writes allowed");
	platform_set_drvdata(pdev, c);
	return devm_add_action_or_reset(dev, cam_release, c);
}

static void cam_shutdown(struct platform_device *pdev)
{
	struct cam *c = platform_get_drvdata(pdev);

	if (c)
		cam_release(c);
}

static const struct of_device_id cam_match[] = {
	{ .compatible = "ztos,beyond1lte-cam-avant" },
	{ }
};
MODULE_DEVICE_TABLE(of, cam_match);

static struct platform_driver cam_driver = {
	.probe = cam_probe,
	.shutdown = cam_shutdown,
	.driver = {
		.name = "cam-avant-b1lte",
		.of_match_table = cam_match,
		.dev_groups = cam_groups,
		.suppress_bind_attrs = true,
	},
};
module_platform_driver(cam_driver);

MODULE_DESCRIPTION("Galaxy S10 front camera (S5K3J1) power sequence, step K4");
MODULE_LICENSE("GPL");
MODULE_SOFTDEP("pre: s2mpb02-flash-b1lte");
