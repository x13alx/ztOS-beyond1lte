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
 * voltages from this phone's device tree. MCLK is the CIS1 output Q-channel
 * of CMU_CMU (DMYQCH_CON_DFTMUX_TOP_QCH_CIS_CLK1, 0x1a24300c), switched the
 * way butztill/s10-linux d8135b2 s10-cis-clock.c (GPL-2.0-only) does.
 *
 * The S2MPB02 (I2C 0x59) belongs to ztOS's flash driver s2mpb02-flash-b1lte
 * (branch capteurs-05): this module borrows that driver's regmap and its
 * single write path (read, modify, log in dry mode), never another client on
 * the same address. It touches only BUCK2 (0x0d, 0x0e) and LDO5, LDO6,
 * LDO13, LDO16 (0x22, 0x23, 0x2a, 0x2d); never BUCK1, LDO17 (grip) or the
 * flash registers.
 *
 * Nothing new runs by default: with dry=1 (the default) the probe and both
 * sequences only read and log what they would write. A supply already on
 * when the sequence starts stops it before any write. Power is cut again on
 * "marche" = 0, after duree_max seconds, on unbind and on shutdown.
 *
 * Step K4, continued (branch camera-051): the pins of I2C_CAM2 (gpc0-4/5) are
 * switched with the "on_i2c" and "off_i2c" states of the bus node, as Samsung
 * does; with the camera on, "echo 1 > identite" reads the model and revision
 * of the S5K3J1 (I2C reads only, never with dry=1). MCLK starts with dry=0
 * only if CIS_CLK1 already runs at 26 MHz (OSCCLK, divider 1).
 */
#include <linux/delay.h>
#include <linux/device.h>
#include <linux/gpio/consumer.h>
#include <linux/i2c.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/pinctrl/consumer.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>
#include <linux/workqueue.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the planned writes instead of making them (default 1)");

static unsigned int duree_max = 30;
module_param(duree_max, uint, 0444);
MODULE_PARM_DESC(duree_max, "Seconds before the camera is powered off again (1-120, default 30)");

/* S2MPB02 registers (SAM enum s2mpb02_reg) */
#define PB02_B2CTRL1		0x0d	/* BUCK2 enable, bits 7:6 */
#define PB02_B2CTRL2		0x0e	/* BUCK2 voltage */
#define PB02_L5CTRL		0x22
#define PB02_L6CTRL		0x23
#define PB02_L13CTRL		0x2a
#define PB02_L16CTRL		0x2d
#define PB02_LDO_EN		0x80	/* S2MPB02_LDO_ENABLE_MASK */
#define PB02_LDO_VSEL		0x7f	/* S2MPB02_LDO_VSEL_MASK */
#define PB02_BUCK_EN		0xc0	/* S2MPB02_BUCK_ENABLE_MASK */
#define PB02_BUCK_VSEL		0xff	/* S2MPB02_BUCK_VSEL_MASK */

/* CMU_CMU (SAM cmucal-sfr.c): CIS_CLK1 mux, divider, output Q-channel */
#define CIS1_MUX		0x1a241014
#define CIS1_DIV		0x1a241810
#define CIS1_QCH		0x1a24300c
#define QCH_HW_EN		BIT(0)	/* 0: software control */
#define QCH_REQ			BIT(1)
#define QCH_IGNORE_PM		BIT(2)
/*
 * MCLK must be 26 MHz (EXT_CLK_Mhz of SAM fimc-is-cis-3j1.h l.17; SAM
 * fimc-is-v7_0_0/setup-fimc-is-sensor.c l.160-162 sets CIS_CLK1 to 26 MHz).
 * MUX_CLKCMU_CIS_CLK1 selects OSCCLK_CMU (0, 26 MHz) or PLL_SHARED2_DIV2 (1)
 * (SAM cmucal-node.c l.360-363), select = bit 0 (cmucal-sfr.c l.2944);
 * CLKCMU_CIS_CLK1 divides by DIVRATIO + 1, bits 4:0 (l.3551). Only OSCCLK / 1
 * gives exactly 26 MHz (PLL_SHARED2_DIV2 is 400 MHz, and 400 / 26 is not
 * whole). This module never writes the mux nor the divider: with dry=0 the
 * clock is started only if S-Boot left them so (read at step K1).
 */
#define CIS1_MUX_SEL		BIT(0)
#define CIS1_DIVRATIO		0x1f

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
	const char *name;	/* SAM fimc-is-device-module-3j1.c */
	u8 en_reg, en_mask, vsel_reg, vsel_mask, vsel;
	unsigned int uv;	/* device tree, s2mpb02_pmic@59 */
	unsigned int delay_us;	/* after enable */
};

/*
 * Power-on order. vsel = (uV - min) / step: BUCK 400 mV + 6.25 mV steps,
 * LDO1-5 600 mV + 12.5 mV, LDO6-18 600 mV + 25 mV (SAM s2mpb02-regulator.h
 * l.107-117, s2mpb02-regulator.c l.224-288).
 */
