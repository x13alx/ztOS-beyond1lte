/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * kstub-pmic.h : complément de kstub.h pour faire tourner, sans les modifier,
 * notre drivers/mfd/sec-acpm.c (après scripts/patch-sec-s2mps19.py) et
 * drivers/firmware/samsung/exynos-acpm-pmic.c de Linux 7.3.7 (simulation de
 * W2 et W4, docs/versions/06-socle.md section 17). Seuls les types et
 * déclarations nécessaires ; les fonctions jamais appelées par la simulation
 * sont définies vides dans sim-w2w4.c.
 * Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
 */
#ifndef ZT_KSTUB_PMIC_H
#define ZT_KSTUB_PMIC_H
#include "kstub.h"
#include <stdbool.h>

typedef int64_t s64;
typedef s64 ktime_t;
#define __counted_by_ptr(x)
#define ARRAY_SIZE(a) (sizeof(a) / sizeof((a)[0]))
#define BITS_TO_BYTES(n) (((n) + 7) / 8)
#define __bf_shf(x) (__builtin_ffsll(x) - 1)
#define FIELD_PREP(m, v) (((u32)(v) << __bf_shf(m)) & (m))
#define FIELD_GET(m, v) (((v) & (m)) >> __bf_shf(m))
ktime_t ktime_get(void);
static inline s64 ktime_to_ms(ktime_t t) { return t; }

/* regmap : types seulement */
struct regmap;
struct regmap_range { unsigned int range_min, range_max; };
#define regmap_reg_range(lo, hi) { .range_min = (lo), .range_max = (hi) }
struct regmap_access_table {
	const struct regmap_range *yes_ranges;
	unsigned int n_yes_ranges;
	const struct regmap_range *no_ranges;
	unsigned int n_no_ranges;
};
enum regcache_type { REGCACHE_NONE, REGCACHE_RBTREE, REGCACHE_FLAT, REGCACHE_MAPLE };
struct regmap_config {
	const char *name;
	int reg_bits, val_bits;
	unsigned int max_register;
	const struct regmap_access_table *wr_table, *rd_table, *volatile_table, *precious_table;
	unsigned int num_reg_defaults_raw;
	enum regcache_type cache_type;
};
struct regmap_bus {
	int (*write)(void *context, const void *data, size_t count);
	int (*read)(void *context, const void *reg_buf, size_t reg_size, void *val_buf, size_t val_size);
	int (*reg_update_bits)(void *context, unsigned int reg, unsigned int mask, unsigned int val);
	size_t max_raw_read, max_raw_write;
};
struct regmap *devm_regmap_init(struct device *dev, const struct regmap_bus *bus, void *ctx,
				const struct regmap_config *cfg);
int regmap_attach_dev(struct device *dev, struct regmap *map, const struct regmap_config *cfg);
void *dev_err_cast_probe(struct device *dev, const void *p, const char *fmt, ...);
void *dev_err_ptr_probe(struct device *dev, int err, const char *fmt, ...);

/* plate-forme et pm */
struct dev_pm_ops { int dummy; };
#define pm_sleep_ptr(p) (p)
#define PROBE_PREFER_ASYNCHRONOUS 1
int platform_get_irq(struct platform_device *p, unsigned int n);
bool device_property_read_bool(struct device *dev, const char *name);
int devm_device_init_wakeup(struct device *dev);
struct acpm_handle *devm_acpm_get_by_node(struct device *dev, struct device_node *np);

/* sec-core.h, sans i2c */
struct i2c_client;
#endif
