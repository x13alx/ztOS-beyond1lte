// SPDX-License-Identifier: GPL-2.0-only
/*
 * Galaxy S10 (beyond1lte), ztOS 0.6: the frequency of the GPU (G3D) by the
 * kernel, through the APM firmware (ACPM). Step S6 bis of the socle
 * (docs/versions/06-socle.md section 23). It takes the G3D away from
 * zgpu-b1lte + zgov-b1lte + zacpm-b1lte (a file in /run, a loop, one process
 * per request) and gives panfrost its devfreq and the thermal core a GPU
 * cooling device.
 *
 * Our code. Models read in full before writing:
 *   - Samsung a412cfaf8 (the stock ROM, Mali r32p1): drivers/gpu/arm/exynos/
 *     frontend/gpex_clock.c (gpex_clock_set, set_clock_using_calapi: only
 *     table levels, only with the GPU powered), backend/gpexbe_clock.c
 *     (cal_dfs_set_rate), drivers/soc/samsung/cal-if/cal-if.c l.57-77 (an
 *     ACPM vclk: exynos_acpm_set_rate), cal-if/acpm_dvfs.c (the message:
 *     {domain, kHz, FREQ_REQ 0, 0}), acpm_dvfs_exynos9820.h (dvfs_g3d = 10);
 *   - B0, pulpoff/linux-beyond0lte e4852ec3, in service on the S10e (same
 *     SoC): panfrost on "clocks = <&acpm_ipc ..._G3D>", a static OPP table,
 *     "#cooling-cells"; drivers/clk/samsung/clk-acpm.c (rate kept in memory,
 *     no FREQ_GET);
 *   - Linux 7.3.7 drivers/gpu/drm/panfrost/panfrost_devfreq.c (whole):
 *     devfreq exists only with an "operating-points-v2" table; the first
 *     dev_pm_opp_set_opp() is at the current rate (no write); simple_ondemand;
 *     devfreq_cooling_em_register().
 *
 * What it does, differently from B0 on purpose:
 *   - the levels are those of the firmware's table on THIS chip (fvmap,
 *     domain 10, zt-dvfs-table.h); the OPP table of the device tree is
 *     checked against it, level by level, and refused if one differs;
 *   - the rate at start is READ on PLL_G3D (0x1a240140; read on this phone:
 *     0x80600412 = 156 MHz), never requested; no assigned-clock-rates;
 *   - THE GPU NODE IS NOT CHANGED IN THE BUILT TREE. Without the witness the
 *     GPU runs exactly as today (fixed clock "g3d", no devfreq). With the
 *     witness, this module (loaded by zsocle-b1lte, before zgpu-b1lte loads
 *     panfrost) points the GPU node at its clock and at the OPP table, by an
 *     OF changeset, reverted when the module goes away. If panfrost is
 *     already bound, nothing is changed and the probe fails;
 *   - parameter ecrire, 0 by default: nothing is sent, the rate is kept in
 *     memory (a dry run: panfrost's devfreq and the cooling device work,
 *     the G3D stays at S-Boot's 156 MHz);
 *   - with ecrire=1: one ACPM message per change, domain 10, word 3 = 0
 *     (scripts/patch-acpm-exynos9820.py), PLL_G3D read back (relire).
 * Never a voltage, never SET_INIT_FREQ, MARGIN_REQ or FREQ_GET. Bounds from
 * the device tree: floor 156 MHz (S-Boot), max 572 MHz (decision 2 on the
 * GPU; 702 MHz waits for step G10b).
 *
 * Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
 * 2026-12-14.
 */

#include <linux/clk-provider.h>
#include <linux/delay.h>
#include <linux/firmware/samsung/exynos-acpm-protocol.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/of_address.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/units.h>

#include "zt-dvfs-table.h"

/*
 * 0644: the session of the socle (docs/versions/06-seance-socle.md) loads
 * with 0, pins the frequency to the level already running, then sets 1
 * by sysfs (root only), without reloading. Default and boot value: 0.
 */
static bool ecrire;
static int zt_g3d_ecrire_set(const char *val, const struct kernel_param *kp);
static const struct kernel_param_ops zt_g3d_ecrire_ops = {
	.set = zt_g3d_ecrire_set,
	.get = param_get_bool,
};
module_param_cb(ecrire, &zt_g3d_ecrire_ops, &ecrire, 0644);
MODULE_PARM_DESC(ecrire, "1: send the G3D frequency requests to the APM (default 0: dry run)");

static bool relire = true;
module_param(relire, bool, 0644);
MODULE_PARM_DESC(relire, "read PLL_G3D back after each request (default 1)");

