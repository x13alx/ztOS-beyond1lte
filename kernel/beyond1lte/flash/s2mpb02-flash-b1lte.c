// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Rear flash LED of the Galaxy S10 (beyond1lte), on the S2MPB02 camera PMIC
 * (I2C 0x59 on hsi2c@10920000, USI10 of PERIC1): the "white:torch" LED class
 * device that ztMETRO's flashlight tile writes. Torch only (step K3 of
 * docs/etudes/etude-camera-plan.md); the flash pulse comes with the camera.
 *
 * Written for ztOS beyond1lte, 2026-12-06 (docs/procedures/flash-b1lte.md). Registers
 * and values from Samsung Electronics' GPL drivers/leds/leds-s2mpb02.c and
 * include/linux/leds-s2mpb02.h (kernel a412cfa), torch levels from this
 * phone's device tree (s2mpb02_pmic@59/torch/leds2, torch_table); switched
 * over I2C without the torch/flash GPIOs, as butztill/s10-linux d8135b2
 * drivers/s2mpb02-camera-test/s10-s2mpb02.c (GPL-2.0-or-later) does.
 *
 * Nothing new runs by default: with dry=1 (the default) the probe and every
 * brightness change only read the PMIC and log the writes they would make.
 * Only dry=0 writes, and then only:
 *   FLED_CTRL1 0x12  bits 7:6 (00 off, 11 torch by I2C), bit 3 (LV mode, 0)
 *   FLED_CUR1  0x14  bits 3:0 (torch current, 20 mA a step)
 * Off on unbind and on shutdown.
 *
 * Step K2 (2026-12-06): the probe also reads, and only reads, the registers
 * S-Boot leaves for the front camera's supplies (BUCK2, LDO5, LDO6, LDO13,
 * LDO16) and the flash, logs them ("sboot:" lines) and decodes the supplies
 * as Samsung's s2mpb02 driver does (kernel a412cfa), for
 * docs/procedures/procedure-capteurs.md and the camera's procedure-camera.md 1.3, 1.7.
 *
 * ztOS 0.6, line 12 (branch 06-camera, 2026-12-12): this driver is the only
 * owner of the S2MPB02, so the camera supplies are its regulators. Only the
 * rails of pb02_alims[] can exist, and only those that have a node under
 * "regulators" in the device tree; a rail without a node gets no
 * regulator, so the core never touches it (the same rule as the S10e's
 * s2mpb02-regulator.c, pulpoff/linux-beyond0lte afb7f3a2a, l.7-8). The
 * table holds the four rails of the ultra-wide S5K3P9 (Samsung's
 * fimc-is-device-module-3p9.c, a412cfa, l.216-255): BUCK2, LDO4, LDO8,
 * LDO15; and those of the front S5K3J1 (fimc-is-device-module-3j1.c,
 * l.266-323): BUCK2 (shared: the regulator core counts its users), LDO16,
 * LDO13, LDO6, LDO5. Never BUCK1 (0x0b, 0x0c), LDO17 (0x2e, the grip) nor
 * the flash.
 * Every write still goes through pb02_update(), so dry=1 only logs; with
 * dry=1 the rail registers are followed in a shadow, so that "enable" then
 * "disable" logs what the hardware would see. A rail already on when the
 * driver binds is not registered (left as S-Boot leaves it), so the core's
 * late clean-up can never switch it off. alims=0 on the kernel command line
 * (s2mpb02_flash_b1lte.alims=0) gives back the torch-only driver.
 *
 * 0.6, shell 12 (2026-12-14, docs/versions/06-journal-s12-camera.md, lot 3),
 * for the rear wide S5K2L4: LDO14 (VDDAF_COMMON_CAM, 3.3 V, the sensor's
 * and its focus motor's AF rail; Samsung module-2l4.c l.277, 328; DT
 * s2mpb02-ldo14), and BUCK1 READ ONLY: a regulator without a single write
 * operation (no enable, disable nor set), so that the S2MPB03 driver can
 * check that BUCK1 is on at 1.3 V before it powers anything (OM f30402c7c
 * orders the two PMICs so; OM measured S-Boot leaving it at 1.6 V). This
 * driver still never writes BUCK1 (0x0b, 0x0c).
 */
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/leds.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/regmap.h>
#include <linux/regulator/driver.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the planned PMIC writes instead of making them (default 1)");

