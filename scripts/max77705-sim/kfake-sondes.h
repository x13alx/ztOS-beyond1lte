/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake-sondes.h : faux en-têtes noyau, juste ce qu'il faut pour compiler le
 * VRAI kernel/beyond1lte/chargeur/zsondes-b1lte.c avec le gcc du PC (banc du
 * lot L3 de la 0.6, scripts/test-sondes-b1lte.sh). Écrit pour ztOS
 * beyond1lte, 2026-12-14 (docs/versions/06-sondes.md). Notre code.
 *
 * Tout ce qui touche le matériel passe par sim-sondes.c : readl et writel
 * sur un faux ADC, le temps (usleep_range, readl_poll_timeout) sur une
 * fausse horloge, les zones thermiques sur un faux cœur thermique.
 */
#ifndef KFAKE_SONDES_H
#define KFAKE_SONDES_H

#include <errno.h>
#include <limits.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef int16_t s16;
typedef uint32_t u32;

#define __iomem
#define BIT(n)			(1UL << (n))
#define GFP_KERNEL		0
#define IORESOURCE_MEM		0x200
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define MODULE_PARM_DESC(n, d)	const char *sim_parm_desc_##n = d
/* le paramètre « mode » du module, réglé par le banc avant la sonde */
#define module_param(n, t, p)	char **sim_param_##n = &n
#define max(a, b)		((a) > (b) ? (a) : (b))
#define min(a, b)		((a) < (b) ? (a) : (b))

struct device { void *driver_data; const char *name; };
struct resource { unsigned long start, end; };
struct platform_device { struct device dev; struct resource res; bool sans_reg; };
#define resource_size(r)		((r)->end - (r)->start + 1)
#define platform_set_drvdata(p, d)	((p)->dev.driver_data = (d))
#define dev_get_drvdata(d)		((d)->driver_data)
struct resource *platform_get_resource(struct platform_device *p, unsigned int type, unsigned int n);

void sim_msg(const char *niveau, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
#define dev_info(d, ...)		sim_msg("info", __VA_ARGS__)
#define dev_warn(d, ...)		sim_msg("warn", __VA_ARGS__)
#define dev_warn_ratelimited(d, ...)	sim_msg("warn", __VA_ARGS__)
#define dev_err(d, ...)			sim_msg("err", __VA_ARGS__)
#define dev_err_probe(d, e, ...)	(sim_msg("err", __VA_ARGS__), (int)(e))

#define IS_ERR(p)	((unsigned long)(p) >= (unsigned long)-4095)
#define PTR_ERR(p)	((long)(p))
#define ERR_PTR(e)	((void *)(long)(e))

void *devm_kzalloc(struct device *d, size_t n, int f);
void __iomem *devm_ioremap(struct device *d, unsigned long start, unsigned long taille);

struct mutex { int tenu; };
int devm_mutex_init(struct device *d, struct mutex *m);
void mutex_lock(struct mutex *m);
void mutex_unlock(struct mutex *m);

struct clk;
struct clk *devm_clk_get_optional_enabled(struct device *d, const char *id);

/* le faux ADC et la fausse horloge (sim-sondes.c) */
u32 readl(const void __iomem *a);
void writel(u32 v, void __iomem *a);
void usleep_range(unsigned long bas, unsigned long haut);
bool sim_delai_passe(unsigned long *depuis, unsigned long pas_us, unsigned long delai_us);
/* include/linux/iopoll.h de 7.3.7 : lire, tester, dormir ; une dernière lecture au délai */
#define readl_poll_timeout(addr, val, cond, pas_us, delai_us) ({	\
	unsigned long _t = 0; int _r = 0;				\
	for (;;) {							\
		(val) = readl(addr);					\
		if (cond)						\
			break;						\
		if (sim_delai_passe(&_t, pas_us, delai_us)) {		\
			(val) = readl(addr);				\
			_r = (cond) ? 0 : -ETIMEDOUT;			\
			break;						\
		}							\
	}								\
	_r; })

/* cœur thermique */
struct thermal_zone_device;
struct thermal_zone_device_ops { int (*get_temp)(struct thermal_zone_device *, int *); };
void *thermal_zone_device_priv(struct thermal_zone_device *tz);
struct thermal_zone_device *devm_thermal_of_zone_register(struct device *d, int id, void *data,
							   const struct thermal_zone_device_ops *ops);

/* sysfs */
struct attribute { const char *name; };
struct device_attribute {
	struct attribute attr;
	ssize_t (*show)(struct device *, struct device_attribute *, char *);
};
struct attribute_group { struct attribute **attrs; };
#define DEVICE_ATTR_RO(n) \
	struct device_attribute dev_attr_##n = { .attr = { .name = #n }, .show = n##_show }
int devm_device_add_group(struct device *d, const struct attribute_group *g);
int sysfs_emit(char *buf, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
int sysfs_emit_at(char *buf, int at, const char *fmt, ...) __attribute__((format(printf, 3, 4)));

struct of_device_id { char compatible[128]; };
struct device_driver { const char *name; const struct of_device_id *of_match_table; };
struct platform_driver {
	struct device_driver driver;
	int (*probe)(struct platform_device *);
};
extern struct platform_driver *sim_pilote;
#define module_platform_driver(d) \
	static void __attribute__((constructor)) sim_enregistre(void) { sim_pilote = &(d); }

#endif
