/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * kstub-phy.h: just enough of the kernel API to compile
 * drivers/phy/samsung/phy-exynos5-usbdrd.c (7.3.7, pristine or with our
 * noyau-06/0002) on the host, against fakephy.c, which logs every hardware
 * access. Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12,
 * ztOS 0.6 (line 13; scripts/test-sim-phy-usb.sh).
 * The kernel configuration is ours: CONFIG_TYPEC off (IS_ENABLED gives 0).
 */
#ifndef KSTUB_PHY_H
#define KSTUB_PHY_H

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
typedef int32_t s32;
#define __iomem
#define __maybe_unused __attribute__((unused))

#define BIT(n)			(1UL << (n))
#define GENMASK(h, l)		(((~0UL) << (l)) & (~0UL >> (63 - (h))))
#define FIELD_PREP(m, v)	((u32)(((u64)(v) << __builtin_ctzl(m)) & (m)))
#define FIELD_PREP_CONST(m, v)	FIELD_PREP(m, v)
#define FIELD_GET(m, v)		(((v) & (m)) >> __builtin_ctzl(m))
#define ARRAY_SIZE(a)		(sizeof(a) / sizeof((a)[0]))
#define min(a, b)		((a) < (b) ? (a) : (b))
#define max(a, b)		((a) > (b) ? (a) : (b))
#define container_of(p, t, m)	((t *)((char *)(p) - offsetof(t, m)))
#define IS_ERR(p)		((unsigned long)(p) >= (unsigned long)-4095)
#define IS_ERR_OR_NULL(p)	(!(p) || IS_ERR(p))
#define PTR_ERR(p)		((long)(p))
#define ERR_PTR(e)		((void *)(long)(e))
#define IS_ENABLED(x)		0
#define USEC_PER_MSEC		1000L
#define GFP_KERNEL		0
#define fallthrough		__attribute__((fallthrough))
void fk_log(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
#define WARN_ON(c)		({ int __c = !!(c); if (__c) fk_log("WARN_ON"); __c; })

/* module plumbing */
#define THIS_MODULE		NULL
#define MODULE_DEVICE_TABLE(t, n)
#define MODULE_DESCRIPTION(s)
#define MODULE_AUTHOR(s)
#define MODULE_LICENSE(s)
#define module_platform_driver(d)
struct module;

/* hardware: fakephy.c */
u32 fk_readl(const volatile void *a);
void fk_writel(u32 v, volatile void *a);
#define readl(a)		fk_readl(a)
#define writel(v, a)		fk_writel((v), (a))
#define readl_poll_timeout(addr, val, cond, sl, to) ({			\
	int __r = -ETIMEDOUT;						\
	for (int __i = 0; __i < 8; __i++) {				\
		(val) = readl(addr);					\
		if (cond) { __r = 0; break; }				\
	}								\
	__r; })
static inline void udelay(unsigned long u) { (void)u; }
static inline void fsleep(unsigned long u) { (void)u; }
static inline void usleep_range(unsigned long a, unsigned long b) { (void)a; (void)b; }

/* devices: the DT of the scenario (fakephy.c) */
struct device_node { const char *const *compat; int ncompat; bool reg_names; bool port_gpio; };
struct fwnode_handle;
struct device { struct device_node *of_node; void *drvdata; };
struct platform_device { struct device dev; };
struct of_device_id { char name[32]; char type[32]; char compatible[128]; const void *data; };
struct platform_driver {
	int (*probe)(struct platform_device *);
	struct { const char *name; const struct of_device_id *of_match_table; bool suppress_bind_attrs; } driver;
};
#define dev_dbg(d, ...)		do { } while (0)
#define dev_vdbg(d, ...)	do { } while (0)
#define dev_info(d, ...)	fk_log("info: " __VA_ARGS__)
#define dev_info_once(d, ...)	fk_log("info: " __VA_ARGS__)
#define dev_warn(d, ...)	fk_log("warn: " __VA_ARGS__)
#define dev_warn_once(d, ...)	fk_log("warn: " __VA_ARGS__)
#define dev_err(d, ...)		fk_log("err: " __VA_ARGS__)
#define dev_err_probe(d, e, ...) ({ fk_log("err_probe: " __VA_ARGS__); (int)(e); })
static inline void dev_set_drvdata(struct device *d, void *p) { d->drvdata = p; }
static inline void *dev_get_drvdata(const struct device *d) { return d->drvdata; }
static inline struct fwnode_handle *dev_fwnode(struct device *d) { return NULL; }
static inline void *devm_kzalloc(struct device *d, size_t s, int f) { return calloc(1, s); }
static inline void *devm_kcalloc(struct device *d, size_t n, size_t s, int f) { return calloc(n ? n : 1, s); }
static inline int devm_add_action_or_reset(struct device *d, void (*a)(void *), void *p) { return 0; }
const void *fk_match(struct device *d, const struct of_device_id *t);
#define of_device_get_match_data(d)	fk_match((d), exynos5_usbdrd_phy_of_match)
bool of_property_present(const struct device_node *n, const char *p);
bool device_property_present(const struct device *d, const char *p);
int of_alias_get_id(struct device_node *n, const char *s);
void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i);
void __iomem *devm_platform_ioremap_resource_byname(struct platform_device *p, const char *n);