/*
 * 0.6, shell 12 (vague 2, lot 4 ; réponse de x13alx du 2026-12-14 : notre règle,
 * BUCK1 jamais écrit, tant que les relevés ne sont pas là ; la variante d'OM
 * écrite derrière une option à 0). buck1_ecrire=1 : BUCK1 mis à 1,3 V puis
 * allumé, comme OM (s10-s2mpb02.c l.153-190, f30402c7c), seulement depuis un
 * état connu d'OM, et jamais éteint.
 */
static bool buck1_ecrire;
module_param(buck1_ecrire, bool, 0444);
MODULE_PARM_DESC(buck1_ecrire, "Set S2MPB02 BUCK1 to 1.3 V and switch it on, as OM does (default 0: never written)");

static bool alims = true;
module_param(alims, bool, 0444);
MODULE_PARM_DESC(alims, "Register the camera supplies named in the device tree (0: torch only, default 1)");

#define PB02_ID			0x00
#define PB02_B1CTRL1		0x0b	/* BUCK1: 7:6 on; read only, never written */
#define PB02_B1CTRL2		0x0c	/* BUCK1: voltage, 400 mV + n x 6.25 mV */
#define PB02_B2CTRL1		0x0d	/* BUCK2: 7:6 on */
#define PB02_B2CTRL2		0x0e	/* BUCK2: voltage, 400 mV + n x 6.25 mV */
#define PB02_FLED_CTRL1		0x12	/* 7 enable, 6 mode (1 torch, 0 flash), 3 LV */
#define PB02_FLED_CTRL2		0x13
#define PB02_FLED_CUR1		0x14	/* 7:4 flash current, 3:0 torch current */
#define PB02_FLED_TIME1		0x15	/* 7:4 flash timeout, 3:0 torch timeout */
#define PB02_BST_CTRL2		0x1d
#define PB02_L5CTRL		0x22	/* LDOs: 7 on, 6:0 voltage, 600 mV + n x step */
#define PB02_L6CTRL		0x23
#define PB02_L13CTRL		0x2a
#define PB02_L16CTRL		0x2d

#define PB02_FLED_MODE_MASK	0xc0	/* S2MPB02_FLED_ENABLE_MODE_MASK */
#define PB02_FLED_TORCH_ON	0xc0	/* S2MPB02_FLED_TORCH_ON */
#define PB02_FLED_OFF		0x00	/* S2MPB02_FLED_FLASH_TORCH_OFF */
#define PB02_FLED_LV_MASK	0x08	/* S2MPB02_FLED_CTRL1_LV_EN_MASK; 0: disabled */
#define PB02_TORCH_MASK		0x0f	/* S2MPB02_TORCH_MASK */

/* DT torch/leds2 torch_table: torch current codes, 20 mA a step */
static const u8 pb02_torch_table[] = { 2, 4, 4, 5, 6, 8, 9, 10, 10, 12 };

/* K2: what the probe reads (never writes), in this order */
static const struct {
	u8 reg;
	const char *name;
} pb02_sboot[] = {
	{ PB02_ID, "ID" },
	{ PB02_B1CTRL1, "B1CTRL1" },	/* 0.6: BUCK1, before the S2MPB03 */
	{ PB02_B1CTRL2, "B1CTRL2" },
	{ PB02_B2CTRL1, "B2CTRL1" },
	{ PB02_B2CTRL2, "B2CTRL2" },
	{ PB02_FLED_CTRL1, "FLED_CTRL1" },
	{ PB02_FLED_CTRL2, "FLED_CTRL2" },
	{ PB02_FLED_CUR1, "FLED_CUR1" },
	{ PB02_FLED_TIME1, "FLED_TIME1" },
	{ PB02_BST_CTRL2, "BST_CTRL2" },
	{ PB02_L5CTRL, "L5CTRL" },
	{ PB02_L6CTRL, "L6CTRL" },
	{ PB02_L13CTRL, "L13CTRL" },
	{ PB02_L16CTRL, "L16CTRL" },
};