struct zt_g3d {
	struct device *dev;
	struct clk_hw hw;
	struct acpm_handle *handle;
	struct mutex lock;
	u32 chan, domain, floor, max;
	void __iomem *pll;
	struct zt_dvfs_levels lv;
	unsigned int cur;		/* kHz */
	struct device_node *gpu;
	struct of_changeset cs;
	bool applied;
};

#define to_zt_g3d(_hw) container_of(_hw, struct zt_g3d, hw)

/* the instance (one GPU), for the resync at ecrire 0 -> 1 */
static struct zt_g3d *zt_g3d_un;
static DEFINE_MUTEX(zt_g3d_un_verrou);

static unsigned int zt_g3d_rd(void *ctx, unsigned int off)
{
	return readl(ctx + off);
}

static unsigned long zt_g3d_recalc_rate(struct clk_hw *hw, unsigned long parent)
{
	return (unsigned long)to_zt_g3d(hw)->cur * HZ_PER_KHZ;
}

/* the highest level not above the request; the lowest level below it */
static int zt_g3d_determine_rate(struct clk_hw *hw, struct clk_rate_request *req)
{
	struct zt_g3d *g = to_zt_g3d(hw);
	unsigned long khz = req->rate / HZ_PER_KHZ;
	unsigned int k, best = g->lv.khz[0];

	for (k = 0; k < g->lv.n; k++)
		if (g->lv.khz[k] <= khz)
			best = g->lv.khz[k];
	req->rate = (unsigned long)best * HZ_PER_KHZ;
	return 0;
}

static int zt_g3d_set_rate(struct clk_hw *hw, unsigned long rate, unsigned long parent)
{
	struct zt_g3d *g = to_zt_g3d(hw);
	unsigned int khz = rate / HZ_PER_KHZ, got, d;
	int ret = 0;

	if (rate % HZ_PER_KHZ || khz < g->floor || khz > g->max || zt_dvfs_index(&g->lv, khz) < 0)
		return -EINVAL;
	mutex_lock(&g->lock);
	if (!READ_ONCE(ecrire)) {
		dev_dbg(g->dev, "dry run, would ask %u kHz (domain %u)\n", khz, g->domain);
		g->cur = khz;
		goto out;
	}
	ret = g->handle->ops->dvfs.set_rate(g->handle, g->chan, g->domain, rate);
	if (ret) {
		dev_err_ratelimited(g->dev, "request of %u kHz failed: %d\n", khz, ret);
		goto out;
	}
	if (relire) {
		usleep_range(1000, 1200);
		got = zt_dvfs_pll_khz(readl(g->pll));
		d = got > khz ? got - khz : khz - got;
		if (d * 100 > khz) {
			dev_err_ratelimited(g->dev, "asked %u kHz, PLL_G3D says %u kHz\n", khz, got);
			if (zt_dvfs_index(&g->lv, got) >= 0)
				g->cur = got;
			ret = -EIO;
			goto out;
		}
	}
	g->cur = khz;
out:
	mutex_unlock(&g->lock);
	return ret;
}

/*
 * ecrire 0 -> 1 (the session): in dry run, g->cur is the level devfreq asked,
 * not PLL_G3D, and the clock core keeps that rate; a later request equal to
 * it would never be sent. PLL_G3D differs: g->cur is sent now (review of
 * shell 13, defect 3).
 */
static int zt_g3d_ecrire_set(const char *val, const struct kernel_param *kp)
{
	bool avant = READ_ONCE(ecrire);
	unsigned int pll, khz, d;
	struct zt_g3d *g;
	int r = param_set_bool(val, kp);

	if (r || avant || !READ_ONCE(ecrire))
		return r;
	mutex_lock(&zt_g3d_un_verrou);
	g = zt_g3d_un;
	if (g) {
		mutex_lock(&g->lock);
		pll = zt_dvfs_pll_khz(readl(g->pll));
		khz = g->cur;
		if (pll != khz) {
			dev_info(g->dev, "ecrire=1, PLL_G3D %u kHz, kernel %u kHz: %u kHz sent\n", pll, khz, khz);
			if (g->handle->ops->dvfs.set_rate(g->handle, g->chan, g->domain,
							  (unsigned long)khz * HZ_PER_KHZ))
				dev_err(g->dev, "resync of %u kHz failed\n", khz);
			else if (relire) {
				usleep_range(1000, 1200);
				pll = zt_dvfs_pll_khz(readl(g->pll));
				d = pll > khz ? pll - khz : khz - pll;
				if (d * 100 > khz)
					dev_err(g->dev, "resync: asked %u kHz, PLL_G3D says %u kHz\n", khz, pll);
			}
		}
		mutex_unlock(&g->lock);
	}
	mutex_unlock(&zt_g3d_un_verrou);
	return 0;
}

