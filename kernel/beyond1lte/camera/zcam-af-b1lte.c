// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * zcam-af-b1lte : le moteur de mise au point AK7374 du grand-angle principal
 * du Galaxy S10 (beyond1lte), en sous-appareil V4L2 « lentille », que
 * libcamera trouve par la propriété lens-focus du capteur. 0.6, shell 12,
 * vague 2, lot 4 (docs/versions/06-journal-s12-camera.md). Écrit pour ztOS
 * (Galaxy S10) par x13alx, avec Claude (Anthropic), 2026-12-14.
 *
 * Écrit après lecture entière de Samsung fimc-is-actuator-ak737x.c et .h
 * (a412cfa), de ak7375.c de Linux 7.3.7 et de sa variante ak7374 chez B0
 * (pulpoff/linux-beyond0lte e4852ec) ; notre code. Valeurs : zcam-af-seq.h.
 * Différences avec ak7375 de Linux : l'identité est lue (0xF3 = 0x0E) avant
 * tout mouvement, sinon rien ; la position part en deux écritures d'un octet
 * (Samsung), pas d'un trait ; au repos le moteur est mis en SOMMEIL (0x20,
 * vendor_use_sleep_mode de notre DT), pas en attente.
 *
 * Alimenté seulement quand on s'en sert : une position demandée l'allume
 * (runtime PM), cinq secondes sans demande l'éteignent après un atterrissage
 * doux. Rails : VDDAF_COMMON_CAM (S2MPB02 LDO14, « vdd ») et VDDIO_1.8V_CAM
 * (S2MPB03 LDO3, « vio »), partagés avec le capteur.
 *
 * Rien de neuf par défaut : avec dry=1 (le défaut), aucun rail, aucun
 * transfert I2C ; chaque écriture est seulement dite. Sans le nœud
 * (exynos9820-beyond1lte-cam-af.dtsi), rien ne se lie.
 */
#include <linux/delay.h>
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/pm_runtime.h>
#include <linux/regulator/consumer.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-device.h>

#include "zcam-af-seq.h"

static bool dry = true;
module_param(dry, bool, 0444);
MODULE_PARM_DESC(dry, "Log the focus motor's writes instead of making them (default 1)");

#define ZAF_REPOS_MS	5000

struct zaf {
	struct i2c_client *client;
	struct v4l2_subdev sd;
	struct v4l2_ctrl_handler ctrls;
	struct v4l2_ctrl *focus;
	struct regulator_bulk_data rails[2];
	int pos;		/* where the lens is (valid while powered) */
	bool sous_tension, identifie;
};

static int zaf_ecrire(struct zaf *a, u8 reg, u8 val)
{
	int ret;

	if (dry) {
		dev_info(&a->client->dev, "dry: would write 0x%02x = 0x%02x\n", reg, val);
		return 0;
	}
	ret = i2c_smbus_write_byte_data(a->client, reg, val);
	return ret < 0 ? ret : 0;
}

static int zaf_aller(struct zaf *a, int pos)
{
	u8 h, b;
	int ret;

	zaf_position(pos, &h, &b);
	ret = zaf_ecrire(a, ZAF_REG_POS_H, h);
	if (!ret)
		ret = zaf_ecrire(a, ZAF_REG_POS_L, b);
	if (!ret)
		a->pos = pos;
	return ret;
}

static int zaf_identite(struct zaf *a)
{
	int id;

	if (dry || a->identifie)
		return 0;
	id = i2c_smbus_read_byte_data(a->client, ZAF_REG_ID);
	if (id < 0)
		return id;
	dev_info(&a->client->dev, "0x%02x = 0x%02x\n", ZAF_REG_ID, id);
	if (id != ZAF_ID_AK7374)
		return -ENODEV;	/* not the motor our DT names: never moved */
	a->identifie = true;
	return 0;
}

static int zaf_allumer(struct zaf *a)
{
	int ret = 0;

	dev_info(&a->client->dev, "%spower on\n", dry ? "dry: would " : "");
	if (!dry)
		ret = regulator_bulk_enable(ARRAY_SIZE(a->rails), a->rails);
	if (ret)
		return ret;
	usleep_range(ZAF_MONTEE_US, ZAF_MONTEE_US + 500);
	ret = zaf_identite(a);
	if (!ret)
		ret = zaf_aller(a, a->focus->val);
	if (!ret)
		usleep_range(ZAF_DEPART_US, ZAF_DEPART_US + 100);
	if (!ret)
		ret = zaf_ecrire(a, ZAF_REG_MODE, ZAF_MODE_ACTIF);
	if (ret) {
		if (!dry)
			regulator_bulk_disable(ARRAY_SIZE(a->rails), a->rails);
		return ret;
	}
	a->sous_tension = true;
	return 0;
}

static int zaf_eteindre(struct zaf *a)
{
	int p;

	if (!a->sous_tension)
		return 0;
	for (p = zaf_atterrir(a->pos); p >= 0; p = zaf_atterrir(p)) {
		if (zaf_aller(a, p))
			break;
		usleep_range(ZAF_PAS_US, ZAF_PAS_US + 10);
	}
	zaf_ecrire(a, ZAF_REG_MODE, ZAF_MODE_SOMMEIL);
	dev_info(&a->client->dev, "%spower off\n", dry ? "dry: would " : "");
	if (!dry)
		regulator_bulk_disable(ARRAY_SIZE(a->rails), a->rails);
	a->sous_tension = false;
	return 0;
}