/* K2: the front camera's supplies, decoded as Samsung's s2mpb02 driver
 * (a412cfa) does: on when any bit of the enable mask is set; minimum,
 * step and masks from its header (BUCK_MIN1, BUCK_STEP1, LDO_MIN1,
 * LDO_STEP1 for LDO1-5, LDO_STEP2 for LDO6-18) */
static const struct {
	const char *name;
	u8 en_reg, en_mask, vsel_reg, vsel_mask;
	unsigned int min_uv, step_uv;
} pb02_rails[] = {
	{ "BUCK2", PB02_B2CTRL1, 0xc0, PB02_B2CTRL2, 0xff, 400000, 6250 },
	{ "LDO5", PB02_L5CTRL, 0x80, PB02_L5CTRL, 0x7f, 600000, 12500 },
	{ "LDO6", PB02_L6CTRL, 0x80, PB02_L6CTRL, 0x7f, 600000, 25000 },
	{ "LDO13", PB02_L13CTRL, 0x80, PB02_L13CTRL, 0x7f, 600000, 25000 },
	{ "LDO16", PB02_L16CTRL, 0x80, PB02_L16CTRL, 0x7f, 600000, 25000 },
};

static unsigned int pb02_sboot_val(const unsigned int *v, u8 reg)
{
	int i;

	for (i = 0; i < ARRAY_SIZE(pb02_sboot); i++)
		if (pb02_sboot[i].reg == reg)
			return v[i];
	return 0;
}

/*
 * 0.6: the camera supplies this driver may register. Registers, masks,
 * minimum and step from Samsung's s2mpb02-regulator.h (a412cfa: B2CTRL1/2
 * 0x0d/0x0e, L1CTRL 0x1e + n - 1, BUCK 400 mV + 6.25 mV, LDO1-5 600 mV +
 * 12.5 mV, LDO6-18 600 mV + 25 mV, enable 0xc0 for a buck, 0x80 for an LDO);
 * the names are the DT node names under "regulators"; the voltages are not
 * here: they come from the DT (regulator-min/max-microvolt, the values of
 * releves/06-live.dts s2mpb02_pmic@59).
 */
#define PB02_L1CTRL		0x1e
#define PB02_LDO(n)		(PB02_L1CTRL + (n) - 1)

enum { PB02_BUCK2, PB02_LDO4, PB02_LDO8, PB02_LDO15, PB02_LDO5, PB02_LDO6, PB02_LDO13, PB02_LDO16,
	PB02_LDO14, PB02_NALIMS };

static const struct regulator_ops pb02_alim_ops;

#define PB02_ALIM(_id, _name, _reg, _vreg, _en, _vmask, _min, _step, _n, _t) \
	[_id] = {							\
		.name = _name,						\
		.of_match = _name,					\
		.regulators_node = "regulators",			\
		.id = _id,						\
		.ops = &pb02_alim_ops,					\
		.type = REGULATOR_VOLTAGE,				\
		.owner = THIS_MODULE,					\
		.min_uV = _min,						\
		.uV_step = _step,					\
		.n_voltages = _n,					\
		.vsel_reg = _vreg,					\
		.vsel_mask = _vmask,					\
		.enable_reg = _reg,					\
		.enable_mask = _en,					\
		.enable_time = _t,					\
	}

static const struct regulator_desc pb02_alims[PB02_NALIMS] = {
	PB02_ALIM(PB02_BUCK2, "buck2", PB02_B2CTRL1, PB02_B2CTRL2, 0xc0, 0xff, 400000, 6250, 256, 100),
	PB02_ALIM(PB02_LDO4, "ldo4", PB02_LDO(4), PB02_LDO(4), 0x80, 0x7f, 600000, 12500, 128, 180),
	PB02_ALIM(PB02_LDO8, "ldo8", PB02_LDO(8), PB02_LDO(8), 0x80, 0x7f, 600000, 25000, 128, 180),
	PB02_ALIM(PB02_LDO15, "ldo15", PB02_LDO(15), PB02_LDO(15), 0x80, 0x7f, 600000, 25000, 128, 180),
	PB02_ALIM(PB02_LDO5, "ldo5", PB02_LDO(5), PB02_LDO(5), 0x80, 0x7f, 600000, 12500, 128, 180),
	PB02_ALIM(PB02_LDO6, "ldo6", PB02_LDO(6), PB02_LDO(6), 0x80, 0x7f, 600000, 25000, 128, 180),
	PB02_ALIM(PB02_LDO13, "ldo13", PB02_LDO(13), PB02_LDO(13), 0x80, 0x7f, 600000, 25000, 128, 180),
	PB02_ALIM(PB02_LDO16, "ldo16", PB02_LDO(16), PB02_LDO(16), 0x80, 0x7f, 600000, 25000, 128, 180),
	PB02_ALIM(PB02_LDO14, "ldo14", PB02_LDO(14), PB02_LDO(14), 0x80, 0x7f, 600000, 25000, 128, 180),
};

