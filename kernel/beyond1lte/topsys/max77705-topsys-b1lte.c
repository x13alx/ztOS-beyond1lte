// SPDX-License-Identifier: GPL-2.0
/*
 * max77705-topsys-b1lte : les interruptions « système » (topsys) de la
 * MAX77705 du Galaxy S10 (beyond1lte), tenues par le noyau. 0.6, partie A
 * (docs/versions/06-max77705-irq.md). Écrit pour ztOS beyond1lte,
 * 2026-12-12. Notre code : il fait ce que fait Samsung (LineageOS
 * android_kernel_samsung_exynos9820 a412cfaf8 ; « irq.c:N » =
 * drivers/mfd/max77705-irq.c, « mc.c:N » = drivers/battery_v2/
 * max77705_charger.c, « sb.c:N » = drivers/battery_v2/sec_battery.c), sans
 * reprendre son code.
 *
 * Enfant du cœur (nœud « topsys » sous pmic@66, cellule ajoutée par
 * scripts/patch-max77705-topsys.py). Il passe par le regmap du cœur : il ne
 * touche jamais 0x69 (chargeur), 0x25 (prise), 0x36 (jauge).
 *
 * SYSTEM_INT (0x66:0x24, s'efface à la lecture), SYSTEM_INT_MASK (0x26,
 * 1 = masqué). Ce que fait Samsung, évènement par évènement :
 *  - BSTEN (bit 3), SYSUVLO (4), TSHDN (6), TM (7) : masqués à
 *    l'initialisation (irq.c:416-430, 0xff) et jamais démasqués ni
 *    consommés dans tout l'arbre : Samsung n'en fait RIEN. Ici de même :
 *    masqués, rien de publié, pas même un message (dev_dbg seulement) ;
 *  - SYSOVLO (5), avec « battery,enable_sysovlo_irq » (présent sur le S10,
 *    06-live.dts l.15909) : démasqué à chaque passage à un câble « sans
 *    charge » (mc.c:1572-1583, max77705_set_sysovlo mc.c:1006-1021), jamais
 *    remasqué au branchement ; à l'évènement : réveil tenu 5 s (mc.c:2349),
 *    évènement remis à la batterie (mc.c:2351), SYSOVLO remasqué
 *    (mc.c:2353) ; interruption de réveil (mc.c:2648). La batterie coupe
 *    alors la charge jusqu'au retrait du câble, si l'état n'est pas
 *    « décharge » (sb.c:6274-6295) : chez nous, c'est la règle de zchg
 *    (shell 31, décision de x13alx Q2). CE MODULE NE TOUCHE JAMAIS AU
 *    CHARGEUR : il publie l'évènement (attribut « sysovlo », notification
 *    sysfs et uevent MAX77705_TOPSYS=SYSOVLO), et le remet à notre pilote
 *    du chargeur s'il est chargé (max77705_chargeur_b1lte_sysovlo, par
 *    symbol_get : aucune dépendance de module), qui coupe la charge
 *    jusqu'au retrait du câble (0.6, lot L5, 2026-12-14 ; avant : zchg).
 *
 * ÉCART AVEC SAMSUNG (décision de x13alx Q1, voie a) : Samsung ne démasque
 * jamais la source TOP dans INTSRC_MASK (0x23, bit 1 ; irq.c:455, 479-481) ;
 * Linux 7.3.7 ne livre une source que démasquée (regmap-irq.c l.511). Pour
 * recevoir SYSOVLO, ce module demande l'interruption TOP du cœur, ce qui
 * démasque le bit 1 de 0x23 (regmap_irq_sync_unlock, regmap-irq.c
 * l.122-126). Le but de Samsung (enable_sysovlo_irq) est gardé ; seul
 * SYSOVLO est ouvert dans 0x26.
 *
 * Sans tempête : 0x24 est lu à CHAQUE appel, même pour un évènement masqué
 * dans 0x26 ; c'est ce qui l'efface et relâche la ligne gpa1-6, comme
 * Samsung (irq.c:281-282).
 *
 * mode=dry (défaut) : aucune écriture, interruption NON demandée (0x23
 * inchangé), 0x24 jamais lu ; chaque écriture calculée est journalisée
 * « SIMULE ». 0x26 est lu (il ne s'efface pas). mode=reel : « ECRIT … relu ».
 * Au retrait : 0x26 remis à sa valeur de départ, l'interruption rendue (le
 * cœur remasque TOP).
 */
