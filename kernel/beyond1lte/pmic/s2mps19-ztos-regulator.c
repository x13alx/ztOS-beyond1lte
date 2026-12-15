// SPDX-License-Identifier: GPL-2.0-only
/*
 * Sorties du PMIC S2MPS19 (Galaxy S10, Exynos 9820), par l'ACPM : ztOS 0.6,
 * socle, marche S3/S4 (docs/versions/06-socle.md, section 15).
 *
 * Trois verrous contre la coupure, 30 s après le démarrage, des sorties
 * allumées sans utilisateur (regulator_late_cleanup, core.c l.6810) :
 *   - seules les sorties décrites dans l'arbre sont enregistrées ; les autres
 *     n'existent pas pour le cœur des régulateurs ;
 *   - seules les sorties commutables (s2mps19_switchable) gardent
 *     REGULATOR_CHANGE_STATUS ; aux autres, ce droit est retiré avant
 *     l'enregistrement : personne ne peut les éteindre ;
 *   - (hors de ce fichier) regulator_ignore_unused sur la ligne de commande.
 * Aucune tension n'est jamais réglée : REGULATOR_CHANGE_VOLTAGE est retiré à
 * toutes, et l'arbre n'en donne pas (sinon apply_uV écrirait à
 * l'enregistrement).
 *
 * Allumer = mise à jour des bits 7:6 (commande UPDATE de l'ACPM, masque 0xc0),
 * avec la valeur que zacpm-b1lte écrit en service depuis la 0.5 : LDO19M
 * 0x80, LDO27M 0xc0, LDO18M 0xc0. Groupes de tension de Samsung
 * (s2mps19_regulator.c l.442-494) : 17, 19, 21 : 700 mV + 25 mV ; 18 :
 * 700 mV + 12,5 mV ; 27 : 1800 mV + 25 mV.
 *
 * Modèle lu en entier : drivers/regulator/s2mps11.c de Linux 7.3.7 (sonde,
 * l.2163-2270). Notre code. Écrit pour ztOS beyond1lte par x13alx, avec
 * Claude (Anthropic), 2026-12-12.
 */
#include <linux/err.h>
#include <linux/mfd/samsung/core.h>
#include <linux/mfd/samsung/s2mps19.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/regmap.h>
#include <linux/regulator/driver.h>
#include <linux/regulator/machine.h>
#include <linux/regulator/of_regulator.h>

static int s2mps19_is_enabled(struct regulator_dev *rdev)
{
	unsigned int val;
	int ret;

	ret = regmap_read(rdev->regmap, rdev->desc->enable_reg, &val);
	if (ret)
		return ret;
	/* 01, 10 ou 11 : allumée (seule ou avec PWREN) ; 00 : éteinte */
	return (val & rdev->desc->enable_mask) != 0;
}

static const struct regulator_ops s2mps19_ldo_ops = {
	.list_voltage		= regulator_list_voltage_linear,
	.get_voltage_sel	= regulator_get_voltage_sel_regmap,
	.is_enabled		= s2mps19_is_enabled,
	.enable			= regulator_enable_regmap,
	.disable		= regulator_disable_regmap,
};

/*
 * Sorties non commutables : ni enable ni disable. Si l'arbre les dit
 * always-on et qu'on les lit éteintes, le cœur ne peut rien écrire
 * (l'enregistrement échoue au lieu d'écrire).
 */
static const struct regulator_ops s2mps19_ldo_ro_ops = {
	.list_voltage		= regulator_list_voltage_linear,
	.get_voltage_sel	= regulator_get_voltage_sel_regmap,
	.is_enabled		= s2mps19_is_enabled,
};

#define S2MPS19_LDO(_name, _reg, _min, _step, _on, _ops)		\
	{							\
		.name		= _name,			\
		.id		= _reg,				\
		.ops		= _ops,		\
		.type		= REGULATOR_VOLTAGE,		\
		.owner		= THIS_MODULE,			\
		.min_uV		= _min,				\
		.uV_step	= _step,			\
		.n_voltages	= S2MPS19_LDO_N_VOLTAGES,	\
		.vsel_reg	= _reg,				\
		.vsel_mask	= S2MPS19_LDO_VSEL_MASK,	\
		.enable_reg	= _reg,				\
		.enable_mask	= S2MPS19_LDO_ENABLE_MASK,	\
		.enable_val	= _on,				\
		.disable_val	= 0,				\
		.enable_time	= S2MPS19_ENABLE_TIME_LDO,	\
	}

