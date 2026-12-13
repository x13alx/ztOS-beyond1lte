/* SPDX-License-Identifier: GPL-2.0 */
/*
 * kfake-pwm.h : faux en-têtes noyau, juste ce qu'il faut pour compiler le
 * VRAI drivers/pwm/pwm-samsung.c de Linux 7.3.7 avec le gcc du PC (banc de la
 * marche 3, scripts/test-vibreur-b1lte.sh). Écrit pour ztOS beyond1lte,
 * 2026-12-12 (docs/versions/052-max77705.md, section 14). Notre code.
 *
 * Les registres du PWM sont un tableau (banc-pwm.c) : readl et writel y
 * lisent et écrivent, chaque écriture est journalisée. Rien d'autre n'est
 * modélisé : ni interruption, ni compteur qui tourne.
 */
#ifndef KFAKE_PWM_H
#define KFAKE_PWM_H

#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef uint64_t u64;

#define __iomem
#define BIT(n)			(1UL << (n))
#define NSEC_PER_SEC		1000000000L
#define IS_ENABLED(x)		(x)
#define EXPORT_SYMBOL_GPL(x)
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define MODULE_AUTHOR(x)
#define MODULE_ALIAS(x)
#define pm_ptr(x)		(x)
#define of_match_ptr(x)		(x)

static inline int fls(unsigned int x) { return x ? 32 - __builtin_clz(x) : 0; }

static inline void *ERR_PTR(long e) { return (void *)e; }
static inline long PTR_ERR(const void *p) { return (long)p; }
static inline bool IS_ERR(const void *p) { return (unsigned long)p >= (unsigned long)-4095; }

/* un seul fil, pas d'interruption : le verrou ne fait rien */
typedef int raw_spinlock_t;
#define DEFINE_RAW_SPINLOCK(x)			raw_spinlock_t x = 0
#define raw_spin_lock_irqsave(l, f)		((void)(l), (f) = 0)
#define raw_spin_unlock_irqrestore(l, f)	((void)(l), (void)(f))

u32 readl(const volatile void __iomem *a);
void writel(u32 v, volatile void __iomem *a);

/* l'arbre : le nœud pwm@10510000, compatible et samsung,pwm-outputs */
struct device_node { const char *compatible; u32 outputs[8]; int noutputs; };
struct of_device_id { char compatible[128]; const void *data; };
const struct of_device_id *of_match_node(const struct of_device_id *m, const struct device_node *np);
#define of_property_for_each_u32(np, propname, u) \
	for (int _i = 0; _i < (np)->noutputs && ((u) = (np)->outputs[_i], 1); _i++)

struct device { struct device_node *of_node; void *platform_data; void *driver_data; };
struct platform_device { struct device dev; };
#define platform_set_drvdata(p, d)	((p)->dev.driver_data = (d))
#define dev_get_drvdata(d)		((d)->driver_data)
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i);

struct clk { const char *name; unsigned long rate; };
struct clk *devm_clk_get_enabled(struct device *d, const char *id);
struct clk *devm_clk_get(struct device *d, const char *id);
unsigned long clk_get_rate(struct clk *c);

void sim_msg(const char *niveau, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
#define dev_err(d, ...)		sim_msg("err", __VA_ARGS__)
#define dev_warn(d, ...)	sim_msg("warn", __VA_ARGS__)
#define dev_dbg(d, ...)		sim_msg("dbg", __VA_ARGS__)
#define dev_err_probe(d, e, ...)	(sim_msg("err", __VA_ARGS__), (int)(e))

/* le PWM (include/linux/pwm.h de 7.3.7, réduit) */
enum pwm_polarity { PWM_POLARITY_NORMAL, PWM_POLARITY_INVERSED };
struct pwm_args { u64 period; enum pwm_polarity polarity; };
struct pwm_state { u64 period, duty_cycle; enum pwm_polarity polarity; bool enabled; bool usage_power; };
struct pwm_chip;
#define PWMF_REQUESTED 0
struct pwm_device { unsigned long flags; unsigned int hwpwm; struct pwm_chip *chip; struct pwm_args args; struct pwm_state state; };
struct pwm_ops {
	int (*request)(struct pwm_chip *chip, struct pwm_device *pwm);
	int (*apply)(struct pwm_chip *chip, struct pwm_device *pwm, const struct pwm_state *state);
};
struct pwm_chip { struct device *parent; const struct pwm_ops *ops; unsigned int npwm; struct pwm_device *pwms; void *drvdata; };
struct pwm_chip *devm_pwmchip_alloc(struct device *parent, unsigned int npwm, size_t sizeof_priv);
static inline void *pwmchip_get_drvdata(struct pwm_chip *c) { return c->drvdata; }
static inline struct device *pwmchip_parent(const struct pwm_chip *c) { return c->parent; }
int devm_pwmchip_add(struct device *d, struct pwm_chip *c);
static inline int test_bit(int n, const unsigned long *a) { return (int)((*a >> n) & 1); }

/* le pilote de plate-forme */
struct dev_pm_ops { int (*resume)(struct device *d); };
#define DEFINE_SIMPLE_DEV_PM_OPS(name, s, r)	const struct dev_pm_ops name = { .resume = (r) }
struct platform_driver {
	struct { const char *name; const struct dev_pm_ops *pm; const struct of_device_id *of_match_table; } driver;
	int (*probe)(struct platform_device *p);
};
extern struct platform_driver *sim_pwm_driver;
#define module_platform_driver(d)	struct platform_driver *sim_pwm_driver = &(d)

#endif