#include <linux/devm-helpers.h>
#include <linux/interrupt.h>
#include <linux/kobject.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/platform_device.h>
#include <linux/pm_wakeup.h>
#include <linux/power_supply.h>
#include <linux/regmap.h>
#include <linux/workqueue.h>

#define TS_SYSTEM_INT		0x24	/* s'efface à la lecture */
#define TS_SYSTEM_INT_MASK	0x26	/* 1 = masqué */
#define TS_SYSOVLO		BIT(5)

/* Dans max77705-chargeur-b1lte (kernel/beyond1lte/chargeur), s'il est chargé */
void max77705_chargeur_b1lte_sysovlo(void);
#define TS_TOUT_MASQUE		0xff	/* irq.c:429 */
#define TS_REVEIL_MS		5000	/* mc.c:2349, HZ * 5 */
#define TS_CHARGEUR		"max77705-charger"	/* le pilote du shell 31 */

static char *mode = "dry";
module_param(mode, charp, 0444);
MODULE_PARM_DESC(mode, "dry (default: nothing written, no interrupt requested, SYSTEM_INT never read) or reel");

struct ts_data {
	struct device *dev;
	struct regmap *rm;
	bool reel;
	struct mutex lock;
	unsigned int depart;	/* 0x26 lu à la sonde, remis au retrait */
	unsigned int masque;	/* 0x26 tel qu'écrit (reel) ou calculé (dry) */
	bool arme;		/* SYSOVLO démasqué */
	int cable;		/* 1, 0, -1 chargeur absent, -2 pas encore lu */
	unsigned int nb_sysovlo;
	int dernier;		/* dernière lecture de 0x24, -1 aucune */
	struct notifier_block nb;
	struct work_struct suivi;
};

/* la seule porte d'écriture : 0x26 ; rien si égal ; relu (reel) */
static int ts_masque(struct ts_data *t, unsigned int v, const char *raison)
{
	unsigned int avant = t->masque, relu = 0;
	int r;

	if (v == avant)
		return 0;
	if (!t->reel) {
		dev_info(t->dev, "SIMULE 0x66:0x26 0x%02x -> 0x%02x (%s)\n", avant, v, raison);
		t->masque = v;
		return 0;
	}
	r = regmap_write(t->rm, TS_SYSTEM_INT_MASK, v);
	if (!r)
		r = regmap_read(t->rm, TS_SYSTEM_INT_MASK, &relu);
	if (r) {
		dev_err(t->dev, "0x66:0x26 : écriture ou relecture en échec (%d)\n", r);
		return r;
	}
	dev_info(t->dev, "ECRIT 0x66:0x26 0x%02x -> 0x%02x relu 0x%02x (%s)\n", avant, v, relu, raison);
	t->masque = relu;
	return relu == v ? 0 : -EIO;
}

/* le câble, lu dans le chargeur du noyau : 1, 0, ou une erreur */
static int ts_cable(void)
{
	struct power_supply *psy = power_supply_get_by_name(TS_CHARGEUR);
	union power_supply_propval v;
	int r;

	if (!psy)
		return -ENODEV;
	r = power_supply_get_property(psy, POWER_SUPPLY_PROP_ONLINE, &v);
	power_supply_put(psy);
	return r ? r : !!v.intval;
}

static void ts_suivi(struct work_struct *w)
{
	struct ts_data *t = container_of(w, struct ts_data, suivi);
	int c = ts_cable();

	mutex_lock(&t->lock);
	if (c < 0) {
		if (t->cable != -1)
			dev_info(t->dev, "chargeur « %s » absent ou illisible (%d) : SYSOVLO non armé\n",
				 TS_CHARGEUR, c);
		t->cable = -1;
	} else {
		/* mc.c:1572-1583 : armé à chaque câble « sans charge » ; jamais
		 * désarmé au branchement (seul l'évènement le remasque) */
		if (!c && !t->arme && !ts_masque(t, t->masque & ~TS_SYSOVLO,
						 "câble retiré : SYSOVLO armé, mc.c:1582-1583"))
			t->arme = true;
		t->cable = c;
	}
	mutex_unlock(&t->lock);
}

