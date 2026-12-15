// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * S2MPB03, the camera PMIC of the Galaxy S10 (beyond1lte) rear wide-angle
 * S5K2L4: its LDOs as regulators, for ztOS 0.6 (shell 12, branch
 * 06-s12-camera, docs/versions/06-journal-s12-camera.md, lot 3). Written for
 * ztOS beyond1lte by x13alx, with Claude (Anthropic), 2026-12-14.
 *
 * Written after reading, in full, the S10e's s2mpb03-regulator.c
 * (pulpoff/linux-beyond0lte e4852ec, 123 lines) and the S10's s10-s2mpb03.c
 * (omnipha/linux-exynos9820-upstream 20f4947, 299 lines); both take the
 * register map from Samsung's GPL s2mpb03 driver and agree on it. Our own
 * code, no file taken over.
 *   - I2C 0x56 on hsi2c@15D30000 (CMGP); 0x00 identity, 0x01 status;
 *     LDOn control at 0x02 + n: bit 7 on, bits 5:0 the voltage code;
 *   - LDO1, LDO2, LDO4: 700 mV + 12.5 mV a code; LDO3: 700 mV + 25 mV;
 *     LDO5, LDO6 (and LDO7): 1 800 mV + 25 mV; 64 codes; 150 us to rise;
 *   - rails (this phone's device tree, s2mpb03_pmic@56): LDO1 VDDD_1.0V_CAM
 *     1.05 V, LDO2 VDDQ_1.1V_CAM 1.1 V, LDO3 VDDIO_1.8V_CAM 1.8 V, LDO4
 *     VDDD_RET_1.0V_CAM 0.7 to 1.025 V, LDO5 VDDA_2.4V_CAM 2.4 V, LDO6
 *     VDDA_2.8V_CAM 2.8 V. LDO7 (VDD_VM_2.8V_OIS) is never registered nor
 *     written: no OIS in 0.6.
 * Guards, from OM's measurements on its S10:
 *   - the S2MPB03 is used only once the S2MPB02's BUCK1 is on at 1.3 V (OM
 *     f30402c7c; S-Boot leaves it at 1.6 V on OM's phone). This driver
 *     never writes BUCK1: it reads it through its "vin" supply, the S2MPB02
 *     driver's read-only BUCK1, and registers nothing when it is not so;
 *   - what S-Boot left is read first and given back on unbind and shutdown;
 *   - an LDO already on is refused (nothing registered), except LDO3 on at
 *     1.8 V (shared by the rear cameras' I/O on OM's phone): kept as it is,
 *     never switched, never set to another voltage.
 * Only rails with a node under "regulators" exist (B0's rule): the core
 * never touches another one.
 *
 * Nothing new runs by default: with dry=1 (the default) the probe reads the
 * identity, the status and the seven LDO registers, logs them ("sboot:"
 * lines: the first reading Samsung's sequence needs), and stops there: no
 * regulator, so nothing can ask for a write. With dry=0 every write goes
 * through pb03_ecrire(), the only path to the chip.
 */
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/regmap.h>
#include <linux/regulator/consumer.h>
#include <linux/regulator/driver.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Read and log only, register no regulator (default 1)");
/*
 * 0.6, shell 12, vague 2, lot 4 (réponse de x13alx : notre règle tant que les
 * relevés ne sont pas là, la variante d'OM derrière une option à 0) :
 * ldo4_froid=1 : LDO4 trouvé allumé à 700 mV (0x80, cas mesuré par OM) est
 * gardé allumé ; seule sa tension change (1,025 V demandés par le capteur),
 * jamais sa marche (OM pb03_cold_ldo4_ops). Par défaut : refus.
 */
static bool ldo4_froid;
module_param(ldo4_froid, bool, 0444);
MODULE_PARM_DESC(ldo4_froid, "Keep an LDO4 found on at 700 mV, change its voltage only (default 0: refuse)");

#define PB03_ADDR		0x56
#define PB03_ID			0x00
#define PB03_STATUS		0x01
#define PB03_LCTRL(n)		(0x02 + (n))	/* n = 1 to 7 */
#define PB03_ON			0x80
#define PB03_VSEL		0x3f
#define PB03_NLDO		6		/* LDO1 to LDO6; LDO7 (OIS) never */
#define PB03_LDO3_18V		(PB03_ON | 0x2c)	/* (1 800 - 700) / 25 */
#define PB03_LDO4_FROID		(PB03_ON | 0x00)	/* 700 mV, allumé (OM) */
#define PB03_BUCK1_UV		1300000

static const struct regulator_ops pb03_ops;
static const struct regulator_ops pb03_garde_ops;

#define PB03_LDO(_n, _min, _step) [(_n) - 1] = {			\
	.name = "ldo" #_n,						\
	.of_match = "ldo" #_n,						\
	.regulators_node = "regulators",				\
	.id = (_n),							\
	.ops = &pb03_ops,						\
	.type = REGULATOR_VOLTAGE,					\
	.owner = THIS_MODULE,						\
	.min_uV = (_min),						\
	.uV_step = (_step),						\
	.n_voltages = PB03_VSEL + 1,					\
	.vsel_reg = PB03_LCTRL(_n),					\
	.vsel_mask = PB03_VSEL,						\
	.enable_reg = PB03_LCTRL(_n),					\
	.enable_mask = PB03_ON,						\
	.enable_time = 150,						\
}

static const struct regulator_desc pb03_ldos[PB03_NLDO] = {
	PB03_LDO(1, 700000, 12500),
	PB03_LDO(2, 700000, 12500),
	PB03_LDO(3, 700000, 25000),
	PB03_LDO(4, 700000, 12500),
	PB03_LDO(5, 1800000, 25000),
	PB03_LDO(6, 1800000, 25000),
};

struct pb03 {
	struct device *dev;
	struct regmap *map;
	struct mutex lock;
	unsigned int depart[PB03_NLDO];	/* LDO1-6 as S-Boot left them */
	bool garde_ldo3;		/* LDO3 found on at 1.8 V: never switched */
	struct regulator_desc desc[PB03_NLDO];
};

/* writable: the six LDO controls, nothing else (not LDO7, not 0x00-0x02) */
static bool pb03_ecrivable(struct device *dev, unsigned int reg)
{
	return reg >= PB03_LCTRL(1) && reg <= PB03_LCTRL(PB03_NLDO);
}

static const struct regmap_config pb03_regmap = {
	.reg_bits = 8,
	.val_bits = 8,
	.max_register = 0x0b,
	.cache_type = REGCACHE_NONE,
	.writeable_reg = pb03_ecrivable,
};

/* The only way to the chip's registers. */
static int pb03_ecrire(struct pb03 *p, unsigned int reg, u8 mask, u8 val)
{
	unsigned int old, new;
	int ret;

	if (dry)	/* never reached: no regulator with dry=1 */
		return -EPERM;
	ret = regmap_read(p->map, reg, &old);
	if (ret)
		return ret;
	new = (old & ~mask) | (val & mask);
	if (new == old)
		return 0;
	ret = regmap_write(p->map, reg, new);
	dev_dbg(p->dev, "0x%02x: 0x%02x -> 0x%02x (%d)\n", reg, old, new, ret);
	return ret;
}

static int pb03_is_enabled(struct regulator_dev *rdev)
{
	struct pb03 *p = rdev_get_drvdata(rdev);
	unsigned int v;
	int ret = regmap_read(p->map, rdev->desc->enable_reg, &v);

	return ret ? ret : !!(v & PB03_ON);
}

static int pb03_get_sel(struct regulator_dev *rdev)
{
	struct pb03 *p = rdev_get_drvdata(rdev);
	unsigned int v;
	int ret = regmap_read(p->map, rdev->desc->vsel_reg, &v);

	return ret ? ret : (int)(v & PB03_VSEL);
}

static int pb03_set_sel(struct regulator_dev *rdev, unsigned int sel)
{
	struct pb03 *p = rdev_get_drvdata(rdev);
	int ret;

	if (sel > PB03_VSEL)
		return -EINVAL;
	mutex_lock(&p->lock);
	ret = pb03_ecrire(p, rdev->desc->vsel_reg, PB03_VSEL, sel);
	mutex_unlock(&p->lock);
	return ret;
}

static int pb03_switch(struct regulator_dev *rdev, bool on)
{
	struct pb03 *p = rdev_get_drvdata(rdev);
	int ret;

	mutex_lock(&p->lock);
	ret = pb03_ecrire(p, rdev->desc->enable_reg, PB03_ON, on ? PB03_ON : 0);
	mutex_unlock(&p->lock);
	dev_info(p->dev, "%s %s (%d)\n", rdev->desc->name, on ? "on" : "off", ret);
	return ret;
}

static int pb03_enable(struct regulator_dev *rdev)
{
	return pb03_switch(rdev, true);
}

static int pb03_disable(struct regulator_dev *rdev)
{
	return pb03_switch(rdev, false);
}

static const struct regulator_ops pb03_ops = {
	.list_voltage = regulator_list_voltage_linear,
	.map_voltage = regulator_map_voltage_linear,
	.get_voltage_sel = pb03_get_sel,
	.set_voltage_sel = pb03_set_sel,
	.enable = pb03_enable,
	.disable = pb03_disable,
	.is_enabled = pb03_is_enabled,
};

/* LDO3 found on at 1.8 V: counted, never switched, voltage only confirmed */
static int pb03_garde_set_sel(struct regulator_dev *rdev, unsigned int sel)
{
	int cur = pb03_get_sel(rdev);

	return cur < 0 ? cur : (unsigned int)cur == sel ? 0 : -EPERM;
}

static int pb03_garde_switch(struct regulator_dev *rdev)
{
	return 0;
}

/* LDO4 gardé (ldo4_froid=1) : tension libre, marche jamais commutée */
static const struct regulator_ops pb03_froid_ops = {
	.list_voltage = regulator_list_voltage_linear,
	.map_voltage = regulator_map_voltage_linear,
	.get_voltage_sel = pb03_get_sel,
	.set_voltage_sel = pb03_set_sel,
	.enable = pb03_garde_switch,
	.disable = pb03_garde_switch,
	.is_enabled = pb03_is_enabled,
};

static const struct regulator_ops pb03_garde_ops = {
	.list_voltage = regulator_list_voltage_linear,
	.map_voltage = regulator_map_voltage_linear,
	.get_voltage_sel = pb03_get_sel,
	.set_voltage_sel = pb03_garde_set_sel,
	.enable = pb03_garde_switch,
	.disable = pb03_garde_switch,
	.is_enabled = pb03_is_enabled,
};

/* unbind and shutdown: every LDO back as S-Boot left it (LDO3 kept: untouched) */
static void pb03_rendre(void *data)
{
	struct pb03 *p = data;
	int i;

	mutex_lock(&p->lock);
	for (i = PB03_NLDO - 1; i >= 0; i--)
		if (!(i == 2 && p->garde_ldo3))
			pb03_ecrire(p, PB03_LCTRL(i + 1), 0xff, p->depart[i]);
	mutex_unlock(&p->lock);
}

/* BUCK1 of the S2MPB02, read through the S2MPB02 driver's read-only regulator */
static int pb03_buck1(struct pb03 *p)
{
	struct regulator *vin = devm_regulator_get_optional(p->dev, "vin");
	int on, uv;

	if (IS_ERR(vin))
		return dev_err_probe(p->dev, PTR_ERR(vin), "vin (S2MPB02 BUCK1, read only)\n");
	on = regulator_is_enabled(vin);
	uv = regulator_get_voltage(vin);
	dev_info(p->dev, "S2MPB02 BUCK1: %s, %d uV\n", on > 0 ? "on" : "NOT on", uv);
	if (on <= 0 || uv != PB03_BUCK1_UV)
		return -ENODEV;
	return 0;
}

static int pb03_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct regulator_config cfg = { .dev = dev };
	struct device_node *np;
	struct pb03 *p;
	unsigned int id, st, v[7];
	int i, n = 0, ret;

	if (client->addr != PB03_ADDR || !of_machine_is_compatible("samsung,beyond1lte"))
		return -ENODEV;
	p = devm_kzalloc(dev, sizeof(*p), GFP_KERNEL);
	if (!p)
		return -ENOMEM;
	p->dev = dev;
	mutex_init(&p->lock);
	p->map = devm_regmap_init_i2c(client, &pb03_regmap);
	if (IS_ERR(p->map))
		return PTR_ERR(p->map);
	i2c_set_clientdata(client, p);

	/* reads only, in this order, before anything else */
	ret = regmap_read(p->map, PB03_ID, &id);
	if (!ret)
		ret = regmap_read(p->map, PB03_STATUS, &st);
	for (i = 0; !ret && i < 7; i++)
		ret = regmap_read(p->map, PB03_LCTRL(i + 1), &v[i]);
	if (ret)
		return dev_err_probe(dev, ret, "no answer at 0x%02x\n", PB03_ADDR);
	dev_info(dev, "sboot: ID 0x%02x STATUS 0x%02x\n", id, st);
	for (i = 0; i < 7; i++)
		dev_info(dev, "sboot: LDO%d 0x%02x (%s, code 0x%02x)\n", i + 1, v[i],
			 (v[i] & PB03_ON) ? "on" : "off", v[i] & PB03_VSEL);
	if (dry) {
		dev_info(dev, "dry: read only, no regulator registered\n");
		return 0;
	}

	ret = pb03_buck1(p);
	if (ret)
		return dev_err_probe(dev, ret, "S2MPB02 BUCK1 not on at 1.3 V: no regulator\n");
	for (i = 0; i < PB03_NLDO; i++) {
		p->depart[i] = v[i];
		p->desc[i] = pb03_ldos[i];
		if (!(v[i] & PB03_ON))
			continue;
		if (i == 2 && v[i] == PB03_LDO3_18V) {
			p->garde_ldo3 = true;
			p->desc[i].ops = &pb03_garde_ops;
			dev_info(dev, "LDO3 already on at 1.8 V: kept, never switched\n");
			continue;
		}
		if (i == 3 && v[i] == PB03_LDO4_FROID && ldo4_froid) {
			p->desc[i].ops = &pb03_froid_ops;
			dev_info(dev, "LDO4 already on at 700 mV (ldo4_froid=1): kept on, voltage only\n");
			continue;
		}
		return dev_err_probe(dev, -EBUSY, "LDO%d already on (0x%02x): no regulator\n",
				     i + 1, v[i]);
	}
	ret = devm_add_action_or_reset(dev, pb03_rendre, p);
	if (ret)
		return ret;

	np = of_get_child_by_name(dev->of_node, "regulators");
	if (!np)
		return 0;
	cfg.driver_data = p;
	for (i = 0; i < PB03_NLDO; i++) {
		struct device_node *r = of_get_child_by_name(np, p->desc[i].of_match);
		struct regulator_dev *rdev;

		if (!r)
			continue;
		of_node_put(r);
		rdev = devm_regulator_register(dev, &p->desc[i], &cfg);
		if (IS_ERR(rdev)) {
			of_node_put(np);
			return dev_err_probe(dev, PTR_ERR(rdev), "%s\n", p->desc[i].name);
		}
		n++;
	}
	of_node_put(np);
	dev_info(dev, "%d rails registered\n", n);
	return 0;
}

static void pb03_shutdown(struct i2c_client *client)
{
	struct pb03 *p = i2c_get_clientdata(client);

	if (p && !dry)
		pb03_rendre(p);
}

static const struct of_device_id pb03_match[] = {
	{ .compatible = "ztos,s2mpb03-b1lte" },
	{ }
};
MODULE_DEVICE_TABLE(of, pb03_match);

static struct i2c_driver pb03_driver = {
	.driver = {
		.name = "zcam-pb03-b1lte",
		.of_match_table = pb03_match,
	},
	.probe = pb03_probe,
	.shutdown = pb03_shutdown,
};
module_i2c_driver(pb03_driver);

MODULE_DESCRIPTION("Galaxy S10 S2MPB03 camera PMIC (rear wide-angle rails); dry=1 by default");
MODULE_LICENSE("GPL");