static const struct supply supplies[] = {
	{ "VDD_EXT_1P3_PB02 (BUCK2)", PB02_B2CTRL1, PB02_BUCK_EN, PB02_B2CTRL2, PB02_BUCK_VSEL, 0x90, 1300000, 0 },
	{ "VDDAF_2.8V_VT (LDO16)", PB02_L16CTRL, PB02_LDO_EN, PB02_L16CTRL, PB02_LDO_VSEL, 0x58, 2800000, 0 },
	{ "VDDA_2.95V_VT (LDO13)", PB02_L13CTRL, PB02_LDO_EN, PB02_L13CTRL, PB02_LDO_VSEL, 0x5e, 2950000, 0 },
	{ "VDDIO_1.8V_VT (LDO6)", PB02_L6CTRL, PB02_LDO_EN, PB02_L6CTRL, PB02_LDO_VSEL, 0x30, 1800000, 0 },
	{ "VDDD_1.05V_VT (LDO5)", PB02_L5CTRL, PB02_LDO_EN, PB02_L5CTRL, PB02_LDO_VSEL, 0x24, 1050000, 1000 },
};
/* Power-off order of SAM (l.312-320): LDO16, LDO5, LDO13, LDO6, BUCK2 */
static const u8 off_order[] = { 1, 4, 2, 3, 0 };

#define FAIT_SEL	BIT(8)
#define FAIT_RESET	BIT(9)
#define FAIT_MCLK	BIT(10)
#define FAIT_I2C	BIT(11)

struct cam {
	struct device *dev;
	struct i2c_client *pmic;
	struct regmap *map;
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
	void __iomem *qch, *mux, *div;
	u32 qch_saved;
	/* dry=1: what the planned writes would have left, so that the
	 * power-off log follows the power-on log */
	u8 ombre[0x30];
	u64 ombre_ok;
	u32 qch_ombre;
	bool qch_ombre_ok;
	unsigned int fait;	/* bit n: supplies[n] switched on by us */
	bool on;
	struct mutex lock;
	struct delayed_work coupe;
};