static int ts_psy(struct notifier_block *nb, unsigned long evt, void *data)
{
	struct ts_data *t = container_of(nb, struct ts_data, nb);
	struct power_supply *psy = data;

	/* chaîne atomique : la lecture du câble et l'écriture vont au travail */
	if (evt == PSY_EVENT_PROP_CHANGED && psy && psy->desc && psy->desc->name &&
	    !strcmp(psy->desc->name, TS_CHARGEUR))
		schedule_work(&t->suivi);
	return NOTIFY_OK;
}

/* Remis au chargeur du noyau, s'il est là ; sinon le uevent seul */
static void ts_au_chargeur(struct ts_data *t)
{
	void (*f)(void) = symbol_get(max77705_chargeur_b1lte_sysovlo);

	if (!f) {
		dev_info(t->dev, "chargeur du noyau absent : SYSOVLO publié seulement\n");
		return;
	}
	f();
	symbol_put(max77705_chargeur_b1lte_sysovlo);
}

static irqreturn_t ts_irq(int irq, void *data)
{
	struct ts_data *t = data;
	char *env[] = { "MAX77705_TOPSYS=SYSOVLO", NULL };
	unsigned int v;
	bool ovlo;

	/* lu à chaque appel : l'efface et relâche la ligne (irq.c:281-282) */
	if (regmap_read(t->rm, TS_SYSTEM_INT, &v)) {
		dev_err(t->dev, "0x66:0x24 illisible\n");
		return IRQ_NONE;
	}
	mutex_lock(&t->lock);
	t->dernier = v;
	/* les masques avant de livrer (irq.c:369-371) */
	ovlo = v & ~t->masque & TS_SYSOVLO;
	if (ovlo) {
		t->nb_sysovlo++;
		t->arme = false;
		pm_wakeup_event(t->dev, TS_REVEIL_MS);			/* mc.c:2349 */
		ts_masque(t, t->masque | TS_SYSOVLO, "SYSOVLO reçu : remasqué, mc.c:2353");
	}
	mutex_unlock(&t->lock);
	if (!ovlo) {
		dev_dbg(t->dev, "0x24 = 0x%02x : rien de livré (masqué ; Samsung n'en fait rien)\n", v);
		return IRQ_HANDLED;
	}
	dev_warn(t->dev, "SYSOVLO (0x24 = 0x%02x) : tension système trop haute, publié\n", v);
	ts_au_chargeur(t);
	sysfs_notify(&t->dev->kobj, NULL, "sysovlo");
	kobject_uevent_env(&t->dev->kobj, KOBJ_CHANGE, env);	/* mc.c:2351 */
	return IRQ_HANDLED;
}

static void ts_retrait(void *data)
{
	struct ts_data *t = data;

	ts_masque(t, t->depart, "retrait : valeur de départ");
}

static void ts_sans_reveil(void *data)
{
	disable_irq_wake((int)(long)data);
}

static void ts_sans_notif(void *data)
{
	struct ts_data *t = data;

	power_supply_unreg_notifier(&t->nb);
}

static ssize_t mode_show(struct device *d, struct device_attribute *a, char *b)
{
	struct ts_data *t = dev_get_drvdata(d);

	return sysfs_emit(b, "%s\n", t->reel ? "reel" : "dry");
}
static DEVICE_ATTR_RO(mode);

static ssize_t sysovlo_show(struct device *d, struct device_attribute *a, char *b)
{
	struct ts_data *t = dev_get_drvdata(d);

	return sysfs_emit(b, "%u\n", t->nb_sysovlo);
}
static DEVICE_ATTR_RO(sysovlo);

static ssize_t arme_show(struct device *d, struct device_attribute *a, char *b)
{
	struct ts_data *t = dev_get_drvdata(d);

	return sysfs_emit(b, "%d\n", t->arme);
}
static DEVICE_ATTR_RO(arme);

static ssize_t masque_show(struct device *d, struct device_attribute *a, char *b)
{
	struct ts_data *t = dev_get_drvdata(d);

	return sysfs_emit(b, "0x%02x\n", t->masque);
}
static DEVICE_ATTR_RO(masque);