static const struct clk_ops zt_g3d_ops = {
	.recalc_rate	= zt_g3d_recalc_rate,
	.determine_rate	= zt_g3d_determine_rate,
	.set_rate	= zt_g3d_set_rate,
};

/* every OPP of the table must be a firmware level between floor and max */
static int zt_g3d_check_opps(struct zt_g3d *g, struct device_node *opp)
{
	unsigned int n = 0;
	u64 hz;

	if (!of_device_is_compatible(opp, "operating-points-v2"))
		return dev_err_probe(g->dev, -EINVAL, "%pOF is not an OPP table\n", opp);
	for_each_available_child_of_node_scoped(opp, o) {
		if (of_property_read_u64(o, "opp-hz", &hz) || hz % HZ_PER_KHZ ||
		    hz / HZ_PER_KHZ < g->floor || hz / HZ_PER_KHZ > g->max ||
		    zt_dvfs_index(&g->lv, hz / HZ_PER_KHZ) < 0)
			return dev_err_probe(g->dev, -EINVAL,
					     "%pOF: not a level of the firmware's table between %u and %u kHz\n",
					     o, g->floor, g->max);
		if (of_property_present(o, "opp-microvolt"))
			return dev_err_probe(g->dev, -EINVAL, "%pOF: a voltage, refused\n", o);
		n++;
	}
	if (!n)
		return dev_err_probe(g->dev, -EINVAL, "%pOF: empty\n", opp);
	return 0;
}

/* point the GPU node at our clock and at the OPP table, panfrost not bound */
static int zt_g3d_attach_gpu(struct zt_g3d *g, struct device_node *opp)
{
	struct device_node *np = g->dev->of_node;
	struct platform_device *gpdev;
	struct property *clocks;
	bool bound;
	int ret;

	gpdev = of_find_device_by_node(g->gpu);
	if (!gpdev)
		return dev_err_probe(g->dev, -EPROBE_DEFER, "no device for %pOF yet\n", g->gpu);
	bound = !!gpdev->dev.driver;
	put_device(&gpdev->dev);
	if (bound)
		return dev_err_probe(g->dev, -EBUSY,
				     "%pOF already bound (panfrost loaded before zsocle-b1lte?): nothing changed\n",
				     g->gpu);
	if (of_property_present(g->gpu, "operating-points-v2"))
		return dev_err_probe(g->dev, -EEXIST, "%pOF already has an OPP table\n", g->gpu);
	if (!np->phandle || !opp->phandle)
		return dev_err_probe(g->dev, -EINVAL, "no phandle on %pOF or %pOF\n", np, opp);
	clocks = of_find_property(g->gpu, "clocks", NULL);

	of_changeset_init(&g->cs);
	ret = clocks ? of_changeset_remove_property(&g->cs, g->gpu, clocks) : 0;
	if (!ret)
		ret = of_changeset_add_prop_u32(&g->cs, g->gpu, "clocks", np->phandle);
	if (!ret)
		ret = of_changeset_add_prop_u32(&g->cs, g->gpu, "operating-points-v2", opp->phandle);
	if (!ret)
		ret = of_changeset_apply(&g->cs);
	if (ret) {
		of_changeset_destroy(&g->cs);
		return dev_err_probe(g->dev, ret, "changeset on %pOF refused\n", g->gpu);
	}
	g->applied = true;
	/*
	 * Panfrost will hold our clock: this module must not go away under it
	 * (rmmod would revert the changeset and take the clock provider away,
	 * silently; suppress_bind_attrs does not stop rmmod). Kept until the
	 * next boot (review of shell 13, defect 6).
	 */
	__module_get(THIS_MODULE);
	return 0;
}