/* BUCK1, read only: B1CTRL1 0x0b bits 7:6 on, B1CTRL2 0x0c voltage, 400 mV +
 * 6.25 mV (Samsung s2mpb02-regulator.h, the same as BUCK2; OM s10-s2mpb02.c) */

static int pb02_lu_is_enabled(struct regulator_dev *rdev);
static int pb02_lu_get_sel(struct regulator_dev *rdev);

static const struct regulator_ops pb02_buck1_ops = {
	.list_voltage = regulator_list_voltage_linear,
	.get_voltage_sel = pb02_lu_get_sel,
	.is_enabled = pb02_lu_is_enabled,
};

static const struct regulator_desc pb02_buck1 = {
	.name = "buck1",
	.of_match = "buck1",
	.regulators_node = "regulators",
	.id = PB02_NALIMS,
	.ops = &pb02_buck1_ops,
	.type = REGULATOR_VOLTAGE,
	.owner = THIS_MODULE,
	.min_uV = 400000,
	.uV_step = 6250,
	.n_voltages = 256,
	.vsel_reg = PB02_B1CTRL2,
	.vsel_mask = 0xff,
	.enable_reg = PB02_B1CTRL1,
	.enable_mask = 0xc0,
};

struct pb02_flash {
	struct device *dev;
	struct regmap *map;
	struct led_classdev torch;
	struct mutex lock;
	/* dry=1: what the planned rail writes would have left (bit n of
	 * suivi: register n is a rail register, followed in ombre) */
	u8 ombre[0x40];
	u64 ombre_ok, suivi;
};

static const struct regmap_config pb02_regmap = {
	.reg_bits = 8,
	.val_bits = 8,
	.max_register = 0xff,
};

/* A read: with dry=1, a followed register is read from the shadow once written. */
static int pb02_lit(struct pb02_flash *f, unsigned int reg, unsigned int *v)
{
	if (dry && reg < sizeof(f->ombre) && (f->ombre_ok & BIT_ULL(reg))) {
		*v = f->ombre[reg];
		return 0;
	}
	return regmap_read(f->map, reg, v);
}

/* The only way to the PMIC's registers: logged with dry=1, written otherwise. */
static int pb02_update(struct pb02_flash *f, unsigned int reg, u8 mask, u8 val)
{
	unsigned int old, new;
	int ret;

	ret = pb02_lit(f, reg, &old);
	if (ret)
		return ret;
	new = (old & ~mask) | (val & mask);
	if (new == old)
		return 0;
	if (dry) {
		dev_info(f->dev, "dry: would write 0x%02x: 0x%02x -> 0x%02x\n", reg, old, new);
		if (reg < sizeof(f->ombre) && (f->suivi & BIT_ULL(reg))) {
			f->ombre[reg] = new;
			f->ombre_ok |= BIT_ULL(reg);
		}
		return 0;
	}
	ret = regmap_write(f->map, reg, new);
	dev_dbg(f->dev, "0x%02x: 0x%02x -> 0x%02x (%d)\n", reg, old, new, ret);
	return ret;
}

/* 0.6: the regulator operations, all through pb02_lit() and pb02_update() */
static int pb02_alim_is_enabled(struct regulator_dev *rdev)
{
	struct pb02_flash *f = rdev_get_drvdata(rdev);
	const struct regulator_desc *d = rdev->desc;
	unsigned int v;
	int ret;

	mutex_lock(&f->lock);
	ret = pb02_lit(f, d->enable_reg, &v);
	mutex_unlock(&f->lock);
	return ret ? ret : !!(v & d->enable_mask);
}