/* locks */
struct mutex { int unused; };
#define devm_mutex_init(d, m)	0
#define guard(t)		(void)
#define scoped_guard(t, m)	for (int __g = ((void)(m), 1); __g; __g = 0)

/* clocks, regulators, PMU, GPIO */
struct clk { const char *id; };
struct clk_bulk_data { const char *id; struct clk *clk; };
int devm_clk_bulk_get(struct device *d, int n, struct clk_bulk_data *c);
int clk_bulk_prepare_enable(int n, const struct clk_bulk_data *c);
void clk_bulk_disable_unprepare(int n, const struct clk_bulk_data *c);
unsigned long clk_get_rate(struct clk *c);
struct regulator;
struct regulator_bulk_data { const char *supply; struct regulator *consumer; };
void regulator_bulk_set_supply_names(struct regulator_bulk_data *r, const char *const *n, int k);
int devm_regulator_bulk_get(struct device *d, int n, struct regulator_bulk_data *r);
int regulator_bulk_enable(int n, struct regulator_bulk_data *r);
int regulator_bulk_disable(int n, struct regulator_bulk_data *r);
struct regmap { int unused; };
struct regmap *syscon_regmap_lookup_by_phandle(struct device_node *n, const char *p);
int regmap_update_bits(struct regmap *m, unsigned int r, unsigned int mask, unsigned int v);
struct gpio_desc { int value; };
enum gpiod_flags { GPIOD_ASIS = 0, GPIOD_FLAGS_BIT_NONEXCLUSIVE = 16 };
struct gpio_desc *devm_gpiod_get_optional(struct device *d, const char *id, int flags);
int gpiod_get_value_cansleep(struct gpio_desc *g);

/* PHY framework */
enum phy_mode { PHY_MODE_INVALID, PHY_MODE_USB_HOST, PHY_MODE_USB_HOST_LS, PHY_MODE_USB_HOST_FS,
		PHY_MODE_USB_HOST_HS, PHY_MODE_USB_HOST_SS, PHY_MODE_USB_DEVICE, PHY_MODE_USB_DEVICE_LS,
		PHY_MODE_USB_DEVICE_FS, PHY_MODE_USB_DEVICE_HS, PHY_MODE_USB_DEVICE_SS, PHY_MODE_USB_OTG,
		PHY_MODE_DP };
struct phy_configure_opts_dp {
	unsigned int link_rate, lanes;
	unsigned int voltage[4], pre[4];
	u8 ssc : 1, set_rate : 1, set_lanes : 1, set_voltages : 1;
};
union phy_configure_opts { struct phy_configure_opts_dp dp; };
struct phy;
struct phy_ops {
	int (*init)(struct phy *);
	int (*exit)(struct phy *);
	int (*power_on)(struct phy *);
	int (*power_off)(struct phy *);
	int (*set_mode)(struct phy *, enum phy_mode, int);
	int (*configure)(struct phy *, union phy_configure_opts *);
	int (*calibrate)(struct phy *);
	struct module *owner;
};
struct phy { const struct phy_ops *ops; void *drvdata; };
struct phy_provider { int unused; };
struct of_phandle_args { struct device_node *np; int args_count; u32 args[16]; };
struct phy *devm_phy_create(struct device *d, struct device_node *n, const struct phy_ops *o);
static inline void phy_set_drvdata(struct phy *p, void *d) { p->drvdata = d; }
static inline void *phy_get_drvdata(struct phy *p) { return p->drvdata; }
struct phy *devm_of_phy_get(struct device *d, struct device_node *n, const char *id);
int phy_init(struct phy *p);
int phy_exit(struct phy *p);
extern struct phy *(*fk_xlate)(struct device *, const struct of_phandle_args *);
#define devm_of_phy_provider_register(d, x) ({ fk_xlate = (x); (struct phy_provider *)&fk_xlate; })

/* Type-C (CONFIG_TYPEC off: only types) */
enum typec_orientation { TYPEC_ORIENTATION_NONE, TYPEC_ORIENTATION_NORMAL, TYPEC_ORIENTATION_REVERSE };
struct typec_switch_dev;
typedef int (*typec_switch_set_fn_t)(struct typec_switch_dev *, enum typec_orientation);
struct typec_switch_desc { struct fwnode_handle *fwnode; typec_switch_set_fn_t set; const char *name; void *drvdata; };
static inline struct typec_switch_dev *typec_switch_register(struct device *d, const struct typec_switch_desc *s) { return ERR_PTR(-ENODEV); }
static inline void typec_switch_unregister(struct typec_switch_dev *s) { }
static inline void *typec_switch_get_drvdata(struct typec_switch_dev *s) { return NULL; }

#endif