static int zt_g3d_probe(struct platform_device *pdev)
{
	struct device *dev = &pdev->dev;
	struct device_node *np = dev->of_node, *sram, *opp;
	struct clk_init_data init = { .name = "zt-g3d-acpm", .ops = &zt_g3d_ops };
	struct resource res;
	void __iomem *fvmap;
	struct zt_g3d *g;
	u32 fvoff, ceiling, pll;
	int ret;

	if (!dev->parent || !dev->parent->of_node)
		return -ENODEV;
	g = devm_kzalloc(dev, sizeof(*g), GFP_KERNEL);
	if (!g)
		return -ENOMEM;
	g->dev = dev;
	mutex_init(&g->lock);
	platform_set_drvdata(pdev, g);

	if (of_property_read_u32(np, "ztos,acpm-channel", &g->chan) ||
	    of_property_read_u32(np, "ztos,fvmap", &fvoff) || (fvoff & 3) ||
	    of_property_read_u32(np, "ztos,domain", &g->domain) ||
	    of_property_read_u32(np, "ztos,pll", &pll) || (pll & 3) ||
	    of_property_read_u32(np, "ztos,floor-khz", &g->floor) ||
	    of_property_read_u32(np, "ztos,max-khz", &g->max))
		return dev_err_probe(dev, -EINVAL, "channel, fvmap, domain, PLL or bounds missing\n");

	g->handle = devm_acpm_get_by_node(dev, dev->parent->of_node);
	if (IS_ERR(g->handle))
		return dev_err_probe(dev, PTR_ERR(g->handle), "no ACPM handle\n");

	/* the firmware's table, read only */
	sram = of_parse_phandle(dev->parent->of_node, "shmem", 0);
	ret = of_address_to_resource(sram, 0, &res);
	of_node_put(sram);
	if (ret || fvoff + ZT_DVFS_FVMAP_HDR > resource_size(&res))
		return dev_err_probe(dev, -EINVAL, "APM SRAM or fvmap offset\n");
	fvmap = devm_ioremap(dev, res.start + fvoff, resource_size(&res) - fvoff);
	g->pll = devm_ioremap(dev, pll, 4);
	if (!fvmap || !g->pll)
		return -ENOMEM;
	/* no boost for a devfreq: the ceiling is the max */
	ceiling = g->max;
	ret = zt_dvfs_read(zt_g3d_rd, fvmap, resource_size(&res) - fvoff, g->domain,
			   g->floor, ceiling, g->max, &g->lv);
	devm_iounmap(dev, fvmap);
	if (ret)
		return dev_err_probe(dev, -EINVAL,
				     "firmware table refused (reason %d), nothing is asked\n", ret);

	g->cur = zt_dvfs_pll_khz(readl(g->pll));
	if (zt_dvfs_index(&g->lv, g->cur) < 0)
		return dev_err_probe(dev, -EINVAL,
				     "PLL_G3D runs at %u kHz, not a level between %u and %u: nothing is asked\n",
				     g->cur, g->floor, g->max);

	g->gpu = of_parse_phandle(np, "ztos,gpu", 0);
	opp = of_parse_phandle(np, "ztos,opp-table", 0);
	if (!g->gpu || !opp) {
		of_node_put(opp);
		return dev_err_probe(dev, -EINVAL, "ztos,gpu or ztos,opp-table missing\n");
	}
	ret = zt_g3d_check_opps(g, opp);

	g->hw.init = &init;
	if (!ret)
		ret = devm_clk_hw_register(dev, &g->hw);
	if (!ret)
		ret = devm_of_clk_add_hw_provider(dev, of_clk_hw_simple_get, &g->hw);
	if (!ret)
		ret = zt_g3d_attach_gpu(g, opp);
	of_node_put(opp);
	if (ret) {
		of_node_put(g->gpu);
		return ret;
	}

	mutex_lock(&zt_g3d_un_verrou);
	zt_g3d_un = g;
	mutex_unlock(&zt_g3d_un_verrou);
	dev_info(dev, "G3D: domain %u, %u of %u firmware levels (%u to %u kHz), now %u kHz; ACPM channel %u, %s\n",
		 g->domain, g->lv.n, g->lv.n_fw, g->lv.khz[0], g->lv.khz[g->lv.n - 1], g->cur, g->chan,
		 ecrire ? "requests are SENT (ecrire=1)" : "dry run, nothing is sent (ecrire=0)");
	return 0;
}

static void zt_g3d_remove(struct platform_device *pdev)
{
	struct zt_g3d *g = platform_get_drvdata(pdev);

	mutex_lock(&zt_g3d_un_verrou);
	if (zt_g3d_un == g)
		zt_g3d_un = NULL;
	mutex_unlock(&zt_g3d_un_verrou);
	if (g->applied) {
		if (of_changeset_revert(&g->cs))
			dev_err(g->dev, "%pOF: changeset not reverted\n", g->gpu);
		else
			of_changeset_destroy(&g->cs);
	}
	of_node_put(g->gpu);
}

static const struct of_device_id zt_g3d_of_match[] = {
	{ .compatible = "ztos,exynos9820-g3d" },
	{ }
};
MODULE_DEVICE_TABLE(of, zt_g3d_of_match);

static struct platform_driver zt_g3d_driver = {
	.driver	= {
		.name = "zt-g3d-exynos9820",
		.of_match_table = zt_g3d_of_match,
		.suppress_bind_attrs = true,
	},
	.probe = zt_g3d_probe,
	.remove = zt_g3d_remove,
};
module_platform_driver(zt_g3d_driver);

MODULE_DESCRIPTION("Exynos 9820 G3D frequency through the APM, for panfrost (ztOS, Galaxy S10)");
MODULE_LICENSE("GPL");