static int pb02_alim_switch(struct regulator_dev *rdev, bool on)
{
	struct pb02_flash *f = rdev_get_drvdata(rdev);
	const struct regulator_desc *d = rdev->desc;
	int ret;

	mutex_lock(&f->lock);
	ret = pb02_update(f, d->enable_reg, d->enable_mask, on ? d->enable_mask : 0);
	mutex_unlock(&f->lock);
	dev_info(f->dev, "%s %s%s (%d)\n", d->name, on ? "on" : "off", dry ? " (dry)" : "", ret);
	return ret;
}

static int pb02_alim_enable(struct regulator_dev *rdev)
{
	return pb02_alim_switch(rdev, true);
}

static int pb02_alim_disable(struct regulator_dev *rdev)
{
	return pb02_alim_switch(rdev, false);
}

static int pb02_alim_get_sel(struct regulator_dev *rdev)
{
	struct pb02_flash *f = rdev_get_drvdata(rdev);
	const struct regulator_desc *d = rdev->desc;
	unsigned int v;
	int ret;

	mutex_lock(&f->lock);
	ret = pb02_lit(f, d->vsel_reg, &v);
	mutex_unlock(&f->lock);
	return ret ? ret : (int)(v & d->vsel_mask);
}

static int pb02_alim_set_sel(struct regulator_dev *rdev, unsigned int sel)
{
	struct pb02_flash *f = rdev_get_drvdata(rdev);
	const struct regulator_desc *d = rdev->desc;
	int ret;

	if (sel > d->vsel_mask)
		return -EINVAL;
	mutex_lock(&f->lock);
	ret = pb02_update(f, d->vsel_reg, d->vsel_mask, sel);
	mutex_unlock(&f->lock);
	return ret;
}

/* BUCK1: straight reads, never through the dry-run shadow (nothing writes it) */
static int pb02_lu_is_enabled(struct regulator_dev *rdev)
{
	struct pb02_flash *f = rdev_get_drvdata(rdev);
	unsigned int v;
	int ret = regmap_read(f->map, PB02_B1CTRL1, &v);

	return ret ? ret : (v & 0xc0) == 0xc0;
}

static int pb02_lu_get_sel(struct regulator_dev *rdev)
{
	struct pb02_flash *f = rdev_get_drvdata(rdev);
	unsigned int v;
	int ret = regmap_read(f->map, PB02_B1CTRL2, &v);

	return ret ? ret : (int)(v & 0xff);
}

static const struct regulator_ops pb02_alim_ops = {
	.list_voltage = regulator_list_voltage_linear,
	.map_voltage = regulator_map_voltage_linear,
	.get_voltage_sel = pb02_alim_get_sel,
	.set_voltage_sel = pb02_alim_set_sel,
	.enable = pb02_alim_enable,
	.disable = pb02_alim_disable,
	.is_enabled = pb02_alim_is_enabled,
};

/*
 * 0.6: register the rails of pb02_alims[] that have a node under
 * "regulators", each one only if it is off (read only until then).
 */
/*
 * buck1_ecrire=1 : les états de départ qu'OM a vus et ce qu'il en fait ;
 * tout autre état : rien. B1CTRL2 0x90 = 1,3 V (400 mV + 144 x 6,25 mV),
 * B1CTRL1 bits 7:6 à 11 = en marche. Rend 0 si BUCK1 est en marche à 1,3 V
 * (ou le serait, en dry).
 */
static int pb02_buck1_mettre(struct pb02_flash *f)
{
	unsigned int c1, c2;
	int ret;

	if (regmap_read(f->map, PB02_B1CTRL1, &c1) || regmap_read(f->map, PB02_B1CTRL2, &c2))
		return -EIO;
	if ((c1 & 0xc0) == 0xc0 && c2 == 0x90)
		return 0;
	if (c2 != 0xc0 && c2 != 0x90) {
		dev_warn(f->dev, "buck1: unknown state %#04x/%#04x: not written\n", c1, c2);
		return -ENODEV;
	}
	mutex_lock(&f->lock);
	ret = 0;
	if (c2 != 0x90) {
		ret = pb02_update(f, PB02_B1CTRL2, 0xff, 0x90);
		usleep_range(2000, 2500);
		if (!ret && !dry && (regmap_read(f->map, PB02_B1CTRL2, &c2) || c2 != 0x90))
			ret = -EIO;
	}
	if (!ret && (c1 & 0xc0) != 0xc0) {
		ret = pb02_update(f, PB02_B1CTRL1, 0xc0, 0xc0);
		usleep_range(5000, 6000);
	}
	mutex_unlock(&f->lock);
	dev_info(f->dev, "buck1: 1.3 V on%s (%d)\n", dry ? " (dry)" : "", ret);
	return ret;
}