static ssize_t sysint_show(struct device *d, struct device_attribute *a, char *b)
{
	struct ts_data *t = dev_get_drvdata(d);

	if (t->dernier < 0)
		return sysfs_emit(b, "aucune\n");
	return sysfs_emit(b, "0x%02x\n", t->dernier);
}
static DEVICE_ATTR_RO(sysint);

static struct attribute *ts_attrs[] = {
	&dev_attr_mode.attr, &dev_attr_sysovlo.attr, &dev_attr_arme.attr,
	&dev_attr_masque.attr, &dev_attr_sysint.attr, NULL,
};
ATTRIBUTE_GROUPS(ts);

static int ts_sonde(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct ts_data *t;
	int irq, r;

	t = devm_kzalloc(dev, sizeof(*t), GFP_KERNEL);
	if (!t)
		return -ENOMEM;
	t->dev = dev;
	if (!strcmp(mode, "reel"))
		t->reel = true;
	else if (strcmp(mode, "dry"))
		return dev_err_probe(dev, -EINVAL, "mode=%s refusé (dry ou reel)\n", mode);
	if (!dev->parent || !of_device_is_compatible(dev->parent->of_node, "maxim,max77705"))
		return dev_err_probe(dev, -ENODEV, "pas sous le cœur maxim,max77705\n");
	t->rm = dev_get_regmap(dev->parent, NULL);
	if (!t->rm)
		return dev_err_probe(dev, -ENODEV, "regmap du cœur introuvable\n");
	/* l'interruption TOP (index 1) du domaine du cœur : interrupts = <1> */
	irq = platform_get_irq(pdev, 0);
	if (irq < 0)
		return irq;
	r = devm_mutex_init(dev, &t->lock);
	if (r)
		return r;
	r = regmap_read(t->rm, TS_SYSTEM_INT_MASK, &t->depart);
	if (r)
		return dev_err_probe(dev, r, "0x66:0x26 illisible\n");
	t->masque = t->depart;
	t->dernier = -1;
	t->cable = -2;
	platform_set_drvdata(pdev, t);
	r = devm_device_init_wakeup(dev);
	if (r)
		return r;
	dev_info(dev, "mode %s ; 0x26 = 0x%02x au départ\n", t->reel ? "reel" : "dry", t->depart);

	/* irq.c:416-430 : tout masqué AVANT de demander la ligne */
	r = ts_masque(t, TS_TOUT_MASQUE, "tout masqué avant la demande, irq.c:429");
	if (r)
		return r;
	r = devm_add_action_or_reset(dev, ts_retrait, t);
	if (r)
		return r;
	r = devm_work_autocancel(dev, &t->suivi, ts_suivi);
	if (r)
		return r;
	if (t->reel) {
		r = devm_request_threaded_irq(dev, irq, NULL, ts_irq, IRQF_ONESHOT,
					      "max77705-topsys", t);
		if (r)
			return dev_err_probe(dev, r, "interruption TOP refusée\n");
		r = enable_irq_wake(irq);				/* mc.c:2648 */
		if (r)
			return r;
		r = devm_add_action_or_reset(dev, ts_sans_reveil, (void *)(long)irq);
		if (r)
			return r;
	} else {
		dev_info(dev, "SIMULE : interruption TOP non demandée (0x23 bit 1 resterait masqué), 0x24 jamais lu\n");
	}
	t->nb.notifier_call = ts_psy;
	r = power_supply_reg_notifier(&t->nb);
	if (r)
		return r;
	r = devm_add_action_or_reset(dev, ts_sans_notif, t);
	if (r)
		return r;
	schedule_work(&t->suivi);	/* l'état du câble à la sonde */
	return 0;
}

static const struct of_device_id ts_of[] = {
	{ .compatible = "ztos,max77705-topsys-b1lte" },
	{ }
};
MODULE_DEVICE_TABLE(of, ts_of);

static struct platform_driver ts_pilote = {
	.driver = {
		.name = "max77705-topsys-b1lte",
		.of_match_table = ts_of,
		.dev_groups = ts_groups,
	},
	.probe = ts_sonde,
};
module_platform_driver(ts_pilote);

MODULE_DESCRIPTION("ztOS beyond1lte : interruptions système (topsys) de la MAX77705");
MODULE_LICENSE("GPL");