static int zaf_runtime_suspend(struct device *dev)
{
	struct v4l2_subdev *sd = dev_get_drvdata(dev);

	return zaf_eteindre(container_of(sd, struct zaf, sd));
}

static int zaf_runtime_resume(struct device *dev)
{
	struct v4l2_subdev *sd = dev_get_drvdata(dev);

	return zaf_allumer(container_of(sd, struct zaf, sd));
}

static int zaf_set_ctrl(struct v4l2_ctrl *ctrl)
{
	struct zaf *a = container_of(ctrl->handler, struct zaf, ctrls);
	struct device *dev = &a->client->dev;
	int ret;

	if (ctrl->id != V4L2_CID_FOCUS_ABSOLUTE)
		return -EINVAL;
	ret = pm_runtime_resume_and_get(dev);	/* powers on, at ctrl->val */
	if (ret)
		return ret;
	if (a->pos != ctrl->val)
		ret = zaf_aller(a, ctrl->val);
	pm_runtime_mark_last_busy(dev);
	pm_runtime_put_autosuspend(dev);
	return ret;
}

static const struct v4l2_ctrl_ops zaf_ctrl_ops = {
	.s_ctrl = zaf_set_ctrl,
};

static const struct v4l2_subdev_ops zaf_ops = { };

static int zaf_probe(struct i2c_client *client)
{
	struct device *dev = &client->dev;
	struct zaf *a;
	int ret;

	if (!of_machine_is_compatible("samsung,beyond1lte") || client->addr != 0x0c)
		return -ENODEV;
	a = devm_kzalloc(dev, sizeof(*a), GFP_KERNEL);
	if (!a)
		return -ENOMEM;
	a->client = client;
	a->rails[0].supply = "vdd";
	a->rails[1].supply = "vio";
	ret = devm_regulator_bulk_get(dev, ARRAY_SIZE(a->rails), a->rails);
	if (ret)
		return dev_err_probe(dev, ret, "supplies vdd, vio\n");

	v4l2_i2c_subdev_init(&a->sd, client, &zaf_ops);
	a->sd.flags |= V4L2_SUBDEV_FL_HAS_DEVNODE;
	a->sd.entity.function = MEDIA_ENT_F_LENS;
	v4l2_ctrl_handler_init(&a->ctrls, 1);
	a->focus = v4l2_ctrl_new_std(&a->ctrls, &zaf_ctrl_ops, V4L2_CID_FOCUS_ABSOLUTE,
				     0, ZAF_POS_MAX, 1, ZAF_POS_DEPART);
	if (a->ctrls.error) {
		ret = a->ctrls.error;
		goto err_ctrls;
	}
	a->sd.ctrl_handler = &a->ctrls;
	ret = media_entity_pads_init(&a->sd.entity, 0, NULL);
	if (ret)
		goto err_ctrls;
	pm_runtime_set_autosuspend_delay(dev, ZAF_REPOS_MS);
	pm_runtime_use_autosuspend(dev);
	pm_runtime_enable(dev);
	ret = v4l2_async_register_subdev(&a->sd);
	if (ret)
		goto err_pm;
	dev_info(dev, "AK7374 lens, %s\n", dry ? "dry: nothing powered" : "powered while used");
	return 0;
err_pm:
	pm_runtime_disable(dev);
	media_entity_cleanup(&a->sd.entity);
err_ctrls:
	v4l2_ctrl_handler_free(&a->ctrls);
	return ret;
}

static void zaf_remove(struct i2c_client *client)
{
	struct v4l2_subdev *sd = i2c_get_clientdata(client);
	struct zaf *a = container_of(sd, struct zaf, sd);

	v4l2_async_unregister_subdev(sd);
	pm_runtime_disable(&client->dev);
	zaf_eteindre(a);
	media_entity_cleanup(&sd->entity);
	v4l2_ctrl_handler_free(&a->ctrls);
}

static const struct dev_pm_ops zaf_pm = {
	SET_SYSTEM_SLEEP_PM_OPS(pm_runtime_force_suspend, pm_runtime_force_resume)
	SET_RUNTIME_PM_OPS(zaf_runtime_suspend, zaf_runtime_resume, NULL)
};

static const struct of_device_id zaf_match[] = {
	{ .compatible = "ztos,ak7374-b1lte" },
	{ }
};
MODULE_DEVICE_TABLE(of, zaf_match);

static struct i2c_driver zaf_driver = {
	.driver = {
		.name = "zcam-af-b1lte",
		.of_match_table = zaf_match,
		.pm = &zaf_pm,
	},
	.probe = zaf_probe,
	.remove = zaf_remove,
};
module_i2c_driver(zaf_driver);

MODULE_DESCRIPTION("Galaxy S10 wide camera focus motor (AK7374), V4L2 lens; dry=1 by default");
MODULE_LICENSE("GPL");