static int pb02_alims_register(struct pb02_flash *f)
{
	struct device_node *np = of_get_child_by_name(f->dev->of_node, "regulators");
	struct regulator_config cfg = { .dev = f->dev, .driver_data = f };
	int i, n = 0;

	if (!np)
		return 0;
	for (i = 0; i < PB02_NALIMS; i++) {
		const struct regulator_desc *d = &pb02_alims[i];
		struct device_node *r = of_get_child_by_name(np, d->of_match);
		struct regulator_dev *rdev;
		unsigned int en, sel;
		int ret;

		if (!r)
			continue;
		of_node_put(r);
		ret = regmap_read(f->map, d->enable_reg, &en);
		if (!ret)
			ret = regmap_read(f->map, d->vsel_reg, &sel);
		if (ret) {
			of_node_put(np);
			return dev_err_probe(f->dev, ret, "%s: read failed\n", d->name);
		}
		sel &= d->vsel_mask;
		dev_info(f->dev, "sboot: %s %s, %u uV\n", d->name, (en & d->enable_mask) ? "on" : "off",
			 d->min_uV + sel * d->uV_step);
		if (en & d->enable_mask) {
			dev_warn(f->dev, "%s already on: left as S-Boot leaves it, not registered\n", d->name);
			continue;
		}
		f->suivi |= BIT_ULL(d->enable_reg) | BIT_ULL(d->vsel_reg);
		rdev = devm_regulator_register(f->dev, d, &cfg);
		if (IS_ERR(rdev)) {
			of_node_put(np);
			return dev_err_probe(f->dev, PTR_ERR(rdev), "%s\n", d->name);
		}
		n++;
	}
	/* BUCK1: written only with buck1_ecrire=1, then registered read only */
	if (buck1_ecrire && of_get_child_by_name(np, pb02_buck1.of_match))
		pb02_buck1_mettre(f);
	{
		struct device_node *r = of_get_child_by_name(np, pb02_buck1.of_match);
		struct regulator_dev *rdev;
		unsigned int c1, c2;

		if (r) {
			of_node_put(r);
			if (!regmap_read(f->map, PB02_B1CTRL1, &c1) && !regmap_read(f->map, PB02_B1CTRL2, &c2))
				dev_info(f->dev, "sboot: buck1 B1CTRL1 0x%02x B1CTRL2 0x%02x (%u uV, %s), read only\n",
					 c1, c2, 400000 + c2 * 6250, (c1 & 0xc0) == 0xc0 ? "on" : "NOT on");
			rdev = devm_regulator_register(f->dev, &pb02_buck1, &cfg);
			if (IS_ERR(rdev)) {
				of_node_put(np);
				return dev_err_probe(f->dev, PTR_ERR(rdev), "buck1 (read only)\n");
			}
		}
	}
	of_node_put(np);
	dev_info(f->dev, "%d camera supplies registered%s\n", n, dry ? " (dry: no write)" : "");
	return 0;
}

static int pb02_torch_set(struct led_classdev *led, enum led_brightness value)
{
	struct pb02_flash *f = container_of(led, struct pb02_flash, torch);
	int ret;

	if (value > ARRAY_SIZE(pb02_torch_table))
		return -EINVAL;
	mutex_lock(&f->lock);
	if (value == LED_OFF) {
		ret = pb02_update(f, PB02_FLED_CTRL1, PB02_FLED_MODE_MASK, PB02_FLED_OFF);
	} else {
		/* current first, then the switch: as leds-s2mpb02.c led_set() */
		ret = pb02_update(f, PB02_FLED_CUR1, PB02_TORCH_MASK, pb02_torch_table[value - 1]);
		if (!ret)
			ret = pb02_update(f, PB02_FLED_CTRL1, PB02_FLED_MODE_MASK | PB02_FLED_LV_MASK,
					  PB02_FLED_TORCH_ON);
	}
	mutex_unlock(&f->lock);
	return ret;
}

