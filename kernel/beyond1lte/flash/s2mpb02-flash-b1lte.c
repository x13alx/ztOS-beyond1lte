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
 */
#include <linux/i2c.h>
#include <linux/leds.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/regmap.h>

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the planned PMIC writes instead of making them (default 1)");

#define PB02_ID			0x00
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

struct pb02_flash {
	struct device *dev;
	struct regmap *map;
	struct led_classdev torch;
	struct mutex lock;
};

static const struct regmap_config pb02_regmap = {
	.reg_bits = 8,
	.val_bits = 8,
	.max_register = 0xff,
};

/* The only way to the PMIC's registers: logged with dry=1, written otherwise. */
static int pb02_update(struct pb02_flash *f, unsigned int reg, u8 mask, u8 val)
{
	unsigned int old, new;
	int ret;

	ret = regmap_read(f->map, reg, &old);
	if (ret)
		return ret;
	new = (old & ~mask) | (val & mask);
	if (new == old)
		return 0;
	if (dry) {
		dev_info(f->dev, "dry: would write %#04x: %#04x -> %#04x\n", reg, old, new);
		return 0;
	}
	ret = regmap_write(f->map, reg, new);
	dev_dbg(f->dev, "%#04x: %#04x -> %#04x (%d)\n", reg, old, new, ret);
	return ret;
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
	return devm_led_classdev_register(dev, &f->torch);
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
