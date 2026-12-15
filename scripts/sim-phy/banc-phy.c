// SPDX-License-Identifier: GPL-2.0-only
/*
 * banc-phy.c: phy-exynos5-usbdrd.c (FICHIER: the pristine 7.3.7 one, or with
 * our noyau-06/0002) compiled as is on the host against kstub-phy.h and
 * fakephy.c, and driven as dwc3 drives its USB 2 PHY (index 0): probe, then
 * init, power_on, power_off, exit, twice (a cable plugged twice).
 * Written for ztOS by x13alx, with Claude (Anthropic), 2026-12-12, ztOS 0.6.
 *
 *   banc-phy 051|06 usb|dp <log>
 * "dp" (the patched file only): the same probe, then the DP instance as
 * zdp-b1lte drives it in D3: init, rate HBR2 on 2 lanes, levels 0/0 then
 * 1/1, power_on, fallback to HBR, power_off, exit.
 */
#include FICHIER

struct device_node *fk_setup(const char *which, FILE *f);

static struct phy *xlate(struct platform_device *pd, unsigned int i)
{
	struct of_phandle_args a = { .args_count = 1, .args = { i } };
	struct phy *p = fk_xlate(&pd->dev, &a);

	fk_log("XLATE %u %s", i, IS_ERR_OR_NULL(p) ? "refuse" : "ok");
	return IS_ERR_OR_NULL(p) ? NULL : p;
}

static void op(const char *nom, int (*f)(struct phy *), struct phy *p)
{
	fk_log("== %s", nom);
	if (f)
		fk_log("ret %d", f(p));
}

int main(int argc, char **argv)
{
	static struct platform_device pd;
	struct phy *p;
	FILE *f;

	if (argc != 4 || !(f = fopen(argv[3], "w")))
		return 2;
	pd.dev.of_node = fk_setup(argv[1], f);
	fk_log("== sonde");
	fk_log("PROBE %d", exynos5_usbdrd_phy_probe(&pd));
	if (!fk_xlate)
		return 1;
	xlate(&pd, 1);
	if (!strcmp(argv[2], "usb")) {
		xlate(&pd, 2);
		p = xlate(&pd, 0);
		for (int i = 0; i < 2; i++) {
			op("usb init", p->ops->init, p);
			op("usb power_on", p->ops->power_on, p);
			op("usb power_off", p->ops->power_off, p);
			op("usb exit", p->ops->exit, p);
		}
		return 0;
	}
	if (!strcmp(argv[2], "dp")) {
		union phy_configure_opts o = { 0 };

		p = xlate(&pd, 2);
		if (!p || !p->ops->configure)
			return 1;
		op("dp init", p->ops->init, p);
		fk_log("== dp configure HBR2 x2, 0/0");
		o.dp = (struct phy_configure_opts_dp){ .link_rate = 5400, .lanes = 2,
			.set_rate = 1, .set_lanes = 1, .set_voltages = 1 };
		fk_log("ret %d", p->ops->configure(p, &o));
		op("dp power_on", p->ops->power_on, p);
		fk_log("== dp configure 1/1");
		o.dp = (struct phy_configure_opts_dp){ .voltage = { 1, 1 }, .pre = { 1, 1 }, .set_voltages = 1 };
		fk_log("ret %d", p->ops->configure(p, &o));
		fk_log("== dp configure HBR");
		o.dp = (struct phy_configure_opts_dp){ .link_rate = 2700, .set_rate = 1 };
		fk_log("ret %d", p->ops->configure(p, &o));
		op("dp power_off", p->ops->power_off, p);
		op("dp exit", p->ops->exit, p);
		return 0;
	}
	return 2;
}