static void pb02_torch_off(void *data)
{
	struct pb02_flash *f = data;

	mutex_lock(&f->lock);
	pb02_update(f, PB02_FLED_CTRL1, PB02_FLED_MODE_MASK, PB02_FLED_OFF);
	mutex_unlock(&f->lock);
}

static int pb02_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	unsigned int v[ARRAY_SIZE(pb02_sboot)], ctrl1;
	struct pb02_flash *f;
	int i, ret;

	if (client->addr != 0x59 || !of_machine_is_compatible("samsung,beyond1lte"))
		return -ENODEV;
	f = devm_kzalloc(dev, sizeof(*f), GFP_KERNEL);
	if (!f)
		return -ENOMEM;
	f->dev = dev;
	mutex_init(&f->lock);
	f->map = devm_regmap_init_i2c(client, &pb02_regmap);
	if (IS_ERR(f->map))
		return PTR_ERR(f->map);
	/* K2: the state S-Boot leaves, read only */
	for (i = 0; i < ARRAY_SIZE(pb02_sboot); i++) {
		ret = regmap_read(f->map, pb02_sboot[i].reg, &v[i]);
		if (ret)
			return dev_err_probe(dev, ret, "read of 0x%02x failed\n", pb02_sboot[i].reg);
		dev_info(dev, "sboot: 0x%02x %s = 0x%02x\n", pb02_sboot[i].reg, pb02_sboot[i].name, v[i]);
	}
	for (i = 0; i < ARRAY_SIZE(pb02_rails); i++) {
		unsigned int en = pb02_sboot_val(v, pb02_rails[i].en_reg) & pb02_rails[i].en_mask;
		unsigned int sel = pb02_sboot_val(v, pb02_rails[i].vsel_reg) & pb02_rails[i].vsel_mask;

		dev_info(dev, "sboot: %s %s, %u uV\n", pb02_rails[i].name, en ? "on" : "off",
			 pb02_rails[i].min_uv + sel * pb02_rails[i].step_uv);
	}
	dev_info(dev, "S2MPB02 ID 0x%02x; %s\n", pb02_sboot_val(v, PB02_ID),
		 dry ? "dry: no write" : "torch by I2C");
	ctrl1 = pb02_sboot_val(v, PB02_FLED_CTRL1);
	if (ctrl1 & PB02_FLED_MODE_MASK)
		dev_warn(dev, "flash LED already switched on (CTRL1 0x%02x)\n", ctrl1);

	f->torch.name = "white:torch";
	f->torch.max_brightness = ARRAY_SIZE(pb02_torch_table);
	f->torch.brightness_set_blocking = pb02_torch_set;
	f->torch.flags = LED_CORE_SUSPENDRESUME;
	i2c_set_clientdata(client, f);
	ret = devm_add_action_or_reset(dev, pb02_torch_off, f);
	if (ret)
		return ret;
	ret = devm_led_classdev_register(dev, &f->torch);
	if (ret || !alims)
		return ret;
	return pb02_alims_register(f);
}

static void pb02_shutdown(struct i2c_client *client)
{
	struct pb02_flash *f = i2c_get_clientdata(client);

	if (f)
		pb02_torch_off(f);
}

static const struct of_device_id pb02_match[] = {
	{ .compatible = "ztos,beyond1lte-s2mpb02-flash" },
	{ }
};
MODULE_DEVICE_TABLE(of, pb02_match);

static struct i2c_driver pb02_driver = {
	.driver = {
		.name = "s2mpb02-flash-b1lte",
		.of_match_table = pb02_match,
	},
	.probe = pb02_probe,
	.shutdown = pb02_shutdown,
};
module_i2c_driver(pb02_driver);

MODULE_DESCRIPTION("Galaxy S10 rear flash LED (S2MPB02), torch over I2C");
MODULE_LICENSE("GPL");
