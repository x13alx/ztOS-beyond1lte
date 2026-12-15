// SPDX-License-Identifier: GPL-2.0-only
/*
 * fakephy.c: the USB/DP PHY's register blocks, its PMU register, clocks,
 * supplies and the orientation GPIO, faked for scripts/test-sim-phy-usb.sh,
 * and the two device trees. Written for ztOS by x13alx, with Claude
 * (Anthropic), 2026-12-12, ztOS 0.6 (line 13).
 *
 * One log line per access, in order:
 *   MAP <region>   W <region>+<off> <val>   R <region>+<off>
 *   PMU <off> <mask> <val>   CLK on|off <ids>   REG on|off   GPIO <op>
 *   PHY create   WARN_ON   info:/warn:/err: ...
 * Registers read back what was written (0 at first).
 * DT "051": our DT of ztOS 0.5.1/0.5.2 (one region, no reg-names).
 * DT "06": with exynos9820-beyond1lte-dp.dtsi (phy, pcs, pma; samsung,phy-port).
 */
#include <stdarg.h>
#include "kstub-phy.h"

#define NREG	(0x10000 / 4)
static u32 rphy[NREG], rpcs[NREG], rpma[NREG];
static FILE *logf;
static struct device_node *dt;
static struct gpio_desc port = { 0 };
static struct regmap pmu;
struct phy *(*fk_xlate)(struct device *, const struct of_phandle_args *);

void fk_log(const char *fmt, ...)
{
	va_list ap;

	va_start(ap, fmt);
	vfprintf(logf, fmt, ap);
	va_end(ap);
	if (fmt[strlen(fmt) - 1] != '\n')
		fputc('\n', logf);
}

static const char *const compat[] = { "samsung,exynos9820-usbdrd-phy", "samsung,exynos990-usbdrd-phy" };
static struct device_node dt051 = { compat, 2, false, false };
static struct device_node dt06 = { compat, 2, true, true };

struct device_node *fk_setup(const char *which, FILE *f)
{
	logf = f;
	dt = !strcmp(which, "06") ? &dt06 : &dt051;
	return dt;
}

static u32 *region(const volatile void *a, const char **name, unsigned int *off)
{
	const volatile char *p = a;

	if (p >= (char *)rphy && p < (char *)(rphy + NREG)) {
		*name = "phy"; *off = p - (char *)rphy; return rphy;
	}
	if (p >= (char *)rpcs && p < (char *)(rpcs + NREG)) {
		*name = "pcs"; *off = p - (char *)rpcs; return rpcs;
	}
	if (p >= (char *)rpma && p < (char *)(rpma + NREG)) {
		*name = "pma"; *off = p - (char *)rpma; return rpma;
	}
	fk_log("HORS REGION %p", (void *)p);
	exit(3);
}

u32 fk_readl(const volatile void *a)
{
	const char *n; unsigned int o; u32 *r = region(a, &n, &o);

	fk_log("R %s+%04x", n, o);
	return r[o / 4];
}

void fk_writel(u32 v, volatile void *a)
{
	const char *n; unsigned int o; u32 *r = region(a, &n, &o);

	fk_log("W %s+%04x %08x", n, o, v);
	r[o / 4] = v;
}

const void *fk_match(struct device *d, const struct of_device_id *t)
{
	/* as of_match_device(): the first DT compatible the table knows wins */
	for (int i = 0; i < d->of_node->ncompat; i++)
		for (const struct of_device_id *e = t; e->compatible[0]; e++)
			if (!strcmp(e->compatible, d->of_node->compat[i]))
				return e->data;
	return NULL;
}

bool of_property_present(const struct device_node *n, const char *p)
{
	return !strcmp(p, "reg-names") ? n->reg_names : false;
}

bool device_property_present(const struct device *d, const char *p) { return false; }
int of_alias_get_id(struct device_node *n, const char *s) { return -ENODEV; }

void __iomem *devm_platform_ioremap_resource(struct platform_device *p, unsigned int i)
{
	fk_log("MAP %u", i);
	return i == 0 ? (void *)rphy : ERR_PTR(-EINVAL);
}

void __iomem *devm_platform_ioremap_resource_byname(struct platform_device *p, const char *n)
{
	fk_log("MAP %s", n);
	if (!dt->reg_names)
		return ERR_PTR(-EINVAL);
	return !strcmp(n, "phy") ? (void *)rphy : !strcmp(n, "pcs") ? (void *)rpcs :
	       !strcmp(n, "pma") ? (void *)rpma : ERR_PTR(-EINVAL);
}

int devm_clk_bulk_get(struct device *d, int n, struct clk_bulk_data *c)
{
	for (int i = 0; i < n; i++) {
		c[i].clk = calloc(1, sizeof(struct clk));
		c[i].clk->id = c[i].id;
	}
	return 0;
}

static void clks(const char *what, int n, const struct clk_bulk_data *c)
{
	char b[128] = "";

	for (int i = 0; i < n; i++) {
		strcat(b, " ");
		strcat(b, c[i].id);
	}
	fk_log("CLK %s%s", what, b);
}

int clk_bulk_prepare_enable(int n, const struct clk_bulk_data *c) { clks("on", n, c); return 0; }
void clk_bulk_disable_unprepare(int n, const struct clk_bulk_data *c) { clks("off", n, c); }
unsigned long clk_get_rate(struct clk *c) { return 26000000; }	/* oscclk */
void regulator_bulk_set_supply_names(struct regulator_bulk_data *r, const char *const *n, int k)
{
	for (int i = 0; i < k; i++)
		r[i].supply = n[i];
}
int devm_regulator_bulk_get(struct device *d, int n, struct regulator_bulk_data *r) { return 0; }
int regulator_bulk_enable(int n, struct regulator_bulk_data *r) { fk_log("REG on %d", n); return 0; }
int regulator_bulk_disable(int n, struct regulator_bulk_data *r) { fk_log("REG off %d", n); return 0; }
struct regmap *syscon_regmap_lookup_by_phandle(struct device_node *n, const char *p) { return &pmu; }
int regmap_update_bits(struct regmap *m, unsigned int r, unsigned int mask, unsigned int v)
{
	fk_log("PMU %04x %x %x", r, mask, v);
	return 0;
}
struct gpio_desc *devm_gpiod_get_optional(struct device *d, const char *id, int flags)
{
	fk_log("GPIO get %s flags %d%s", id, flags, dt->port_gpio ? "" : " (absent)");
	return dt->port_gpio ? &port : NULL;
}
int gpiod_get_value_cansleep(struct gpio_desc *g) { fk_log("GPIO read"); return g->value; }
struct phy *devm_phy_create(struct device *d, struct device_node *n, const struct phy_ops *o)
{
	struct phy *p = calloc(1, sizeof(*p));

	fk_log("PHY create");
	p->ops = o;
	return p;
}
struct phy *devm_of_phy_get(struct device *d, struct device_node *n, const char *id) { return ERR_PTR(-ENODEV); }
/* the non-Samsung high-speed PHY of other SoCs: never on the S10 */
int phy_init(struct phy *p) { fk_log("PHY init (hs_phy)"); return 0; }
int phy_exit(struct phy *p) { fk_log("PHY exit (hs_phy)"); return 0; }
