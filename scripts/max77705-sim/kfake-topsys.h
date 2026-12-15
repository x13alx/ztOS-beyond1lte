/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake-topsys.h : faux en-têtes noyau, juste ce qu'il faut pour compiler
 * le VRAI kernel/beyond1lte/topsys/max77705-topsys-b1lte.c avec le gcc du PC
 * (banc de la 0.6, parties A et B, scripts/test-topsys-b1lte.sh). Écrit pour
 * ztOS beyond1lte, 2026-12-12 (docs/versions/06-max77705-irq.md). Notre code.
 *
 * Tout ce qui touche la puce passe par sim-topsys.c : regmap_read et
 * regmap_write sur la fausse MAX77705, la demande de l'interruption TOP par
 * le modèle de regmap-irq du cœur, le chargeur par un faux power_supply.
 */
#ifndef KFAKE_TOPSYS_H
#define KFAKE_TOPSYS_H

#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

typedef uint8_t u8;
typedef uint32_t u32;
typedef unsigned short umode_t;

#define BIT(n)			(1UL << (n))
#define GFP_KERNEL		0
#define container_of(p, t, m)	((t *)((char *)(p) - offsetof(t, m)))
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define MODULE_PARM_DESC(n, d)	const char *sim_parm_desc_##n = d
/* le paramètre « mode » du module, réglé par le banc avant la sonde */
#define module_param(n, t, p)	char **sim_param_##n = &n

struct kobject { int dummy; };
struct device_node { const char *compatible; };
struct device {
	struct kobject kobj;
	struct device *parent;
	struct device_node *of_node;
	void *driver_data;
	const char *name;
};
struct platform_device { struct device dev; };
#define platform_set_drvdata(p, d)	((p)->dev.driver_data = (d))
#define dev_get_drvdata(d)		((d)->driver_data)

void sim_msg(const char *niveau, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
#define dev_info(d, ...)	sim_msg("info", __VA_ARGS__)
#define dev_warn(d, ...)	sim_msg("warn", __VA_ARGS__)
#define dev_err(d, ...)		sim_msg("err", __VA_ARGS__)
#define dev_dbg(d, ...)		sim_msg("dbg", __VA_ARGS__)
#define dev_err_probe(d, e, ...)	(sim_msg("err", __VA_ARGS__), (int)(e))

bool of_device_is_compatible(const struct device_node *np, const char *c);
struct of_device_id { char compatible[128]; };

void *devm_kzalloc(struct device *d, size_t n, int gfp);
int devm_add_action_or_reset(struct device *d, void (*fn)(void *), void *data);

struct mutex { int verrou; };
int devm_mutex_init(struct device *d, struct mutex *m);
void mutex_lock(struct mutex *m);
void mutex_unlock(struct mutex *m);

struct regmap;
struct regmap *dev_get_regmap(struct device *d, const char *name);
int regmap_read(struct regmap *m, unsigned int reg, unsigned int *val);
int regmap_write(struct regmap *m, unsigned int reg, unsigned int val);

typedef enum { IRQ_NONE, IRQ_HANDLED } irqreturn_t;
typedef irqreturn_t (*irq_handler_t)(int, void *);
#define IRQF_ONESHOT	0x2000
int platform_get_irq(struct platform_device *p, unsigned int n);
int devm_request_threaded_irq(struct device *d, int irq, irq_handler_t h, irq_handler_t t,
			      unsigned long flags, const char *name, void *data);
int enable_irq_wake(int irq);
int disable_irq_wake(int irq);
int devm_device_init_wakeup(struct device *d);
void pm_wakeup_event(struct device *d, unsigned int ms);

struct work_struct;
typedef void (*work_func_t)(struct work_struct *);
struct work_struct { work_func_t fn; int en_attente; bool annule; };
int devm_work_autocancel(struct device *d, struct work_struct *w, work_func_t fn);
bool schedule_work(struct work_struct *w);

struct notifier_block { int (*notifier_call)(struct notifier_block *, unsigned long, void *); };
#define NOTIFY_OK	1
#define PSY_EVENT_PROP_CHANGED	0
struct power_supply_desc { const char *name; };
struct power_supply { const struct power_supply_desc *desc; };
enum power_supply_property { POWER_SUPPLY_PROP_ONLINE };
union power_supply_propval { int intval; };
struct power_supply *power_supply_get_by_name(const char *name);
void power_supply_put(struct power_supply *p);
int power_supply_get_property(struct power_supply *p, enum power_supply_property pp,
			      union power_supply_propval *v);
int power_supply_reg_notifier(struct notifier_block *nb);
void power_supply_unreg_notifier(struct notifier_block *nb);

#define KOBJ_CHANGE	2
int kobject_uevent_env(struct kobject *k, int action, char *envp[]);
void sysfs_notify(struct kobject *k, const char *dir, const char *attr);
int sysfs_emit(char *buf, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

struct attribute { const char *name; umode_t mode; };
struct device_attribute {
	struct attribute attr;
	ssize_t (*show)(struct device *, struct device_attribute *, char *);
};
#define DEVICE_ATTR_RO(n) \
	struct device_attribute dev_attr_##n = { .attr = { .name = #n, .mode = 0444 }, .show = n##_show }
struct attribute_group { struct attribute **attrs; };
#define ATTRIBUTE_GROUPS(n) \
	static const struct attribute_group n##_group = { .attrs = n##_attrs }; \
	static const struct attribute_group *n##_groups[] = { &n##_group, NULL }

struct platform_driver {
	struct {
		const char *name;
		const struct of_device_id *of_match_table;
		const struct attribute_group **dev_groups;
	} driver;
	int (*probe)(struct platform_device *p);
};
extern struct platform_driver *sim_pilote;
#define module_platform_driver(d)	struct platform_driver *sim_pilote = &(d)

#endif

/* 0.6, lot L5 (2026-12-14) : le chargeur du noyau, pris par symbol_get ; ici
 * un faux, posé par le banc (NULL : module du chargeur absent) */
extern void (*sim_chargeur_sysovlo)(void);
#define symbol_get(x) (sim_chargeur_sysovlo)
#define symbol_put(x) do { } while (0)