/* nom du nœud dans « regulators », description ; _on = 0 et opérations en lecture seule : jamais écrite */
static const struct {
	const char *node;
	bool switchable;
	struct regulator_desc desc;
} s2mps19_ldos[] = {
	{ "ldo17m", false, S2MPS19_LDO("LDO17M", S2MPS19_PMIC_L17CTRL, 700000, 25000, 0, &s2mps19_ldo_ro_ops) },
	{ "ldo18m", true,  S2MPS19_LDO("LDO18M", S2MPS19_PMIC_L18CTRL, 700000, 12500, 0xc0, &s2mps19_ldo_ops) },
	{ "ldo19m", true,  S2MPS19_LDO("LDO19M", S2MPS19_PMIC_L19CTRL, 700000, 25000, 0x80, &s2mps19_ldo_ops) },
	{ "ldo21m", false, S2MPS19_LDO("LDO21M", S2MPS19_PMIC_L21CTRL, 700000, 25000, 0, &s2mps19_ldo_ro_ops) },
	{ "ldo27m", true,  S2MPS19_LDO("LDO27M", S2MPS19_PMIC_L27CTRL, 1800000, 25000, 0xc0, &s2mps19_ldo_ops) },
};

static int s2mps19_regulator_probe(struct platform_device *pdev)
{
	struct sec_pmic_dev *iodev = dev_get_drvdata(pdev->dev.parent);
	struct device *dev = &pdev->dev;
	struct device_node *regs;
	int i, n = 0;

	if (!iodev || !iodev->regmap_pmic)
		return dev_err_probe(dev, -ENODEV, "no PMIC regmap\n");

	regs = of_get_child_by_name(pdev->dev.parent->of_node, "regulators");
	if (!regs)
		return dev_err_probe(dev, -ENODEV, "no regulators node\n");

	for (i = 0; i < ARRAY_SIZE(s2mps19_ldos); i++) {
		const struct regulator_desc *desc = &s2mps19_ldos[i].desc;
		struct regulator_config config = { };
		struct regulator_init_data *init;
		struct regulator_dev *rdev;
		struct device_node *np;

		np = of_get_child_by_name(regs, s2mps19_ldos[i].node);
		if (!np)
			continue;	/* non décrite : jamais enregistrée */

		init = of_get_regulator_init_data(dev, np, desc);
		if (!init) {
			of_node_put(np);
			of_node_put(regs);
			return -ENOMEM;
		}
		init->constraints.valid_ops_mask &= ~REGULATOR_CHANGE_VOLTAGE;
		init->constraints.apply_uV = 0;
		if (!s2mps19_ldos[i].switchable) {
			init->constraints.valid_ops_mask &= ~REGULATOR_CHANGE_STATUS;
			if (!init->constraints.always_on) {
				dev_warn(dev, "%s: not switchable and not always-on: kept as is\n",
					 desc->name);
			}
		}

		config.dev = dev;
		config.regmap = iodev->regmap_pmic;
		config.init_data = init;
		config.of_node = np;
		rdev = devm_regulator_register(dev, desc, &config);
		of_node_put(np);
		if (IS_ERR(rdev)) {
			of_node_put(regs);
			return dev_err_probe(dev, PTR_ERR(rdev), "%s: register failed\n",
					     desc->name);
		}
		n++;
	}
	of_node_put(regs);
	dev_info(dev, "ztos: %d output(s) registered, none switched\n", n);
	return 0;
}

static const struct platform_device_id s2mps19_regulator_id[] = {
	{ .name = "s2mps19-regulator" },
	{ }
};
MODULE_DEVICE_TABLE(platform, s2mps19_regulator_id);

static struct platform_driver s2mps19_regulator_driver = {
	.driver = {
		.name = "s2mps19-ztos-regulator",
	},
	.probe = s2mps19_regulator_probe,
	.id_table = s2mps19_regulator_id,
};
module_platform_driver(s2mps19_regulator_driver);

MODULE_AUTHOR("x13alx (ztOS), with Claude (Anthropic)");
MODULE_DESCRIPTION("Samsung S2MPS19 LDO outputs via ACPM (ztOS)");
MODULE_LICENSE("GPL");
