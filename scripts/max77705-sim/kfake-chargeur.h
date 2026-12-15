/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake-chargeur.h : ce qui manque à kfake.h pour faire tourner NOTRE pilote
 * du chargeur (kernel/beyond1lte/chargeur/max77705-chargeur-b1lte.c) sur le
 * PC. Écrit pour ztOS beyond1lte, 0.6 ligne 2, 2026-12-12. Inclus après
 * kfake.h, seulement par scripts/test-chargeur-b1lte.sh.
 *
 * Les valeurs des constantes de power_supply ne sont pas celles du noyau
 * (seuls leurs noms comptent ici, comme dans kfake.h).
 */
#pragma once

struct mutex { int verrou; };
#define mutex_init(m) ((m)->verrou = 0)
#define mutex_lock(m) ((m)->verrou++)
#define mutex_unlock(m) ((m)->verrou--)
/* donne au banc l’adresse du paramètre (static dans le pilote) */
#define module_param(n, t, p) char **zc_sim_param_##n = &n;
#define MODULE_PARM_DESC(n, d)

#define POWER_SUPPLY_HEALTH_WATCHDOG_TIMER_EXPIRE	1002
#define POWER_SUPPLY_HEALTH_HOT				1003	/* power_supply.h de 7.3.7 l.72 */
#define POWER_SUPPLY_CHARGE_BEHAVIOUR_AUTO		0	/* power_supply.h l.224 */
#define POWER_SUPPLY_CHARGE_BEHAVIOUR_INHIBIT_CHARGE	1	/* l.225 */

/*
 * Travail différé : kfake le lance tout de suite, ce qui, pour un travail
 * qui se replanifie, ne s'arrêterait jamais. Ici, il est mis en attente, et
 * le banc fait tourner les tours un par un (zc_sim_tour).
 */
bool zc_sim_schedule(struct delayed_work *w, unsigned long delay);
bool zc_sim_cancel(struct delayed_work *w);
#define schedule_delayed_work(w, d) zc_sim_schedule((w), (d))
#define cancel_delayed_work_sync(w) zc_sim_cancel(w)


/* ---- 0.6, lot L5 (2026-12-14) : interruption, règles, attribut ---- */
#include <sys/types.h>
#undef module_param
/* le paramètre garde son type (charp ou bool) : le banc les change tous */
#define module_param(n, t, p) __typeof__(n) *zc_sim_param_##n = &n;
#ifndef min
#define min(a, b) ((a) < (b) ? (a) : (b))
#define max(a, b) ((a) > (b) ? (a) : (b))
#endif
#define DEFINE_MUTEX(n) struct mutex n = { 0 }
#define system_percpu_wq NULL
#define mod_delayed_work(q, w, d) ((void)(q), zc_sim_schedule((w), (d)))

/* zones thermiques (de zsondes-b1lte) et jauge : fournies par le banc */
struct thermal_zone_device;
struct thermal_zone_device *thermal_zone_get_zone_by_name(const char *name);
int thermal_zone_get_temp(struct thermal_zone_device *tz, int *temp);
struct power_supply *power_supply_get_by_name(const char *name);
int power_supply_get_property(struct power_supply *p, enum power_supply_property pp,
			      union power_supply_propval *v);
void power_supply_put(struct power_supply *p);

/* attribut « regles » : le banc garde le groupe et lit l'attribut */
struct attribute { const char *name; };
struct device_attribute {
	struct attribute attr;
	ssize_t (*show)(struct device *d, struct device_attribute *a, char *buf);
};
#define DEVICE_ATTR_RO(n) \
	struct device_attribute dev_attr_##n = { .attr = { .name = #n }, .show = n##_show }
struct attribute_group { struct attribute **attrs; };
int devm_device_add_group(struct device *d, const struct attribute_group *g);
#define sysfs_emit(buf, ...) snprintf((buf), 4096, __VA_ARGS__)

/* ---- vague 2, lot 2 (revue du shell 11, R13-5) : le temps ; mêmes textes
 * que kfake-prise.h, qui suit dans le banc de la prise ---- */
extern unsigned long jiffies;
#define time_after(a, b) ((long)((b) - (a)) < 0)
#define time_before(a, b) time_after(b, a)