/* The only way to the PMIC: logged with dry=1, written otherwise. */
static int pb02_update(struct cam *c, unsigned int reg, u8 mask, u8 val)
{
	unsigned int old, new;
	int ret;

	if (dry && reg < sizeof(c->ombre) && (c->ombre_ok & BIT_ULL(reg))) {
		old = c->ombre[reg];
	} else {
		ret = regmap_read(c->map, reg, &old);
		if (ret)
			return ret;
	}
	new = (old & ~mask) | (val & mask);
	if (new == old)
		return 0;
	if (dry) {
		dev_info(c->dev, "dry: would write 0x%02x: 0x%02x -> 0x%02x\n", reg, old, new);
		if (reg < sizeof(c->ombre)) {
			c->ombre[reg] = new;
			c->ombre_ok |= BIT_ULL(reg);
		}
		return 0;
	}
	ret = regmap_write(c->map, reg, new);
	dev_info(c->dev, "0x%02x: 0x%02x -> 0x%02x (%d)\n", reg, old, new, ret);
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

static void cam_qch(struct cam *c, u32 val)
{
	u32 old = dry && c->qch_ombre_ok ? c->qch_ombre : readl(c->qch);

	if (dry) {
		dev_info(c->dev, "dry: would write 0x%x: 0x%x -> 0x%x\n", CIS1_QCH, old, val);
		c->qch_ombre = val;
		c->qch_ombre_ok = true;
		return;
	}
	writel(val, c->qch);
	dev_info(c->dev, "0x%x: 0x%x -> 0x%x\n", CIS1_QCH, old, readl(c->qch));
}

/* Undo what was done, in Samsung's power-off order (l.295-323). */
static void cam_off(struct cam *c)
{
	int i;

	if (c->fait & FAIT_SEL)		/* "gpio_subcam_sel low" */
		cam_gpio(c, c->sel, "subcam_sel gpg4-3", 0);
	if (c->fait & FAIT_MCLK) {
		cam_qch(c, c->qch_saved);
		cam_pins(c, c->pins, c->repos, "repos (gpc1-5)");
	}
	if (c->fait & FAIT_RESET)	/* "rst_low" */
		cam_gpio(c, c->reset, "reset gpg2-5", 0);
	if (c->fait & FAIT_I2C)		/* "off_i2c" */
		cam_pins(c, c->bus_pins, c->i2c_off, "off_i2c (gpc0-4/5, fonction 0)");
	for (i = 0; i < ARRAY_SIZE(off_order); i++) {
		const struct supply *s = &supplies[off_order[i]];

		if (c->fait & BIT(off_order[i]))
			pb02_update(c, s->en_reg, s->en_mask, 0);
	}
	c->fait = 0;
	c->on = false;
	c->ombre_ok = 0;
	c->qch_ombre_ok = false;
}

static int cam_on(struct cam *c)
{
	unsigned int v, mux, div;
	int i, ret;

	/* K-R1: a supply already on stops everything, before any write */
	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		ret = regmap_read(c->map, supplies[i].en_reg, &v);
		if (ret)
			return ret;
		if (v & supplies[i].en_mask) {
			dev_err(c->dev, "ARRET: %s already on (0x%02x = 0x%02x), nothing written\n",
				supplies[i].name, supplies[i].en_reg, v);
			return -EBUSY;
		}
	}
	mux = readl(c->mux);
	div = readl(c->div);
	if ((mux & CIS1_MUX_SEL) || (div & CIS1_DIVRATIO)) {
		dev_info(c->dev, "MCLK: CIS_CLK1 mux 0x%x div 0x%x, 26 MHz not established (K1)\n", mux, div);
		if (!dry) {
			dev_err(c->dev, "ARRET: MCLK not established, nothing written\n");
			return -EPERM;
		}
	}

	/* 1. BUCK2 (USE_BUCK2_REGULATOR_CONTROL) */
	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		const struct supply *s = &supplies[i];

		if (i == 1) {
			/* 2. "gpio_subcam_sel high": value 0, then 2 ms */
			cam_gpio(c, c->sel, "subcam_sel gpg4-3", 0);
			c->fait |= FAIT_SEL;
			usleep_range(2000, 2100);
		}
		ret = pb02_update(c, s->vsel_reg, s->vsel_mask, s->vsel);
		if (!ret)
			ret = pb02_update(c, s->en_reg, s->en_mask, s->en_mask);
		if (ret)
			goto err;
		c->fait |= BIT(i);
		if (s->delay_us)
			usleep_range(s->delay_us, s->delay_us + 100);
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
	/* MCLK (checked above): pin function 2, then the CIS1 output, then 9 ms */
	c->qch_saved = readl(c->qch);
	c->fait |= FAIT_MCLK;
	ret = cam_pins(c, c->pins, c->mclk, "mclk (gpc1-5, fonction 2)");
	if (ret)
		goto err;
	cam_qch(c, (c->qch_saved & ~QCH_HW_EN) | QCH_REQ | QCH_IGNORE_PM);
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

static void cam_put_pmic(void *data)
{
	put_device(data);
}

static void cam_put_bus(void *data)
{
	i2c_put_adapter(data);
}

static void cam_put_pins(void *data)
{
	pinctrl_put(data);
}

static void __iomem *cam_map(struct platform_device *pdev, int i, resource_size_t addr)
{
	struct resource *r = platform_get_resource(pdev, IORESOURCE_MEM, i);

	if (!r || r->start != addr || resource_size(r) != 4)
		return IOMEM_ERR_PTR(-EINVAL);
	return devm_ioremap_resource(&pdev->dev, r);
}

static int cam_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np;
	struct cam *c;
	unsigned int v[ARRAY_SIZE(supplies) + 1];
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

	/* the S2MPB02, held by s2mpb02-flash-b1lte: borrow its regmap */
	np = of_parse_phandle(dev->of_node, "ztos,s2mpb02", 0);
	if (!np)
		return dev_err_probe(dev, -EINVAL, "no ztos,s2mpb02\n");
	c->pmic = of_find_i2c_device_by_node(np);
	of_node_put(np);
	if (!c->pmic)
		return -EPROBE_DEFER;
	ret = devm_add_action_or_reset(dev, cam_put_pmic, &c->pmic->dev);
	if (ret)
		return ret;
	if (c->pmic->addr != 0x59)
		return dev_err_probe(dev, -EINVAL, "S2MPB02 expected at 0x59\n");
	if (!c->pmic->dev.driver || strcmp(c->pmic->dev.driver->name, "s2mpb02-flash-b1lte"))
		return -EPROBE_DEFER;
	if (!device_link_add(dev, &c->pmic->dev, DL_FLAG_AUTOREMOVE_CONSUMER))
		return dev_err_probe(dev, -EINVAL, "link to the S2MPB02\n");
	c->map = dev_get_regmap(&c->pmic->dev, NULL);
	if (!c->map)
		return dev_err_probe(dev, -ENODEV, "no regmap on the S2MPB02\n");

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
	c->qch = cam_map(pdev, 0, CIS1_QCH);
	c->mux = cam_map(pdev, 1, CIS1_MUX);
	c->div = cam_map(pdev, 2, CIS1_DIV);
	if (IS_ERR(c->qch) || IS_ERR(c->mux) || IS_ERR(c->div))
		return dev_err_probe(dev, -EINVAL, "reg: CIS1 Q-channel, mux, divider\n");

	for (i = 0; i < ARRAY_SIZE(supplies); i++) {
		ret = regmap_read(c->map, supplies[i].en_reg, &v[i]);
		if (ret)
			return dev_err_probe(dev, ret, "read of 0x%02x\n", supplies[i].en_reg);
	}
	ret = regmap_read(c->map, PB02_B2CTRL2, &v[i]);
	if (ret)
		return dev_err_probe(dev, ret, "read of 0x%02x\n", PB02_B2CTRL2);
	dev_info(dev, "S2MPB02 B2CTRL1 0x%x B2CTRL2 0x%x L16 0x%x L13 0x%x L6 0x%x L5 0x%x; CIS1 qch 0x%x mux 0x%x div 0x%x; reset %d sel %d; %s\n",
		 v[0], v[5], v[1], v[2], v[3], v[4], readl(c->qch), readl(c->mux), readl(c->div),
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
